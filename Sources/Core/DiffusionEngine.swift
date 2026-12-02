import Foundation
import CoreML
import UIKit
import StableDiffusion

enum SamplerChoice: String, CaseIterable, Identifiable {
    case dpm = "DPM-Solver++"
    case pndm = "PLMS"
    var id: String { rawValue }
}

struct GenerationParams {
    var prompt: String = ""
    var negativePrompt: String = "low quality, blurry, deformed, watermark, text"
    var steps: Int = 20
    var cfg: Double = 7.5
    var randomSeed: Bool = true
    var seed: UInt32 = 0
    var sampler: SamplerChoice = .dpm
    var strength: Double = 0.6
    var startingImage: UIImage?
}

/// 跨线程带回底层报错，避免弱引用任务里悄悄吞掉
final class ErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var message: String?
    func set(_ text: String) {
        lock.lock(); message = text; lock.unlock()
    }
    func get() -> String? {
        lock.lock(); defer { lock.unlock() }
        return message
    }
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return value
    }
    func cancel() {
        lock.lock(); value = true; lock.unlock()
    }
    func reset() {
        lock.lock(); value = false; lock.unlock()
    }
}

@MainActor
final class DiffusionEngine: ObservableObject {
    @Published var isLoading = false
    @Published var isGenerating = false
    @Published var progress: Double = 0
    @Published var stepText = ""
    @Published var loadedModelID: String?
    @Published var errorText: String?
    @Published var resultImage: UIImage?
    @Published var lastPrompt = ""
    @Published var loadPhase = ""
    @Published var loadElapsed = 0
    /// 本轮生图已耗时（秒，墙钟时间），生成中实时刷新
    @Published var elapsedSeconds: Int = 0
    /// 本轮生图完成后的总耗时（秒），未完成时为 nil
    @Published var finalElapsed: Int? = nil

    private var pipeline: StableDiffusionPipeline?
    private var loadedModel: InstalledModel?
    private var loadedUnits: MLComputeUnits = .cpuAndGPU
    private var didAutoRetry = false
    private var interrupted = false
    private var backgrounded = false
    private var lastAttempt: GenerationParams?
    private let cancelFlag = CancelFlag()
    private var generationStart: Date?
    private var elapsedTicker: Task<Void, Never>?

    init() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.backgrounded = true
                BackgroundTaskManager.shared.scheduleProcessing()
            }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.backgrounded = false
                await self?.resumeIfNeeded()
            }
        }
        center.addObserver(forName: BackgroundTaskManager.expiredNotice, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isGenerating else { return }
                // 系统收回后台时间：把这一轮标记为被打断，回前台自动续上
                self.interrupted = true
                self.cancelFlag.cancel()
                self.errorText = "系统暂停了后台计算，回到 App 会自动接着算。"
            }
        }
    }

    /// 回前台时，若上一轮是被系统打断的，就用同样的参数重新跑一次
    func resumeIfNeeded() async {
        guard interrupted, !isGenerating, pipeline != nil, let params = lastAttempt else { return }
        interrupted = false
        await generate(params, resuming: true)
    }

    /// 模型目录里该有的东西，缺一样算没下完整
    static func integrityProblem(_ url: URL) -> String? {
        let fm = FileManager.default
        let required = ["TextEncoder.mlmodelc", "Unet.mlmodelc", "VAEDecoder.mlmodelc", "VAEEncoder.mlmodelc"]
        for name in required {
            var isDir: ObjCBool = false
            let path = url.appendingPathComponent(name).path
            if !fm.fileExists(atPath: path, isDirectory: &isDir) || !isDir.boolValue {
                return "缺少 \(name)"
            }
        }
        let vocab = url.appendingPathComponent("vocab.json").path
        if !fm.fileExists(atPath: vocab) { return "缺少 vocab.json" }
        return nil
    }

    var isReady: Bool { pipeline != nil }

    func load(_ model: InstalledModel) async {
        guard model.kind == .diffusion else { return }
        if loadedModelID == model.id, pipeline != nil { return }
        guard !isLoading else { return }
        unload()
        isLoading = true
        errorText = nil
        loadElapsed = 0
        loadPhase = "准备模型文件"
        UIApplication.shared.isIdleTimerDisabled = true
        BackgroundTaskManager.shared.beginAllowance(name: "sd-load")

        let started = Date()
        let ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, self.isLoading else { break }
                self.loadElapsed = Int(Date().timeIntervalSince(started))
                if self.loadElapsed < 5 {
                    self.loadPhase = "准备模型文件"
                } else if self.loadElapsed < 20 {
                    self.loadPhase = "载入权重到内存"
                } else {
                    self.loadPhase = "首次加载需在本机编译神经网络，这一步最慢，请保持前台"
                }
            }
        }

        let url = model.resourceURL
        if let problem = Self.integrityProblem(url) {
            ticker.cancel()
            isLoading = false
            loadPhase = ""
            UIApplication.shared.isIdleTimerDisabled = false
            BackgroundTaskManager.shared.endAllowance()
            errorText = "模型文件不完整（\(problem)），多半是下载或解压中断。到模型页删掉这套模型重新下载即可。"
            return
        }
        var lastError: Error?
        // 依次尝试：当前设定的一档 → 自动降级，避免一档失败就彻底卡死
        for units in Self.computeChain {
            do {
                loadPhase = "使用 \(Self.unitName(units)) 加载"
                let pipe = try await Task.detached(priority: .userInitiated) {
                    let config = MLModelConfiguration()
                    config.computeUnits = units
                    let p = try StableDiffusionPipeline(
                        resourcesAt: url,
                        controlNet: [],
                        configuration: config,
                        disableSafety: true,
                        reduceMemory: false
                    )
                    try p.loadResources()
                    return p
                }.value
                pipeline = pipe
                loadedModel = model
                loadedModelID = model.id
                loadedUnits = units
                didAutoRetry = false
                lastError = nil
                break
            } catch {
                lastError = error
                continue
            }
        }

        ticker.cancel()
        isLoading = false
        loadPhase = ""
        UIApplication.shared.isIdleTimerDisabled = false
        BackgroundTaskManager.shared.endAllowance()

        if let lastError {
            errorText = "模型加载失败：\(lastError.localizedDescription)。到设置里把生图计算单元换成 GPU 或仅 CPU 再试。"
        }
    }

    private static func fallback(after units: MLComputeUnits) -> MLComputeUnits? {
        switch units {
        case .cpuAndGPU: return .cpuAndNeuralEngine
        case .cpuAndNeuralEngine: return .cpuOnly
        default: return nil
        }
    }

    private func reload(with units: MLComputeUnits) async {
        guard let model = loadedModel else { return }
        pipeline?.unloadResources()
        pipeline = nil
        loadedModelID = nil
        isLoading = true
        loadPhase = "换用 \(Self.unitName(units)) 重试"
        BackgroundTaskManager.shared.beginAllowance(name: "sd-reload")
        let url = model.resourceURL
        do {
            let pipe = try await Task.detached(priority: .userInitiated) {
                let config = MLModelConfiguration()
                config.computeUnits = units
                let p = try StableDiffusionPipeline(
                    resourcesAt: url,
                    controlNet: [],
                    configuration: config,
                    disableSafety: true,
                    reduceMemory: false
                )
                try p.loadResources()
                return p
            }.value
            pipeline = pipe
            loadedUnits = units
            loadedModelID = model.id
            errorText = nil
        } catch {
            errorText = "换用 \(Self.unitName(units)) 也加载不了：\(error.localizedDescription)"
        }
        isLoading = false
        loadPhase = ""
        BackgroundTaskManager.shared.endAllowance()
    }

    private static var computeChain: [MLComputeUnits] {
        switch UserDefaults.standard.string(forKey: "sdComputeUnit") ?? "gpu" {
        case "ane": return [.cpuAndNeuralEngine, .cpuAndGPU]
        case "gpu": return [.cpuAndGPU, .cpuAndNeuralEngine, .cpuOnly]
        case "cpu": return [.cpuOnly]
        default: return [.cpuAndNeuralEngine, .cpuAndGPU, .cpuOnly]
        }
    }

    private static func unitName(_ units: MLComputeUnits) -> String {
        switch units {
        case .cpuAndNeuralEngine: return "神经网络引擎"
        case .cpuAndGPU: return "GPU"
        case .cpuOnly: return "CPU"
        default: return "默认"
        }
    }

    func unload() {
        cancelFlag.cancel()
        pipeline?.unloadResources()
        pipeline = nil
        loadedModel = nil
        loadedModelID = nil
        didAutoRetry = false
        resultImage = nil
        generationStart = nil
        finalElapsed = nil
        elapsedSeconds = 0
        elapsedTicker?.cancel()
        elapsedTicker = nil
    }

    func cancel() {
        cancelFlag.cancel()
        BackgroundTaskManager.shared.endAllowance()
    }

    func generate(_ params: GenerationParams) async {
        await generate(params, resuming: false)
    }

    private func generate(_ params: GenerationParams, resuming: Bool) async {
        guard let pipeline, !isGenerating else { return }
        guard !params.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorText = "请先输入提示词"
            return
        }
        // 新一轮才重置起始时刻；后台续跑 / 失败换单元重试时保留首次起始时间，
        // 耗时仍按真实起止时间计算
        if !resuming {
            generationStart = Date()
            finalElapsed = nil
            elapsedSeconds = 0
        }
        isGenerating = true
        lastAttempt = params
        progress = 0
        stepText = ""
        errorText = nil
        resultImage = nil
        cancelFlag.reset()
        UIApplication.shared.isIdleTimerDisabled = true
        BackgroundTaskManager.shared.beginAllowance(name: "local-diffusion")

        elapsedTicker?.cancel()
        elapsedTicker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, self.isGenerating, let start = self.generationStart else { break }
                self.elapsedSeconds = Int(Date().timeIntervalSince(start))
            }
        }

        let flag = cancelFlag
        let box = ErrorBox()
        let seed: UInt32 = params.randomSeed ? UInt32.random(in: 0...UInt32.max) : params.seed
        let startCG = params.startingImage.flatMap { Self.resizeTo512($0).cgImage }
        let strength = Float(params.strength)

        let images: [CGImage?] = await Task.detached(priority: .userInitiated) { [weak self] in
            var config = StableDiffusionPipeline.Configuration(prompt: params.prompt)
            config.negativePrompt = params.negativePrompt
            config.stepCount = params.steps
            config.guidanceScale = Float(params.cfg)
            config.seed = seed
            config.imageCount = 1
            config.disableSafety = true
            config.schedulerType = params.sampler == .dpm ? .dpmSolverMultistepScheduler : .pndmScheduler
            if let startCG, strength < 1.0 {
                config.startingImage = startCG
                config.strength = strength
            }
            do {
                return try pipeline.generateImages(configuration: config) { prog in
                    let frac = Double(prog.step + 1) / Double(max(prog.stepCount, 1))
                    let text = "\(prog.step + 1) / \(prog.stepCount)"
                    Task { @MainActor in
                        self?.progress = frac
                        self?.stepText = text
                    }
                    return !flag.isCancelled
                }
            } catch {
                box.set(error.localizedDescription)
                return []
            }
        }.value

        if let cg = images.first.flatMap({ $0 }) {
            resultImage = UIImage(cgImage: cg)
            lastPrompt = params.prompt
            lastAttempt = nil
            if let start = generationStart {
                finalElapsed = Int(Date().timeIntervalSince(start))
            }
        } else if let message = box.get(), !cancelFlag.isCancelled {
            // 这一档算不出来（常见于该机型的 GPU / 神经网络引擎不认这个模型），自动换个计算单元再来一次
            if !didAutoRetry, let next = Self.fallback(after: loadedUnits) {
                didAutoRetry = true
                isGenerating = false
                UIApplication.shared.isIdleTimerDisabled = false
                BackgroundTaskManager.shared.endAllowance()
                await reload(with: next)
                if pipeline != nil {
                    await generate(params, resuming: true)
                    return
                }
            }
            errorText = "生成失败：\(message)\n建议：设置里把生图计算单元依次换成 GPU、CPU 再试；仍然失败就到模型页删掉模型重新下载。"
        } else if errorText == nil && !cancelFlag.isCancelled {
            if backgrounded {
                interrupted = true
                errorText = "切到后台被系统暂停了，回到 App 会自动接着算。"
            } else {
                errorText = "未产出图片（可能被安全过滤或中断）"
            }
        }
        elapsedTicker?.cancel()
        elapsedTicker = nil
        isGenerating = false
        UIApplication.shared.isIdleTimerDisabled = false
        BackgroundTaskManager.shared.endAllowance()
    }

    nonisolated private static func resizeTo512(_ image: UIImage) -> UIImage {
        let size = CGSize(width: 512, height: 512)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
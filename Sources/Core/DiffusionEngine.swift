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

    private var pipeline: StableDiffusionPipeline?
    private let cancelFlag = CancelFlag()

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
                        reduceMemory: true
                    )
                    try p.loadResources()
                    return p
                }.value
                pipeline = pipe
                loadedModelID = model.id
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
        loadedModelID = nil
        resultImage = nil
    }

    func cancel() {
        cancelFlag.cancel()
        BackgroundTaskManager.shared.endAllowance()
    }

    func generate(_ params: GenerationParams) async {
        guard let pipeline, !isGenerating else { return }
        guard !params.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorText = "请先输入提示词"
            return
        }
        isGenerating = true
        progress = 0
        stepText = ""
        errorText = nil
        resultImage = nil
        cancelFlag.reset()
        UIApplication.shared.isIdleTimerDisabled = true
        BackgroundTaskManager.shared.beginAllowance(name: "local-diffusion")

        let flag = cancelFlag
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
                Task { @MainActor in
                    self?.errorText = "生成失败：\(error.localizedDescription)"
                }
                return []
            }
        }.value

        if let cg = images.first.flatMap({ $0 }) {
            resultImage = UIImage(cgImage: cg)
            lastPrompt = params.prompt
        } else if errorText == nil && !cancelFlag.isCancelled {
            errorText = "未产出图片（可能被安全过滤或中断）"
        }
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

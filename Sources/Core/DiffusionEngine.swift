import Foundation
import StableDiffusion
import CoreML
import UIKit

@MainActor
final class DiffusionEngine: ObservableObject {
    @Published var isLoading = false
    @Published var isGenerating = false
    @Published var progress: Double = 0
    @Published var resultImage: UIImage?
    @Published var errorText: String?
    @Published var loadedModelID: String?

    /// 本轮已耗时（秒），生成中随 ticker 刷新；结束后取 finalElapsed
    @Published var elapsedSeconds: TimeInterval = 0
    /// 上一轮最终耗时（秒），用于结果页展示「生成耗时 X 秒」
    @Published var finalElapsed: TimeInterval?

    private var pipeline: StableDiffusionPipeline?
    private var genTask: Task<Void, Never>?
    private var resumeIfNeeded = false
    private var interrupted = false

    /// 本轮生成的起始时间；续跑与换计算单元重试时沿用，保证总耗时不被重置
    private var generationStart: Date?
    private var elapsedTicker: Timer?

    var isReady: Bool { pipeline != nil }

    func load(_ model: InstalledModel) async {
        guard model.kind == .diffusion, loadedModelID != model.id else { return }
        unload()
        isLoading = true
        errorText = nil
        do {
            let config = MLModelConfiguration()
            config.computeUnits = .cpuAndGPU
            let pipe = try StableDiffusionPipeline(
                resources: URL(fileURLWithPath: model.resourceURL.path),
                configuration: config,
                reduceMemory: true
            )
            pipeline = pipe
            loadedModelID = model.id
        } catch {
            errorText = "生图模型加载失败：\(error.localizedDescription)"
        }
        isLoading = false
    }

    func unload() {
        stop()
        pipeline = nil
        loadedModelID = nil
    }

    /// 后台被系统中断时标记，回前台后由 RootView 调 resume 续跑
    func markInterrupted() {
        guard isGenerating else { return }
        interrupted = true
        resumeIfNeeded = true
    }

    func resume() {
        guard resumeIfNeeded, let pipeline else {
            interrupted = false
            return
        }
        resumeIfNeeded = false
        interrupted = false
        guard let params = lastParams else { return }
        // 续跑沿用之前记录的起始时间，耗时不重新计时
        startGeneration(params, resuming: true)
    }

    private var lastParams: GenerateParams?

    struct GenerateParams {
        let prompt: String
        let negative: String
        let steps: Int
        let guidance: Float
        let seed: UInt32
        let image: UIImage?
        let strength: Float
    }

    func generate(prompt: String, negative: String, steps: Int, guidance: Float,
                  seed: UInt32, referenceImage: UIImage?, strength: Float) {
        let params = GenerateParams(
            prompt: prompt, negative: negative, steps: steps, guidance: guidance,
            seed: seed, image: referenceImage, strength: strength
        )
        lastParams = params
        startGeneration(params, resuming: false)
    }

    private func startGeneration(_ params: GenerateParams, resuming: Bool) {
        guard let pipeline, !isGenerating else { return }
        lastParams = params
        resultImage = nil
        errorText = nil
        progress = 0
        finalElapsed = nil
        // 新一轮（非续跑）才重置起始时间；续跑沿用旧的 generationStart
        if !resuming { generationStart = Date() }
        startElapsedTicker()
        isGenerating = true
        BackgroundTaskManager.shared.beginAllowance(name: "local-diffusion")

        genTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            var usedConfig: MLModelConfiguration?

            // 三轮递进：CPU+GPU → CPUOnly；第一轮在主线程外算不动时自动降级重试
            for attempt in 0..<2 {
                if Task.isCancelled { break }
                let config = MLModelConfiguration()
                config.computeUnits = attempt == 0 ? .cpuAndGPU : .cpuOnly
                usedConfig = config

                do {
                    let images = try pipeline.generateImages(
                        prompt: params.prompt,
                        negativePrompt: params.negative,
                        imageCount: 1,
                        stepCount: params.steps,
                        guidanceScale: params.guidance,
                        seed: params.seed,
                        image: params.image.map { CIImage(image: $0) },
                        strength: params.strength,
                        configuration: config,
                        progressHandler: { progress in
                            Task { @MainActor in
                                self.progress = Double(progress.step / Float(progress.stepCount))
                            }
                            return !Task.isCancelled
                        }
                    )
                    await MainActor.run {
                        self.isGenerating = false
                        self.stopElapsedTicker()
                        self.finalElapsed = self.elapsedSinceStart()
                        self.elapsedSeconds = self.finalElapsed ?? 0
                        BackgroundTaskManager.shared.endAllowance()
                        if let ui = images.compactMap(
                            { $0?.preparingForDisplay() }.first {
                            self.resultImage = ui
                        } else {
                            self.errorText = "生成结果为空，换个提示词或步数再试"
                        }
                    }
                    return
                } catch {
                    await MainActor.run {
                        self.errorText = "生成失败：\(error.localizedDescription)"
                    }
                    if attempt == 0 {
                        // 降级重试；起始时间与已耗时间保持不变
                        continue
                    }
                }
            }
            await MainActor.run {
                self.isGenerating = false
                self.stopElapsedTicker()
                self.finalElapsed = self.elapsedSinceStart()
                self.elapsedSeconds = self.finalElapsed ?? 0
                BackgroundTaskManager.shared.endAllowance()
            }
        }
    }

    func stop() {
        genTask?.cancel()
        genTask = nil
        resumeIfNeeded = false
        interrupted = false
        stopElapsedTicker()
        isGenerating = false
        BackgroundTaskManager.shared.endAllowance()
    }

    // MARK: - 耗时统计

    private func startElapsedTicker() {
        stopElapsedTicker()
        elapsedSeconds = 0
        elapsedTicker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.elapsedSeconds = self.elapsedSinceStart() ?? 0
            }
        }
    }

    private func stopElapsedTicker() {
        elapsedTicker?.invalidate()
        elapsedTicker = nil
    }

    /// 距本轮起始时间的秒数；未记录起始时间返回 nil
    private func elapsedSinceStart() -> TimeInterval? {
        guard let start = generationStart else { return nil }
        return Date().timeIntervalSince(start)
    }
}
import Foundation
import AVFoundation
import Speech

/// 纯系统框架实现：离线语音合成（朗读回复）+ 离线语音识别（说话输入）。
/// 不引入任何额外模型，不增加编译负担。
@MainActor
final class SpeechEngine: NSObject, ObservableObject {
    // MARK: - 语音合成（TTS）
    private let synthesizer = AVSpeechSynthesizer()
    @Published var isSpeaking = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    var availableVoicesHint: String {
        let zh = AVSpeechSynthesisVoice(language: "zh-CN") != nil
        return zh ? "中文语音可用" : "未安装中文语音，可在系统设置中下载"
    }

    func speak(_ text: String, language: String = "zh-CN") {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: clean)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
            ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.pitchMultiplier = 1.0
        synthesizer.speak(utterance)
        isSpeaking = true
    }

    func stopSpeaking() {
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
    }

    // MARK: - 语音识别（STT）
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()

    @Published var isRecording = false
    @Published var transcript = ""
    @Published var speechError: String?

    var onDeviceOnly: Bool = true

    /// 申请权限后再开始录音转写
    func startDictation() {
        speechError = nil
        transcript = ""
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard status == .authorized else {
                    self.speechError = "未获得语音识别权限，请到 设置 → Pocket Dream → 语音识别 打开"
                    return
                }
                self.beginRecording()
            }
        }
    }

    private func beginRecording() {
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            Task { @MainActor in
                guard granted else {
                    self.speechError = "未获得麦克风权限，请到 设置 → Pocket Dream → 麦克风 打开"
                    return
                }
                self.startAudio()
            }
        }
    }

    private func startAudio() {
        guard let recognizer, recognizer.isAvailable else {
            speechError = "当前设备的中文识别服务不可用"
            return
        }
        stopDictation()

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition && onDeviceOnly {
                req.requiresOnDeviceRecognition = true
            }
            request = req

            let input = audioEngine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                req.append(buffer)
            }

            audioEngine.prepare()
            try audioEngine.start()
            isRecording = true

            task = recognizer.recognitionTask(with: req) { [weak self] result, error in
                guard let self else { return }
                Task { @MainActor in
                    if let result {
                        self.transcript = result.bestTranscription.formattedString
                    }
                    if let error, self.isRecording {
                        let ns = error as NSError
                        if ns.code != 216 && ns.code != 203 { // 忽略取消类错误
                            self.speechError = "识别中断：\(error.localizedDescription)"
                            self.stopDictation()
                        }
                    }
                }
            }
        } catch {
            speechError = "麦克风启动失败：\(error.localizedDescription)"
            stopDictation()
        }
    }

    func stopDictation() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: - 合成状态回调
extension SpeechEngine: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }
}
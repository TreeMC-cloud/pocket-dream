import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var chat: ChatEngine
    @EnvironmentObject private var models: ModelStore
    @EnvironmentObject private var diffusion: DiffusionEngine

    @StateObject private var speech = SpeechEngine()

    @State private var selectedID: String = ""
    @State private var input = ""
    @AppStorage("autoSpeak") private var autoSpeak = false
    @State private var runningCode: ExtractedCode?
    @AppStorage("agentMode") private var agentMode = true
    @State private var now = Date()
    private let ticker = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var llmModels: [InstalledModel] {
        models.installed.filter { $0.kind == .llm }
    }

    var body: some View {
        NavigationStack {
            Group {
                if llmModels.isEmpty {
                    emptyState
                } else {
                    messageList
                }
            }
            .navigationTitle("本地对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !llmModels.isEmpty {
                        Menu {
                            Picker("模型", selection: $selectedID) {
                                ForEach(llmModels) { m in
                                    Text(m.name).tag(m.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "cpu")
                                Text(currentName).font(.footnote).lineLimit(1)
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 14) {
                        Button {
                            autoSpeak.toggle()
                            if !autoSpeak { speech.stopSpeaking() }
                        } label: {
                            Image(systemName: autoSpeak ? "speaker.wave.2.fill" : "speaker.slash")
                                .foregroundStyle(autoSpeak ? Color.accentColor : Color.secondary)
                        }
                        .accessibilityLabel("自动朗读回复")

                        Button {
                            agentMode.toggle()
                        } label: {
                            Image(systemName: agentMode ? "wand.and.stars" : "wand.and.stars.inverse")
                                .foregroundStyle(agentMode ? Color.accentColor : Color.secondary)
                        }
                        .accessibilityLabel("Agent 模式")

                        Button {
                            chat.clear()
                            speech.stopSpeaking()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .disabled(chat.messages.isEmpty)
                    }
                }
            }
            .task(id: selectedID) {
                await loadSelected()
            }
            .keyboardDismissToolbar()
            .sheet(item: $runningCode) { code in
                CodeRunView(code: code)
            }
            .onReceive(NotificationCenter.default.publisher(for: AgentNotification.openPreview)) { note in
                if let html = note.object as? String {
                    runningCode = ExtractedCode(language: "html", code: html)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: BackgroundTaskManager.expiredNotice)) { _ in
                chat.backgroundHint = true
            }
            .onReceive(ticker) { now = $0 }
            .onAppear {
                if selectedID.isEmpty, let first = llmModels.first {
                    selectedID = first.id
                }
            }
            .onChange(of: chat.isGenerating) { _, generating in
                if !generating, autoSpeak,
                   let last = chat.messages.last, last.role == .assistant, !last.text.isEmpty {
                    speech.speak(last.text)
                }
            }
            .onChange(of: speech.transcript) { _, text in
                if speech.isRecording, !text.isEmpty {
                    input = text
                }
            }
        }
    }

    private var currentName: String {
        models.installedModel(id: selectedID)?.name ?? "选择模型"
    }

    /// 最后一条助手回复的 id，「重新生成」按钮只挂在它下面
    private var lastAssistantID: UUID? {
        chat.messages.last(where: { $0.role == .assistant })?.id
    }

    private var recommendedLLM: CatalogModel? {
        ModelCatalog.all.first { $0.kind == .llm && $0.recommended }
            ?? ModelCatalog.all.first { $0.kind == .llm }
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor)
            Text("还没有对话模型")
                .font(.headline)
            Text("下载一个 1.1GB 的代码向模型，断网也能直接写代码、做小游戏并当场运行。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            if let model = recommendedLLM {
                if let state = models.downloads[model.id] {
                    VStack(spacing: 8) {
                        ProgressView(value: state.phase == .downloading ? state.fraction : 1)
                            .frame(width: 220)
                        Text(downloadText(state))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button {
                        if let model = recommendedLLM { models.download(model) }
                    } label: {
                        Label("一键下载推荐模型", systemImage: "arrow.down.circle.fill")
                            .frame(minWidth: 190)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
            Text("也可以在「模型」页挑选更轻量的版本")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.bottom, 40)
    }

    private func downloadText(_ state: DownloadState) -> String {
        switch state.phase {
        case .downloading:
            return "下载中 \(Int(state.fraction * 100))% · 请保持前台"
        case .extracting:
            return "下载完成，正在解压…"
        case .failed(let reason):
            return reason
        }
    }

    private var messageList: some View {
        VStack(spacing: 0) {
            if chat.isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在加载模型…").font(.footnote).foregroundStyle(.secondary)
                }
                .padding(8)
            }
            if let err = chat.errorText {
                Text(err)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(8)
            }
            if chat.backgroundHint {
                Text("后台宽限期已用完，回前台继续生成")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .padding(8)
            }
            if let sErr = speech.speechError {
                Text(sErr)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .padding(8)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(chat.messages) { msg in
                            bubble(msg).id(msg.id)
                        }
                    }
                    .padding(12)
                }
                .scrollDismissesKeyboard(.interactively)
                .dismissKeyboardOnTap()
                .onChange(of: chat.messages.last?.text) { _, _ in
                    if let last = chat.messages.last {
                        withAnimation(.easeOut(duration: 0.1)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
            inputBar
        }
    }

    private func bubble(_ msg: ChatMessage) -> some View {
        Group {
            if msg.role == .tool {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(msg.text)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                }
                .padding(8)
                .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            } else {
                HStack {
                    if msg.role == .user { Spacer(minLength: 40) }
                    Text(msg.text.isEmpty ? "…" : msg.text)
                        .textSelection(.enabled)
                        .padding(10)
                        .background(msg.role == .user ? Color.accentColor.opacity(0.85) : Color(.secondarySystemBackground))
                        .foregroundStyle(msg.role == .user ? Color.white : Color.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .contextMenu {
                            Button {
                                UIPasteboard.general.string = msg.text
                            } label: {
                                Label("复制", systemImage: "doc.on.doc")
                            }
                            Button {
                                if speech.isSpeaking {
                                    speech.stopSpeaking()
                                } else {
                                    speech.speak(msg.text)
                                }
                            } label: {
                                Label(speech.isSpeaking ? "停止朗读" : "朗读这条", systemImage: "speaker.wave.2")
                            }
                            if let code = CodeExtractor.bestRunnable(in: msg.text) {
                                Button {
                                    runningCode = code
                                } label: {
                                    Label("运行这段代码", systemImage: "play.rectangle")
                                }
                            }
                        }
                    if msg.role == .assistant {
                        VStack(alignment: .leading, spacing: 6) {
                            if !chat.isGenerating, let code = CodeExtractor.bestRunnable(in: msg.text) {
                                Button {
                                    runningCode = code
                                } label: {
                                    Label("运行", systemImage: "play.fill")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            if let summary = ChatMetrics.summary(message: msg) {
                                Text(summary)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            } else if chat.isGenerating,
                                      msg.id == chat.messages.last?.id,
                                      let start = msg.startedAt {
                                Text("已耗时 \(ChatMetrics.format(now.timeIntervalSince(start))) 秒")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if !chat.isGenerating, msg.id == lastAssistantID {
                                Button {
                                    chat.regenerate()
                                } label: {
                                    Label("重新生成", systemImage: "arrow.clockwise")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            Button {
                if speech.isRecording {
                    speech.stopDictation()
                } else {
                    speech.startDictation()
                }
            } label: {
                Image(systemName: speech.isRecording ? "mic.circle.fill" : "mic.circle")
                    .font(.title2)
                    .foregroundStyle(speech.isRecording ? Color.red : Color.accentColor)
                    .symbolEffect(.pulse, isActive: speech.isRecording)
            }
            .accessibilityLabel(speech.isRecording ? "停止语音输入" : "语音输入")

            TextField(agentMode ? "要它做什么…" : "输入消息…", text: $input, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
            if chat.isGenerating {
                Button {
                    chat.stop()
                } label: {
                    Image(systemName: "stop.circle.fill").font(.title2)
                }
                .foregroundStyle(.red)
            } else {
                Button {
                    let text = input
                    input = ""
                    if speech.isRecording { speech.stopDictation() }
                    chat.send(text)
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
                .disabled(!chat.isReady || input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(10)
        .background(.bar)
    }

    private func loadSelected() async {
        guard let model = models.installedModel(id: selectedID), model.kind == .llm else { return }
        diffusion.unload()
        await chat.load(model)
    }
}
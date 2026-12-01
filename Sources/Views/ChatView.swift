import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var chat: ChatEngine
    @EnvironmentObject private var models: ModelStore
    @EnvironmentObject private var diffusion: DiffusionEngine

    @StateObject private var speech = SpeechEngine()

    @State private var selectedID: String = ""
    @State private var input = ""
    @AppStorage("autoSpeak") private var autoSpeak = false

    private var llmModels: [InstalledModel] {
        models.installed.filter { $0.kind == .llm }
    }

    var body: some View {
        NavigationStack {
            Group {
                if llmModels.isEmpty {
                    ContentUnavailableView(
                        "还没有对话模型",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("请到「模型」页下载一个 GGUF 对话模型（推荐 Qwen2.5-1.5B）。")
                    )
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
                }
            if msg.role == .assistant { Spacer(minLength: 40) }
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

            TextField("输入消息…", text: $input, axis: .vertical)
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

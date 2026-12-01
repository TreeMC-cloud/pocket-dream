import Foundation
import LocalLLMClient
import LocalLLMClientLlama

struct ChatMessage: Identifiable, Equatable {
    enum Role: Equatable { case user, assistant }
    let id = UUID()
    var role: Role
    var text: String
}

@MainActor
final class ChatEngine: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var isLoading = false
    @Published var isGenerating = false
    @Published var loadedModelID: String?
    @Published var errorText: String?

    private var client: LlamaClient?
    private var genTask: Task<Void, Never>?

    var isReady: Bool { client != nil }

    var systemPrompt: String {
        let saved = UserDefaults.standard.string(forKey: "systemPrompt") ?? ""
        return saved.isEmpty ? "You are a helpful assistant." : saved
    }

    func load(_ model: InstalledModel) async {
        guard model.kind == .llm, loadedModelID != model.id else { return }
        unload()
        isLoading = true
        errorText = nil
        do {
            let c = try await LocalLLMClient.llama(
                url: model.resourceURL,
                parameter: .init(
                    context: 4096,
                    temperature: 0.7,
                    topK: 40,
                    topP: 0.9
                )
            )
            client = c
            loadedModelID = model.id
        } catch {
            errorText = "模型加载失败：\(error.localizedDescription)"
        }
        isLoading = false
    }

    func unload() {
        stop()
        client = nil
        loadedModelID = nil
    }

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let client, !trimmed.isEmpty, !isGenerating else { return }
        errorText = nil
        messages.append(ChatMessage(role: .user, text: trimmed))
        messages.append(ChatMessage(role: .assistant, text: ""))
        isGenerating = true

        var history: [LLMInput.Message] = [.system(systemPrompt)]
        for m in messages.dropLast() {
            history.append(m.role == .user ? .user(m.text) : .assistant(m.text))
        }

        genTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let stream = try client.textStream(from: .chat(history))
                for try await chunk in stream {
                    if Task.isCancelled { break }
                    await MainActor.run {
                        guard let self, !self.messages.isEmpty else { return }
                        self.messages[self.messages.count - 1].text += chunk
                    }
                }
            } catch {
                if !Task.isCancelled {
                    await MainActor.run { self?.errorText = "生成失败：\(error.localizedDescription)" }
                }
            }
            await MainActor.run {
                self?.isGenerating = false
                if let last = self?.messages.last, last.role == .assistant, last.text.isEmpty {
                    self?.messages.removeLast()
                }
            }
        }
    }

    func stop() {
        genTask?.cancel()
        genTask = nil
        isGenerating = false
    }

    func clear() {
        stop()
        messages.removeAll()
        errorText = nil
    }
}

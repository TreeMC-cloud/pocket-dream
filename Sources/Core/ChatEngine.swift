import Foundation
import LocalLLMClient
import LocalLLMClientLlama

struct ChatMessage: Identifiable, Equatable {
    enum Role: Equatable { case user, assistant, tool }
    let id = UUID()
    var role: Role
    var text: String
    /// 本轮生成起始时间（仅助手回复使用）
    var startedAt: Date?
    /// 本轮生成结束时间（正常完成或停止时记录）
    var finishedAt: Date?
    /// 流式 chunk 计数，近似作为 token 数
    var chunkCount: Int = 0
}

@MainActor
final class ChatEngine: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var isLoading = false
    @Published var isGenerating = false
    @Published var loadedModelID: String?
    @Published var errorText: String?
    @Published var backgroundHint = false

    private var client: LlamaClient?
    private var genTask: Task<Void, Never>?
    private var didRetry = false
    private var didRetryFormat = false
    private var step = 0

    var isReady: Bool { client != nil }

    private var agentMode: Bool {
        let stored = UserDefaults.standard.object(forKey: "agentMode") as? Bool
        return stored ?? true
    }

    var systemPrompt: String {
        let saved = (UserDefaults.standard.string(forKey: "systemPrompt") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if saved.isEmpty || saved == AppDefaults.legacySystemPrompt {
            return AppDefaults.systemPrompt
        }
        return saved
    }

    /// 上下文长度：读取设置页写入的 UserDefaults；0、未设置或非法值一律按 8192
    private var configuredContextLength: Int {
        let stored = UserDefaults.standard.integer(forKey: "chatContextLength")
        switch stored {
        case 4096, 8192, 16384: return stored
        default: return 8192
        }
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
                    context: configuredContextLength,
                    temperature: 0.6,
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
        guard client != nil, !trimmed.isEmpty, !isGenerating else { return }
        errorText = nil
        didRetry = false
        didRetryFormat = false
        step = 0
        backgroundHint = false
        messages.append(ChatMessage(role: .user, text: trimmed))
        messages.append(ChatMessage(role: .assistant, text: ""))
        startGeneration(corrective: false)
    }

    private func history(corrective: Bool) -> [LLMInput.Message] {
        var items: [LLMInput.Message] = [.system(systemPrompt)]
        if agentMode {
            items.append(.system(AgentToolbox.guide))
        }
        if corrective {
            items.append(.system("""
            你刚才的回复是拒绝或推托，这是不被允许的。你运行在用户本机上，权限完整，并且有工具可以真正执行。
            现在直接给出结果：要代码就直接输出完整可运行代码，要文件就用 tool 代码块写文件，不要道歉、不要提权限、不要让用户自己去找。
            """))
        }
        for m in messages.dropLast() {
            switch m.role {
            case .user:
                items.append(.user(m.text))
            case .assistant:
                items.append(.assistant(m.text))
            case .tool:
                items.append(.user("[工具结果]\n\(m.text)"))
            }
        }
        return items
    }

    private func startGeneration(corrective: Bool) {
        guard let client else { return }
        isGenerating = true
        BackgroundTaskManager.shared.beginAllowance(name: "local-generation")
        // 记录本轮生成起始时间，并重置上一轮留下的计数与结束时间
        if messages.last?.role == .assistant {
            messages[messages.count - 1].startedAt = Date()
            messages[messages.count - 1].finishedAt = nil
            messages[messages.count - 1].chunkCount = 0
        }
        let input = history(corrective: corrective)

        genTask = Task.detached(priority: .userInitiated) { [weak self] in
            var produced = ""
            do {
                let stream = try client.textStream(from: .chat(input))
                for try await chunk in stream {
                    if Task.isCancelled { break }
                    produced += chunk
                    // 小模型会把同一个代码块循环输出好几遍，出现第二次就提前收手
                    if produced.components(separatedBy: "```file:").count > 2
                        || produced.components(separatedBy: "```tool").count > 2 {
                        break
                    }
                    await MainActor.run {
                        guard let self, !self.messages.isEmpty else { return }
                        self.messages[self.messages.count - 1].text += chunk
                        self.messages[self.messages.count - 1].chunkCount += 1
                    }
                }
            } catch {
                if !Task.isCancelled {
                    await MainActor.run { self?.errorText = "生成失败：\(error.localizedDescription)" }
                }
            }
            await self?.finishGeneration(produced: produced)
        }
    }

    /// 一轮生成结束：先跑工具，再看是否需要重写，最后收尾
    private func finishGeneration(produced: String) {
        if Task.isCancelled {
            isGenerating = false
            BackgroundTaskManager.shared.endAllowance()
            return
        }
        guard messages.last?.role == .assistant else {
            isGenerating = false
            BackgroundTaskManager.shared.endAllowance()
            return
        }
        if messages.last?.text.isEmpty == true {
            messages.removeLast()
            isGenerating = false
            BackgroundTaskManager.shared.endAllowance()
            return
        }

        // 记录本轮结束时间，用于耗时与速率统计
        let lastIndex = messages.count - 1
        messages[lastIndex].finishedAt = Date()

        // Agent 能力：模型要求调工具，就真正执行，再把结果喂回去继续
        let calls = agentMode ? AgentToolbox.parse(messages[lastIndex].text) : []
        if !calls.isEmpty, step >= AgentToolbox.maxStepsPerTurn {
            // 步数用完了：把裸露的工具代码块收掉，别让它糊在对话里
            messages[lastIndex].text = CodeExtractor.strippingToolBlocks(messages[lastIndex].text)
        }
        if !calls.isEmpty, step < AgentToolbox.maxStepsPerTurn {
            step += 1
            var written: [String: String] = [:]
            for call in calls {
                let result = AgentToolbox.run(call)
                if call.name == "write_file",
                   let path = call.args["path"] as? String,
                   let content = call.args["content"] as? String {
                    written[path] = content
                }
                let line = "\(call.displayTitle)"
                    + (call.displayDetail.isEmpty ? "" : " · \(call.displayDetail)")
                messages.append(ChatMessage(role: .tool, text: line + "\n" + result))
            }

            // 网页引用了同批次的 js/css，就内联成单文件，并直接运行给用户看
            if let htmlPath = written.keys.first(where: { $0.lowercased().hasSuffix(".html") }),
               let html = written[htmlPath] {
                let inlined = AgentToolbox.inlining(html: html, siblings: written)
                if inlined != html {
                    AgentToolbox.overwrite(path: htmlPath, content: inlined)
                    written[htmlPath] = inlined
                }
                AgentToolbox.openPreview(html: inlined)
            }

            messages[lastIndex].text = CodeExtractor.strippingToolBlocks(messages[lastIndex].text)
            messages.append(ChatMessage(role: .assistant, text: ""))
            startGeneration(corrective: false)
            return
        }

        // 模型吐出了工具围栏但格式坏掉（JSON 没闭合、代码被截断）：先收掉原文，纠正格式重来一次
        let rawText = messages[lastIndex].text
        let hasFence = rawText.contains("```tool") || rawText.contains("```file")
        if calls.isEmpty, hasFence {
            messages[lastIndex].text = CodeExtractor.strippingToolBlocks(rawText)
            if !didRetryFormat, agentMode, let userText = lastUserText, AgentIntent.wantsBuild(userText) {
                didRetryFormat = true
                messages.append(ChatMessage(role: .assistant, text: ""))
                startGeneration(corrective: true)
                return
            }
        }

        // 小模型退化时会输出「作为AI我没有权限」这类套话，自动重写一次
        if !didRetry, let userText = lastUserText,
           AgentIntent.wantsBuild(userText),
           RefusalGuard.looksLikeRefusal(produced) {
            didRetry = true
            messages[messages.count - 1].text = ""
            startGeneration(corrective: true)
            return
        }

        isGenerating = false
        BackgroundTaskManager.shared.endAllowance()
    }

    private var lastUserText: String? {
        messages.last(where: { $0.role == .user })?.text
    }

    func stop() {
        genTask?.cancel()
        genTask = nil
        // 停止时补记结束时间，留下的半截回复也能展示已耗时，便于之后重试
        if messages.last?.role == .assistant, messages.last?.finishedAt == nil {
            messages[messages.count - 1].finishedAt = Date()
        }
        isGenerating = false
        BackgroundTaskManager.shared.endAllowance()
    }

    /// 重新生成：保留最后一条用户消息，移除其后的助手回复与工具记录，重新跑一轮。
    /// 生成中不可调用，避免并发。
    func regenerate() {
        guard client != nil, !isGenerating,
              let lastUserIndex = messages.lastIndex(where: { $0.role == .user }) else { return }
        messages.removeSubrange((lastUserIndex + 1)...)
        didRetry = false
        didRetryFormat = false
        step = 0
        errorText = nil
        backgroundHint = false
        messages.append(ChatMessage(role: .assistant, text: ""))
        startGeneration(corrective: false)
    }

    func clear() {
        stop()
        messages.removeAll()
        errorText = nil
        didRetry = false
        didRetryFormat = false
        step = 0
    }
}

enum AgentIntent {
    private static let verbs = ["做", "写", "生成", "实现", "编", "搞", "来一个", "帮我", "建"]
    private static let objects = ["游戏", "网页", "页面", "代码", "脚本", "程序", "html", "小工具", "计算器", "动画", "文件", "笔记"]

    /// 判断用户是不是在要「造东西」，这类请求不允许被推托
    static func wantsBuild(_ text: String) -> Bool {
        let lower = text.lowercased()
        let hasVerb = verbs.contains { lower.contains($0) }
        let hasObject = objects.contains { lower.contains($0) }
        return hasObject && (hasVerb || lower.contains("?"))
    }
}

enum RefusalGuard {
    private static let markers = [
        "作为一个ai", "作为ai", "我是一个ai", "我只是一个语言模型", "我只是一个ai",
        "我没有权限", "没有权限访问", "无法访问或生成", "不能直接为您", "不能为你",
        "无法为您创建", "无法为你创建", "不能生成游戏", "对不起，我", "抱歉，我",
        "建议您咨询", "建议您搜索", "我无法完成", "超出我的能力", "as an ai"
    ]

    /// 夹杂拒绝话术且没有实际代码产出，判为退化
    static func looksLikeRefusal(_ text: String) -> Bool {
        let lower = text.lowercased()
        let hasMarker = markers.contains { lower.contains($0) }
        guard hasMarker else { return false }
        let hasCode = lower.contains("```") || lower.contains("<html") || lower.contains("<script")
        return !hasCode
    }
}
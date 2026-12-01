import Foundation
import UIKit

/// 一次工具调用
struct AgentToolCall: Identifiable {
    let id = UUID()
    let name: String
    let args: [String: Any]

    var displayTitle: String {
        switch name {
        case "write_file": return "写文件"
        case "read_file": return "读文件"
        case "list_files": return "列目录"
        case "run_html": return "运行网页"
        case "calc": return "计算"
        case "now": return "取时间"
        default: return name
        }
    }

    var displayDetail: String {
        if let p = args["path"] as? String { return p }
        if let e = args["expr"] as? String { return e }
        return ""
    }
}

enum AgentNotification {
    /// 工具执行过程中需要界面配合的动作，例如打开网页预览
    static let openPreview = Notification.Name("pocketdream.agent.openPreview")
}

/// 本地 Agent 的工具箱：全部在本机沙盒内执行，不联网
enum AgentToolbox {
    static let maxStepsPerTurn = 4

    static var guide: String {
        """
        你拥有本机工具，可以真正动手完成任务，而不是只给建议。

        写文件时，用 file 围栏，路径写在开头，代码直接放下面，不要包成 JSON：
        ```file: Games/game.html
        <!doctype html>
        ...
        ```

        其他操作需要动手时，输出 tool 代码块，内容是一行 JSON：
        ```tool
        {"tool":"read_file","path":"Games/game.html"}
        ```

        可用工具：
        1. write_file  {"tool":"write_file","path":"相对路径","content":"文件全文"}
        2. read_file   {"tool":"read_file","path":"相对路径"}
        3. list_files  {"tool":"list_files","path":"可选，目录名"}
        4. run_html    {"tool":"run_html","path":"html 文件路径"}
        5. calc        {"tool":"calc","expr":"1+2*3"}
        6. now         {"tool":"now"}

        规则：
        - 路径一律相对 App 的 Documents 目录，例如 Games/snake.html、notes/todo.txt。
        - 网页类交付必须写成单个 html 文件，JavaScript 与 CSS 全部内联，禁止引用外部 .js / .css。
        - 网页一律写成一个 .html 文件，不要把 JavaScript 单独存成 .js 再引用；路径不写扩展名时默认按 .html 处理。
        - 键盘事件必须用 function(e){...} 的形参 e，禁止使用全局 event。
        - 一个 tool 代码块里可以放多个 JSON，一行一个；也可以分多次，最多 4 步。
        - 写完文件后不要再重复粘贴整段代码，只说一句文件位置和玩法。
        """
    }

    static func parse(_ text: String) -> [AgentToolCall] {
        var all = fileBlocks(text)
        for block in toolBlocks(text) {
            all.append(contentsOf: objects(in: block))
        }
        // 小模型常把同一份文件重复输出多遍，同路径只保留内容最长的那份
        var best: [String: AgentToolCall] = [:]
        var others: [AgentToolCall] = []
        for call in all {
            guard call.name == "write_file", let path = call.args["path"] as? String else {
                others.append(call)
                continue
            }
            let length = (call.args["content"] as? String)?.count ?? 0
            if let exist = best[path], ((exist.args["content"] as? String)?.count ?? 0) >= length { continue }
            best[path] = call
        }
        var merged = Array(best.values) + others
        // 只给了路径没给正文（小模型常这么偷懒）：把全文里最大的一段代码补成正文
        let fallbackBody = largestBody(in: text)
        merged = merged.map { call in
            guard call.name == "write_file" else { return call }
            let body = (call.args["content"] as? String) ?? ""
            guard body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let fallbackBody, fallbackBody.count > 100 else { return call }
            var args = call.args
            args["content"] = fallbackBody
            return AgentToolCall(name: call.name, args: args)
        }
        return merged
    }

    /// 全文里最长的一段代码块正文，用于补齐缺 content 的写文件指令
    private static func largestBody(in text: String) -> String? {
        var best: String?
        var buffer: [String] = []
        var open = false
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if open {
                    open = false
                    let body = buffer.joined(separator: "\n")
                    if body.count > (best?.count ?? 0) { best = body }
                    buffer.removeAll()
                } else {
                    open = true
                    buffer.removeAll()
                }
                continue
            }
            if open { buffer.append(line) }
        }
        if open {
            let body = buffer.joined(separator: "\n")
            if body.count > (best?.count ?? 0) { best = body }
        }
        return best
    }

    /// ```file: 路径 这种围栏直接当写文件指令，避免把整页代码塞进 JSON 双引号里
    private static func fileBlocks(_ text: String) -> [AgentToolCall] {
        var calls: [AgentToolCall] = []
        var path: String?
        var buffer: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let p = path {
                    if !buffer.isEmpty {
                        calls.append(AgentToolCall(name: "write_file", args: ["path": p, "content": buffer.joined(separator: "\n")]))
                    }
                    path = nil
                    buffer.removeAll()
                } else {
                    let info = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    let lower = info.lowercased()
                    if lower.hasPrefix("file:") || lower.hasPrefix("file ") || lower.hasPrefix("write_file:") {
                        if let cut = info.firstIndex(where: { $0 == ":" || $0 == " " }) {
                            let p = String(info.dropFirst(info.distance(from: info.startIndex, to: cut) + 1))
                                .trimmingCharacters(in: CharacterSet(charactersIn: ": "))
                            if !p.isEmpty { path = p }
                        }
                    }
                }
                continue
            }
            if path != nil { buffer.append(line) }
        }
        if let p = path, !buffer.isEmpty {
            calls.append(AgentToolCall(name: "write_file", args: ["path": p, "content": buffer.joined(separator: "\n")]))
        }
        return calls
    }

    /// 取出 ```tool / ```agent / ```json 代码块；流式截断时最后一块也收
    private static func toolBlocks(_ text: String) -> [String] {
        var out: [String] = []
        var buffer: [String] = []
        var lang = ""
        var open = false
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if open {
                    open = false
                    if ["tool", "agent", "json", ""].contains(lang) { out.append(buffer.joined(separator: "\n")) }
                    buffer.removeAll()
                } else {
                    open = true
                    lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces).lowercased()
                    lang = lang.components(separatedBy: .whitespaces).first ?? ""
                    buffer.removeAll()
                }
                continue
            }
            if open { buffer.append(line) }
        }
        if open, ["tool", "agent", "json", ""].contains(lang) {
            out.append(buffer.joined(separator: "\n"))
        }
        return out
    }

    /// 从一个块里按大括号配平切出多个 JSON 对象，字符串内的括号不计
    private static func objects(in block: String) -> [AgentToolCall] {
        var calls: [AgentToolCall] = []
        var depth = 0
        var start: String.Index?
        var inString = false
        var escaped = false
        for idx in block.indices {
            let ch = block[idx]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
                continue
            }
            if ch == "\"" { inString = true; continue }
            if ch == "{" {
                if depth == 0 { start = idx }
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0, let s = start {
                    if let call = decode(String(block[s...idx])) { calls.append(call) }
                    start = nil
                }
                if depth < 0 { depth = 0 }
            }
        }
        return calls
    }

    /// 把同一个 html 里引用的同批次 js / css 内联进去，保证单文件可跑
    static func inlining(html: String, siblings: [String: String]) -> String {
        var result = html
        for (path, content) in siblings where path.lowercased().hasSuffix(".js") || path.lowercased().hasSuffix(".css") {
            let name = (path as NSString).lastPathComponent
            let isJS = path.lowercased().hasSuffix(".js")
            let patterns = ["<script src=\"\(name)\"></script>", "<script src='\(name)'></script>", "<script src=\(name)></script>"]
            if isJS {
                for pattern in patterns {
                    let replacement = "<script>\n\(content)\n</script>"
                    result = result.replacingOccurrences(of: pattern, with: replacement)
                }
            } else {
                let linkPattern = "<link rel=\"stylesheet\" href=\"\(name)\">"
                result = result.replacingOccurrences(of: linkPattern, with: "<style>\n\(content)\n</style>")
            }
        }
        return result
    }

    /// 直接覆盖沙盒里的文件（工具返回后做二次加工用）
    static func overwrite(path: String, content: String) {
        guard let url = resolve(path) else { return }
        try? content.write(to: url, atomically: true, encoding: .utf8)
    }

    /// 打开预览器
    static func openPreview(html: String) {
        NotificationCenter.default.post(name: AgentNotification.openPreview, object: html)
    }

    private static func decode(_ raw: String) -> AgentToolCall? {
        let body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = obj["tool"] as? String ?? obj["name"] as? String else {
            return nil
        }
        return AgentToolCall(name: name, args: obj)
    }

    static func run(_ call: AgentToolCall) -> String {
        switch call.name {
        case "write_file": return writeFile(call.args)
        case "read_file": return readFile(call.args)
        case "list_files": return listFiles(call.args)
        case "run_html": return runHTML(call.args)
        case "calc": return calc(call.args)
        case "now": return DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .short)
        default: return "未知工具：\(call.name)。可用工具：write_file / read_file / list_files / run_html / calc / now"
        }
    }

    // MARK: - 沙盒

    private static var root: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    }

    private static func resolve(_ path: String) -> URL? {
        guard let root else { return nil }
        let clean = path.replacingOccurrences(of: "~/", with: "")
        guard !clean.contains(".."), !clean.hasPrefix("/") else { return nil }
        return root.appendingPathComponent(clean)
    }

    private static func writeFile(_ args: [String: Any]) -> String {
        guard var path = args["path"] as? String,
              let content = args["content"] as? String,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "失败：这次只给了路径、没有正文。请把代码正文放进 ```file: 路径 围栏里重写一次。"
        }
        // 路径没写扩展名时按网页处理，避免存成没法运行的无后缀文件
        if (path as NSString).pathExtension.isEmpty { path += ".html" }
        guard let url = resolve(path) else {
            return "失败：路径不合法（不能包含 ..，也不能是绝对路径）"
        }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
            return "成功：已写入 \(path)，\(content.utf8.count) 字节"
        } catch {
            return "失败：\(error.localizedDescription)"
        }
    }

    private static func readFile(_ args: [String: Any]) -> String {
        guard let path = args["path"] as? String, let url = resolve(path) else {
            return "失败：路径不合法"
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "失败：读不到 \(path)"
        }
        return String(text.prefix(3000))
    }

    private static func listFiles(_ args: [String: Any]) -> String {
        let dir = (args["path"] as? String) ?? ""
        guard let url = resolve(dir) else { return "失败：路径不合法" }
        let items = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        if items.isEmpty { return "目录为空：/\(dir)" }
        return "包含：\n" + items.sorted().prefix(60).joined(separator: "\n")
    }

    private static func runHTML(_ args: [String: Any]) -> String {
        guard let path = args["path"] as? String, let url = resolve(path),
              let html = try? String(contentsOf: url, encoding: .utf8) else {
            return "失败：读不到 \(String(describing: args["path"]))"
        }
        NotificationCenter.default.post(name: AgentNotification.openPreview, object: html)
        return "成功：已在预览器打开 \(path)"
    }

    private static func calc(_ args: [String: Any]) -> String {
        guard let expr = args["expr"] as? String else { return "失败：缺少 expr" }
        let allowed = CharacterSet(charactersIn: "0123456789.+-*/()% ")
        guard CharacterSet(charactersIn: expr).isSubset(of: allowed) else {
            return "失败：表达式只支持数字和四则运算"
        }
        let exp = NSExpression(format: expr)
        if let value = exp.expressionValue(with: nil, context: nil) {
            return "\(value)"
        }
        return "失败：表达式无法计算"
    }
}

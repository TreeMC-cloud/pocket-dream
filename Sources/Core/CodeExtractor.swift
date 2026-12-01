import Foundation

/// 从模型回复里抽出来的代码块
struct ExtractedCode: Identifiable {
    let id = UUID()
    let language: String
    let code: String

    private static let runnableLanguages: Set<String> = [
        "", "html", "htm", "svg", "xml", "javascript", "js", "css"
    ]

    var isRunnable: Bool {
        Self.runnableLanguages.contains(language.lowercased())
    }

    var suggestedFileName: String {
        switch language.lowercased() {
        case "svg": return "game.svg"
        case "js", "javascript": return "game.js"
        case "css": return "style.css"
        default: return "game.html"
        }
    }
}

enum CodeExtractor {
    /// 解析三段反引号代码块；流式输出被截断时最后一块也照收
    static func blocks(in text: String) -> [ExtractedCode] {
        var result: [ExtractedCode] = []
        let lines = text.components(separatedBy: .newlines)
        var buffer: [String] = []
        var language = ""
        var inside = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inside {
                    result.append(ExtractedCode(language: language, code: buffer.joined(separator: "\n")))
                    buffer.removeAll()
                    inside = false
                } else {
                    inside = true
                    language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    language = language.components(separatedBy: .whitespaces).first ?? ""
                }
                continue
            }
            if inside { buffer.append(line) }
        }
        if inside, !buffer.isEmpty {
            result.append(ExtractedCode(language: language, code: buffer.joined(separator: "\n")))
        }

        if result.isEmpty {
            let lower = text.lowercased()
            if let range = lower.range(of: "<!doctype html") ?? lower.range(of: "<html") {
                let start = lower.distance(from: lower.startIndex, to: range.lowerBound)
                let chars = Array(text)
                guard start < chars.count else { return result }
                let raw = String(chars[start...])
                let cleaned = raw.replacingOccurrences(of: "```", with: "")
                if cleaned.count > 80 {
                    result.append(ExtractedCode(language: "html", code: cleaned))
                }
            }
        }

        return result
    }

    /// 取最适合直接运行的那一块（网页 / 脚本），没有则返回空
    static func bestRunnable(in text: String) -> ExtractedCode? {
        let all = blocks(in: text)
        if let html = all.first(where: { ["html", "htm", "svg", ""].contains($0.language.lowercased()) }),
           html.code.count > 60 {
            return html
        }
        if let js = all.first(where: { ["javascript", "js"].contains($0.language.lowercased()) }),
           js.code.count > 60 {
            let wrapped = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>html,body{margin:0;height:100%;background:#111;color:#eee;font-family:-apple-system}</style>
            </head><body><script>
            \(js.code)
            </script></body></html>
            """
            return ExtractedCode(language: "html", code: wrapped)
        }
        return nil
    }

    /// 把 tool / agent / file 围栏从展示文本里抹掉
    static func strippingToolBlocks(_ text: String) -> String {
        var out: [String] = []
        var skipping = false
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces).lowercased()
                let isTool = ["tool", "agent"].contains(lang)
                    || lang.hasPrefix("file:") || lang.hasPrefix("file ") || lang.hasPrefix("write_file:")
                if !skipping, isTool { skipping = true; continue }
                if skipping { skipping = false; continue }
            }
            if !skipping { out.append(line) }
        }
        let joined = out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? "已经帮你做好了，点下面的运行按钮就能玩。" : joined
    }
}

import Foundation

/// 一轮生成的耗时与 token 速率统计。
/// token 数按流式 chunk 数近似估算，速率为近似值。
enum ChatMetrics {
    /// 起止时间差（秒）；缺少起止时间或非正时返回 nil
    static func elapsed(start: Date?, end: Date?) -> TimeInterval? {
        guard let start, let end else { return nil }
        let value = end.timeIntervalSince(start)
        return value > 0 ? value : nil
    }

    /// token 速率（tok/s）；无法计算时返回 nil
    static func tokenRate(tokens: Int, start: Date?, end: Date?) -> Double? {
        guard let elapsed = elapsed(start: start, end: end),
              elapsed > 0, tokens > 0 else { return nil }
        return Double(tokens) / elapsed
    }

    /// 数值格式化为一位小数
    static func format(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    /// 完成后展示在回复下方的汇总文案，例如「耗时 12.3 秒 · 18.5 tok/s」
    static func summary(message: ChatMessage) -> String? {
        guard let elapsed = elapsed(start: message.startedAt, end: message.finishedAt) else { return nil }
        var parts = ["耗时 \(format(elapsed)) 秒"]
        if let rate = tokenRate(tokens: message.chunkCount, start: message.startedAt, end: message.finishedAt) {
            parts.append("\(format(rate)) tok/s")
        }
        return parts.joined(separator: " · ")
    }
}
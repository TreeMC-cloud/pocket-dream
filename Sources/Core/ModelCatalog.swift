import Foundation

enum ModelKind: String, Codable {
    case diffusion
    case llm
}

struct CatalogModel: Identifiable, Hashable {
    let id: String
    let name: String
    let kind: ModelKind
    let detail: String
    let sizeGB: Double
    let url: URL
    let fileName: String
    let recommended: Bool
}

enum ModelCatalog {
    static let all: [CatalogModel] = [
        CatalogModel(
            id: "sd15-coreml",
            name: "SD 1.5（CoreML 分块版）",
            kind: .diffusion,
            detail: "512×512 · ANE 加速 · 文生图 / 图生图",
            sizeGB: 1.97,
            url: URL(string: "https://huggingface.co/coreml-community/coreml-stable-diffusion-v1-5/resolve/main/split-einsum/v1-5_split-einsum.zip")!,
            fileName: "v1-5_split-einsum.zip",
            recommended: true
        ),
        CatalogModel(
            id: "qwen25-coder-15b-q4km",
            name: "Qwen2.5-Coder-1.5B（Q4_K_M）",
            kind: .llm,
            detail: "写代码 / 做小游戏首选 · 中文流畅 · 体积小",
            sizeGB: 1.12,
            url: URL(string: "https://huggingface.co/Qwen/Qwen2.5-Coder-1.5B-Instruct-GGUF/resolve/main/qwen2.5-coder-1.5b-instruct-q4_k_m.gguf")!,
            fileName: "qwen2.5-coder-1.5b-instruct-q4_k_m.gguf",
            recommended: true
        ),
        CatalogModel(
            id: "qwen25-15b-q4km",
            name: "Qwen2.5-1.5B Instruct（Q4_K_M）",
            kind: .llm,
            detail: "通用对话 · 中英双语 · 响应快",
            sizeGB: 1.12,
            url: URL(string: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf")!,
            fileName: "qwen2.5-1.5b-instruct-q4_k_m.gguf",
            recommended: false
        ),
        CatalogModel(
            id: "qwen25-coder-3b-q4km",
            name: "Qwen2.5-Coder-3B（Q4_K_M）",
            kind: .llm,
            detail: "代码能力更强 · 需 8GB 内存机型",
            sizeGB: 2.1,
            url: URL(string: "https://huggingface.co/Qwen/Qwen2.5-Coder-3B-Instruct-GGUF/resolve/main/qwen2.5-coder-3b-instruct-q4_k_m.gguf")!,
            fileName: "qwen2.5-coder-3b-instruct-q4_k_m.gguf",
            recommended: false
        ),
        CatalogModel(
            id: "qwen25-3b-q4km",
            name: "Qwen2.5-3B Instruct（Q4_K_M）",
            kind: .llm,
            detail: "对话更聪明 · 需 8GB 内存机型",
            sizeGB: 2.1,
            url: URL(string: "https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf")!,
            fileName: "qwen2.5-3b-instruct-q4_k_m.gguf",
            recommended: false
        ),
        CatalogModel(
            id: "qwen3-06b-q8",
            name: "Qwen3-0.6B（Q8_0）",
            kind: .llm,
            detail: "轻量快速 · 老机型友好 · 支持思考模式",
            sizeGB: 0.64,
            url: URL(string: "https://huggingface.co/Qwen/Qwen3-0.6B-GGUF/resolve/main/Qwen3-0.6B-Q8_0.gguf")!,
            fileName: "Qwen3-0.6B-Q8_0.gguf",
            recommended: false
        )
    ]

    static func model(id: String) -> CatalogModel? {
        all.first { $0.id == id }
    }

    /// 国内可用镜像预设
    struct MirrorPreset: Hashable {
        let label: String
        let host: String
    }

    static let mirrorPresets: [MirrorPreset] = [
        MirrorPreset(label: "官方源", host: "huggingface.co"),
        MirrorPreset(label: "国内镜像", host: "hf-mirror.com")
    ]

    /// 把用户填写的镜像（可带 https:// 前缀与末尾斜杠）规整成纯主机名
    static func normalizeHost(_ mirror: String) -> String {
        var host = mirror.trimmingCharacters(in: .whitespacesAndNewlines)
        if host.hasPrefix("https://") { host.removeFirst(8) }
        if host.hasPrefix("http://") { host.removeFirst(7) }
        while host.hasSuffix("/") { host.removeLast() }
        if let slash = host.firstIndex(of: "/") {
            host = String(host[host.startIndex..<slash])
        }
        return host
    }

    /// 按设置中的镜像替换下载主机（默认 huggingface.co）
    static func downloadURL(for model: CatalogModel, mirror: String) -> URL {
        let host = normalizeHost(mirror)
        guard !host.isEmpty, host != "huggingface.co",
              var comps = URLComponents(url: model.url, resolvingAgainstBaseURL: false) else {
            return model.url
        }
        comps.scheme = "https"
        comps.host = host
        return comps.url ?? model.url
    }
}

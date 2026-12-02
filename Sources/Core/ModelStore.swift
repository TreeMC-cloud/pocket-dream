import Foundation
import ZIPFoundation

struct InstalledModel: Identifiable, Hashable {
    let id: String
    let kind: ModelKind
    /// 生图模型：包含 *.mlmodelc 的资源目录；LLM：gguf 文件本身
    let resourceURL: URL

    var catalog: CatalogModel? { ModelCatalog.model(id: id) }
    var name: String { catalog?.name ?? id }

    var supportsImg2Img: Bool {
        guard kind == .diffusion else { return false }
        return FileManager.default.fileExists(
            atPath: resourceURL.appendingPathComponent("VAEEncoder.mlmodelc").path)
    }
}

struct DownloadState: Equatable {
    enum Phase: Equatable { case downloading, extracting, failed(String) }
    var phase: Phase = .downloading
    var fraction: Double = 0
}

@MainActor
final class ModelStore: ObservableObject {
    /// 供 AppDelegate 在后台被系统唤醒时重新接线
    static weak var shared: ModelStore?

    @Published var installed: [InstalledModel] = []
    @Published var downloads: [String: DownloadState] = [:]

    init() {
        ModelStore.shared = self
        attachDownloadCallbacks()
        BackgroundDownloadManager.shared.restoreActiveDownloads()
        refresh()
    }

    var modelsRoot: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Models", isDirectory: true)
    }

    func installedModel(id: String) -> InstalledModel? {
        installed.first { $0.id == id }
    }

    func isInstalled(_ id: String) -> Bool {
        installedModel(id: id) != nil
    }

    // MARK: - 后台下载回调接线

    func attachDownloadCallbacks() {
        let manager = BackgroundDownloadManager.shared
        manager.onProgress = { [weak self] modelID, fraction in
            guard let self, var state = self.downloads[modelID], state.phase == .downloading else { return }
            state.fraction = max(state.fraction, fraction)
            self.downloads[modelID] = state
        }
        manager.onFinish = { [weak self] modelID, fileURL, error in
            guard let self else { return }
            if let error {
                self.downloads[modelID] = DownloadState(phase: .failed(error.localizedDescription), fraction: 0)
                return
            }
            guard let fileURL else {
                self.downloads[modelID] = DownloadState(phase: .failed("下载文件缺失"), fraction: 0)
                return
            }
            guard let model = ModelCatalog.model(id: modelID) else {
                self.downloads[modelID] = nil
                self.refresh()
                return
            }
            if model.kind == .diffusion {
                self.downloads[modelID] = DownloadState(phase: .extracting, fraction: 1)
                let extractDir = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("extracted", isDirectory: true)
                Task.detached(priority: .userInitiated) {
                    let fm = FileManager.default
                    do {
                        if fm.fileExists(atPath: extractDir.path) {
                            try? fm.removeItem(at: extractDir)
                        }
                        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
                        try fm.unzipItem(at: fileURL, to: extractDir)
                        try? fm.removeItem(at: fileURL)
                        await MainActor.run {
                            self.downloads[modelID] = nil
                            self.refresh()
                        }
                    } catch {
                        await MainActor.run {
                            self.downloads[modelID] = DownloadState(
                                phase: .failed("解压失败：\(error.localizedDescription)"), fraction: 0)
                        }
                    }
                }
            } else {
                self.downloads[modelID] = nil
                self.refresh()
            }
        }
    }

    // MARK: - 扫描已安装模型

    func refresh() {
        let fm = FileManager.default
        try? fm.createDirectory(at: modelsRoot, withIntermediateDirectories: true)
        var result: [InstalledModel] = []
        for model in ModelCatalog.all {
            let dir = modelsRoot.appendingPathComponent(model.id, isDirectory: true)
            guard fm.fileExists(atPath: dir.path) else { continue }
            switch model.kind {
            case .llm:
                let file = dir.appendingPathComponent(model.fileName)
                if fm.fileExists(atPath: file.path) {
                    result.append(InstalledModel(id: model.id, kind: .llm, resourceURL: file))
                }
            case .diffusion:
                if let res = Self.findResourceDir(under: dir) {
                    result.append(InstalledModel(id: model.id, kind: .diffusion, resourceURL: res))
                }
            }
        }
        installed = result
    }

    /// 在解压目录中递归寻找包含 TextEncoder.mlmodelc 的目录
    nonisolated private static func findResourceDir(under root: URL) -> URL? {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: root,
                                     includingPropertiesForKeys: [.isDirectoryKey],
                                     options: [.skipsHiddenFiles]) else { return nil }
        for case let url as URL in en {
            if url.lastPathComponent == "TextEncoder.mlmodelc" {
                return url.deletingLastPathComponent()
            }
        }
        return nil
    }

    // MARK: - 下载 / 删除

    func download(_ model: CatalogModel) {
        guard downloads[model.id] == nil, !isInstalled(model.id) else { return }
        let fm = FileManager.default
        let dir = modelsRoot.appendingPathComponent(model.id, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(model.fileName)

        let mirror = UserDefaults.standard.string(forKey: "hfMirror") ?? ""
        let url = ModelCatalog.downloadURL(for: model, mirror: mirror)

        downloads[model.id] = DownloadState()
        BackgroundDownloadManager.shared.start(modelID: model.id, url: url, destination: dest)
    }

    func cancelDownload(_ id: String) {
        BackgroundDownloadManager.shared.cancel(modelID: id)
        downloads[id] = nil
        let dir = modelsRoot.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    func retryFailed(_ id: String) {
        downloads[id] = nil
    }

    func delete(_ model: InstalledModel) {
        let dir = modelsRoot.appendingPathComponent(model.id, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        refresh()
    }

    var installedBytes: Int64 {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: modelsRoot, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in en {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(size)
        }
        return total
    }
}
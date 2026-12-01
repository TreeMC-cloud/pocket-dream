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
    @Published var installed: [InstalledModel] = []
    @Published var downloads: [String: DownloadState] = [:]

    private var downloaders: [String: FileDownloader] = [:]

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

    // MARK: - 下载 / 解压 / 删除

    func download(_ model: CatalogModel) {
        guard downloads[model.id] == nil, !isInstalled(model.id) else { return }
        let fm = FileManager.default
        let dir = modelsRoot.appendingPathComponent(model.id, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(model.fileName)
        try? fm.removeItem(at: dest)

        let mirror = UserDefaults.standard.string(forKey: "hfMirror") ?? ""
        let url = ModelCatalog.downloadURL(for: model, mirror: mirror)
        downloads[model.id] = DownloadState()

        let downloader = FileDownloader(
            url: url,
            destination: dest,
            progress: { [weak self] fraction in
                Task { @MainActor in
                    guard var state = self?.downloads[model.id], state.phase == .downloading else { return }
                    state.fraction = fraction
                    self?.downloads[model.id] = state
                }
            },
            completion: { [weak self] result in
                Task { @MainActor in
                    guard let self else { return }
                    self.downloaders[model.id] = nil
                    switch result {
                    case .failure(let error):
                        self.downloads[model.id] = DownloadState(phase: .failed(error.localizedDescription), fraction: 0)
                    case .success:
                        if model.kind == .diffusion {
                            self.downloads[model.id] = DownloadState(phase: .extracting, fraction: 1)
                            let extractDir = dir.appendingPathComponent("extracted", isDirectory: true)
                            do {
                                try await Task.detached(priority: .userInitiated) {
                                    try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
                                    try fm.unzipItem(at: dest, to: extractDir)
                                    try? fm.removeItem(at: dest)
                                }.value
                            } catch {
                                self.downloads[model.id] = DownloadState(phase: .failed("解压失败：\(error.localizedDescription)"), fraction: 0)
                                return
                            }
                        }
                        self.downloads[model.id] = nil
                        self.refresh()
                    }
                }
            }
        )
        downloaders[model.id] = downloader
        downloader.start()
    }

    func cancelDownload(_ id: String) {
        downloaders[id]?.cancel()
        downloaders[id] = nil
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

// MARK: - 下载器

final class FileDownloader: NSObject, URLSessionDownloadDelegate {
    private let url: URL
    private let destination: URL
    private let onProgress: (Double) -> Void
    private let onCompletion: (Result<Void, Error>) -> Void
    private var task: URLSessionDownloadTask?
    private var session: URLSession?
    private var finished = false

    init(url: URL,
         destination: URL,
         progress: @escaping (Double) -> Void,
         completion: @escaping (Result<Void, Error>) -> Void) {
        self.url = url
        self.destination = destination
        self.onProgress = progress
        self.onCompletion = completion
        super.init()
    }

    func start() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 60 * 6
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        task = session?.downloadTask(with: url)
        task?.resume()
    }

    func cancel() {
        task?.cancel()
        session?.invalidateAndCancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard !finished else { return }
        finished = true
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            onCompletion(.failure(NSError(domain: "PocketDream", code: http.statusCode,
                                          userInfo: [NSLocalizedDescriptionKey: "下载失败（HTTP \(http.statusCode)）"])))
            return
        }
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            onCompletion(.success(()))
        } catch {
            onCompletion(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !finished, let error else { return }
        finished = true
        onCompletion(.failure(error))
    }
}

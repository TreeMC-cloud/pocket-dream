import Foundation

/// 系统级后台下载通道：App 切后台、锁屏、甚至被系统回收后，下载仍由系统继续，
/// 完成后系统会唤醒 App 交付文件。
final class BackgroundDownloadManager: NSObject {
    static let shared = BackgroundDownloadManager()

    static let sessionIdentifier = "com.pocketai.pocketdream.downloads"
    private static let separator = "\u{1F}"

    private var backgroundSessionCompletionHandler: (() -> Void)?

    var onProgress: ((String, Double) -> Void)?
    var onFinish: ((String, URL?, Error?) -> Void)?

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 60 * 12
        config.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    private override init() {
        super.init()
    }

    func setBackgroundCompletionHandler(_ handler: @escaping () -> Void) {
        backgroundSessionCompletionHandler = handler
    }

    // MARK: - 任务描述编解码

    private func makeDescription(modelID: String, destination: URL) -> String {
        modelID + Self.separator + destination.path
    }

    private func parse(_ description: String?) -> (modelID: String, destination: URL?)? {
        guard let description, description.contains(Self.separator) else { return nil }
        let parts = description.components(separatedBy: Self.separator)
        guard let modelID = parts.first, !modelID.isEmpty else { return nil }
        let path = parts.dropFirst().joined(separator: Self.separator)
        return (modelID, URL(fileURLWithPath: path))
    }

    // MARK: - 对外接口

    func start(modelID: String, url: URL, destination: URL) {
        let description = makeDescription(modelID: modelID, destination: destination)
        session.getAllTasks { tasks in
            if let existing = tasks.first(where: { $0.taskDescription == description }) {
                if existing.state == .suspended { existing.resume() }
                return
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 60 * 60 * 12
            let task = self.session.downloadTask(with: request)
            task.taskDescription = description
            task.resume()
        }
    }

    func cancel(modelID: String) {
        session.getAllTasks { tasks in
            for task in tasks {
                if let info = self.parse(task.taskDescription), info.modelID == modelID {
                    task.cancel()
                }
            }
        }
    }

    /// App 启动时调用：找回仍在进行的任务，恢复进度展示
    func restoreActiveDownloads() {
        session.getAllTasks { tasks in
            for task in tasks {
                guard let info = self.parse(task.taskDescription) else { continue }
                let fraction = task.countOfBytesExpectedToReceive > 0
                    ? Double(task.countOfBytesReceived) / Double(task.countOfBytesExpectedToReceive)
                    : 0
                DispatchQueue.main.async {
                    self.onProgress?(info.modelID, fraction)
                }
                if task.state == .suspended { task.resume() }
            }
        }
    }
}

// MARK: - URLSession 回调

extension BackgroundDownloadManager: URLSessionDownloadDelegate {

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard let info = parse(downloadTask.taskDescription) else { return }
        let fraction: Double = totalBytesExpectedToWrite > 0
            ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            : 0
        DispatchQueue.main.async {
            self.onProgress?(info.modelID, fraction)
        }
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let info = parse(downloadTask.taskDescription) else { return }
        let modelID = info.modelID
        let destination = info.destination ?? location

        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let error = NSError(domain: "PocketDream", code: http.statusCode,
                                userInfo: [NSLocalizedDescriptionKey: "下载失败（HTTP \(http.statusCode)）"])
            DispatchQueue.main.async { self.onFinish?(modelID, nil, error) }
            return
        }

        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.createDirectory(at: destination.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            try fm.moveItem(at: location, to: destination)
            DispatchQueue.main.async { self.onFinish?(modelID, destination, nil) }
        } catch {
            DispatchQueue.main.async { self.onFinish?(modelID, nil, error) }
        }
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        guard let error, let info = parse(task.taskDescription) else { return }
        let ns = error as NSError
        if ns.code == NSURLErrorCancelled { return }
        DispatchQueue.main.async {
            self.onFinish?(info.modelID, nil, error)
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            let handler = self.backgroundSessionCompletionHandler
            self.backgroundSessionCompletionHandler = nil
            handler?()
        }
    }
}

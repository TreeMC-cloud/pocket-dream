import Foundation
import UIKit
import BackgroundTasks

/// 后台运行支撑：切到后台后的宽限期 + 系统级后台处理任务
@MainActor
final class BackgroundTaskManager {
    static let shared = BackgroundTaskManager()
    static let processingID = "com.pocketai.pocketdream.processing"

    private var allowanceID: UIBackgroundTaskIdentifier = .invalid
    private var registered = false
    private var renewTimer: Timer?
    private var renewStarted: Date?
    /// iOS 只给几十秒，靠连续续期把一次生图跑完，总时长封顶约 150 秒
    private let renewLimit: TimeInterval = 150

    var isHolding: Bool { allowanceID != .invalid }

    func register() {
        guard !registered else { return }
        registered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.processingID, using: nil) { task in
            // 系统给了后台处理窗口：回主线程把下载回调重新挂上，再交还任务
            Task { @MainActor in
                ModelStore.shared?.attachDownloadCallbacks()
                ModelStore.shared?.refresh()
                task.setTaskCompleted(success: true)
            }
        }
    }

    /// 进入后台时申请一次处理任务，系统会在合适时机（通常是充电+空闲）唤醒 App
    func scheduleProcessing() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.processingID)
        let request = BGProcessingTaskRequest(identifier: Self.processingID)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// 开始一段长任务（生成、解压）：向系统申请切后台后的继续执行时间
    func beginAllowance(name: String) {
        guard allowanceID == .invalid else { return }
        renewStarted = Date()
        requestOne(name: name)
        renewTimer?.invalidate()
        renewTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.renew(name: name) }
        }
    }

    private func requestOne(name: String) {
        allowanceID = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            Task { @MainActor in
                // 宽限期结束：立刻收尾，避免被强杀
                self?.endAllowance()
                NotificationCenter.default.post(name: Self.expiredNotice, object: nil)
            }
        }
    }

    private func renew(name: String) {
        guard let started = renewStarted, allowanceID != .invalid else { return }
        guard Date().timeIntervalSince(started) < renewLimit else {
            renewTimer?.invalidate()
            renewTimer = nil
            return
        }
        // 先申请新的再释放旧的，中间不留空档
        let old = allowanceID
        requestOne(name: name)
        if old != .invalid { UIApplication.shared.endBackgroundTask(old) }
    }

    func endAllowance() {
        renewTimer?.invalidate()
        renewTimer = nil
        renewStarted = nil
        guard allowanceID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(allowanceID)
        allowanceID = .invalid
    }

    /// 宽限期耗尽的通知，界面可以据此提示用户回前台
    static let expiredNotice = Notification.Name("pocketdream.background.expired")
}

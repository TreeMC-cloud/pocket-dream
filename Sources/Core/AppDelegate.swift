import Foundation
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // 后台处理任务必须启动时注册，进后台后系统才可能唤醒 App
        BackgroundTaskManager.shared.register()
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        BackgroundTaskManager.shared.scheduleProcessing()
    }

    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundDownloadManager.sessionIdentifier else {
            completionHandler()
            return
        }
        BackgroundDownloadManager.shared.backgroundSessionCompletionHandler = completionHandler
        // 重新挂载回调，确保系统唤回后仍能把进度与结果送回界面
        ModelStore.shared?.attachDownloadCallbacks()
    }
}

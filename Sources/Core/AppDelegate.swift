import Foundation
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundDownloadManager.sessionIdentifier else {
            completionHandler()
            return
        }
        BackgroundDownloadManager.shared.backgroundSessionCompletionHandler = completionHandler
        ModelStore.shared?.attachDownloadCallbacks()
    }
}

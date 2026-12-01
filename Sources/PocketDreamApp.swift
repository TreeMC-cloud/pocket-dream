import SwiftUI

@main
struct PocketDreamApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @StateObject private var models = ModelStore()
    @StateObject private var diffusion = DiffusionEngine()
    @StateObject private var chat = ChatEngine()
    @StateObject private var gallery = ImageStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(models)
                .environmentObject(diffusion)
                .environmentObject(chat)
                .environmentObject(gallery)
                .onAppear {
                    models.refresh()
                    gallery.refresh()
                }
        }
    }
}

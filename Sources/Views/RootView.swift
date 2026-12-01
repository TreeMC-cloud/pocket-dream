import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            ChatView()
                .tabItem { Label("对话", systemImage: "bubble.left.and.bubble.right") }
            GenerateView()
                .tabItem { Label("生图", systemImage: "paintbrush") }
            GalleryView()
                .tabItem { Label("相册", systemImage: "photo.on.rectangle") }
            ModelsView()
                .tabItem { Label("模型", systemImage: "square.and.arrow.down") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
    }
}

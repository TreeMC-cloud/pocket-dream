import SwiftUI
import WebKit
import UIKit

/// 沙盒里的 HTML 运行器：模型写出来的小游戏、网页可以直接点开玩
struct CodeRunView: View {
    let code: ExtractedCode

    @Environment(\.dismiss) private var dismiss
    @State private var savedPath: String?

    var body: some View {
        NavigationStack {
            WebContainer(html: code.code)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("运行预览")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("关闭") { dismiss() }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            save()
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                        }
                        .accessibilityLabel("保存到文件")

                        Button {
                            UIPasteboard.general.string = code.code
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .accessibilityLabel("复制代码")
                    }
                }
                .overlay(alignment: .bottom) {
                    if let savedPath {
                        Text("已保存：\(savedPath)")
                            .font(.caption)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.bottom, 24)
                            .transition(.opacity)
                    }
                }
        }
    }

    private func save() {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let dir = docs.appendingPathComponent("Games", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "game-\(Int(Date().timeIntervalSince1970)).html"
        let url = dir.appendingPathComponent(name)
        do {
            try code.code.write(to: url, atomically: true, encoding: .utf8)
            withAnimation { savedPath = "Games/\(name)" }
        } catch {
            withAnimation { savedPath = "保存失败：\(error.localizedDescription)" }
        }
    }
}

private struct WebContainer: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.bounces = false
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

import SwiftUI

struct GalleryView: View {
    @EnvironmentObject private var gallery: ImageStore
    @State private var selected: GalleryItem?

    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 8)]

    var body: some View {
        NavigationStack {
            Group {
                if gallery.items.isEmpty {
                    ContentUnavailableView(
                        "相册还是空的",
                        systemImage: "photo.on.rectangle",
                        description: Text("在「生图」页生成图片后点「存入相册」即可收藏到这里。")
                    )
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(gallery.items) { item in
                                Button {
                                    selected = item
                                } label: {
                                    thumbnail(item)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(10)
                    }
                }
            }
            .navigationTitle("相册")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $selected) { item in
                DetailSheet(item: item)
            }
        }
    }

    private func thumbnail(_ item: GalleryItem) -> some View {
        Group {
            if let img = UIImage(contentsOfFile: item.imageURL.path) {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(1, contentMode: .fill)
            } else {
                Rectangle().fill(Color(.secondarySystemBackground))
                    .aspectRatio(1, contentMode: .fill)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct DetailSheet: View {
    let item: GalleryItem
    @EnvironmentObject private var gallery: ImageStore
    @Environment(\.dismiss) private var dismiss
    @State private var photoToast: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let img = UIImage(contentsOfFile: item.imageURL.path) {
                        Image(uiImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        HStack {
                            Button {
                                Task {
                                    switch await gallery.saveToPhotos(img) {
                                    case .success:
                                        photoToast = "已保存到相册"
                                    case .denied:
                                        photoToast = "相册权限未开启，请到系统设置中允许添加照片"
                                    case .failed(let msg):
                                        photoToast = "保存失败：\(msg)"
                                    }
                                }
                            } label: {
                                Label("存到相册", systemImage: "square.and.arrow.down")
                            }
                            ShareLink(item: Image(uiImage: img),
                                      preview: SharePreview("生成图片", image: Image(uiImage: img))) {
                                Label("分享", systemImage: "square.and.arrow.up")
                            }
                        }
                        .font(.footnote)
                    }
                    if !item.prompt.isEmpty {
                        GroupBox("提示词") {
                            Text(item.prompt)
                                .font(.footnote)
                                .textSelection(.enabled)
                        }
                    }
                    Text(item.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("删除这张图片", role: .destructive) {
                        gallery.delete(item)
                        dismiss()
                    }
                }
                .padding(14)
            }
            .navigationTitle("图片详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let photoToast {
                Text(photoToast)
                    .font(.footnote)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.black.opacity(0.06)))
                    .padding(.bottom, 26)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .onChange(of: photoToast) { _, value in
            guard value != nil else { return }
            Task {
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                withAnimation(.easeOut(duration: 0.2)) { photoToast = nil }
            }
        }
    }
}
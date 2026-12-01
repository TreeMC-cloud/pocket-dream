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
                                gallery.saveToPhotos(img)
                            } label: {
                                Label("保存到系统相册", systemImage: "square.and.arrow.down")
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
    }
}

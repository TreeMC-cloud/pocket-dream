import Foundation
import UIKit

struct GalleryItem: Identifiable, Hashable {
    let id: String
    let imageURL: URL
    let prompt: String
    let date: Date
}

@MainActor
final class ImageStore: ObservableObject {
    @Published var items: [GalleryItem] = []

    var root: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Gallery", isDirectory: true)
    }

    func refresh() {
        let fm = FileManager.default
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        let files = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var result: [GalleryItem] = []
        for png in files where png.pathExtension == "png" {
            let id = png.deletingPathExtension().lastPathComponent
            let metaURL = root.appendingPathComponent("\(id).json")
            var prompt = ""
            var date = Date.distantPast
            if let data = try? Data(contentsOf: metaURL),
               let meta = try? JSONDecoder().decode(Meta.self, from: data) {
                prompt = meta.prompt
                date = meta.date
            } else if let attrs = try? fm.attributesOfItem(atPath: png.path),
                      let modified = attrs[.modificationDate] as? Date {
                date = modified
            }
            result.append(GalleryItem(id: id, imageURL: png, prompt: prompt, date: date))
        }
        items = result.sorted { $0.date > $1.date }
    }

    func save(image: UIImage, prompt: String) {
        let id = UUID().uuidString
        let pngURL = root.appendingPathComponent("\(id).png")
        let metaURL = root.appendingPathComponent("\(id).json")
        guard let data = image.pngData() else { return }
        do {
            try data.write(to: pngURL)
            let meta = Meta(prompt: prompt, date: Date())
            try JSONEncoder().encode(meta).write(to: metaURL)
            refresh()
        } catch {
            // 写入失败时忽略，避免崩溃
        }
    }

    func delete(_ item: GalleryItem) {
        let fm = FileManager.default
        try? fm.removeItem(at: item.imageURL)
        try? fm.removeItem(at: root.appendingPathComponent("\(item.id).json"))
        refresh()
    }

    func saveToPhotos(_ image: UIImage) {
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
    }

    private struct Meta: Codable {
        let prompt: String
        let date: Date
    }
}

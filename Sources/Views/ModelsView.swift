import SwiftUI

struct ModelsView: View {
    @EnvironmentObject private var models: ModelStore

    var body: some View {
        NavigationStack {
            List {
                if !models.installed.isEmpty {
                    Section("已安装") {
                        ForEach(models.installed) { m in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(m.name).font(.subheadline)
                                    Text(m.kind == .llm ? "对话模型 · GGUF" : "生图模型 · CoreML")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                            .swipeActions {
                                Button("删除", role: .destructive) {
                                    models.delete(m)
                                }
                            }
                        }
                    }
                }

                Section {
                    ForEach(ModelCatalog.all) { model in
                        row(model)
                    }
                } header: {
                    Text("模型仓库")
                } footer: {
                    Text("模型从 Hugging Face 或国内镜像下载。支持后台下载：切到后台、锁屏都会继续，下载完成后回到 App 会自动解压。建议在 Wi-Fi 环境下载。")
                }
            }
            .navigationTitle("模型管理")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private func row(_ model: CatalogModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(model.name).font(.subheadline)
                        if model.recommended {
                            Text("推荐")
                                .font(.caption2)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.15))
                                .clipShape(Capsule())
                        }
                    }
                    Text("\(model.detail) · \(String(format: "%.2f", model.sizeGB)) GB")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            if models.isInstalled(model.id) {
                Label("已安装", systemImage: "checkmark")
                    .font(.caption).foregroundStyle(.green)
            } else if let state = models.downloads[model.id] {
                switch state.phase {
                case .downloading:
                    ProgressView(value: state.fraction)
                    HStack {
                        Text("后台下载中 \(Int(state.fraction * 100))%").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("取消", role: .destructive) { models.cancelDownload(model.id) }
                            .font(.caption)
                    }
                case .extracting:
                    HStack(spacing: 6) {
                        ProgressView()
                        Text("解压中…").font(.caption).foregroundStyle(.secondary)
                    }
                case .failed(let reason):
                    Text(reason).font(.caption).foregroundStyle(.red)
                    Button("重试") { models.retryFailed(model.id); models.download(model) }
                        .font(.caption)
                }
            } else {
                Button {
                    models.download(model)
                } label: {
                    Label("下载", systemImage: "arrow.down.circle")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 2)
    }
}

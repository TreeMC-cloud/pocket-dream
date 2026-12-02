import SwiftUI
import PhotosUI

struct GenerateView: View {
    @EnvironmentObject private var diffusion: DiffusionEngine
    @EnvironmentObject private var models: ModelStore
    @EnvironmentObject private var chat: ChatEngine
    @EnvironmentObject private var gallery: ImageStore

    @State private var selectedID: String = ""
    @State private var params = GenerationParams()
    @State private var seedText = "0"
    @State private var pickerItem: PhotosPickerItem?
    @State private var savedToGallery = false
    @State private var toast: String?

    private var sdModels: [InstalledModel] {
        models.installed.filter { $0.kind == .diffusion }
    }

    private var currentModel: InstalledModel? {
        models.installedModel(id: selectedID)
    }

    private var recommendedDiffusion: CatalogModel? {
        ModelCatalog.all.first { $0.kind == .diffusion && $0.recommended }
            ?? ModelCatalog.all.first { $0.kind == .diffusion }
    }

    var body: some View {
        NavigationStack {
            Group {
                if sdModels.isEmpty {
                    emptyState
                } else {
                    content
                }
            }
            .navigationTitle("本地生图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !sdModels.isEmpty {
                        Menu {
                            Picker("模型", selection: $selectedID) {
                                ForEach(sdModels) { m in
                                    Text(m.name).tag(m.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "cpu")
                                Text(currentModel?.name ?? "选择模型").font(.footnote).lineLimit(1)
                            }
                        }
                    }
                }
            }
            .task(id: selectedID) {
                guard let model = currentModel, model.kind == .diffusion else { return }
                chat.unload()
                await diffusion.load(model)
            }
            .onAppear {
                if selectedID.isEmpty, let first = sdModels.first {
                    selectedID = first.id
                }
            }
            .keyboardDismissToolbar()
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.footnote)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.black.opacity(0.06)))
                        .padding(.bottom, 26)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .onChange(of: toast) { _, value in
                guard value != nil else { return }
                Task {
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    withAnimation(.easeOut(duration: 0.2)) { toast = nil }
                }
            }
        }
    }

    // MARK: - 空状态：一键下载

    private var emptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: "paintbrush.pointed.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor)
            Text("还没有生图模型")
                .font(.headline)
            Text("需要先下载约 2GB 的 SD 1.5 本地模型，下载完成后即可完全离线出图。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            if let model = recommendedDiffusion {
                if let state = models.downloads[model.id] {
                    VStack(spacing: 8) {
                        ProgressView(value: state.phase == .downloading ? state.fraction : 1)
                            .frame(width: 220)
                        Text(stateText(state))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button {
                        if let model = recommendedDiffusion { models.download(model) }
                    } label: {
                        Label("一键下载推荐模型", systemImage: "arrow.down.circle.fill")
                            .frame(minWidth: 190)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
            Text("也可以在「模型」页挑选其他模型")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.bottom, 40)
    }

    private func stateText(_ state: DownloadState) -> String {
        switch state.phase {
        case .downloading:
            return "下载中 \(Int(state.fraction * 100))% · 请保持前台"
        case .extracting:
            return "下载完成，正在解压…"
        case .failed(let reason):
            return reason
        }
    }

    // MARK: - 主体

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if diffusion.isLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在加载模型（首次需编译 ANE 模型，可能较慢）…")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let err = diffusion.errorText {
                    Text(err).font(.footnote).foregroundStyle(.red)
                }

                GroupBox("提示词") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextEditor(text: $params.prompt)
                            .frame(minHeight: 72)
                            .font(.body)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Self.promptSuggestions, id: \.self) { item in
                                    Button {
                                        params.prompt = item
                                    } label: {
                                        Text(item)
                                            .font(.caption)
                                            .lineLimit(1)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                GroupBox("参考图（图生图）") {
                    if currentModel?.supportsImg2Img == true {
                        img2imgControls
                    } else {
                        Text("当前模型包不含 VAEEncoder，暂不支持图生图。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                GroupBox("参数") {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("负面提示词", text: $params.negativePrompt, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .font(.footnote)
                        HStack {
                            Text("步数 \(params.steps)")
                            Slider(value: stepsBinding, in: 5...40, step: 1)
                        }
                        HStack {
                            Text(String(format: "CFG %.1f", params.cfg))
                            Slider(value: $params.cfg, in: 1...15, step: 0.5)
                        }
                        Picker("采样器", selection: $params.sampler) {
                            ForEach(SamplerChoice.allCases) { s in
                                Text(s.rawValue).tag(s)
                            }
                        }
                        .pickerStyle(.segmented)
                        Toggle("随机种子", isOn: $params.randomSeed)
                        if !params.randomSeed {
                            TextField("种子", text: $seedText)
                                .textFieldStyle(.roundedBorder)
                                .keyboardType(.numberPad)
                        }
                    }
                }

                if diffusion.isGenerating {
                    VStack(spacing: 8) {
                        ProgressView(value: diffusion.progress)
                        HStack {
                            Text(diffusion.stepText).font(.footnote).foregroundStyle(.secondary)
                            Text("已耗时 \(diffusion.elapsedSeconds) 秒")
                                .font(.footnote).foregroundStyle(.secondary)
                            Spacer()
                            Button("取消", role: .destructive) { diffusion.cancel() }
                        }
                    }
                } else {
                    Button {
                        startGeneration()
                    } label: {
                        Text("开始生成")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!diffusion.isReady || diffusion.isLoading)
                }

                if let result = diffusion.resultImage {
                    GroupBox("结果") {
                        VStack(spacing: 10) {
                            Image(uiImage: result)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 8))

                            if let secs = diffusion.finalElapsed {
                                Text("生成耗时 \(secs) 秒")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }

                            HStack(spacing: 12) {
                                Button {
                                    gallery.save(image: result, prompt: diffusion.lastPrompt)
                                    savedToGallery = true
                                    toast = "已存入 App 相册"
                                } label: {
                                    Label(savedToGallery ? "已存入" : "存入相册", systemImage: "photo.on.rectangle")
                                }
                                .disabled(savedToGallery)

                                Button {
                                    Task {
                                        switch await gallery.saveToPhotos(result) {
                                        case .success:
                                            toast = "已保存到相册"
                                        case .denied:
                                            toast = "相册权限未开启，请到系统设置中允许添加照片"
                                        case .failed(let msg):
                                            toast = "保存失败：\(msg)"
                                        }
                                    }
                                } label: {
                                    Label("存到相册", systemImage: "square.and.arrow.down")
                                }

                                ShareLink(item: Image(uiImage: result),
                                          preview: SharePreview("生成图片", image: Image(uiImage: result))) {
                                    Image(systemName: "square.and.arrow.up")
                                }
                            }
                            .font(.footnote)

                            Divider()

                            HStack(spacing: 12) {
                                Button {
                                    params.startingImage = result
                                    params.strength = 0.55
                                    toast = "已设为参考图，可调整重绘强度后再次生成"
                                } label: {
                                    Label("用这张继续改", systemImage: "wand.and.stars")
                                }
                                .disabled(currentModel?.supportsImg2Img != true)

                                Button {
                                    params.randomSeed = true
                                    startGeneration()
                                } label: {
                                    Label("再来一张", systemImage: "arrow.clockwise")
                                }
                            }
                            .font(.footnote)
                        }
                    }
                }
            }
            .padding(14)
        }
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
    }

    private func startGeneration() {
        savedToGallery = false
        if !params.randomSeed {
            params.seed = UInt32(seedText) ?? 0
        }
        Task { await diffusion.generate(params) }
    }

    private var img2imgControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(params.startingImage == nil ? "选择参考图" : "更换参考图", systemImage: "photo")
                }
                if params.startingImage != nil {
                    Button("移除", role: .destructive) {
                        params.startingImage = nil
                        pickerItem = nil
                    }
                }
            }
            if let start = params.startingImage {
                Image(uiImage: start)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxHeight: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                HStack {
                    Text(String(format: "重绘强度 %.2f", params.strength))
                    Slider(value: $params.strength, in: 0.1...0.95, step: 0.05)
                }
            }
        }
        .onChange(of: pickerItem) { _, newItem in
            Task {
                if let data = try? await newItem?.loadTransferable(type: Data.self),
                   let img = UIImage(data: data) {
                    params.startingImage = img
                }
            }
        }
    }

    private var stepsBinding: Binding<Double> {
        Binding(
            get: { Double(params.steps) },
            set: { params.steps = Int($0) }
        )
    }

    private static let promptSuggestions: [String] = [
        "a red fox in snowy forest, soft light, highly detailed",
        "cyberpunk street at night, neon reflections, cinematic",
        "a bowl of ramen, steam, warm light, product photo",
        "minimalist poster, geometric shapes, pastel colors",
        "chinese ink painting, misty mountains, empty space"
    ]
}
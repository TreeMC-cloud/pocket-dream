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

    private var sdModels: [InstalledModel] {
        models.installed.filter { $0.kind == .diffusion }
    }

    private var currentModel: InstalledModel? {
        models.installedModel(id: selectedID)
    }

    var body: some View {
        NavigationStack {
            Group {
                if sdModels.isEmpty {
                    ContentUnavailableView(
                        "还没有生图模型",
                        systemImage: "paintbrush",
                        description: Text("请到「模型」页下载 SD 1.5 CoreML 模型（约 2GB）。")
                    )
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
        }
    }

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
                    TextEditor(text: $params.prompt)
                        .frame(minHeight: 72)
                        .font(.body)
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
                            Spacer()
                            Button("取消", role: .destructive) { diffusion.cancel() }
                        }
                    }
                } else {
                    Button {
                        savedToGallery = false
                        if !params.randomSeed {
                            params.seed = UInt32(seedText) ?? 0
                        }
                        Task { await diffusion.generate(params) }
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
                            HStack {
                                Button {
                                    gallery.save(image: result, prompt: diffusion.lastPrompt)
                                    savedToGallery = true
                                } label: {
                                    Label(savedToGallery ? "已存入相册" : "存入相册", systemImage: "photo.on.rectangle")
                                }
                                .disabled(savedToGallery)
                                Button {
                                    gallery.saveToPhotos(result)
                                } label: {
                                    Label("系统相册", systemImage: "square.and.arrow.down")
                                }
                                ShareLink(item: Image(uiImage: result),
                                          preview: SharePreview("生成图片", image: Image(uiImage: result))) {
                                    Image(systemName: "square.and.arrow.up")
                                }
                            }
                            .font(.footnote)
                        }
                    }
                }
            }
            .padding(14)
        }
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
}

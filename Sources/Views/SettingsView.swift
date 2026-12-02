import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var models: ModelStore
    @AppStorage("systemPrompt") private var systemPrompt = AppDefaults.systemPrompt
    @AppStorage("hfMirror") private var hfMirror = "huggingface.co"
    @AppStorage("sdComputeUnit") private var sdComputeUnit = "gpu"
    @AppStorage("chatContextLength") private var chatContextLength: Int = AppDefaults.defaultContextLength

    /// 读取时把 0、未设置或非法值归一化为默认 8192；写入时原样落盘到 UserDefaults
    private var effectiveContextLength: Int {
        get {
            AppDefaults.contextLengthOptions.contains(chatContextLength) ? chatContextLength : AppDefaults.defaultContextLength
        }
        set {
            chatContextLength = newValue
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("系统提示词", text: $systemPrompt, axis: .vertical)
                        .lineLimit(2...8)
                    Button("恢复默认提示词") {
                        systemPrompt = AppDefaults.systemPrompt
                    }
                    .disabled(systemPrompt == AppDefaults.systemPrompt)

                    Picker("上下文长度", selection: Binding(
                        get: { effectiveContextLength },
                        set: { effectiveContextLength = $0 }
                    )) {
                        ForEach(AppDefaults.contextLengthOptions, id: \.self) { value in
                            Text("\(value)").tag(value)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("数值越大越吃内存，重新加载模型后生效")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("对话")
                } footer: {
                    Text("默认提示词已针对小模型优化：让它直接交付完整代码、做小游戏，并禁止「作为 AI 我没有权限」这类推托。改坏了一键恢复。")
                }

                Section {
                    Picker("下载源", selection: $hfMirror) {
                        ForEach(ModelCatalog.mirrorPresets, id: \.host) { preset in
                            Text(preset.label).tag(preset.host)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField("huggingface.co", text: $hfMirror)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Text("模型下载源")
                } footer: {
                    Text("国内网络建议选「国内镜像」，会走 hf-mirror.com 加速。也可以手填其他镜像域名，只替换主机名，路径与文件名不变。")
                }

                Section {
                    Picker("生图计算单元", selection: $sdComputeUnit) {
                        Text("GPU（推荐）").tag("gpu")
                        Text("神经网络引擎").tag("ane")
                        Text("仅 CPU").tag("cpu")
                        Text("自动降级").tag("auto")
                    }
                    Text("模型加载卡住或报错时换一档再试。GPU 加载最稳，神经网络引擎出图最快但首次编译慢。")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("生图加载")
                }

                Section {
                    LabeledContent("Agent 模式", value: "对话页右上角魔杖开关")
                    LabeledContent("可用工具", value: "写文件 / 读文件 / 列目录 / 运行网页 / 计算 / 取时间")
                    Text("开启后模型可以真正动手：把生成的网页写进沙盒并当场运行，不再只给建议。所有工具都在本机执行，不联网。")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("Agent 能力")
                }

                Section {
                    Text("后台下载：模型下载走系统后台通道，锁屏、切 App 都会继续。切回来自动续上进度。")
                    Text("后台生成：切走后系统给约 30 秒宽限，短回复通常能跑完；长任务请留在前台。另外已提交后台处理任务，充电空闲时系统可能唤醒 App 收尾。")
                    Text("iOS 不允许神经网络长时间在后台跑，这是系统限制，不是 App 偷懒。")
                } header: {
                    Text("后台运行")
                }

                Section("存储") {
                    HStack {
                        Text("模型占用")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: models.installedBytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                    }
                    Text("模型文件保存在 App 沙盒 Documents/Models，可通过系统「文件」App 查看。卸载 App 会一并删除。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("关于") {
                    LabeledContent("版本", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.0")
                    LabeledContent("生图引擎", value: "Apple CoreML · ANE/GPU 可选")
                    LabeledContent("对话引擎", value: "llama.cpp · Metal")
                    Text("Pocket Dream：本地离线 AI 工作台。生图能力参考 local-dream，合体形态参考 omni-pocket。全部推理在本机完成，不上传任何数据。")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("提示：生图这类长任务仍建议留在前台，切后台只保证约 30 秒宽限。")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDismissToolbar()
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
        }
    }
}
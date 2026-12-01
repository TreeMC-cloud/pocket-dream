import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var models: ModelStore
    @AppStorage("systemPrompt") private var systemPrompt = "You are a helpful assistant."
    @AppStorage("hfMirror") private var hfMirror = "huggingface.co"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("系统提示词", text: $systemPrompt, axis: .vertical)
                        .lineLimit(2...6)
                } header: {
                    Text("对话")
                } footer: {
                    Text("设定助手的人设与行为。修改后在下一轮对话生效。")
                }

                Section {
                    TextField("huggingface.co", text: $hfMirror)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Text("模型下载源")
                } footer: {
                    Text("默认 huggingface.co。如网络受限可填镜像域名（例如 hf-mirror.com），仅替换主机名。")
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
                    LabeledContent("版本", value: "0.1.0")
                    LabeledContent("生图引擎", value: "Apple CoreML · ANE")
                    LabeledContent("对话引擎", value: "llama.cpp · Metal")
                    Text("Pocket Dream：本地离线 AI 工作台。生图能力参考 local-dream，合体形态参考 omni-pocket。全部推理在本机完成，不上传任何数据。")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("注意：生成期间请保持 App 在前台，切后台会被系统挂起。")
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

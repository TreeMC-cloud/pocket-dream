# PocketDream

**完全离线运行在 iPhone 本机的本地 AI 助手。** 本地大模型对话、Stable Diffusion 生图、Agent 工具循环，全部在设备上完成；不上传任何数据，无需账号、无需 API Key。

- 版本：**0.3.0**（build 2）
- 系统要求：**iOS 17.0+**，建议 iPhone 12 及以上、6GB 内存机型
- Bundle ID：`com.pocketai.pocketdream`
- 技术栈：Swift 5、SwiftUI；对话走 llama.cpp / Metal 加速（LocalLLMClient），生图走 Apple CoreML / ANE 加速（ml-stable-diffusion）

> 本工程为全新实现，功能形态参考 local-dream（生图）与 omni-pocket（多模态合体），未复制二者代码。许可证见文末。

---

## 一、功能概览

### 0.3.0 新特性

- **对话重新生成 / 停止后重试**：回复可一键重新生成；生成过程中可停止，停止后可基于同一段上下文再次发起。
- **回复耗时与速率显示**：对话回复展示耗时，并按生成 token 数给出 `tok/s` 速率。
- **上下文长度可调**：设置中可选 **4096 / 8192 / 16384**，默认 **8192**；改动后重新加载模型生效。
- **生图耗时显示**：生图页展示本次生成的耗时。
- **图片保存到系统相册**：生成的图片可一键存到系统相册（需授予相册写入权限）。
- **版本号随包自动同步**：设置页版本号读取 App 包信息，不再写死，与构建版本保持一致。

### 0.2.0 已有特性

**Agent 工具循环**

- 支持两种工具指令写法：
  - ` ```file: 路径 ` 路径围栏：直接把文件正文作为写文件指令，避免整段代码塞进 JSON 双引号。
  - ` ```tool ` 代码块：一行一个 JSON 调用，内置 `write_file` / `read_file` / `list_files` / `run_html` / `calc` / `now` 等工具；一个代码块内可放多条，最多 4 步。
- 模型只给路径没给正文时，自动取回复中最长的一段代码块补齐。
- 同一份文件被重复输出多遍时，同路径只保留内容最长的一份（去重）。
- 代码块语言标签（tool / agent / json）与流式截断均做容错解析，格式有误时纠错重试。

**生图与后台**

- 生图完整性自检；生成失败时自动换一档计算单元（神经网络引擎 → GPU → 仅 CPU）重试。
- 后台续跑：切到后台后续期执行，单次长任务总时长封顶约 150 秒；回到前台后自动续算未完成的任务。
- 模型支持后台下载：切后台、锁屏均可继续，回 App 后自动解压安装。
- 下载源支持国内镜像 `hf-mirror.com`（设置中可切换下载主机）。

**交互与其他**

- 离线语音输入：纯系统框架本地识别，音频不离开本机；另有离线语音朗读回复。
- 键盘收起：点空白处收起、滚动收起，键盘上方常驻「收起」按钮。
- 图生图：生图页选择参考图，可调重绘强度。
- App 内图库：浏览与管理本机生成的图片。
- HTML 代码内联运行：模型写出的小游戏 / 网页可在 App 内直接打开运行。

---

## 二、安装（自签 IPA）

发布产物是**未签名** IPA，不能直接安装，需要用自己的 Apple ID 签名后侧载。

### 获取 IPA

1. 打开仓库的 **Releases** 页面。
2. 找到 `latest-build` 这个 Release（预发布）。
3. 下载资产 **`PocketDream-unsigned.ipa`**。

### 自签安装（任选其一）

- **AltStore**（altstore.io）：iPhone 与电脑配合安装，支持后台自动续签。
- **SideStore**（侧载续签工具）：免电脑或配合网络代理安装，支持自动续签。
- **爱思助手**等通用 iOS 助手：iPhone 数据线连电脑，在助手的「应用 / 自签」功能中导入 IPA，登录 Apple ID 后签名安装。
- 其他支持未签名 IPA 侧载的同类工具亦可。

通用步骤：

1. iPhone 用数据线连接电脑（手机上点「信任此电脑」）。
2. 在签名工具中导入 `PocketDream-unsigned.ipa`，填入自己的 Apple ID（免费账号即可，建议用小号）。
3. 完成签名并安装到手机。
4. iPhone 上进入 **设置 → 通用 → VPN 与设备管理**，信任刚安装的开发者证书。
5. 桌面打开 PocketDream。

> 免费 Apple ID 签名 **7 天有效**，到期前重新签名安装即可，本机数据不丢；付费开发者账号签名有效期为 1 年。

---

## 三、模型下载与选择

### 下载方式

1. 打开 App，进入 **模型** 页。
2. 选择需要的模型下载；下载在后台进行，建议在 Wi-Fi 环境下操作。
3. 网络受限时，在 **设置 → 模型下载源** 切换国内镜像（`hf-mirror.com`），默认源为 `huggingface.co`。
4. 下载完成后回 App 自动解压安装；已下载模型可在模型页删除。

### 模型选择

- **对话模型（GGUF / Qwen 系列）**：用于对话页。
  - 常规机型可选 Qwen2.5-1.5B Instruct（Q4_K_M）；内存宽裕可选 Qwen2.5-3B Instruct。
  - 写代码场景可选 Qwen2.5-Coder-1.5B / 3B（Q4_K_M）。
  - 老机型可选 Qwen3-0.6B（Q8_0）。
- **生图模型（CoreML）**：SD 1.5（CoreML 分块版），约 2GB，用于生图页；首次加载需编译 ANE 模型，约 1 分钟，之后较快。

### 使用提示

- 生成期间保持前台；App 已自动禁止锁屏。
- 生图前关闭其他大型 App，给模型腾出内存。
- 对话与生图同一时间只驻留一个引擎，切换页面会自动卸载另一个，属正常现象。

---

## 四、构建与发布

### 云端编译（GitHub Actions，无需 Mac）

- 触发条件：push 到 `main`（或 `master`）分支，也可在 Actions 页面手动触发。
- 运行环境：`macos-15-intel`，使用 XcodeGen 由 `project.yml` 生成工程后 Release 出包。
- **构建成功**：自动发布到 `latest-build` Release，资产为 `PocketDream-unsigned.ipa`。
- **构建失败**：日志打包发布到 `logs-<commit-sha>` 的预发布 Release，资产含 `build.log`（与 `resolve.log`），可据此排查。
- 工作流文件：`.github/workflows/build-ipa.yml`；应用图标由 `tools/make_icon.py` 在 CI 中生成。

### SPM 依赖（版本已锁定）

| 包 | 版本 | 用途 |
|---|---|---|
| apple/ml-stable-diffusion | 1.1.1 | CoreML 生图 |
| tattn/LocalLLMClient | 0.5.0 | llama.cpp Swift 封装（内置预编译框架） |
| weichsel/ZIPFoundation | 0.9.19 | 模型包解压 |

### 本地构建前置

- macOS + Xcode（latest-stable）、XcodeGen。
- 执行 `xcodegen generate` 生成 `PocketDream.xcodeproj`，再用 Xcode 打开构建。

---

## 五、目录结构

```
project.yml                      XcodeGen 工程定义（CI 自动生成 .xcodeproj）
Sources/
  PocketDreamApp.swift           App 入口
  Info.plist                     权限与构建设置
  Core/
    AppDelegate.swift            应用生命周期
    AppDefaults.swift            设置项默认值与持久化
    AgentToolbox.swift           Agent 工具循环（file/tool 代码块解析与执行）
    BackgroundDownloadManager.swift  后台模型下载
    BackgroundTaskManager.swift  后台续跑与宽限期管理
    ChatEngine.swift             本地大模型对话引擎
    CodeExtractor.swift          代码块提取与格式容错
    DiffusionEngine.swift        CoreML 生图引擎封装
    ImageStore.swift             图片存储与相册保存
    KeyboardDismiss.swift        键盘收起
    ModelCatalog.swift           模型目录、镜像预设与下载地址
    ModelStore.swift             下载 / 解压 / 安装 / 删除
    SpeechEngine.swift           离线语音识别与朗读
  Views/
    RootView.swift               根视图与页面切换
    ChatView.swift               对话页
    GenerateView.swift           生图页（文生图 / 图生图）
    GalleryView.swift            App 内图库
    ModelsView.swift             模型下载页
    SettingsView.swift           设置页
    CodeRunView.swift            HTML 代码内联运行器
.github/workflows/build-ipa.yml  云端编译出包工作流
tools/make_icon.py               应用图标生成脚本
```

---

## 六、许可证

- 本项目代码：**MIT License**（见 `LICENSE`）。
- 模型权重许可：SD 1.5 为 CreativeML OpenRAIL-M；Qwen2.5 / Qwen3 GGUF 为 Apache-2.0。
- 第三方依赖许可证随各自 SPM 包提供。
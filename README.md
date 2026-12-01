# Pocket Dream（iOS 本地离线 AI 工作台）

**对话 + 生图，全部在 iPhone 本机离线运行。** 不上传任何数据，无需账号、无需 API Key。

- 生图：Apple CoreML / ANE 加速（`apple/ml-stable-diffusion`），SD 1.5，文生图 / 图生图
- 对话：llama.cpp / Metal 加速（`LocalLLMClient`），任意 GGUF 生态中的 Qwen 模型，流式输出
- 功能形态参考 local-dream（生图）与 omni-pocket（多模态合体），代码为全新实现（MIT）

> 系统要求：**iOS 17.0+**，建议 iPhone 12 及以上、6GB 内存机型体验更佳。

---

## 一、从源码到 IPA（不需要 Mac，全程云端编译）

你只需要一个 GitHub 账号。GitHub Actions 提供免费的 macOS 云端编译机。

### 1. 创建仓库并上传代码

1. 打开 github.com → 右上角 **+** → **New repository**
2. 仓库名随意（如 `pocket-dream`），选 **Public** 或 Private 均可，点 **Create repository**
3. 在新仓库页面点 **uploading an existing file**（或 Add file → Upload files）
4. 把本文件夹里的**所有内容**拖进去（注意：要包含 `.github` 文件夹和 `project.yml`；Windows 上先在资源管理器里开启"显示隐藏的项目"才能看到 `.github`）
5. 点 **Commit changes**

### 2. 等待自动出包

1. 提交后 Actions 会自动开始编译；也可到 **Actions** 标签页 → **Build IPA** → **Run workflow** 手动触发
2. 首次编译约 **15–30 分钟**（要下载 llama.cpp 预编译框架并编译依赖），之后有缓存会快很多
3. 跑完后点进该次运行，页面底部 **Artifacts** 里下载 `PocketDream-unsigned-ipa`
4. 解压得到 **`PocketDream-unsigned.ipa`**

> ⚠️ 这是**未签名** IPA，不能直接安装，需要下一步用你自己的 Apple ID 签名。
> ⚠️ 本工程尚未在真机验证。如果 Actions 亮红叉，点进去把报错日志复制发给助手即可修复。

### 3. 签名安装（Windows 电脑 + 免费 Apple ID）

推荐 **Sideloadly**（免费）：

1. 电脑下载 sideloadly.io，iPhone 用数据线连电脑（手机上点"信任此电脑"）
2. 把 `PocketDream-unsigned.ipa` 拖进 Sideloadly
3. 填你的 Apple ID（免费账号即可，建议用小号），点 **Start**
4. 安装完成后，iPhone 上：**设置 → 通用 → VPN与设备管理 → 信任你的开发者证书**
5. 桌面打开 Pocket Dream

替代方案：**AltStore**（altstore.io），体验类似，支持手机上自动续签。

> 免费 Apple ID 签名 **7 天有效**，到期前用 Sideloadly 重装一次即可（数据不丢）。
> 有付费开发者账号（$99/年）则签名 1 年有效。

---

## 二、首次使用

1. 打开 App → **模型** 页
2. 下载 **SD 1.5（CoreML 分块版）**（约 2GB，生图用）
3. 下载 **Qwen2.5-1.5B Instruct**（约 1.1GB，对话用；老机型可选 Qwen3-0.6B）
4. 下载时**保持 App 在前台 + Wi-Fi**，切后台会中断
5. 下载完成后：
   - **对话** 页：选模型 → 直接聊（首次加载约几秒）
   - **生图** 页：选模型 → 输入英文提示词 → 开始生成（首次加载要编译 ANE 模型，约 1 分钟，之后很快）

### 使用提示

- 生成期间保持前台，App 已自动禁止锁屏
- 生图前关掉其他大型 App，给模型腾内存
- 图生图：生图页选参考图，调"重绘强度"（越高变化越大）
- 对话和生图**同一时间只驻留一个引擎**，切换页面会自动卸载另一个，属正常现象
- 网络受限可在 **设置 → 模型下载源** 填镜像域名（如 `hf-mirror.com`）

---

## 三、工程结构

```
project.yml                  XcodeGen 工程定义（CI 自动生成 .xcodeproj）
Sources/
  PocketDreamApp.swift       入口
  Core/
    ModelCatalog.swift       模型目录与下载直链
    ModelStore.swift         下载 / 解压 / 安装 / 删除
    DiffusionEngine.swift    CoreML 生图引擎封装
    ChatEngine.swift         llama.cpp 对话引擎封装
    ImageStore.swift         相册存储
  Views/                     对话 / 生图 / 相册 / 模型 / 设置 五页
tools/make_icon.py           CI 用图标生成脚本（纯标准库）
.github/workflows/build-ipa.yml   云端编译出 IPA
```

依赖（SPM 自动拉取，版本已锁定）：

| 包 | 版本 | 用途 | 许可 |
|---|---|---|---|
| apple/ml-stable-diffusion | 1.1.1 | CoreML 生图 | MIT |
| tattn/LocalLLMClient | 0.5.0 | llama.cpp Swift 封装（内置 b8851 预编译框架） | MIT |
| weichsel/ZIPFoundation | 0.9.x | 模型包解压 | MIT |

模型权重许可：SD 1.5 为 CreativeML OpenRAIL-M；Qwen2.5 / Qwen3 GGUF 为 Apache-2.0。
本项目**未复制** local-dream（CC BY-NC 4.0）与 omni-pocket（Apache-2.0）的任何代码，仅参考其功能形态。

---

## 四、后续路线（二期）

- SDXL CoreML 模型（8GB 内存机型）
- 更多 GGUF 模型目录 / 本地 GGUF 导入（文件 App）
- 涂抹式局部重绘（inpaint）
- LoRA 支持
- 对话识图（mmproj 多模态）

# iOS 应用编译、自签安装与本地 1B 导入指南

本应用是原生 iOS App（iOS 17.0+，SwiftUI），同时支持**无 Mac 云端编译自签**和 **macOS + Xcode 本地编译**两种部署路线。

## 路线一：没有 Mac —— 用 GitHub Actions 构建未签名 IPA 并自签安装（推荐）

如果你使用 Windows 或 Linux 电脑，可以完全依赖仓库内置的 GitHub Actions 免费 macOS Runner 构建未签名 `.ipa`：

1. **Fork 本仓库**到你自己的 GitHub 账号下。
2. 打开你 Fork 后仓库的 **Actions** 页面，如提示启用工作流，点击启用。
3. 在左侧选择 **iOS and Server Checks & Build**，点击右侧 **Run workflow**：
   - `bundle_id`（可选）：留空默认使用 `com.example.familyphoto`，也可以填你自己的反向域名（如 `com.yourname.audiblealbum`）；
   - `server_url`（可选）：留空即可（装上手机后在 App 内“设置”里随时填写和修改），也可直接预填你的 HTTPS 后端地址。
4. 等待 `iphone` 任务完成（首次编译 `llama.xcframework` 约需数分钟，后续会命中缓存明显加快）。
5. 任务完成后，在页面底部的 **Artifacts** 区域下载 `FamilyPhotoAssistant-unsigned-ipa`，解压得到 `FamilyPhotoAssistant-unsigned.ipa`。
6. **签名并安装到 iPhone**（任选一种常见工具，普通免费 Apple ID 即可）：
   - **Sideloadly**（Windows / macOS）：连上 iPhone 数据线，拖入 `FamilyPhotoAssistant-unsigned.ipa`，输入你自己的 Apple ID 完成签名安装；
   - **AltStore / SideStore**：在手机端直接导入 `.ipa` 并自签安装，支持 7 天自动续签；
   - **付费 Apple 开发者账号 / 自建签名服务**：直接重签分发。
7. 首次安装后，在 iPhone 打开 **设置 -> 通用 -> VPN 与设备管理**，信任你的开发者证书，然后打开“可听相册”。

## 路线二：有 Mac —— 使用 Xcode 本地编译安装

环境要求：macOS + Xcode 16+ + Homebrew + Python 3 + Git。

1. 安装 XcodeGen：

```sh
brew install xcodegen
```

2. 运行 Swift 核心单元测试：

```sh
cd ios
swift test
cd ..
```

3. 构建可选的本地 1B 推理框架（脚本会拉取固定提交的 `OpenBMB/MiniCPM-V-Apps` 与 `llama.cpp-omni` 并编译 `llama.xcframework`，不下载模型权重）：

```sh
bash .github/scripts/build-local-caption.sh
```

4. 生成 Xcode 工程：

```sh
cd ios
xcodegen generate
open FamilyPhotoAssistant.xcodeproj
```

5. 在 Xcode 中完成两项个性化配置：
   - 选中 `FamilyPhotoAssistant` Target -> **Signing & Capabilities**；
   - 将 **Bundle Identifier** 改为全球唯一的标识（例如 `com.yourname.familyphoto`），在 **Team** 中选择你自己的 Apple ID / Developer Team。
6. 连接 iPhone，选择真机目标，按 `Cmd + R` 编译并安装到手机。

## 首次在手机上配置

1. 打开“可听相册”，允许相机、麦克风与照片图库权限（也可按需仅授权选定照片）。
2. 点击右上角**设置**：
   - **服务器地址**：填入你的 HTTPS 后端地址（例如 `https://album.example.com` 或 `https://example.com/family-photo`）；
   - **家庭连接码**：填入你服务端 `.env` 中的 `PAIRING_CODE`；
   - 点击**连接服务器**，凭证会自动加密保存在 iPhone Keychain 中。

## 可选：为“整理”模式导入本地 MiniCPM-V-4.7-1B 离线模型

手机相册的**浏览**模式、**实体相册**和**拍摄辅助**均依赖后端与云端模型，不导入本地 1B 也能完整使用。

如果你希望在手机相册**整理**模式下完全离线生成一句中文简述，按以下步骤准备 1B 模型：

1. 查看 `ios/FamilyPhotoAssistant/LocalCaption/model-catalog-1b.json`，其中记录了两个必需文件、公开下载地址及 SHA-256 校验值：
   - `MiniCPM-V-4_7-1B-Q4_K_M.gguf`
   - `mmproj-model-f16.gguf`
2. 在电脑或手机上下载上述两个文件，放入同一个文件夹（例如 `MiniCPM1BExperiment`），传到 iPhone 的“文件”应用中（如“我的 iPhone”下）。
3. 打开“可听相册” -> **设置** -> **本地相册简述** -> 点击**导入本地 1B 模型文件夹**，选中该文件夹。
4. 应用会自动核对文件大小和 SHA-256，校验通过后复制到应用沙盒（不删除原文件），之后列表“整理”模式即可离线生成并缓存简述。

## 常见问题

- **签名时提示 Bundle ID 已被占用（App ID not available）怎么办？** 默认的 `com.example.familyphoto` 可能已被别人注册。任选一种：在 Sideloadly 的高级选项里改成你自己的 Bundle ID；或重新运行 GitHub Actions 并在 `bundle_id` 里填自己的反向域名；或在 Xcode 里直接修改。以后续签请始终用同一个 Bundle ID，否则手机上会变成另一个应用，已保存的名称和连接不会带过去。

- **免费 Apple ID 7 天过期怎么办？** 使用 AltStore / SideStore 或 Sideloadly 的 Wi-Fi 自动续签功能，保持同一 Apple ID 与同一 Bundle ID 覆盖续签，手机内的照片命名与缓存不会丢失。
- **连接服务器提示地址无效？** 请确认使用 `https://` 开头且证书有效；纯局域网 `http://` 默认会被 iOS ATS 拦截。
- **安装后为什么看不到任何家人档案？** 本开源版不含任何预置个人档案，请先按 [后端部署与家人档案配置指南](deployment.md) 上传你自己的家人档案，再在 App 的“家人档案”页点击同步。

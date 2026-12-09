# 可听相册（Accessible Photo Assistant）

**面向视障者的 iOS 无障碍相册、实体纸质相册实时阅读与语音引导自动拍摄助手。**

Accessible Photo Assistant is an open-source iOS app and lightweight Node.js backend designed for blind and low-vision users (VoiceOver-first). It combines accessible phone photo browsing, live physical photo album narration, and contract-based guided automatic photography.

> **隐私声明**：本公开仓库仅包含应用与服务端源码、自动化测试和通用部署脚本。**不包含任何个人照片、个人家人档案、API 密钥、私人服务器地址或带个人签名的 IPA。**

## 核心功能

| 入口 | 能力说明 |
| --- | --- |
| **手机相册** | 旁白（VoiceOver）滑到照片自动听一句简述、双击听详细描述；支持“整理”模式（iPhone 本地 1B 离线简述）与“浏览”模式（云端带家人档案预取简述）；支持应用内重命名与按名搜索（不改系统原文件名）、批量分享/移动/删除。 |
| **实体相册** | 开启后置摄像头与 Google Live 实时语音会话，翻动纸质相册或移动镜头时自动播报人物与画面内容，并支持随时口头或文字追问。 |
| **拍摄辅助** | 口述拍摄诉求（例如拍人、宠物、物品或纸页）形成统一拍摄合同；Live 实时给出可执行的单步方向引导，应用按最小 2 秒间隔自动抓拍高清候选、上传 1440 长边小图审核，筛够 3 张合格后自动停拍并三选一，仅将最佳原图保存到手机相册并自动清理临时照片。 |
| **家人档案（可选）** | 支持自建家人/宠物样板与结构特征卡，上传到你自己的后端后由手机端自动同步。人物识别属于增强能力，未录入或把握不足时明确说明，不强行套用称呼。 |

## 架构概览

项目由两部分组成：

1. **轻量后端（`server/`）**：纯 Node.js（零第三方 npm 依赖，Node 20+），负责配对鉴权、Google Gemini 视觉描述 / 拍摄审核 / Live 临时凭证签发、家人档案同步与加密备份。支持直接运行、`systemd` 或 Docker 部署。
2. **iOS 原生应用（`ios/`）**：SwiftUI + PhotoKit + AVFoundation，并内置可选的 MiniCPM-V-4.7-1B 本地离线简述编译链路（基于 `llama.cpp-omni`）。支持在 macOS 用 Xcode 本地编译，也支持**无 Mac 用户直接通过 GitHub Actions 构建未签名 `.ipa`** 后自签安装。

## 快速部署（三步上手）

### 第一步：部署自己的后端服务

需要 Node.js 20.6 或以上（或 Docker），零外部依赖，直接启动即可：

```sh
git clone https://github.com/jamesgalway/accessible-photo-assistant.git
cd accessible-photo-assistant
cp .env.example .env
```

编辑 `.env`，至少填写三项必填配置：
- `GEMINI_API_KEY`：你自己的 Google Gemini API Key；
- `APP_ACCESS_TOKEN`：自定义长随机字符串（如 `openssl rand -hex 32`）；
- `PAIRING_CODE`：手机首次连接时输入的一次性配对码。

同时请根据你自己的 Google AI Studio / Gemini API 账号权限，核对 `.env` 中的模型名称（`GOOGLE_PRIMARY_MODEL`、`GOOGLE_FALLBACK_MODEL`、`GOOGLE_REVIEW_MODEL`、`GOOGLE_LIVE_MODEL`）。仓库内默认值是原项目开发期的配置记录，不保证对所有账号开放。

启动并验证：

```sh
npm run check
npm test
npm start
```

Windows PowerShell 如遇策略限制，请使用 `npm.cmd`。服务默认监听 `127.0.0.1:8794`，对外给 iPhone 访问时请套一层 HTTPS 反向代理（如 Caddy、Nginx 或 Cloudflare Tunnel）。详细步骤和 Docker 部署见 [后端部署与家人档案配置指南](docs/deployment.md)。

### 第二步：编译并安装 iOS 应用

即使没有 Mac，也能通过自带的 GitHub Actions 流水线构建未签名 `.ipa`：

- **没有 Mac（推荐快速体验）**：Fork 本仓库 -> 打开 GitHub 的 **Actions** -> 运行 **iOS and Server Checks & Build** -> 下载生成的 `FamilyPhotoAssistant-unsigned-ipa` -> 用 AltStore / SideStore / Sideloadly 签名安装到 iPhone。
- **有 Mac**：安装 `xcodegen` 后执行 `.github/scripts/build-local-caption.sh` 与 `xcodegen generate`，在 Xcode 中修改 Bundle ID 并选择自己的 Apple ID Team 即可直接真机运行。

完整步骤与常见问题见 [iOS 应用编译、自签安装与本地 1B 导入指南](docs/ios-build.md)。

### 第三步：在手机上连接服务器

1. 在 iPhone 上打开“可听相册”，点右上角**设置**。
2. 在**家庭服务器**一栏填入你自己的 HTTPS 地址（例如 `https://your-domain.example/family-photo` 或 `https://your-domain.example`）。
3. 输入你在 `.env` 中设置的**家庭连接码**，点击**连接服务器**即可开始使用。

### 可选：上传你自己的家人档案与导入本地 1B 模型

- **上传家人档案**：参考 [家人档案建档方法](docs/family-profile-building-guide.md) 与示例清单 `docs/family-profiles.example.json`，在自己电脑上准备好样板照片后运行 `npm run upload-profiles -- --manifest ./my-profiles/manifest.json --server https://你的域名 --token 你的令牌`，手机打开应用即可自动同步。
- **本地 1B 离线简述**：如希望手机相册“整理”模式完全离线生成简述，可按 [iOS 编译与本地模型指南](docs/ios-build.md) 下载 `model-catalog-1b.json` 列出的模型文件并在 App 设置中导入文件夹。

## 目录结构

- `server/`：后端 HTTP 服务、Google Gemini 网关与拍摄合同校验（零外部 npm 依赖）。
- `ios/FamilyPhotoAssistant/`：iOS 原生 SwiftUI 应用、相机/音频/Live 会话与本地 1B 推理桥接。
- `ios/CoreTests/` 与 `ios/ToolbarUITests/`：Swift 核心单测与 VoiceOver/无障碍底栏 UI 回归测试。
- `tools/`：语法检查工具 `check.mjs` 与通用家人档案上传脚本 `upload-family-profiles.mjs`。
- `.github/workflows/build.yml` 与 `.github/scripts/`：服务端检查、Swift 单测、MiniCPM 1B 本地运行时编译与未签名 IPA 打包流水线。
- `docs/`：部署指南、iOS 编译指南、家人档案建档方法与示例清单。

## 文档索引

- [后端部署与家人档案配置指南](docs/deployment.md)
- [iOS 应用编译、自签安装与本地 1B 导入指南](docs/ios-build.md)
- [家人档案建档方法（通用方法论）](docs/family-profile-building-guide.md)
- [安全与隐私边界](SECURITY.md)
- [第三方组件与致谢](THIRD_PARTY_NOTICES.md)

## 许可证

本项目代码采用 [MIT License](LICENSE) 开源。可选本地模型权重与上游推理组件分别遵循其各自许可协议，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

# 后端部署与家人档案配置指南

后端采用纯 Node.js（零外部 npm 依赖），可以部署在任意 Linux 服务器、树莓派、NAS 或本机，并通过 HTTPS 暴露给你的 iPhone 使用。

## 1. 环境准备

- **Node.js 20.6+**（支持原生 `--env-file=.env`，或使用 Docker / Docker Compose）
- 一个可用的 **Google Gemini API Key**
- 一个指向你服务器的 **HTTPS 地址**（iOS ATS 要求生产环境使用 HTTPS；推荐 Caddy、Nginx + Let's Encrypt 或 Cloudflare Tunnel）

> 说明：后端同时支持根路径（如 `https://album.example.com/health`）和 `/family-photo` 前缀（如 `https://example.com/family-photo/health`），方便挂载到已有域名的子路径下。

## 2. 配置 `.env`

复制配置模板：

```sh
cp .env.example .env
```

生成随机令牌和配对码（Linux/macOS 示例）：

```sh
openssl rand -hex 32
```

在 `.env` 中填入：

```env
HOST=127.0.0.1
PORT=8794
DATA_DIR=./data
GEMINI_API_KEY=填入你的Gemini密钥
APP_ACCESS_TOKEN=填入你生成的长随机令牌
PAIRING_CODE=填入手机首次配对用的连接码

# 请核对你自己 Google 账号实际可用的视觉模型与 Live 模型名：
GOOGLE_PRIMARY_MODEL=gemini-4-hydrogen
GOOGLE_FALLBACK_MODEL=gemini-3.5-flash-lite
GOOGLE_REVIEW_MODEL=gemini-3.5-flash-lite
GOOGLE_LIVE_MODEL=gemini-3.8-live
```

说明：
- `GOOGLE_PRIMARY_MODEL`：非快速模式下的主视觉模型；
- `GOOGLE_FALLBACK_MODEL`：手机相册快速听读（Lite）以及主模型技术故障时的回退模型；
- `GOOGLE_REVIEW_MODEL`：自动拍摄单张资格初筛与最终三选一模型；
- `GOOGLE_LIVE_MODEL`：实体相册连续浏览与拍摄语音引导使用的 Gemini Live 实时多模态模型；
- 如需多 Key 冗余（相册快速描述），可设置 `ALBUM_GOOGLE_BACKUP_KEYS=key2,key3`。
- 单次请求体默认上限 64 MB（`MAX_BODY_BYTES`），配对接口固定 4 KB；家人档案样板很多时可调大，反向代理的 `client_max_body_size` 也要同步调大。
- 注意：代码在相册快速描述与拍摄审核请求中会传入 `thinkingConfig.thinkingLevel`（适配支持 `thinkingLevel` 的较新 Gemini 模型）。如果部署后调用接口返回 `400` 且提示不支持 `thinkingLevel`，说明你配置的模型版本不支持该参数，需要改用支持 `thinkingLevel` 的模型或按模型文档调整 `server/google.mjs` 与 `ios/FamilyPhotoAssistant/FamilyAPI.swift` 中的 `thinkingConfig`。

## 3. 启动方式（三选一）

### 方式 A：直接用 Node.js 启动

```sh
npm run check
npm test
npm start
```

验证健康检查：

```sh
curl http://127.0.0.1:8794/health
```

返回 `{"ok":true,"service":"family-photo-assistant","version":"0.1.0"}` 即为成功。

### 方式 B：使用 Docker Compose（推荐）

确保 `.env` 已配置好，然后执行：

```sh
docker compose up -d --build
```

默认只绑定宿主机 `127.0.0.1:8794`，持久化数据保存在 Docker 命名卷 `photo-data`（容器内 `/data`），不需要手动改目录权限。家人档案通过上传工具写入，不需要直接碰这个目录。

查看运行日志：`docker compose logs -f`；停止服务：`docker compose down`（数据保留）。

### 方式 C：Linux `systemd` 常驻服务

新建 `/etc/systemd/system/accessible-photo-assistant.service`（按实际路径与用户修改）：

```ini
[Unit]
Description=Accessible Photo Assistant Backend
After=network-online.target

[Service]
Type=simple
User=www-data
WorkingDirectory=/opt/accessible-photo-assistant
EnvironmentFile=/opt/accessible-photo-assistant/.env
ExecStart=/usr/bin/node /opt/accessible-photo-assistant/server/main.mjs
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
```

启用并启动：

```sh
sudo systemctl daemon-reload
sudo systemctl enable --now accessible-photo-assistant
sudo systemctl status accessible-photo-assistant
```

## 4. 配置 HTTPS 反向代理

### Caddy 示例（自动签发 HTTPS 证书）

```caddyfile
album.example.com {
    reverse_proxy 127.0.0.1:8794
}
```

### Nginx 示例（挂载到 `/family-photo` 子路径）

```nginx
location /family-photo/ {
    proxy_pass http://127.0.0.1:8794;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
    client_max_body_size 30m;
}
```

### Cloudflare Tunnel 示例

在你的 Tunnel ingress 规则中将 `https://album.example.com`（或路径 `/family-photo*`）转发到 `http://127.0.0.1:8794` 即可，无需开放服务器公网入站端口。

> 重要提示：iOS 客户端在代码层面强制校验服务器地址必须以 `https://` 开头，不能填 `http://` 局域网地址。请先在浏览器或终端确认 `curl https://你的域名/health` 返回 `{"ok":true,...}`，再在手机端连接。

## 4.5 部署自检（上线前 1 分钟确认）

按顺序执行以下三条检查，全部通过说明后端和反向代理已就绪：

1. **公网健康检查**：`curl https://你的域名/health` 返回 `{"ok":true,"service":"family-photo-assistant","version":"0.1.0"}`。
2. **配对接口检查**：`curl -X POST https://你的域名/api/pair -H "Content-Type: application/json" -d '{"code":"你的PAIRING_CODE"}'` 返回包含 `"token"` 的 JSON（输错配对码应返回 401）。
3. **手机端连接**：打开 iPhone“可听相册” -> 右上角**设置** -> 填入 `https://你的域名` 与配对码 -> 点击**连接服务器**，提示“家庭服务器已连接”即完成。

## 5. 上传你自己的家人档案（可选）

手机端“家人档案”采用只读同步设计：你在电脑上整理好家人/宠物样板照片和特征卡，上传到自己的后端，手机打开应用时自动同步并离线缓存。

1. 在仓库外或已忽略的本地目录（例如 `my-profiles/`，已在 `.gitignore` 中排除）准备若干张清晰 JPEG 样板照片（建议单张长边不超过 1024px，避免单次请求过大）。
2. 复制 `docs/family-profiles.example.json` 为 `my-profiles/manifest.json`，按实际家人称呼、特征卡与相对图片路径修改。具体写特征卡的方法见 [家人档案建档方法](family-profile-building-guide.md)。
3. 先做本地校验（不上传）：

```sh
npm run upload-profiles -- --manifest ./my-profiles/manifest.json --dry-run
```

4. 校验通过后上传到你的服务器：

```sh
npm run upload-profiles -- \
  --manifest ./my-profiles/manifest.json \
  --server https://album.example.com \
  --token 你的APP_ACCESS_TOKEN
```

5. 打开手机上的“可听相册”，进入左上角**家人档案**，点**立即从服务器同步**即可看到已同步的成员列表与样板数量。

## 6. 常用接口一览

| 方法与路径 | 鉴权 | 作用 |
| --- | --- | --- |
| `GET /health` | 无 | 服务健康检查 |
| `POST /api/pair` | 配对码 | 用 `PAIRING_CODE` 换取 `APP_ACCESS_TOKEN` |
| `GET /api/family-profiles` | Bearer | 手机端按 revision 增量同步家人档案 |
| `PUT /api/family-profiles` | Bearer | 上传并更新家人档案 |
| `POST /api/describe` | Bearer | 服务端中转描述单张照片 |
| `GET /api/direct-google-config` | Bearer | 向已配对手机返回内存中的相册直连配置 |
| `POST /api/assess` | Bearer | 自动拍摄候选资格初筛与三选一 |
| `POST /api/live-token` | Bearer | 申请 Google Live 一次性临时会话凭证 |
| `PUT /api/backup` / `GET /api/backups` | Bearer | 档案与照片名称备份与合并恢复 |

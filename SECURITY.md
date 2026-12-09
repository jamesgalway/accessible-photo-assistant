# 安全与隐私边界（Security & Privacy）

本仓库仅包含可复现部署的开源代码、自动化测试与通用说明，不包含任何个人数据、私密配置或签名安装包。

## 绝对不要提交到公开仓库的内容

以下内容已加入 `.gitignore`，请在自己部署或二次开发时始终保持在仓库外：

- `.env` 与任意包含 `GEMINI_API_KEY`、`APP_ACCESS_TOKEN`、`PAIRING_CODE` 的配置文件；
- 你的家人档案目录（例如 `profiles/`、`my-profiles/`）、个人样板照片与 `data/family-profiles.json`；
- 服务端运行目录 `data/` 下的备份、诊断记录与照片；
- 带个人 Apple ID 签名的 `.ipa`、`.p12` 证书或 `.mobileprovision` 描述文件。

## 部署安全建议

1. **务必启用 HTTPS**：手机端应通过 HTTPS 反向代理（如 Caddy、Nginx 或 Cloudflare Tunnel）访问后端，避免在公网明文传输配对码、令牌与照片。
2. **使用强随机令牌与配对码**：`APP_ACCESS_TOKEN` 建议至少 32 字节随机十六进制字符串；完成手机首次配对后，可定期更换或清空 `PAIRING_CODE`（仅在需要配对新手机时启用）。
3. **了解手机直连模式边界**：本应用为提升手机相册浏览速度，提供 `/api/direct-google-config` 接口，仅在已通过 `Bearer APP_ACCESS_TOKEN` 鉴权后向已配对的本人手机返回内存中的直连配置。请只将 `PAIRING_CODE` 与 `APP_ACCESS_TOKEN` 用于你自己信任的私人设备；如果你希望所有请求完全经过服务端而不下发直连 Key，可在自建部署中关闭或改造该接口，手机端会自动回退到服务端 `/api/describe` 中转路径。
4. **个人照片与模型服务**：启用云端详细描述、实体相册 Live 浏览或拍摄辅助时，对应照片帧与你同步的家人样板会发送给你配置的 Google Gemini API；手机相册“整理”模式下的本地 1B 简述完全在 iPhone 本地运行，不上传云端。

## 漏洞反馈

如发现安全问题，请通过仓库 Issue（不含敏感密钥与个人隐私）或私下联系维护者反馈。

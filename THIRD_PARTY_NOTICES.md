# 第三方组件与致谢（Third-Party Notices）

本项目在可选的 iPhone 本地离线 1B 简述模块中使用了以下开源上游项目（构建脚本在编译期拉取对应提交，不随本仓库直接分发模型权重）：

1. **OpenBMB / MiniCPM-V-Apps**
   - 上游仓库：`https://github.com/OpenBMB/MiniCPM-V-Apps`
   - 固定提交：`fa9d837e3d38dfde7a9484ec1cc6bc2e5bc9b420`
   - 许可证：参见上游仓库 `LICENSE`（构建时会自动复制到 `ios/FamilyPhotoAssistant/LocalCaption/ThirdParty-NOTICES.txt`）。

2. **llama.cpp / llama.cpp-omni**
   - 作为 `MiniCPM-V-Apps` 子模块在构建期拉取。
   - 固定提交：`96bbf61710d44421ea54e63f5194f9b17c20d877`
   - 许可证：MIT License（参见上游子模块）。

3. **MiniCPM-V 4.7 1B GGUF 权重（可选离线下载）**
   - 来源索引见 `ios/FamilyPhotoAssistant/LocalCaption/model-catalog-1b.json`。
   - 模型权重不随本仓库分发，请按对应模型发布页面的许可条款自行下载与使用。

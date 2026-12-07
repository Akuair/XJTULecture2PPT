# 西交课堂 PDF（iPadOS）

需要 iPadOS 17 或更高版本。通过西交统一身份认证登录，在课程和回放详情中选择一段或两段录像。两段可以来自不同课堂或课程，PDF 按选择顺序排列。生成时请保持应用在前台。下载和中文、英文 OCR 都在 iPad 上完成。每页保留课件画面，识别结果以可选择、可复制的文字排在图下。完成后在任务页打开 PDF，或通过分享菜单存到「文件」。

## 云端打包

GitHub Actions 的 **Build iPad IPA** 用 macOS 和 Xcode 生成 IPA。当前开发分支推送后自动构建，也支持手动运行。构建产物位于该次运行的 **Artifacts**，名称为 `XJTULecturePDF-iPad`。

默认产物是 `XJTULecturePDF-unsigned.ipa`。普通 iPad 安装前需要有效签名和描述文件。可在仓库的 Actions 设置中配置以下内容，再运行工作流生成签名包。

| 类型     | 名称                        | 内容                                                                   |
| -------- | --------------------------- | ---------------------------------------------------------------------- |
| Secret   | `IPAD_CERTIFICATE_BASE64`   | 含签名私钥的 Apple 签名证书 .p12，Base64 编码                          |
| Secret   | `IPAD_CERTIFICATE_PASSWORD` | .p12 密码                                                              |
| Secret   | `IPAD_PROFILE_BASE64`       | iOS Development 或 Ad Hoc 描述文件，Base64 编码，包含目标 iPad 的 UDID |
| Variable | `IPAD_DEVELOPMENT_TEAM`     | Apple Developer Team ID                                                |
| Variable | `IPAD_BUNDLE_ID`            | 与描述文件匹配的 App Bundle ID                                         |

本地开发可在 macOS 上安装 XcodeGen，在本目录执行 `xcodegen generate`，再用 Xcode 打开生成的项目。

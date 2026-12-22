# Markode

[English](README.md)

定格当前屏幕，用编号蓝框与简短备注圈出界面问题，整理成可先审阅再发送的草稿交给你的编程 Agent。

Markode 是一款独立的 macOS 应用（具备主窗口、程序坞图标与菜单栏入口），专为配合编程 Agent 走查界面而设计。无需反复截图、切窗口、逐条解释位置：你可以先冻结指针所在的显示器，把多处问题依次暂存到本地托盘，再一次性将带编号总览图、局部裁图和结构化上下文送入输入框。Markode 绝不会代你按下回车或自动发送消息。

<!-- 截图占位：屏幕冻结标注遮罩与主窗口 -->

## 下载与安装

- 前往 [GitHub Releases](https://github.com/elijah7x/markode/releases) 下载最新已签名并公证的 `.dmg` 安装包。
- 打开磁盘映像，将 **Markode.app** 拖入 `/Applications`（应用程序文件夹）。
- **系统要求**：macOS 15.0 及以上，**仅支持 Apple 芯片（`arm64`）**。

你可以在 **设置 → 关于** 中切换 **稳定版**、**预览版** 与 **测试版** 更新通道。更新会在校验签名后原地安装，并自动重新打开 Markode。

## 首次使用

1. 启动 **Markode**（同一时间仅运行单个实例），并按提示授予 **屏幕录制** 权限。
2. 按下 `⌃⌥M`（可在设置中修改）、点击主窗口或菜单栏中的 **新建标注**，或点击可选的悬浮按钮开始截屏。
3. 在冻结的屏幕画面上拖拽框选界面问题。可按需添加箭头（`⌘1`）、矩形框（`⌘2`）、荧光笔（`⌘3`），或在保存第一处标注前使用实心遮盖（`⌘4`）遮挡敏感内容；输入备注后按 `Return` 暂存，按 `Esc` 退出标注。
4. 在主窗口的 **暂存** 视图中勾选要投递的标注，选择目标应用并点击 **发送**，在确认弹窗中核对目标窗口与对话后确认。
5. 如需向任意应用或终端手动传递内容，可使用 **复制草稿** 或 **在访达中显示图片**。

## 支持的 Agent

- **Tivano**：通过 Tivano 原生本地草稿通道直接投递。Markode 会将草稿文本及最多 8 张附图直接填入 Tivano 当前选中的对话输入框，无需占用系统剪贴板，也无需辅助功能权限。
- **其他桌面应用（按兼容设计，尚未逐一实测验证）**：**Cursor**、**Claude**、**ChatGPT**、**Codex**、**Antigravity**、**Windsurf**、**Zed** 与 **VS Code**。在确认弹窗中核对目标窗口后，Markode 会在当前光标处通过 `⌘V` 粘贴图片和草稿文本，且绝不按下 `Return`。仅当粘贴动作确认完成时，标注才会标为已发送。
- **终端应用**：**不支持**将终端模拟器作为自动投递目标——在未启用括号粘贴（bracketed paste）的环境中，粘贴换行符可能被直接当作命令执行。配合终端内的 CLI Agent 使用时，请通过 **复制草稿** 或 **在访达中显示图片** 手动粘贴。

## 权限说明

- **屏幕录制** *（必需）*：仅在你主动发起截屏时使用，用于截取当前显示器的静态画面并识别标注所在的目标窗口。Markode 不会录制视频或音频。
- **辅助功能** *（可选）*：投递到 Tivano 或手动复制时无需此权限。仅在向其他桌面应用粘贴草稿时使用，用于在确认弹窗中读取目标窗口、对话标题与输入框焦点状态，以及发送 `⌘V` 粘贴快捷键。

## 隐私简述

- **无遥测**：不收集统计分析、崩溃上报、使用行为或设备标识。
- **数据留在本机**：所有截图、裁图、仅针对框选区域执行的本地文字识别结果及导出副本均保存在本机，仅在你主动投递或复制时才会交给目标应用。
- **最小化上下文**：实心遮盖会在保存前直接覆写原图像素；屏幕上其他无关窗口的标题不会被保存。
- **彻底删除**：删除某条标注时，包含该标注的导出副本也会一并删除。
- **仅限更新检查联网**：签名正式版唯一的出站网络请求是匿名只读更新检查与公证 DMG 下载（可在 **设置 → 关于** 中关闭自动更新）。

完整说明见 [PRIVACY.md](PRIVACY.md)。

## 数据位置与卸载

- **本地数据**（暂存池、截屏原图、局部裁图、导出副本及更新暂存文件）：`~/Library/Application Support/Markode/`
- **偏好设置**：`~/Library/Preferences/dev.tivano.Markode.plist`

完整卸载步骤：

1. 退出 Markode。
2. 将 `/Applications/Markode.app` 移至废纸篓。
3. 删除 `~/Library/Application Support/Markode/` 与 `~/Library/Preferences/dev.tivano.Markode.plist`。
4. 可按需前往 **系统设置 → 隐私与安全性 → 录屏与系统录音** 及 **辅助功能** 移除 Markode 条目。

## 从源码构建

环境要求：搭载 Apple 芯片的 Mac（macOS 15.0+）、包含 Swift 6 工具链的 Xcode，以及 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。

在本地离线运行单元测试、生成 Xcode 工程并编译 Debug 版本（不会启动应用）：

```sh
zsh scripts/verify.sh CODE_SIGNING_ALLOWED=NO
```

生成并在 Xcode 中打开工程：

```sh
xcodegen generate && open Markode.xcodeproj
```

未签名或 ad-hoc 签名的本地构建会禁用应用内更新，且重新编译后 macOS 可能会再次询问屏幕录制权限。架构与协议细节请参阅 [docs/architecture.md](docs/architecture.md)、[docs/tivano-integration.md](docs/tivano-integration.md) 与 [CHANGELOG.md](CHANGELOG.md)。

## 反馈与联系

- 问题反馈与功能建议：[GitHub Issues](https://github.com/elijah7x/markode/issues) 或发送邮件至 [desk@hushwood.io](mailto:desk@hushwood.io)
- 私密安全漏洞报告：请发送邮件至 [desk@hushwood.io](mailto:desk@hushwood.io)（详见 [SECURITY.md](SECURITY.md)）

## 许可协议

Markode 采用 [MITNC-1.0](LICENSE) 许可协议。

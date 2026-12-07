# Changelog

All notable changes to Markode are documented in this file.

## [Unreleased]

### English

#### New features
- Added native zero-dependency in-app update channels (`Stable`, `Preview`, and `Beta`) sharing the single `dev.tivano.Markode` bundle identifier to preserve macOS Screen Recording TCC consent and local staging tray data across channel transitions.
- Added multi-source update resolution combining redundant static `updates.json` mirrors (`elijah.ac.cn`, `gh-pages`, and `raw.githubusercontent.com` for `Stable`) with the GitHub Releases API (for `Stable`, `Preview`, and `Beta`).
- Added fail-closed DMG installation with HTTPS download verification, SHA-256 checksum validation, `SecStaticCode` designated-requirement signing checks, `spctl` notarization assessment, and atomic app bundle replacement.
- Added multi-channel notarized DMG build and release automation (`bump_version.py`, `build_changelog.py`, `release.sh`, `publish_release.sh`, `make_update_feed.py`, `publish_update_feed.py`, and `test_versioning.py`) for `Stable`, `Preview`, and `Beta` distribution.

#### Refinements
- Added `MarkodeReleaseVersion` in `Info.plist` for unambiguous pre-release version comparison alongside numeric `CFBundleShortVersionString` and `CFBundleVersion`.
- Added bilingual release-note digest parsing (`ReleaseNotesDigest`) and localized channel controls in Settings.
- Added upfront release preflight guards (`scripts/release.sh --check-only`), strict SemVer and monotonic build enforcement (`scripts/bump_version.py`), and symmetric GitHub `prerelease` flag filtering in `UpdateFeed`.
- Documented the native update channel architecture (ADR 0004) and versioning policy with release guards (ADR 0005), and synchronized repository documentation (`AGENTS.md`, `README.md`, `docs/architecture.md`, and `docs/roadmap.md`).

### 简体中文

#### 新功能
- 新增零第三方依赖的原生内建更新通道（`Stable`、`Preview`、`Beta`），三档累加通道共享单一正式 Bundle ID（`dev.tivano.Markode`），切换通道或升级时持续保留 macOS 屏幕录制 TCC 权限与本地暂存托盘数据。
- 新增多源更新检查机制：`Stable` 通道优先读取冗余静态 `updates.json` 镜像（`elijah.ac.cn`、`gh-pages`、`raw.githubusercontent.com`）并以 GitHub Releases API 回退，`Preview` / `Beta` 通道通过 GitHub Releases API 按累加规则筛选预发布版本。
- 新增 fail-closed 更新安装安全链，依次完成 SHA-256 摘要校验、`SecStaticCode` 签名验证、`spctl` 公证评估与原子应用包替换，任一步骤失败即安全中止。
- 新增多通道公证 DMG 构建与发布脚本矩阵（`bump_version.py`、`build_changelog.py`、`release.sh`、`publish_release.sh`、`make_update_feed.py`、`publish_update_feed.py`、`test_versioning.py`），支持 `Stable`、`Preview`、`Beta` 分发。

#### 优化改进
- 在 `Info.plist` 中新增 `MarkodeReleaseVersion` 键，配合数值型 `CFBundleShortVersionString` 与 `CFBundleVersion` 精确比较预发布版本顺序。
- 新增双语更新说明摘要解析（`ReleaseNotesDigest`）以及设置页内的更新通道与状态展示。
- 新增前置发布守卫（`scripts/release.sh --check-only`）、严格三段式 SemVer 与单调构建号工具（`scripts/bump_version.py`），并在 `UpdateFeed` 中对称校验 GitHub `prerelease` 标记。
- 新增 ADR 0004（原生更新通道架构与隐私不变性）与 ADR 0005（版本号规范与发布守卫），并同步更新仓库文档（`AGENTS.md`、`README.md`、`docs/architecture.md`、`docs/roadmap.md`）。

## [0.1.0] - 2026-12-06

### English

#### New features
- Added freeze-frame single-display capture (`ScreenCaptureKit`), front-to-back window metadata (`CGWindowList`), and background on-device Vision OCR (`zh-Hans` and `en`).
- Added a full-screen annotation overlay triggered via global shortcut (`⌃⌥M`), menu-bar status item, or optional floating button, paired with a standalone main window and Dock icon.
- Added a persistent local staging tray (`FragmentStore`) and bundle exporter (`DeliveryPlan`, `PromptComposer`, `BundleExporter`) producing numbered red-box overviews, clean close-up crops, and automatic contact sheets (`sheet-<s>.png`) to respect attachment budgets.
- Added the `MarkodeCore` Tivano Local Control v1 (`AF_UNIX`) client for `draftAppend` with edition auto-discovery and automatic clipboard fallback.

#### Refinements
- Adopted the bicolor ink-porcelain swallow macOS app icon with layered letter slips and vermilion seal (ADR 0003).
- Split full metadata into `annotations.md` for concise composer drafts, decoupled box staging from OCR latency, and added configurable auto-discard retention with one-click exported bundle cleanup.
- Standardized hardened `Developer ID Application` signing (`dev.tivano.Markode`, team `5WF7HRPLRX`) and local Release installation (`scripts/package_local.sh`) to preserve Screen Recording permissions across rebuilds.

### 简体中文

#### 新功能
- 实现单屏冻结截屏（`ScreenCaptureKit`）、按前后层级记录窗口元信息（`CGWindowList`）以及后台本地 Vision OCR（支持简体中文与英文）。
- 实现全屏标注遮罩层，支持全局快捷键（`⌃⌥M`）、菜单栏图标与可选悬浮按钮入口，并提供带 Dock 图标的独立主窗口。
- 实现本地持久化暂存托盘（`FragmentStore`）与投递包导出（`DeliveryPlan`、`PromptComposer`、`BundleExporter`），支持带编号红框总览图、干净局部裁图以及超出附件预算时的自动拼图（`sheet-<s>.png`）。
- 实现 `MarkodeCore` 侧的 Tivano Local Control v1（`AF_UNIX`）`draftAppend` 客户端，支持多版本自动探测与剪贴板自动回退。

#### 优化改进
- 采用双色墨瓷燕子与叠层信笺朱印 macOS 应用图标（ADR 0003）。
- 将完整上下文拆入 `annotations.md` 以精简输入框草稿、解除标框保存对 OCR 的阻塞，并新增可配置自动清理保留期与一键清空导出包功能。
- 统一采用 Hardened Runtime 的 `Developer ID Application` 签名（`dev.tivano.Markode`，团队 `5WF7HRPLRX`）及本机 Release 打包脚本（`scripts/package_local.sh`），避免重复构建反复触发屏幕录制权限弹窗。

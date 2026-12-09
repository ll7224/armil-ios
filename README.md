# Armil

**Native iOS remote cockpit for coding agents running on your home Mac.**  
**专为运行在本地 Mac 上的编程 Agent 打造的原生 iOS 远程驾驶舱。**

[English](#english) · [简体中文](#简体中文)

`iOS 17+` · `Swift 6 (Strict Concurrency)` · `SwiftUI` · `Protocol v1` · `MIT License`

---

<a id="english"></a>

## English

Armil (`/ˈɑːr.mɪl/`, from Latin *armilla* — the interlocking rings of an armillary sphere) is an open-source, native **SwiftUI (iOS 17+)** companion app for monitoring, approving, reviewing, and steering local CLI coding sessions (**Claude Code**, **Codex**, **Antigravity `agy`**) hosted on your Mac over a private **Tailscale** network.

### Highlights

- **Direct Private P2P Connection**: Talks directly to your Mac Core over Tailscale Serve HTTPS (`https://<mac>.ts.net`) using HTTP JSON + Server-Sent Events (SSE) — no third-party cloud relay holding your prompts, code, or diffs.
- **Focus Stack & Expanded Action Queue**: Review one actionable item at a time in Focus Mode or scan all items in Expanded List Mode with status filters (`Approval`, `Question`, `Review`), center-origin bidirectional `ConfirmRail` with Taptic mechanical detent, and strict `canAccept` / `worktree` / `goal` guards.
- **Mac-Aligned Live Chat & Interleaved Timeline**: Renders each round chronologically — compact collapsible action summaries (`Read files, ran commands ›`) interleaved with inline Markdown commentary and final replies. Includes native GFM Markdown (tables, code blocks with copy, sanitized `file://` links), inline image/file attachments with zoomable lightbox, message copy & quote-reply, debounced persistent drafts, `/` slash command drawer, customizable quick replies, native speech-to-text dictation, and permanently separated **Send** vs. two-step **Interrupt** controls.
- **Model, Effort, Agent Handoff & Multi-Agent Collaboration**: Searchable provider-grouped model picker with pinning & recents, automatic reasoning effort adaptation, live or queued Agent handoff (`requestSwitch`), and full multi-agent collaboration controls (toggle, strategy `auto / verify / dual_review`, active subtasks, pause/resume reflow, limit extension, and child approval handling).
- **Vertical Unified Diff & Worktree Apply**: Single-column mobile-friendly unified diff viewer with cumulative & per-round scope switching, line wrap, changes-only filter, tap-line-to-quote into chat, file switcher, and guarded Worktree Apply to Local.
- **Cellular & Network-Switch Resilience**: Built-in `NWPathMonitor` detects Wi-Fi ↔ Cellular ↔ VPN transitions, resets stale `URLSession` / SSE pools automatically, falls back gracefully to cached snapshots when `/health` + `/whoami` pass on slow cellular DERP relays, and includes a one-tap **3-step Connection Diagnostics** probe (`/health` → `/whoami` → `/cockpit?limit=1`) with exact `URLError` codes and latency.
- **Per-Device Security & Privacy**: 2-minute one-time QR / manual pairing into hardware-backed iOS Keychain (`mobile:<deviceId>`), instant wipe on `401 DEVICE_TOKEN_REVOKED`, strict `EndpointValidator`, Mac `caffeinate` Keep-Awake toggle, local notifications + badge, redacted Push Relay (`ntfy / Bark / APNs Relay`), and instant runtime **English / 简体中文** language switching.
- **Engineered for Speed & Craft**: Strictly adheres to [DESIGN.md](./DESIGN.md) (90/10 monochrome + single `#1F5FAE` accent, 4pt grid, bundled `Geist` / `Geist Mono`, zero gradients/shadows, full Dark Mode & Reduce Motion) with Taptic haptics, `O(1)` precomputed session indices, `Equatable` turn rows, cached Markdown/date formatting, and off-main-thread `ImageIO` thumbnail downsampling.

### Architecture

```text
┌──────────────────────────────┐   Tailscale Serve HTTPS (P2P TLS)   ┌───────────────────────────────┐
│   Armil (iOS 17+ / Swift 6)  │ ◄─────────────────────────────────► │   Home Mac Core (127.0.0.1)   │
│   SwiftUI · Keychain · SSE   │   HTTP JSON + SSE (/api/v1/*)       │   Claude · Codex · agy CLI    │
│   NWPathMonitor · Local Cache│                                     │   Per-Device Auth · Push Relay│
└──────────────────────────────┘                                     └───────────────────────────────┘
```

### Quick Start (`$0` Free Personal Signing)

#### Prerequisites
- macOS with **Xcode 16+** and an iOS 17+ iPhone
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- **Tailscale** active on both your Mac and iPhone, with a compatible Mac Core backend implementing [docs/PROTOCOL.md](./docs/PROTOCOL.md)

#### 1. Configure Local Signing (Gitignored)
```bash
cp LocalSigning.xcconfig.example LocalSigning.xcconfig
```
Edit `LocalSigning.xcconfig` with your Apple ID `DEVELOPMENT_TEAM` and a unique `ARMIL_BUNDLE_ID_SUFFIX` (set `ARMIL_SIGNING_TIER = free` for 7-day personal signing reminders, or `paid` for an Apple Developer Program account).

#### 2. Generate, Build & Install on iPhone
```bash
# One-command build, install, and launch on your connected iPhone
./scripts/build-device.sh

# Or generate the Xcode project and open in Xcode
xcodegen generate && open Armil.xcodeproj
```

#### 3. Pair & Go
1. Start your Mac Core backend over Tailscale Serve (`https://<your-mac>.ts.net`).
2. Generate a 2-minute one-time pairing QR code or pairing code on your Mac.
3. Open **Armil** on iPhone and scan the QR code (or tap **Pair Manually**).

### Running Tests

Core networking, protocol decoding, Markdown parsing, timeline grouping, caching, and state-machine policies run natively via Swift Package Manager:

```bash
swift test
```

### Project Layout

```text
Armil/
├── App/                  # ArmilApp, AppState (O(1) indices, SSE, NWPathMonitor), notifications
├── Core/
│   ├── DesignSystem/     # ColorTokens, Typography, ConfirmRail, ArmilMarkdownView, ArmilFeedback
│   ├── Domain/           # ArmilDomain, ArmilMarkdownParser, TurnTimelineBuilder, caches & stores
│   ├── Networking/       # APIClient, SSEClient, EndpointValidator, NetworkPathMonitor, ProtocolModels
│   └── Security/         # Hardware-backed KeychainStore
├── Features/
│   ├── Launch/           # ColdLaunchView, FirstRunPairingView, QRScannerView, ManualPairView
│   ├── Queue/            # FocusStackQueueView, ApprovalCard, QuestionCard, ReviewCard, ArchiveSessionsView
│   ├── Chat/             # LiveChatView, FoldableTurnRow, ComposerBar, ModelAgentSheet, ControlsSheet
│   ├── Diff/             # VerticalDiffView, FilePickerSheet, WorktreeApplyConfirm
│   ├── Host/             # HostStatusView (Keep-Awake, Language, Diagnostics), PushRelayPrivacySheet
│   └── NewTask/          # NewTaskSheet (Project, Workspace, Model Picker, Effort, Goal Mode)
ArmilTests/               # 42 Swift unit tests + on-device render verification tests
docs/                     # SPEC.md & PROTOCOL.md (protocolVersion: 1)
assets/icons/             # Four-Level Keystone Joint SVG & App Icon source assets
scripts/build-device.sh   # Automated XcodeGen + signed iPhone build/install/launch script
```

### Documentation

- [docs/SPEC.md](./docs/SPEC.md) — Product architecture, security invariants, and engineering slices (`M-IOS-01` ~ `M-IOS-07`)
- [DESIGN.md](./DESIGN.md) — Visual design system, tokens, typography, motion, and Four-Level Keystone Joint iconography
- [docs/PROTOCOL.md](./docs/PROTOCOL.md) — Companion HTTP JSON + SSE Protocol Contract (`protocolVersion: 1`)
- [assets/icons/](./assets/icons/) — Keystone Joint SVG & Apple Touch Icon assets

---

<a id="简体中文"></a>

## 简体中文

Armil（发音 `/ˈɑːr.mɪl/`，源自拉丁语 *armilla*——浑天仪的咬合环）是一款开源的原生 **SwiftUI（iOS 17+）** 移动端远程驾驶舱，用于通过私有 **Tailscale** 网络在手机上实时查看、审批、验收并操控运行在本地 Mac 上的编程 Agent 会话（支持 **Claude Code**、**Codex**、**Antigravity `agy`**）。

### 核心特性

- **私有直连，代码不出境**：通过 Tailscale Serve HTTPS（`https://<mac>.ts.net`）直连本地 Mac Core（HTTP JSON + SSE 实时流），无任何第三方云端中转保存你的代码、提示词或 Diff。
- **双模式待办队列（聚焦卡片 / 展开列表）**：支持单卡专注处理的「聚焦模式」与多条快速扫读的「展开列表模式」，内置状态筛选（`待审批 / 待回答 / 待验收`）、居中双向滑动确认轨 `ConfirmRail`（跨阈值触发机械刻度震动反馈），以及与 Mac 端一致的 `canAccept` / `Worktree` / `Goal` 安全守卫。
- **与 Mac 端一致的穿插式对话流**：严格按时间线穿插展示轻量折叠执行摘要（如 `读取了文件、运行了命令 ›`）与内联 Markdown 过程文字及最终回复；内置原生 GFM Markdown 渲染（标题、列表、引用、斑马纹表格、带一键复制的代码块）、内联图片/文件附件与缩放灯箱、整段复制/引用回复、防抖草稿持久化、`/` 斜杠命令抽屉、自定义快捷回复、系统原声语音听写，以及与「发送」永久物理分离的二次确认「打断」按钮。
- **模型选择、引擎交接与多 Agent 协作**：提供支持搜索、按提供商分组、置顶收藏与最近使用的模型选择器，自动适配思考强度（Effort）；支持跨引擎会话交接（`requestSwitch` 及取消排队交接）与完整多 Agent 协作控制（开关、策略切换 `auto / verify / dual_review`、子任务状态查看、暂停/恢复自动回流、追加额度、子任务审批）。
- **移动端单列 Diff 与 Worktree 应用**：支持累计/按轮次切换统一 Diff、自动折行、仅看改动、点选代码行引用回对话追问、文件切换器，以及带二次确认的 Worktree 应用到本地。
- **蜂窝切网韧性与一键连接诊断**：内置 `NWPathMonitor` 实时监听 Wi-Fi ↔ 蜂窝网络 ↔ VPN 切换并自动重置陈旧连接池；冷启动支持轻量化拉取与缓存平滑降级；离线页与「主机状态」内置一键 **三步逐接口连接诊断**（`/health` → `/whoami` → `/cockpit?limit=1`），直接呈现精确 `URLError` 错误码与毫秒耗时。
- **设备级安全与双语支持**：通过 2 分钟一次性二维码或手动配对码换取独立可吊销的设备令牌并存入硬件级 iOS 钥匙串（`mobile:<deviceId>`），收到 `401` 吊销立即清空本地数据；内置严格 `EndpointValidator`、Mac `caffeinate` 保持唤醒开关、本机通知与角标、脱敏推送中继（`ntfy / Bark / APNs Relay`），以及运行期即时切换 **简体中文 / English**。
- **极致性能与设计工艺**：严格遵循 [DESIGN.md](./DESIGN.md)（90/10 黑白灰秩序 + 单一强调蓝 `#1F5FAE`、4pt 网格、内置 `Geist` / `Geist Mono`、零渐变零阴影、完整深色模式与减弱动态效果），结合 Taptic 触感引擎、$O(1)$ 预计算会话索引、`Equatable` 轮次防重绘、Markdown/日期缓存及后台 `ImageIO` 缩略图降采样。

### 系统架构

```text
┌──────────────────────────────┐   Tailscale Serve HTTPS (P2P TLS)   ┌───────────────────────────────┐
│   Armil (iOS 17+ / Swift 6)  │ ◄─────────────────────────────────► │   本地 Mac Core (127.0.0.1)    │
│   SwiftUI · 钥匙串 · SSE 流   │   HTTP JSON + SSE (/api/v1/*)       │   Claude · Codex · agy CLI    │
│   NWPathMonitor · 本地缓存    │                                     │   单设备鉴权 · 脱敏推送中继     │
└──────────────────────────────┘                                     └───────────────────────────────┘
```

### 快速开始（`$0` 免费个人 Apple ID 签名）

#### 环境准备
- 安装 **Xcode 16+** 的 macOS 与一台 iOS 17+ 的 iPhone
- 安装 [XcodeGen](https://github.com/yonaskolb/XcodeGen)：`brew install xcodegen`
- Mac 与 iPhone 均登录同一 **Tailscale** 网络，且 Mac 端已启动兼容 [docs/PROTOCOL.md](./docs/PROTOCOL.md) 的后端服务

#### 1. 配置本地签名文件（已加入 `.gitignore`）
```bash
cp LocalSigning.xcconfig.example LocalSigning.xcconfig
```
在 `LocalSigning.xcconfig` 中填入你的 Apple ID `DEVELOPMENT_TEAM` 和唯一的 `ARMIL_BUNDLE_ID_SUFFIX`（免费个人账号保持 `ARMIL_SIGNING_TIER = free` 以启用 7 天到期重签提醒；付费开发者账号可改为 `paid`）。

#### 2. 生成工程并安装到真机
```bash
# 一键生成 Xcode 工程、签名编译并安装拉起到已连接的 iPhone
./scripts/build-device.sh

# 或手动生成并用 Xcode 打开
xcodegen generate && open Armil.xcodeproj
```

#### 3. 配对使用
1. 在 Mac 上通过 Tailscale Serve 暴露后端（`https://<your-mac>.ts.net`）。
2. 在 Mac 端生成 2 分钟有效的一次性配对二维码或配对码。
3. 在 iPhone 打开 **Armil** 扫码配对（或点击「手动配对」输入地址与配对码）。

### 运行单元测试

核心网络层、协议解码、Markdown 解析、时间线分组、本地缓存与状态机守卫均通过 Swift Package Manager 覆盖单元测试：

```bash
swift test
```

### 目录结构

```text
Armil/
├── App/                  # ArmilApp、AppState（O(1) 索引 / SSE / NWPathMonitor）、本地通知
├── Core/
│   ├── DesignSystem/     # 颜色/字体 Token、ConfirmRail、ArmilMarkdownView、触感与图片缓存
│   ├── Domain/           # 状态机守卫、Markdown 解析器、时间线分组、缓存与本地存储
│   ├── Networking/       # APIClient、SSEClient、EndpointValidator、NetworkPathMonitor、协议模型
│   └── Security/         # 硬件级 KeychainStore
├── Features/
│   ├── Launch/           # 冷启动页、首次配对、扫码与手动配对
│   ├── Queue/            # 聚焦/展开待办队列、审批卡、提问卡、验收卡、历史归档
│   ├── Chat/             # 实时对话流、穿插式轮次视图、输入栏、模型与控制抽屉
│   ├── Diff/             # 统一 Diff 阅读器、文件切换器、Worktree 应用确认
│   ├── Host/             # 主机状态（唤醒控制、语言切换、三步诊断）、推送隐私设置
│   └── NewTask/          # 新建任务表单（项目、工作区、模型选择、思考强度、Goal 模式）
ArmilTests/               # 42 项 Swift 单元测试 + 真机渲染验证测试
docs/                     # SPEC.md 与 PROTOCOL.md（protocolVersion: 1）
assets/icons/             # 四级榫卯 Keystone Joint SVG 与应用图标资源
scripts/build-device.sh   # XcodeGen + 真机签名构建与安装脚本
```

### 项目文档

- [docs/SPEC.md](./docs/SPEC.md) — 完整产品架构、安全不变量与纵向工程切片（`M-IOS-01` ~ `M-IOS-07`）
- [DESIGN.md](./DESIGN.md) — 视觉设计系统、Token、排版、动效与四级榫卯图标规范
- [docs/PROTOCOL.md](./docs/PROTOCOL.md) — 配套 Mac Core 的 HTTP JSON + SSE 协议契约（`protocolVersion: 1`）
- [assets/icons/](./assets/icons/) — Keystone Joint SVG 与图标源文件

---

## License

Released under the [MIT License](./LICENSE).

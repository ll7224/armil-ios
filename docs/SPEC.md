# Armil iOS Product & Engineering Specification (`M-IOS-01` ~ `M-IOS-07`)

- **Repository**: `/Users/Apple/code/armil` (Standalone open-source SwiftUI app, MIT License)
- **Target Platform**: iOS 17.0+ (iPhone portrait-first; Swift 5.10+ / Swift 6 strict concurrency ready)
- **Protocol Contract**: [docs/PROTOCOL.md](./PROTOCOL.md) (`protocolVersion: 1`)
- **Visual System**: [DESIGN.md](../DESIGN.md)
- **Status**: Specification finalized — ready for vertical-slice implementation

---

## 1. Architecture & Engineering Baseline

### 1.1 Project Generation & Zero-Cost Personal Signing (`$0`)
- **XcodeGen (`project.yml`)**: Single source of truth for the Xcode project (`Armil.xcodeproj` is gitignored and regenerated deterministically via `xcodegen generate`).
- **Personal Apple ID Self-Signing**:
  - `LocalSigning.xcconfig` (gitignored; template checked in as `LocalSigning.xcconfig.example`) holds `DEVELOPMENT_TEAM` and unique `PRODUCT_BUNDLE_IDENTIFIER` suffix so any contributor can build onto their own iPhone with a free Apple ID (`$0`).
  - App records build timestamp into `Info.plist` (`ArmilBuildTimestamp`) during build phase to power the in-app **7-day free-signing expiry banner** (shows when ≤ 2 days remain on personal provisioning profiles, hidden on paid/TestFlight builds).
- **Minimal Dependencies**: Zero heavy third-party frameworks. Native `SwiftUI`, `Observation`, `URLSession` (HTTP JSON + SSE `URLSession.bytes`), `Security` (iOS Keychain), `AVFoundation` (QR camera scanner), `UserNotifications` (deep-link handling).

### 1.2 Module Layout (Planned)
```text
Armil/
├── App/                 # ArmilApp, AppState, DeepLinkRouter, LaunchCoordinator
├── Core/
│   ├── Networking/      # APIClient, SSEClient, EndpointValidator, ProtocolModels
│   ├── Security/        # KeychainStore (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
│   └── DesignSystem/    # ColorTokens, Typography, Reicon, KeystoneMarkView, ConfirmRail
├── Features/
│   ├── Launch/          # ColdLaunchView, FirstRunPairingView, QRScannerView, ManualPairView
│   ├── Queue/           # FocusStackQueueView, ApprovalCard, QuestionCard, ReviewCard
│   ├── Chat/            # LiveChatView, FoldableTurnRow, ComposerBar, ModelAgentSheet, ControlsSheet
│   ├── Diff/            # VerticalDiffView, FilePickerSheet, WorktreeApplyConfirm
│   ├── NewTask/         # NewTaskSheet
│   └── Host/            # HostStatusView, PushRelayPrivacySheet
└── Resources/           # Bundled Geist/Geist Mono fonts, Localizable.xcstrings (EN + ZH), Assets.xcassets
ArmilTests/              # Unit & protocol mock tests (XCTest / Swift Testing)
```

### 1.3 Security & Networking Invariants
1. **Keychain Storage**: Device bearer token (`aos_dev_*`) is stored exclusively in iOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) — NEVER in `UserDefaults`, app group plists, logs, or crash breadcrumbs.
2. **Strict Endpoint Validation (`EndpointValidator`)**:
   - Accepts ONLY canonical `https://` origins OR loopback `http://127.0.0.1` / `http://localhost` / `http://[::1]` for local simulator debugging.
   - Explicitly supports Tailscale MagicDNS hostnames (`https://mac-studio.tail1234.ts.net`), Tailscale IPv4 (`https://100.x.y.z`), and **Tailscale IPv6 literals** (`https://[fd7a:115c:a1e0::1]`).
   - Rejects embedded credentials (`user:pass@`), non-empty paths, query strings, and fragments; persists normalized `origin` only.
3. **One-Time Code Hygiene**: Manual pairing code uses `SecureField`, disables autocorrect/autocapitalization, is held strictly in transient view memory, and is wiped on navigation back, backgrounding, or completion.
4. **Revocation Handling (`401`)**: Any `401` with `code: "DEVICE_TOKEN_REVOKED"` (or invalid token) immediately wipes Keychain credentials, closes active SSE streams, and routes cleanly to First-Run Pairing with a clear revocation banner.
5. **Honest Offline & 409 Conflict States**: Never fabricate optimistic `200` logs or silently drop writes. Offline state disables mutating controls and allows read-only browsing of the last cached snapshot; `409` displays inline conflict notice and triggers an immediate snapshot resync.

---

## 2. Vertical Implementation Slices (`M-IOS-01` ~ `M-IOS-07`)

### `M-IOS-01`: Cold Launch, Two-Step Handshake & First-Run Pairing
- **Cold Launch (Paired)**:
  - Static `UILaunchScreen` displays `96 × 96pt` Level Ⅲ Keystone centered at `(centerX, centerY)`.
  - SwiftUI `ColdLaunchView` mounts with pixel-identical icon center (`dx = 0, dy = 0`), triggers `420ms` Tenon-Drop animation (`0ms` under Reduce Motion), and executes two-step handshake:
    1. `GET /api/v1/health` → verifies TLS reachability, latency, and `protocolVersion >= 1`.
    2. `GET /api/v1/auth/whoami` + `GET /api/v1/cockpit?history=summary&limit=10` → verifies Keychain device token and preloads Focus Stack count.
  - **Routing**:
    - `200 OK` → displays `TLS P2P · <ms> · <N> pending` beat, then automatically transitions into Focus Stack Queue.
    - `401 Unauthorized` → wipes Keychain and routes to First-Run Pairing with revocation banner.
    - Unreachable / Timeout → stays on Launch screen showing `Mac offline · Reconnecting` with **Retry Connection** and **View Cached Queue** (offline read-only).
- **First-Run Pairing (Unpaired)**:
  - Single-screen layout with zero marketing carousel and zero taglines: Level Ⅳ Six-Bar Keystone (`72 × 72pt`) + `Armil` wordmark + 3 readiness rows (`Tailscale`, `Mac Core`, `Keychain`) + two full-width actions:
    - **Scan Mac QR Code**: `AVFoundation` scanner parses `{ v: 1, endpoint, code, expiresAt }` → `POST /api/v1/auth/pair` → Keychain save → authenticated `cockpit` load → Queue.
    - **Pair Manually**: `Host Endpoint` + `One-Time Pairing Code` (`SecureField`) → strict `EndpointValidator` → `POST /api/v1/auth/pair` → Keychain save → authenticated `cockpit` load → Queue.
  - Pairing-specific error banners for unreachable host (`503`), expired/used code (`409`), invalid code (`401`), and rate limit (`429`).

### `M-IOS-02`: Focus Stack Action Queue & Structured Questions
- **Focus Stack (`FocusStackQueueView`)**: One actionable session card at a time with subtle Z-depth stack edges dynamically reflecting remaining queue count (`N - 1`), swipe/button cycling, and direct entry to Sessions drawer, New Task, and Host Status.
- **Queue Coverage**:
  1. **Pending Tool Approval** (stop-red accent tag + command block + **Center-Origin Slide-to-Confirm Rail**: right = Approve, left = open inline Deny with optional rejection reason; rejecting keeps the session running).
  2. **Structured Multi-Question Card** (neutral surface — never warning red; multi-question step pager, single-select chips, custom text override taking precedence over selected chip, Skip action, Submit calling `POST /api/v1/stages/:stageId/approvals/:requestId?attempt=N` with `answers`).
  3. **Ready for Review** (file count & diff summary + jump to Vertical Diff + Accept rail guarded by `canAccept`).
  4. **Interrupted Session** (neutral tag + direct **Resume in Chat** entry; never offers Accept).
- **Real-Time Updates**: Global `GET /api/v1/events` SSE with `Last-Event-ID` reconnect and foreground resync.

### `M-IOS-03`: Live Chat Cockpit & Separated Controls
- **Foldable Turn Creases**: Older turns collapse into 1-line summary rows (`tap to expand` process steps & tool calls); latest turn and chronological unified event stream (user messages, agent replies, system receipts, errors) stay expanded with preserved scroll position during live updates.
- **Permanently Separated Send vs. Interrupt**:
  - Bottom multi-line composer + attachments (`POST /api/v1/attachments`) + `/` slash command picker + **Send** button (`POST /api/v1/stages/:stageId/input?attempt=N`). Send NEVER shares its slot with Interrupt.
  - While session is `running`, top header exposes an independent **Interrupt** button requiring inline 2-step confirmation before calling `POST /api/v1/stages/:stageId/interrupt?attempt=N`.
- **In-Chat Question Card**: Active structured questions also render inline above the composer; sending regular chat text does NOT clear a pending approval or question.
- **Accepted Read-Only Guard**: Accepted sessions lock the composer into a clean read-only receipt bar.

### `M-IOS-04`: Model, Effort, Agent Handoff & Session Controls Sheets
- **Model / Effort / Agent Sheet** (tapped from Chat header pill):
  - Displays all models supported by the current Agent; per-model effort options dynamically update using `adaptEffortForModel` logic on switch (`POST /model` & `POST /effort`).
  - **Agent Handoff** (`local-claude` / `local-codex` / `local-agy`): enforces Core gates (blocks when pending approval/question, active Goal, accepted, or handoff already queued; queues gracefully when running with **Cancel Handoff** via `DELETE /switch`; preserves permission mode).
- **Session Controls Sheet**:
  - **Permission Mode**: strictly Core's 3 modes — `default` / `auto` / `bypassPermissions` (switching to `bypassPermissions` requires inline 2-step confirmation).
  - **Account Switch**: `POST /api/v1/cockpit/sessions/:stageId/switch-account`.
  - **Goal Mode**: per-session independent live 1s timer, mandatory `objective` when enabling, Codex pause/resume support, inline 2-step interrupt confirm when clearing a running `agy` Goal (`confirmInterrupt=true`).
  - **Collaboration Toggle**: `PATCH /api/v1/stages/:stageId/collaboration`.
  - **Secondary Interrupt**: inside Controls sheet when running, also gated by inline 2-step confirmation.

### `M-IOS-05`: Vertical Unified Diff, `canAccept` Guard & Worktree Apply
- **Vertical Unified Diff**: Single-column mobile-readable hunks (`Geist Mono 14pt`, subtle accent/neutral diff markers), file switcher sheet (`GET /api/v1/stages/:stageId/diffs?attempt=N`).
- **Strict `canAccept` Guard**: Mirrors Core (`ready_review` only; blocked when pending approval/question, running, interrupted, or active Goal — displays exact block reason instead of rail).
- **Accept / Follow-up Rail**: Right slide accepts (`POST /accept?attempt=N`, transitions to read-only); left slide jumps back to Chat pre-filling file context (`Regarding <file>: `).
- **Worktree vs. Local Guard**: `Local` sessions never show `HEAD..worktree` or Apply; `Worktree` sessions expose **Apply to Local** (`POST /api/v1/cockpit/sessions/:workItemId/worktree/apply`) only when non-running, with inline 2-step confirm and single-use receipt.

### `M-IOS-06`: New Task Dispatch & Resilience States
- **New Task Sheet**: Select local project + Agent + full model list for that Agent + Workspace (`Local` default vs. `Worktree`, auto-locking non-Git projects to `Local`) + `auto` default permission mode + optional Goal toggle → `POST /api/v1/work-items` (`template: "session"`).
- **Offline / 409 Conflict**: Persistent top alert banner with **Retry / Sync** action, automatic exponential backoff SSE reconnect on app foreground (`scenePhase == .active`), and honest read-only fallback.

### `M-IOS-07`: Host Status, Push Relay Controls & Lock-Screen Deep Links
- **Host Status Screen**: Displays normalized `host.endpoint`, TLS P2P latency, AC power + `caffeinate -i -s` toggle (`GET/PATCH /api/v1/host/keep-awake`), Push Relay summary & Redacted/Full Preview toggle (disabling redaction requires 2-step confirmation sending `confirmFullPreview: true`), **Unpair This Device** (`DELETE /api/v1/auth/devices/me` + Keychain wipe), and **7-day Free Signing** countdown & re-sign reminder.
- **Deep Link Routing (`armil://`)**: Handles `armil://session/<workItemId>?event=<kind>` from redacted Push Relay notifications to land directly on the corresponding Queue card or Chat session after verifying Keychain auth.

---

## 3. Verification & Quality Gates (Per Slice)

1. **Automated Unit Tests (`ArmilTests`)**:
   - `EndpointValidator` (HTTPS, Tailscale IPv4/IPv6 `[fd7a::1]`, loopback, rejecting userinfo/path/query/hash/non-local HTTP).
   - `ProtocolModels` decoding against recorded real Core JSON fixtures (including `401 DEVICE_TOKEN_REVOKED`, `409`, `429`).
   - State machines: Cold Launch two-step handshake & 401 wipe, `canAccept` gating, `requestSwitch` gating, `adaptEffortForModel`, and center-origin rail threshold logic.
2. **Real-Device & Simulator Verification**:
   - Build via `xcodegen generate && xcodebuild` targeting iOS 17+ Simulator + personal Apple ID physical iPhone.
   - Visual verification in Light & Dark modes, EN & ZH locales, Dynamic Type, and Reduce Motion ON/OFF — checking `0pt` launch-to-SwiftUI icon shift, `≥ 44pt` touch targets, `36pt` bottom clearance, and zero text truncation.
   - Live E2E against Mac Core over Tailscale Serve: QR pair → live chat → model switch → approve tool → review diff → accept → revoke from Mac desktop → confirm immediate `401` wipe on iPhone.

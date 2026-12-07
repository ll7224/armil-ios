# Armil

**Native iOS remote cockpit for coding agents running on your home Mac.**

Armil (`/ˈɑːr.mɪl/`, from Latin *armilla* — the interlocking rings of an armillary sphere) is an open-source, native **SwiftUI (iOS 17+)** companion app for controlling local CLI coding sessions (Claude Code, Codex, Antigravity `agy`) hosted on your Mac over a private **Tailscale** network.

---

## Why Armil

- **Direct Private Connection**: Connects straight to your Mac Core over Tailscale Serve HTTPS (`https://<mac>.ts.net`) — no third-party cloud relay holding your code or prompts.
- **Zero-Cost Personal Signing (`$0`)**: Generated cleanly via **XcodeGen (`project.yml`)** with a personal Apple ID self-signing workflow and a built-in 7-day re-sign reminder banner.
- **Focus Stack Mobile UX**: One actionable item at a time — center-origin bidirectional slide-to-confirm rails for tool approvals and diff acceptance, neutral structured question cards, foldable turn history, live model/effort/agent handoff, and permanently separated Send vs. two-step Interrupt controls.
- **Per-Device Security**: Pairs via a 2-minute one-time QR/manual code into a revocable per-device iOS Keychain token (`mobile:<deviceId>`), with redacted Push Relay notifications (`ntfy / Bark / APNs Relay`) and 60-second desktop-active suppression.

---

## Architecture

```text
┌─────────────────────────┐   Tailscale Serve HTTPS (P2P TLS)   ┌───────────────────────────────┐
│   Armil (iOS 17+)       │ ◄─────────────────────────────────► │   Home Mac Core (127.0.0.1)   │
│   SwiftUI + Keychain    │   HTTP JSON + SSE (/api/v1/*)       │   Claude · Codex · agy CLI    │
│   Focus Stack Cockpit   │                                     │   Per-Device Auth + Push Relay│
└─────────────────────────┘                                     └───────────────────────────────┘
```

---

## Project Documents

> **Current Stage**: Specification & Design Assets finalized. SwiftUI implementation begins next in vertical slices (`M-IOS-01` → `M-IOS-07`).

- [docs/SPEC.md](./docs/SPEC.md) — Complete iOS product architecture, security model, and vertical engineering slices (`M-IOS-01` ~ `M-IOS-07`)
- [DESIGN.md](./DESIGN.md) — Visual design system, tokens, typography, motion, and Four-Level Keystone Joint icon specification
- [docs/PROTOCOL.md](./docs/PROTOCOL.md) — Frozen HTTP/SSE Protocol Contract (`protocolVersion: 1`) for compatible Mac Core backends
- [assets/icons/](./assets/icons/) — Four-Level Keystone Joint SVG & Apple Touch Icon source assets

---

## License

Released under the [MIT License](./LICENSE).

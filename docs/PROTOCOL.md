# Armil Companion Protocol Contract (`protocolVersion: 1`)

This document specifies the HTTP JSON + Server-Sent Events (SSE) contract consumed by **Armil (iOS)**. Any compatible Mac Core backend implementing these endpoints works seamlessly with Armil over Tailscale Serve HTTPS (`https://<host>.ts.net`).

---

## 1. Transport, Auth & Error Envelope

- **Transport**: HTTPS (Tailscale Serve TLS P2P in production; `http://127.0.0.1` / `http://localhost` / `http://[::1]` for local simulator development).
- **Authentication**: `Authorization: Bearer <token>` header using a per-device token (`aos_dev_<base64url>`). Never sent in query strings or cookies.
- **Audit Actor**: Backend attributes all actions performed with a device token to `mobile:<deviceId>`.
- **Error Envelope**:
  ```json
  {
    "error": "Human-readable message",
    "code": "OPTIONAL_MACHINE_CODE"
  }
  ```
- **Standard Status Codes**:
  - `200 OK` / `201 Created` / `202 Accepted`
  - `400 Bad Request` — validation error
  - `401 Unauthorized` — missing, invalid, or revoked token (`code: "DEVICE_TOKEN_REVOKED"` wipes Keychain on client)
  - `403 Forbidden` — desktop-only administrative endpoint (e.g. factory gates, provider secrets, pairing challenge creation)
  - `409 Conflict` — stale `attempt`, expired/used pairing code (`PAIRING_CODE_EXPIRED` / `PAIRING_CODE_USED`), or state gate violation (`canAccept`, active goal, pending approval)
  - `429 Too Many Requests` — pairing brute-force rate limit exceeded

---

## 2. Pairing & Session Handshake

### `GET /api/v1/health` *(Unauthenticated)*
Used by Cold Launch Step 1 to verify reachability and measure TLS P2P latency.
```json
{
  "ok": true,
  "protocolVersion": 1,
  "capabilities": {
    "mobilePairing": true,
    "keepAwake": true,
    "pushRelay": true
  }
}
```

### `POST /api/v1/auth/pair` *(Unauthenticated, Rate-Limited)*
Exchanges a 2-minute one-time pairing code (scanned from Mac Desktop QR payload `{ v: 1, endpoint, code, expiresAt }` or typed manually) for an independently revocable per-device token.
- **Request**:
  ```json
  {
    "code": "K7M4-9X2Q",
    "deviceName": "iPhone 16 Pro",
    "platform": "ios",
    "appVersion": "0.1.0"
  }
  ```
- **Response (`201 Created`)**:
  ```json
  {
    "deviceId": "dev_8f3a1c2b",
    "deviceName": "iPhone 16 Pro",
    "actor": "mobile:dev_8f3a1c2b",
    "token": "aos_dev_...",
    "protocolVersion": 1
  }
  ```

### `GET /api/v1/auth/whoami` *(Authenticated)*
Used by Cold Launch Step 2 to verify the Keychain token is still active.
```json
{
  "kind": "device",
  "actor": "mobile:dev_8f3a1c2b",
  "deviceId": "dev_8f3a1c2b",
  "deviceName": "iPhone 16 Pro",
  "hostName": "mac-studio",
  "protocolVersion": 1
}
```

### `DELETE /api/v1/auth/devices/me` *(Authenticated Device)*
Revokes the calling device's own token immediately when user taps **Unpair This Device**.

---

## 3. Cockpit Snapshot, Streaming & History

| Method & Path | Purpose |
|---|---|
| `GET /api/v1/cockpit?history=summary&limit=10` | Full cockpit snapshot: local projects, available agents/engines/models, and session items (last `limit` rounds per session) |
| `GET /api/v1/cockpit/sessions/:id` | Latest single-session snapshot (`:id` accepts either `workItemId` or `stageId`) |
| `GET /api/v1/cockpit/sessions/:id/stream` | SSE stream for a single active session (`:id` accepts either `workItemId` or `stageId`) |
| `GET /api/v1/events` | Global SSE event stream (`Last-Event-ID` header supported for resume) |
| `GET /api/v1/stages/:stageId/session-history?attempt=N&beforeRound=M` | Paginate earlier turns for foldable history creases (`attempt` recommended for optimistic concurrency; defaults to latest attempt if omitted) |
| `GET /api/v1/cockpit/slash-catalog` | Available `/` slash commands per engine |

---

## 4. Session Control, Chat, Approvals & Diffs

All stage mutation requests require `?attempt=<stage.attempts>` for optimistic concurrency control (`409` on mismatch).

| Method & Path | Payload / Semantics |
|---|---|
| `POST /api/v1/work-items` | Create local cockpit session (`template: "session"`, `projectId`, `workspaceMode: "local" \| "worktree"`, `agents: { develop }`, `model`, `effort`, `permissionMode`, `goalMode`, `body`) |
| `POST /api/v1/stages/:stageId/input?attempt=N` | Append chat message (`body`, optional `attachments: string[]`); does NOT dismiss pending approvals or questions |
| `POST /api/v1/stages/:stageId/command?attempt=N` | Invoke slash command (`name`, `args`) |
| `POST /api/v1/stages/:stageId/interrupt?attempt=N` | Interrupt active turn (`202`) |
| `POST /api/v1/attachments` | Upload raw attachment bytes with URI-encoded `X-Attachment-Name` header |
| `GET /api/v1/attachments/:id` | Download attachment with Bearer auth |
| `POST /api/v1/stages/:stageId/approvals/:requestId?attempt=N` | Tool approval (`decision: "allow" \| "deny"`, optional `message`) OR structured question response (`decision: "allow"`, `answers`) |
| `POST /api/v1/stages/:stageId/model?attempt=N` | Switch model (`model`, optional adapted `effort`) |
| `POST /api/v1/stages/:stageId/effort?attempt=N` | Switch reasoning effort (`effort`) |
| `POST /api/v1/stages/:stageId/switch?attempt=N` | Request Agent handoff (`requestId`, `agentId`, optional `note`); queues if running, preserves permission mode |
| `DELETE /api/v1/stages/:stageId/switch?attempt=N` | Cancel queued Agent handoff |
| `POST /api/v1/stages/:stageId/permission-mode?attempt=N` | Set `mode`: `"default" \| "auto" \| "bypassPermissions"` |
| `POST /api/v1/cockpit/sessions/:stageId/switch-account` | Switch active engine account for session |
| `POST /api/v1/stages/:stageId/goal?attempt=N` | Start Goal Mode (`objective`, optional Codex `tokenBudget`) |
| `POST /api/v1/stages/:stageId/goal/pause?attempt=N` | Pause Codex Goal Mode |
| `POST /api/v1/stages/:stageId/goal/resume?attempt=N` | Resume Codex Goal Mode |
| `DELETE /api/v1/stages/:stageId/goal?attempt=N` | Clear Goal Mode (pass `&confirmInterrupt=true` for running `agy` sessions) |
| `PATCH /api/v1/stages/:stageId/collaboration` | Toggle multi-agent verification mode |
| `GET /api/v1/stages/:stageId/diffs?attempt=N` | Read per-round and cumulative unified diffs |
| `POST /api/v1/stages/:stageId/accept?attempt=N` | Accept completed session (requires `canAccept == true`; transitions to read-only) |
| `POST /api/v1/cockpit/sessions/:workItemId/worktree/apply` | Apply Worktree diff back to local repo (Worktree sessions only, non-running only) |

---

## 5. Host Keep-Awake & Push Relay

| Method & Path | Payload / Semantics |
|---|---|
| `GET /api/v1/host/keep-awake` | Returns `{ supported, enabled, active, acPower }` |
| `PATCH /api/v1/host/keep-awake` | `{ enabled: boolean }` toggles `caffeinate -i -s -w <corePid>` on macOS |
| `GET /api/v1/notifications/push` | Returns redacted Push Relay settings (`provider`, `redacted`, `suppressWhenDesktopActiveSeconds`, masked secrets) |
| `PATCH /api/v1/notifications/push` | Update Push Relay settings (`redacted: false` requires explicit `confirmFullPreview: true`) |
| `POST /api/v1/notifications/push/test` | Send a test redacted push notification |

### Deep-Link Format
Push Relay notifications embed:
```text
armil://session/<workItemId>?event=<approval|question|review|interrupted|goal_attention|delegation_approval>
```
Default `redacted: true` payloads contain ONLY the session 4-char callsign and event category — never commands, prompts, or code diffs.

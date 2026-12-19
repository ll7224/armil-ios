import Foundation

private extension KeyedDecodingContainer {
    func decodeFirst<T: Decodable>(_ type: T.Type, forKeys keys: [Key]) -> T? {
        for key in keys {
            if let value = try? decodeIfPresent(type, forKey: key) {
                return value
            }
        }
        return nil
    }
}

// MARK: - Error Envelope

public struct ActiveDelegationSummary: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let agentId: String?
    public let status: String?

    public init(id: String, title: String, agentId: String? = nil, status: String? = nil) {
        self.id = id
        self.title = title
        self.agentId = agentId
        self.status = status
    }

    enum CodingKeys: String, CodingKey {
        case id, delegationId, workItemId, stageId
        case title, summary, goal, task, prompt, name
        case agentId, agent, targetAgentId
        case status, state
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let raw = try? single.decode(String.self) {
            self.id = raw
            self.title = raw
            self.agentId = nil
            self.status = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let resolvedId = c.decodeFirst(String.self, forKeys: [.id, .delegationId, .workItemId, .stageId]) ?? UUID().uuidString
        self.id = resolvedId
        self.title = c.decodeFirst(String.self, forKeys: [.title, .summary, .goal, .task, .prompt, .name]) ?? resolvedId
        self.agentId = c.decodeFirst(String.self, forKeys: [.agentId, .targetAgentId, .agent])
        self.status = c.decodeFirst(String.self, forKeys: [.status, .state])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(agentId, forKey: .agentId)
        try c.encodeIfPresent(status, forKey: .status)
    }
}

public struct APIErrorEnvelope: Codable, Equatable, Sendable {
    public let error: String
    public let code: String?
    public let activeDelegations: [ActiveDelegationSummary]?

    public init(error: String, code: String? = nil, activeDelegations: [ActiveDelegationSummary]? = nil) {
        self.error = error
        self.code = code
        self.activeDelegations = activeDelegations
    }
}

public enum ArmilAPIError: Error, Equatable, LocalizedError, Sendable {
    case invalidEndpoint(EndpointValidationError)
    case unauthenticated
    case deviceTokenRevoked(message: String)
    case unauthorized(message: String, code: String?)
    case forbidden(message: String, code: String?)
    case conflict(message: String, code: String?)
    case activeDelegationsConflict(message: String, delegations: [ActiveDelegationSummary])
    case rateLimited(message: String, code: String?)
    case serviceUnavailable(message: String, code: String?)
    case badRequest(message: String, code: String?)
    case httpError(statusCode: Int, message: String, code: String?)
    case unsupportedProtocolVersion(Int)
    case networkUnavailable(String)
    case decodingFailed(String)

    public var isRevokedOrUnauthorized: Bool {
        switch self {
        case .deviceTokenRevoked, .unauthorized, .unauthenticated:
            return true
        default:
            return false
        }
    }

    /// Strictly `true` ONLY when Core returns HTTP `401` with a confirmed token-invalidation
    /// machine code (`DEVICE_TOKEN_REVOKED` or `INVALID_TOKEN`).
    /// Reverse-proxy `401` responses without these Core machine codes MUST NEVER clear saved host tokens.
    public var isConfirmedTokenInvalidation: Bool {
        switch self {
        case .deviceTokenRevoked:
            return true
        case .unauthorized(_, let code):
            return code == "DEVICE_TOKEN_REVOKED" || code == "INVALID_TOKEN"
        default:
            return false
        }
    }

    /// `true` when Core rejects pairing with HTTP `409` + `PAIRING_SCOPE_MISMATCH`
    /// (e.g., scanning a remote desktop pairing QR/code on mobile).
    public var isPairingScopeMismatch: Bool {
        if case .conflict(_, let code) = self {
            return code == "PAIRING_SCOPE_MISMATCH"
        }
        return false
    }

    public var isConflict: Bool {
        if case .conflict = self { return true }
        return false
    }

    public var isOfflineOrUnreachable: Bool {
        switch self {
        case .networkUnavailable, .serviceUnavailable:
            return true
        default:
            return false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let err):
            return err.localizedDescription
        case .unauthenticated:
            return armilText("当前设备未配对。", "Device is not paired.")
        case .deviceTokenRevoked(let message):
            return message.isEmpty ? armilText("该设备已在 Mac 端吊销，请重新配对。", "This device was revoked on your Mac. Pair again to reconnect.") : message
        case .unauthorized(let message, _):
            return message
        case .forbidden(let message, _):
            return message
        case .conflict(let message, _):
            return message
        case .activeDelegationsConflict(let message, _):
            return message.isEmpty ? armilText("当前存在活跃协作子任务，需先中止子任务才能交接。", "Active collaboration subtasks exist. Stop them before switching agents.") : message
        case .rateLimited(let message, _):
            return message.isEmpty ? armilText("配对尝试过于频繁，请稍后再试。", "Too many pairing attempts. Wait a moment and try again.") : message
        case .serviceUnavailable(let message, _):
            return message.isEmpty ? armilText("无法连接到 Mac Core。", "Mac Core is unreachable.") : message
        case .badRequest(let message, _):
            return message
        case .httpError(let status, let message, _):
            return "HTTP \(status): \(message)"
        case .unsupportedProtocolVersion(let version):
            return armilText("Mac Core 协议版本不兼容（\(version)）。", "Incompatible Mac Core protocol version (\(version)).")
        case .networkUnavailable(let message):
            return message
        case .decodingFailed(let message):
            return armilText("Mac Core 响应格式异常：\(message)", "Unexpected response from Mac Core: \(message)")
        }
    }
}

// MARK: - Pairing & Handshake

public struct HealthCapabilities: Codable, Equatable, Sendable {
    public let mobilePairing: Bool
    public let keepAwake: Bool
    public let pushRelay: Bool
    public let collaborationV2: Bool?
    public let collaborationV3: Bool?
    public let coreRestart: Bool?
    public let dynamicEngines: Bool?
    public let mcpCollaboration: Bool?
    public let multiHost: Bool?
    public let remoteDesktopPairing: Bool?

    public var supportsDynamicEngines: Bool { dynamicEngines == true }
    public var supportsMCPCollaboration: Bool { mcpCollaboration == true }
    public var supportsCollaborationV3: Bool { collaborationV3 == true }
    public var supportsMultiHost: Bool { multiHost == true }
    public var supportsRemoteDesktopPairing: Bool { remoteDesktopPairing == true }

    public init(
        mobilePairing: Bool = true,
        keepAwake: Bool = true,
        pushRelay: Bool = true,
        collaborationV2: Bool? = nil,
        collaborationV3: Bool? = nil,
        coreRestart: Bool? = nil,
        dynamicEngines: Bool? = nil,
        mcpCollaboration: Bool? = nil,
        multiHost: Bool? = nil,
        remoteDesktopPairing: Bool? = nil
    ) {
        self.mobilePairing = mobilePairing
        self.keepAwake = keepAwake
        self.pushRelay = pushRelay
        self.collaborationV2 = collaborationV2
        self.collaborationV3 = collaborationV3
        self.coreRestart = coreRestart
        self.dynamicEngines = dynamicEngines
        self.mcpCollaboration = mcpCollaboration
        self.multiHost = multiHost
        self.remoteDesktopPairing = remoteDesktopPairing
    }

    enum CodingKeys: String, CodingKey {
        case mobilePairing, keepAwake, pushRelay, collaborationV2, collaborationV3, coreRestart, dynamicEngines, mcpCollaboration, multiHost, remoteDesktopPairing
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mobilePairing = (try? c.decodeIfPresent(Bool.self, forKey: .mobilePairing)) ?? true
        keepAwake = (try? c.decodeIfPresent(Bool.self, forKey: .keepAwake)) ?? true
        pushRelay = (try? c.decodeIfPresent(Bool.self, forKey: .pushRelay)) ?? true
        collaborationV2 = try? c.decodeIfPresent(Bool.self, forKey: .collaborationV2)
        collaborationV3 = try? c.decodeIfPresent(Bool.self, forKey: .collaborationV3)
        coreRestart = try? c.decodeIfPresent(Bool.self, forKey: .coreRestart)
        dynamicEngines = try? c.decodeIfPresent(Bool.self, forKey: .dynamicEngines)
        mcpCollaboration = try? c.decodeIfPresent(Bool.self, forKey: .mcpCollaboration)
        multiHost = try? c.decodeIfPresent(Bool.self, forKey: .multiHost)
        remoteDesktopPairing = try? c.decodeIfPresent(Bool.self, forKey: .remoteDesktopPairing)
    }
}

public struct HealthResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let protocolVersion: Int
    public let hostId: String?
    public let capabilities: HealthCapabilities?

    public init(
        ok: Bool,
        protocolVersion: Int,
        hostId: String? = nil,
        capabilities: HealthCapabilities? = nil
    ) {
        self.ok = ok
        self.protocolVersion = protocolVersion
        self.hostId = hostId
        self.capabilities = capabilities
    }
}

public struct PairingQRPayload: Codable, Equatable, Sendable {
    public let v: Int
    public let endpoint: String
    public let code: String
    public let expiresAt: String?

    public init(v: Int = 1, endpoint: String, code: String, expiresAt: String? = nil) {
        self.v = v
        self.endpoint = endpoint
        self.code = code
        self.expiresAt = expiresAt
    }
}

public struct PairDeviceRequest: Codable, Equatable, Sendable {
    public let code: String
    public let deviceName: String
    public let platform: String
    public let appVersion: String

    public init(code: String, deviceName: String, platform: String = "ios", appVersion: String = "0.1.0") {
        self.code = code
        self.deviceName = deviceName
        self.platform = platform
        self.appVersion = appVersion
    }
}

public struct PairDeviceResponse: Codable, Equatable, Sendable {
    public let deviceId: String
    public let deviceName: String
    public let platform: String?
    public let actor: String
    public let token: String
    public let createdAt: String?
    public let hostId: String?
    public let hostName: String?
    public let scope: String?
    public let protocolVersion: Int

    public init(
        deviceId: String,
        deviceName: String,
        actor: String,
        token: String,
        protocolVersion: Int = 1,
        platform: String? = nil,
        createdAt: String? = nil,
        hostId: String? = nil,
        hostName: String? = nil,
        scope: String? = nil
    ) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.platform = platform
        self.actor = actor
        self.token = token
        self.createdAt = createdAt
        self.hostId = hostId
        self.hostName = hostName
        self.scope = scope
        self.protocolVersion = protocolVersion
    }

    enum CodingKeys: String, CodingKey {
        case deviceId, deviceName, platform, actor, token, createdAt, hostId, hostName, scope, protocolVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceId = try c.decode(String.self, forKey: .deviceId)
        deviceName = try c.decode(String.self, forKey: .deviceName)
        platform = try c.decodeIfPresent(String.self, forKey: .platform)
        actor = try c.decodeIfPresent(String.self, forKey: .actor) ?? "mobile:\(deviceId)"
        token = try c.decode(String.self, forKey: .token)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        hostId = try c.decodeIfPresent(String.self, forKey: .hostId)
        hostName = try c.decodeIfPresent(String.self, forKey: .hostName)
        scope = try c.decodeIfPresent(String.self, forKey: .scope)
        protocolVersion = (try? c.decodeIfPresent(Int.self, forKey: .protocolVersion)) ?? 1
    }
}

public struct WhoAmIResponse: Codable, Equatable, Sendable {
    public let kind: String
    public let scope: String?
    public let actor: String
    public let deviceId: String
    public let deviceName: String
    public let platform: String?
    public let hostId: String?
    public let hostName: String
    public let remoteProjectAddAllowed: Bool?
    public let protocolVersion: Int

    public init(
        kind: String = "device",
        actor: String,
        deviceId: String,
        deviceName: String,
        hostName: String,
        protocolVersion: Int = 1,
        scope: String? = nil,
        platform: String? = nil,
        hostId: String? = nil,
        remoteProjectAddAllowed: Bool? = nil
    ) {
        self.kind = kind
        self.scope = scope
        self.actor = actor
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.platform = platform
        self.hostId = hostId
        self.hostName = hostName
        self.remoteProjectAddAllowed = remoteProjectAddAllowed
        self.protocolVersion = protocolVersion
    }

    enum CodingKeys: String, CodingKey {
        case kind, scope, actor, deviceId, deviceName, platform, hostId, hostName, remoteProjectAddAllowed, protocolVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "device"
        scope = try c.decodeIfPresent(String.self, forKey: .scope)
        deviceId = try c.decodeIfPresent(String.self, forKey: .deviceId) ?? ""
        actor = try c.decodeIfPresent(String.self, forKey: .actor) ?? (deviceId.isEmpty ? "mobile:device" : "mobile:\(deviceId)")
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? "iPhone"
        platform = try c.decodeIfPresent(String.self, forKey: .platform)
        hostId = try c.decodeIfPresent(String.self, forKey: .hostId)
        hostName = try c.decodeIfPresent(String.self, forKey: .hostName) ?? "Mac"
        remoteProjectAddAllowed = try c.decodeIfPresent(Bool.self, forKey: .remoteProjectAddAllowed)
        protocolVersion = try c.decodeIfPresent(Int.self, forKey: .protocolVersion) ?? 1
    }
}

public struct HostIdentityResponse: Codable, Equatable, Sendable {
    public let hostId: String
    public let hostName: String
    public let customName: String?
    public let osHostname: String?

    public init(
        hostId: String,
        hostName: String,
        customName: String? = nil,
        osHostname: String? = nil
    ) {
        self.hostId = hostId
        self.hostName = hostName
        self.customName = customName
        self.osHostname = osHostname
    }
}

public struct HostSummaryResponse: Codable, Equatable, Sendable {
    public let hostId: String
    public let hostName: String
    public let protocolVersion: Int
    public let cockpitAvailable: Bool
    public let attentionCount: Int
    public let runningCount: Int
    public let activeSessionCount: Int
    public let keepAwakeActive: Bool
    public let acPower: Bool
    public let asOfSeq: Int?

    public init(
        hostId: String,
        hostName: String,
        protocolVersion: Int = 1,
        cockpitAvailable: Bool = true,
        attentionCount: Int = 0,
        runningCount: Int = 0,
        activeSessionCount: Int = 0,
        keepAwakeActive: Bool = false,
        acPower: Bool = true,
        asOfSeq: Int? = nil
    ) {
        self.hostId = hostId
        self.hostName = hostName
        self.protocolVersion = protocolVersion
        self.cockpitAvailable = cockpitAvailable
        self.attentionCount = attentionCount
        self.runningCount = runningCount
        self.activeSessionCount = activeSessionCount
        self.keepAwakeActive = keepAwakeActive
        self.acPower = acPower
        self.asOfSeq = asOfSeq
    }

    enum CodingKeys: String, CodingKey {
        case hostId, hostName, protocolVersion, cockpitAvailable, attentionCount, runningCount, activeSessionCount, keepAwakeActive, acPower, asOfSeq
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hostId = try c.decode(String.self, forKey: .hostId)
        hostName = (try? c.decodeIfPresent(String.self, forKey: .hostName)) ?? "Mac"
        protocolVersion = (try? c.decodeIfPresent(Int.self, forKey: .protocolVersion)) ?? 1
        cockpitAvailable = (try? c.decodeIfPresent(Bool.self, forKey: .cockpitAvailable)) ?? true
        attentionCount = (try? c.decodeIfPresent(Int.self, forKey: .attentionCount)) ?? 0
        runningCount = (try? c.decodeIfPresent(Int.self, forKey: .runningCount)) ?? 0
        activeSessionCount = (try? c.decodeIfPresent(Int.self, forKey: .activeSessionCount)) ?? 0
        keepAwakeActive = (try? c.decodeIfPresent(Bool.self, forKey: .keepAwakeActive)) ?? false
        acPower = (try? c.decodeIfPresent(Bool.self, forKey: .acPower)) ?? true
        asOfSeq = try? c.decodeIfPresent(Int.self, forKey: .asOfSeq)
    }
}

// MARK: - Cockpit Snapshot & Sessions

public enum PermissionMode: String, Codable, CaseIterable, Equatable, Sendable {
    case `default` = "default"
    case auto = "auto"
    case bypassPermissions = "bypassPermissions"

    public var displayTitle: String {
        switch self {
        case .default: return armilText("默认", "Default")
        case .auto: return armilText("自动", "Auto")
        case .bypassPermissions: return armilText("跳过审批", "Bypass Permissions")
        }
    }

    public var shortTitle: String {
        switch self {
        case .default: return armilText("默认", "Default")
        case .auto: return armilText("自动", "Auto")
        case .bypassPermissions: return armilText("跳过审批", "Bypass")
        }
    }

    public var subtitle: String {
        switch self {
        case .default: return armilText("执行命令与文件改动前均弹窗确认", "Prompt before shell & file edits")
        case .auto: return armilText("自动放行安全的工作区操作", "Auto-approve safe workspace actions")
        case .bypassPermissions: return armilText("跳过全部工具权限审批", "Skip all approval prompts")
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "auto"
        self = PermissionMode(rawValue: raw) ?? .auto
    }
}

public enum WorkspaceMode: String, Codable, CaseIterable, Equatable, Sendable {
    case local = "local"
    case worktree = "worktree"

    public var displayTitle: String {
        switch self {
        case .local: return armilText("本地", "Local")
        case .worktree: return "Worktree"
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "local"
        self = WorkspaceMode(rawValue: raw) ?? .local
    }
}

public enum SessionStatus: String, Codable, Equatable, Sendable {
    case running = "running"
    case readyReview = "ready_review"
    case interrupted = "interrupted"
    case accepted = "accepted"
    case idle = "idle"
    case failed = "failed"
    case waitingApproval = "waiting_approval"
    case waitingQuestion = "waiting_question"

    public static func fromCoreState(_ raw: String) -> SessionStatus {
        switch raw.lowercased() {
        case "running", "streaming", "starting", "in_progress", "active", "queued":
            return .running
        case "ready_review", "review", "ready", "waiting_review", "readyforreview":
            return .readyReview
        case "interrupted", "stopped", "aborted", "cancelled", "canceled":
            return .interrupted
        case "accepted", "completed", "done":
            return .accepted
        case "waiting_approval", "approval", "needs_approval":
            return .waitingApproval
        case "waiting_question", "question", "needs_input", "waiting_input":
            return .waitingQuestion
        case "failed", "error":
            return .failed
        default:
            return SessionStatus(rawValue: raw) ?? .idle
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = Self.fromCoreState(raw)
    }
}

/// Open engine identifier supporting legacy built-ins and arbitrary dynamic/custom engines (`dsh`, `omp`, `custom:*`).
public enum EngineKind: Codable, Equatable, Hashable, Sendable {
    case localClaude
    case localCodex
    case localAgy
    case other(String)

    public static let legacyBuiltins: [EngineKind] = [.localClaude, .localCodex, .localAgy]
    public static var allCases: [EngineKind] { legacyBuiltins }

    public init(rawValue: String) {
        switch rawValue {
        case "local-claude": self = .localClaude
        case "local-codex": self = .localCodex
        case "local-agy": self = .localAgy
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .localClaude: return "local-claude"
        case .localCodex: return "local-codex"
        case .localAgy: return "local-agy"
        case .other(let raw): return raw
        }
    }

    public var displayName: String {
        switch self {
        case .localClaude: return "Claude"
        case .localCodex: return "Codex"
        case .localAgy: return "Antigravity"
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = EngineKind(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

// MARK: - Open Multi-Agent Platform Enums & Capabilities (MA-01 ~ MA-05)

public enum EngineProtocol: Codable, Equatable, Hashable, Sendable {
    case claudeStream
    case codexRpc
    case acp
    case piRpc
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "claude-stream": self = .claudeStream
        case "codex-rpc": self = .codexRpc
        case "acp": self = .acp
        case "pi-rpc": self = .piRpc
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .claudeStream: return "claude-stream"
        case .codexRpc: return "codex-rpc"
        case .acp: return "acp"
        case .piRpc: return "pi-rpc"
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = EngineProtocol(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum ModelProtocolSource: Codable, Equatable, Hashable, Sendable {
    case claude
    case codex
    case acp
    case piRpc
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "claude": self = .claude
        case "codex": self = .codex
        case "acp": self = .acp
        case "pi-rpc": self = .piRpc
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex"
        case .acp: return "acp"
        case .piRpc: return "pi-rpc"
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ModelProtocolSource(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum AccountKind: Codable, Equatable, Hashable, Sendable {
    case hostDefault
    case oauth
    case relay
    case apiKey
    case envProfile
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "host_default": self = .hostDefault
        case "oauth": self = .oauth
        case "relay": self = .relay
        case "api_key": self = .apiKey
        case "env_profile": self = .envProfile
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .hostDefault: return "host_default"
        case .oauth: return "oauth"
        case .relay: return "relay"
        case .apiKey: return "api_key"
        case .envProfile: return "env_profile"
        case .other(let raw): return raw
        }
    }

    public func displayTitle(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch self {
        case .hostDefault: return language.t("本机默认", "Host Default")
        case .oauth: return "OAuth"
        case .relay: return language.t("中转通道", "Relay")
        case .apiKey: return "API Key"
        case .envProfile: return language.t("环境 Profile", "Env Profile")
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AccountKind(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum AccountStatus: Codable, Equatable, Hashable, Sendable {
    case ready
    case cooling
    case authExpired
    case unauthenticated
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "ready": self = .ready
        case "cooling": self = .cooling
        case "auth_expired": self = .authExpired
        case "unauthenticated": self = .unauthenticated
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .ready: return "ready"
        case .cooling: return "cooling"
        case .authExpired: return "auth_expired"
        case .unauthenticated: return "unauthenticated"
        case .other(let raw): return raw
        }
    }

    public func displayTitle(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch self {
        case .ready: return language.t("就绪", "Ready")
        case .cooling: return language.t("冷却中", "Cooling")
        case .authExpired: return language.t("授权过期", "Expired")
        case .unauthenticated: return language.t("未登录", "Unauthenticated")
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AccountStatus(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum EngineRouteKind: Codable, Equatable, Hashable, Sendable {
    case official
    case relay
    case apiKey
    case unknown
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "official": self = .official
        case "relay": self = .relay
        case "api-key", "api_key": self = .apiKey
        case "unknown": self = .unknown
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .official: return "official"
        case .relay: return "relay"
        case .apiKey: return "api-key"
        case .unknown: return "unknown"
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = EngineRouteKind(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum EngineQuotaState: Codable, Equatable, Hashable, Sendable {
    case available
    case unsupported
    case relay
    case unavailable
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "available": self = .available
        case "unsupported": self = .unsupported
        case "relay": self = .relay
        case "unavailable": self = .unavailable
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .available: return "available"
        case .unsupported: return "unsupported"
        case .relay: return "relay"
        case .unavailable: return "unavailable"
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = EngineQuotaState(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum EngineSafetyTier: Codable, Equatable, Hashable, Sendable {
    case l1Sandbox
    case l2HostGate
    case l3Snapshot
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "L1-sandbox": self = .l1Sandbox
        case "L2-host-gate": self = .l2HostGate
        case "L3-snapshot": self = .l3Snapshot
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .l1Sandbox: return "L1-sandbox"
        case .l2HostGate: return "L2-host-gate"
        case .l3Snapshot: return "L3-snapshot"
        case .other(let raw): return raw
        }
    }

    public func badgeTitle(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch self {
        case .l1Sandbox: return language.t("L1 沙箱", "L1 Sandbox")
        case .l2HostGate: return language.t("L2 审批拦截", "L2 Host Gate")
        case .l3Snapshot: return language.t("L3 快照", "L3 Snapshot")
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = EngineSafetyTier(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum NativeResumeCapability: Codable, Equatable, Hashable, Sendable {
    case native
    case none
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "native": self = .native
        case "none": self = .none
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .native: return "native"
        case .none: return "none"
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = NativeResumeCapability(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum ImagesCapability: Codable, Equatable, Hashable, Sendable {
    case native
    case pathFallback
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "native": self = .native
        case "path-fallback": self = .pathFallback
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .native: return "native"
        case .pathFallback: return "path-fallback"
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ImagesCapability(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum ModelSwitchCapability: Codable, Equatable, Hashable, Sendable {
    case live
    case nextTurn
    case startupOnly
    case none
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "live": self = .live
        case "next-turn": self = .nextTurn
        case "startup-only": self = .startupOnly
        case "none": self = .none
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .live: return "live"
        case .nextTurn: return "next-turn"
        case .startupOnly: return "startup-only"
        case .none: return "none"
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ModelSwitchCapability(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum HostApprovalCapability: Codable, Equatable, Hashable, Sendable {
    case native
    case acpHost
    case piHost
    case none
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "native": self = .native
        case "acp-host": self = .acpHost
        case "pi-host": self = .piHost
        case "none": self = .none
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .native: return "native"
        case .acpHost: return "acp-host"
        case .piHost: return "pi-host"
        case .none: return "none"
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = HostApprovalCapability(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum AccountPoolCapability: Codable, Equatable, Hashable, Sendable {
    case fullIsolated
    case envProfiles
    case hostOnly
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "full-isolated": self = .fullIsolated
        case "env-profiles": self = .envProfiles
        case "host-only": self = .hostOnly
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .fullIsolated: return "full-isolated"
        case .envProfiles: return "env-profiles"
        case .hostOnly: return "host-only"
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AccountPoolCapability(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum GoalModeCapability: Codable, Equatable, Hashable, Sendable {
    case native
    case markerLoop
    case none
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "native": self = .native
        case "marker-loop": self = .markerLoop
        case "none": self = .none
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .native: return "native"
        case .markerLoop: return "marker-loop"
        case .none: return "none"
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = GoalModeCapability(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum TerminalHandoffCapability: Codable, Equatable, Hashable, Sendable {
    case nativeResume
    case openCwd
    case none
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "native-resume": self = .nativeResume
        case "open-cwd": self = .openCwd
        case "none": self = .none
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .nativeResume: return "native-resume"
        case .openCwd: return "open-cwd"
        case .none: return "none"
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TerminalHandoffCapability(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public enum CollaborationParentChannel: Codable, Equatable, Hashable, Sendable {
    case mcp
    case cli
    case hostTool
    case both
    case none
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "mcp": self = .mcp
        case "cli": self = .cli
        case "host-tool": self = .hostTool
        case "both": self = .both
        case "none": self = .none
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .mcp: return "mcp"
        case .cli: return "cli"
        case .hostTool: return "host-tool"
        case .both: return "both"
        case .none: return "none"
        case .other(let raw): return raw
        }
    }

    public func displayTitle(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch self {
        case .mcp: return language.t("MCP 自动挂载", "MCP Auto-Mount")
        case .hostTool: return "Host Tool"
        case .cli, .both: return language.t("本机 CLI", "Local CLI")
        case .none: return language.t("暂不支持主控委派", "Delegation unsupported")
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CollaborationParentChannel(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public struct EngineCollaborationCapabilities: Codable, Equatable, Sendable {
    public let asParent: CollaborationParentChannel
    public let asChild: Bool
    public let safetyTier: EngineSafetyTier

    public init(
        asParent: CollaborationParentChannel = .none,
        asChild: Bool = true,
        safetyTier: EngineSafetyTier = .l2HostGate
    ) {
        self.asParent = asParent
        self.asChild = asChild
        self.safetyTier = safetyTier
    }

    enum CodingKeys: String, CodingKey {
        case asParent, asChild, safetyTier
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        asParent = (try? c.decodeIfPresent(CollaborationParentChannel.self, forKey: .asParent)) ?? .none
        asChild = (try? c.decodeIfPresent(Bool.self, forKey: .asChild)) ?? true
        safetyTier = (try? c.decodeIfPresent(EngineSafetyTier.self, forKey: .safetyTier)) ?? .l2HostGate
    }
}

public struct EngineCapabilities: Codable, Equatable, Sendable {
    public let streaming: Bool
    public let interrupt: Bool
    public let nativeResume: NativeResumeCapability
    public let images: ImagesCapability
    public let modelSwitch: ModelSwitchCapability
    public let allowCustomModel: Bool
    public let effort: Bool
    public let serviceTier: Bool
    public let permissionModes: [String]
    public let hostApproval: HostApprovalCapability
    public let accountPool: AccountPoolCapability
    public let goalMode: GoalModeCapability
    public let terminalHandoff: TerminalHandoffCapability
    public let collaboration: EngineCollaborationCapabilities

    public init(
        streaming: Bool = true,
        interrupt: Bool = true,
        nativeResume: NativeResumeCapability = .native,
        images: ImagesCapability = .pathFallback,
        modelSwitch: ModelSwitchCapability = .live,
        allowCustomModel: Bool = true,
        effort: Bool = false,
        serviceTier: Bool = false,
        permissionModes: [String] = ["default", "auto", "bypassPermissions"],
        hostApproval: HostApprovalCapability = .acpHost,
        accountPool: AccountPoolCapability = .envProfiles,
        goalMode: GoalModeCapability = .none,
        terminalHandoff: TerminalHandoffCapability = .openCwd,
        collaboration: EngineCollaborationCapabilities = EngineCollaborationCapabilities()
    ) {
        self.streaming = streaming
        self.interrupt = interrupt
        self.nativeResume = nativeResume
        self.images = images
        self.modelSwitch = modelSwitch
        self.allowCustomModel = allowCustomModel
        self.effort = effort
        self.serviceTier = serviceTier
        self.permissionModes = permissionModes
        self.hostApproval = hostApproval
        self.accountPool = accountPool
        self.goalMode = goalMode
        self.terminalHandoff = terminalHandoff
        self.collaboration = collaboration
    }

    enum CodingKeys: String, CodingKey {
        case streaming, interrupt, nativeResume, images, modelSwitch, allowCustomModel
        case effort, serviceTier, permissionModes, hostApproval, accountPool
        case goalMode, terminalHandoff, collaboration
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        streaming = (try? c.decodeIfPresent(Bool.self, forKey: .streaming)) ?? true
        interrupt = (try? c.decodeIfPresent(Bool.self, forKey: .interrupt)) ?? true
        nativeResume = (try? c.decodeIfPresent(NativeResumeCapability.self, forKey: .nativeResume)) ?? .none
        images = (try? c.decodeIfPresent(ImagesCapability.self, forKey: .images)) ?? .pathFallback
        modelSwitch = (try? c.decodeIfPresent(ModelSwitchCapability.self, forKey: .modelSwitch)) ?? .none
        allowCustomModel = (try? c.decodeIfPresent(Bool.self, forKey: .allowCustomModel)) ?? false
        effort = (try? c.decodeIfPresent(Bool.self, forKey: .effort)) ?? false
        serviceTier = (try? c.decodeIfPresent(Bool.self, forKey: .serviceTier)) ?? false
        permissionModes = (try? c.decodeIfPresent([String].self, forKey: .permissionModes)) ?? ["auto"]
        hostApproval = (try? c.decodeIfPresent(HostApprovalCapability.self, forKey: .hostApproval)) ?? .none
        accountPool = (try? c.decodeIfPresent(AccountPoolCapability.self, forKey: .accountPool)) ?? .hostOnly
        goalMode = (try? c.decodeIfPresent(GoalModeCapability.self, forKey: .goalMode)) ?? .none
        terminalHandoff = (try? c.decodeIfPresent(TerminalHandoffCapability.self, forKey: .terminalHandoff)) ?? .none
        collaboration = (try? c.decodeIfPresent(EngineCollaborationCapabilities.self, forKey: .collaboration)) ?? EngineCollaborationCapabilities()
    }
}

public struct EngineModelPrefs: Codable, Equatable, Sendable {
    public let defaultModel: String?
    public let customModels: [String]?
    public let hiddenModels: [String]?
    public let modelOrder: [String]?

    public init(
        defaultModel: String? = nil,
        customModels: [String]? = nil,
        hiddenModels: [String]? = nil,
        modelOrder: [String]? = nil
    ) {
        self.defaultModel = defaultModel
        self.customModels = customModels
        self.hiddenModels = hiddenModels
        self.modelOrder = modelOrder
    }
}

public struct SessionServiceTierOption: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let description: String?

    public init(id: String, name: String, description: String? = nil) {
        self.id = id
        self.name = name
        self.description = description
    }

    enum CodingKeys: String, CodingKey {
        case id, value, name, label, description
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let raw = try? single.decode(String.self) {
            id = raw
            name = raw
            description = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let resolvedId = c.decodeFirst(String.self, forKeys: [.id, .value, .name]) ?? ""
        id = resolvedId
        name = c.decodeFirst(String.self, forKeys: [.name, .label, .id]) ?? resolvedId
        description = c.decodeFirst(String.self, forKeys: [.description])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(description, forKey: .description)
    }
}

public struct SessionServiceTierState: Codable, Equatable, Sendable {
    public let requested: String
    public let value: String?
    public let supported: [SessionServiceTierOption]
    public let defaultServiceTier: String?
    public let state: String?
    public let disabledReason: String?
    public let switchable: Bool
    public let pending: Bool?
    public let appliesNextTurn: Bool?
    public let error: String?

    public init(
        requested: String = "default",
        value: String? = nil,
        supported: [SessionServiceTierOption] = [],
        defaultServiceTier: String? = nil,
        state: String? = nil,
        disabledReason: String? = nil,
        switchable: Bool = false,
        pending: Bool? = nil,
        appliesNextTurn: Bool? = nil,
        error: String? = nil
    ) {
        self.requested = requested
        self.value = value
        self.supported = supported
        self.defaultServiceTier = defaultServiceTier
        self.state = state
        self.disabledReason = disabledReason
        self.switchable = switchable
        self.pending = pending
        self.appliesNextTurn = appliesNextTurn
        self.error = error
    }

    enum CodingKeys: String, CodingKey {
        case requested, value, supported, defaultServiceTier, state, disabledReason, switchable, pending, appliesNextTurn, error
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requested = (try? c.decodeIfPresent(String.self, forKey: .requested)) ?? "default"
        value = try? c.decodeIfPresent(String.self, forKey: .value)
        supported = (try? c.decodeIfPresent([SessionServiceTierOption].self, forKey: .supported)) ?? []
        defaultServiceTier = try? c.decodeIfPresent(String.self, forKey: .defaultServiceTier)
        state = try? c.decodeIfPresent(String.self, forKey: .state)
        disabledReason = try? c.decodeIfPresent(String.self, forKey: .disabledReason)
        switchable = (try? c.decodeIfPresent(Bool.self, forKey: .switchable)) ?? !supported.isEmpty
        pending = try? c.decodeIfPresent(Bool.self, forKey: .pending)
        appliesNextTurn = try? c.decodeIfPresent(Bool.self, forKey: .appliesNextTurn)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
    }
}

public struct ProjectAccountPolicy: Codable, Equatable, Sendable {
    public let projectId: String?
    public let engine: String
    public let mode: String
    public let allowedAccountIds: [String]
    public let blockRelays: Bool
    public let updatedAt: String?

    public init(
        projectId: String? = nil,
        engine: String,
        mode: String = "inherit",
        allowedAccountIds: [String] = [],
        blockRelays: Bool = false,
        updatedAt: String? = nil
    ) {
        self.projectId = projectId
        self.engine = engine
        self.mode = mode
        self.allowedAccountIds = allowedAccountIds
        self.blockRelays = blockRelays
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case projectId, engine, mode, allowedAccountIds, blockRelays, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectId = try? c.decodeIfPresent(String.self, forKey: .projectId)
        engine = (try? c.decodeIfPresent(String.self, forKey: .engine)) ?? ""
        mode = (try? c.decodeIfPresent(String.self, forKey: .mode)) ?? "inherit"
        allowedAccountIds = (try? c.decodeIfPresent([String].self, forKey: .allowedAccountIds)) ?? []
        blockRelays = (try? c.decodeIfPresent(Bool.self, forKey: .blockRelays)) ?? false
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
    }
}

public struct CockpitQuotaWindow: Codable, Equatable, Sendable {
    public let label: String
    public let usedPercent: Double
    public let windowMinutes: Int?
    public let resetsAt: String?

    public init(label: String, usedPercent: Double, windowMinutes: Int? = nil, resetsAt: String? = nil) {
        self.label = label
        self.usedPercent = usedPercent
        self.windowMinutes = windowMinutes
        self.resetsAt = resetsAt
    }

    enum CodingKeys: String, CodingKey {
        case label, usedPercent, windowMinutes, resetsAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
        usedPercent = (try? c.decodeIfPresent(Double.self, forKey: .usedPercent)) ?? 0
        windowMinutes = try? c.decodeIfPresent(Int.self, forKey: .windowMinutes)
        resetsAt = try? c.decodeIfPresent(String.self, forKey: .resetsAt)
    }
}

public struct CockpitEngineQuota: Codable, Equatable, Sendable {
    public let windows: [CockpitQuotaWindow]
    public let creditsSummary: String?
    public let ordinaryUsageAllowed: Bool?
    public let spendControlReached: Bool?

    public init(
        windows: [CockpitQuotaWindow] = [],
        creditsSummary: String? = nil,
        ordinaryUsageAllowed: Bool? = nil,
        spendControlReached: Bool? = nil
    ) {
        self.windows = windows
        self.creditsSummary = creditsSummary
        self.ordinaryUsageAllowed = ordinaryUsageAllowed
        self.spendControlReached = spendControlReached
    }

    enum CodingKeys: String, CodingKey {
        case windows, creditsSummary, ordinaryUsageAllowed, spendControlReached
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        windows = (try? c.decodeIfPresent([CockpitQuotaWindow].self, forKey: .windows)) ?? []
        creditsSummary = try? c.decodeIfPresent(String.self, forKey: .creditsSummary)
        ordinaryUsageAllowed = try? c.decodeIfPresent(Bool.self, forKey: .ordinaryUsageAllowed)
        spendControlReached = try? c.decodeIfPresent(Bool.self, forKey: .spendControlReached)
    }
}

public struct AccountUsageBucket: Codable, Equatable, Sendable {
    public let tokens: Int
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int
    public let costUsd: Double?

    public init(
        tokens: Int = 0,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        cacheWriteTokens: Int = 0,
        costUsd: Double? = nil
    ) {
        self.tokens = tokens
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.costUsd = costUsd
    }

    enum CodingKeys: String, CodingKey {
        case tokens, inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens, costUsd
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tokens = (try? c.decodeIfPresent(Int.self, forKey: .tokens)) ?? 0
        inputTokens = (try? c.decodeIfPresent(Int.self, forKey: .inputTokens)) ?? 0
        outputTokens = (try? c.decodeIfPresent(Int.self, forKey: .outputTokens)) ?? 0
        cacheReadTokens = (try? c.decodeIfPresent(Int.self, forKey: .cacheReadTokens)) ?? 0
        cacheWriteTokens = (try? c.decodeIfPresent(Int.self, forKey: .cacheWriteTokens)) ?? 0
        costUsd = try? c.decodeIfPresent(Double.self, forKey: .costUsd)
    }
}

public struct AccountUsageSummary: Codable, Equatable, Sendable {
    public let window5h: AccountUsageBucket?
    public let window7d: AccountUsageBucket?
    public let total: AccountUsageBucket?
    public let cacheHitRate: Double?
    public let activeSessions: Int

    public init(
        window5h: AccountUsageBucket? = nil,
        window7d: AccountUsageBucket? = nil,
        total: AccountUsageBucket? = nil,
        cacheHitRate: Double? = nil,
        activeSessions: Int = 0
    ) {
        self.window5h = window5h
        self.window7d = window7d
        self.total = total
        self.cacheHitRate = cacheHitRate
        self.activeSessions = activeSessions
    }

    enum CodingKeys: String, CodingKey {
        case window5h, window7d, total, cacheHitRate, activeSessions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        window5h = try? c.decodeIfPresent(AccountUsageBucket.self, forKey: .window5h)
        window7d = try? c.decodeIfPresent(AccountUsageBucket.self, forKey: .window7d)
        total = try? c.decodeIfPresent(AccountUsageBucket.self, forKey: .total)
        cacheHitRate = try? c.decodeIfPresent(Double.self, forKey: .cacheHitRate)
        activeSessions = (try? c.decodeIfPresent(Int.self, forKey: .activeSessions)) ?? 0
    }
}

public struct EnginePoolSummary: Codable, Equatable, Sendable {
    public let total: Int
    public let enabled: Int
    public let ready: Int
    public let cooling: Int
    public let authExpired: Int
    public let unauthenticated: Int
    public let rotationEnabled: Bool
    public let rotationStrategy: String?

    public init(
        total: Int = 0,
        enabled: Int = 0,
        ready: Int = 0,
        cooling: Int = 0,
        authExpired: Int = 0,
        unauthenticated: Int = 0,
        rotationEnabled: Bool = false,
        rotationStrategy: String? = nil
    ) {
        self.total = total
        self.enabled = enabled
        self.ready = ready
        self.cooling = cooling
        self.authExpired = authExpired
        self.unauthenticated = unauthenticated
        self.rotationEnabled = rotationEnabled
        self.rotationStrategy = rotationStrategy
    }

    enum CodingKeys: String, CodingKey {
        case total, enabled, ready, cooling, authExpired, unauthenticated, rotationEnabled, rotationStrategy
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        total = (try? c.decodeIfPresent(Int.self, forKey: .total)) ?? 0
        enabled = (try? c.decodeIfPresent(Int.self, forKey: .enabled)) ?? 0
        ready = (try? c.decodeIfPresent(Int.self, forKey: .ready)) ?? 0
        cooling = (try? c.decodeIfPresent(Int.self, forKey: .cooling)) ?? 0
        authExpired = (try? c.decodeIfPresent(Int.self, forKey: .authExpired)) ?? 0
        unauthenticated = (try? c.decodeIfPresent(Int.self, forKey: .unauthenticated)) ?? 0
        rotationEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .rotationEnabled)) ?? false
        rotationStrategy = try? c.decodeIfPresent(String.self, forKey: .rotationStrategy)
    }
}

public struct EngineAccountPreview: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let engine: String?
    public let label: String
    public let kind: AccountKind
    public let enabled: Bool
    public let active: Bool
    public let status: AccountStatus
    public let routeKind: EngineRouteKind
    public let routeLabel: String?
    public let accountLabel: String?
    public let cooldownUntil: String?
    public let quota: CockpitEngineQuota?
    public let quotaState: EngineQuotaState?
    public let quotaError: String?
    public let usageSummary: AccountUsageSummary?

    public var primaryDisplayTitle: String {
        if let acct = accountLabel, !acct.isEmpty, acct != label {
            return "\(label) (\(acct))"
        }
        return label
    }

    public init(
        id: String,
        engine: String? = nil,
        label: String,
        kind: AccountKind = .hostDefault,
        enabled: Bool = true,
        active: Bool = false,
        status: AccountStatus = .ready,
        routeKind: EngineRouteKind = .unknown,
        routeLabel: String? = nil,
        accountLabel: String? = nil,
        cooldownUntil: String? = nil,
        quota: CockpitEngineQuota? = nil,
        quotaState: EngineQuotaState? = nil,
        quotaError: String? = nil,
        usageSummary: AccountUsageSummary? = nil
    ) {
        self.id = id
        self.engine = engine
        self.label = label
        self.kind = kind
        self.enabled = enabled
        self.active = active
        self.status = status
        self.routeKind = routeKind
        self.routeLabel = routeLabel
        self.accountLabel = accountLabel
        self.cooldownUntil = cooldownUntil
        self.quota = quota
        self.quotaState = quotaState
        self.quotaError = quotaError
        self.usageSummary = usageSummary
    }

    enum CodingKeys: String, CodingKey {
        case id, engine, label, name, kind, enabled, active, status
        case routeKind, routeLabel, accountLabel, cooldownUntil
        case quota, quotaState, quotaError, usageSummary
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let resolvedId = c.decodeFirst(String.self, forKeys: [.id]) ?? UUID().uuidString
        id = resolvedId
        engine = try? c.decodeIfPresent(String.self, forKey: .engine)
        label = c.decodeFirst(String.self, forKeys: [.label, .name]) ?? resolvedId
        kind = (try? c.decodeIfPresent(AccountKind.self, forKey: .kind)) ?? .hostDefault
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        active = (try? c.decodeIfPresent(Bool.self, forKey: .active)) ?? false
        status = (try? c.decodeIfPresent(AccountStatus.self, forKey: .status)) ?? .ready
        routeKind = (try? c.decodeIfPresent(EngineRouteKind.self, forKey: .routeKind)) ?? .unknown
        routeLabel = try? c.decodeIfPresent(String.self, forKey: .routeLabel)
        accountLabel = try? c.decodeIfPresent(String.self, forKey: .accountLabel)
        cooldownUntil = try? c.decodeIfPresent(String.self, forKey: .cooldownUntil)
        quota = try? c.decodeIfPresent(CockpitEngineQuota.self, forKey: .quota)
        quotaState = try? c.decodeIfPresent(EngineQuotaState.self, forKey: .quotaState)
        quotaError = try? c.decodeIfPresent(String.self, forKey: .quotaError)
        usageSummary = try? c.decodeIfPresent(AccountUsageSummary.self, forKey: .usageSummary)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(engine, forKey: .engine)
        try c.encode(label, forKey: .label)
        try c.encode(kind, forKey: .kind)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(active, forKey: .active)
        try c.encode(status, forKey: .status)
        try c.encode(routeKind, forKey: .routeKind)
        try c.encodeIfPresent(routeLabel, forKey: .routeLabel)
        try c.encodeIfPresent(accountLabel, forKey: .accountLabel)
        try c.encodeIfPresent(cooldownUntil, forKey: .cooldownUntil)
        try c.encodeIfPresent(quota, forKey: .quota)
        try c.encodeIfPresent(quotaState, forKey: .quotaState)
        try c.encodeIfPresent(quotaError, forKey: .quotaError)
        try c.encodeIfPresent(usageSummary, forKey: .usageSummary)
    }
}

public struct CockpitEngineStatus: Codable, Equatable, Identifiable, Sendable {
    public let engine: String
    public let displayName: String?
    public let shortName: String?
    public let iconKey: String?
    public let protocolKind: EngineProtocol?
    public let category: String?
    public let sortOrder: Int?
    public let safetyTier: EngineSafetyTier?
    public let capabilities: EngineCapabilities?
    public let modelPrefs: EngineModelPrefs?
    public let enabled: Bool?
    public let installed: Bool?
    public let version: String?
    public let activeAccountId: String?
    public let activeAccountName: String?
    public let routeKind: EngineRouteKind
    public let routeLabel: String?
    public let accountLabel: String?
    public let quotaState: EngineQuotaState
    public let quota: CockpitEngineQuota?
    public let quotaError: String?
    public let modelCount: Int
    public let accountsPreview: [EngineAccountPreview]
    public let poolSummary: EnginePoolSummary?
    public let usageSummary: AccountUsageSummary?

    public var id: String { engine }

    public var preferredDisplayName: String {
        for candidate in [shortName, displayName] {
            if let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return engine
    }

    public var resolvedSafetyTier: EngineSafetyTier? {
        safetyTier ?? capabilities?.collaboration.safetyTier
    }

    public init(
        engine: String,
        displayName: String? = nil,
        shortName: String? = nil,
        iconKey: String? = nil,
        protocolKind: EngineProtocol? = nil,
        category: String? = nil,
        sortOrder: Int? = nil,
        safetyTier: EngineSafetyTier? = nil,
        capabilities: EngineCapabilities? = nil,
        modelPrefs: EngineModelPrefs? = nil,
        enabled: Bool? = nil,
        installed: Bool? = nil,
        version: String? = nil,
        activeAccountId: String? = nil,
        activeAccountName: String? = nil,
        routeKind: EngineRouteKind = .unknown,
        routeLabel: String? = nil,
        accountLabel: String? = nil,
        quotaState: EngineQuotaState = .unavailable,
        quota: CockpitEngineQuota? = nil,
        quotaError: String? = nil,
        modelCount: Int = 0,
        accountsPreview: [EngineAccountPreview] = [],
        poolSummary: EnginePoolSummary? = nil,
        usageSummary: AccountUsageSummary? = nil
    ) {
        self.engine = engine
        self.displayName = displayName
        self.shortName = shortName
        self.iconKey = iconKey
        self.protocolKind = protocolKind
        self.category = category
        self.sortOrder = sortOrder
        self.safetyTier = safetyTier
        self.capabilities = capabilities
        self.modelPrefs = modelPrefs
        self.enabled = enabled
        self.installed = installed
        self.version = version
        self.activeAccountId = activeAccountId
        self.activeAccountName = activeAccountName
        self.routeKind = routeKind
        self.routeLabel = routeLabel
        self.accountLabel = accountLabel
        self.quotaState = quotaState
        self.quota = quota
        self.quotaError = quotaError
        self.modelCount = modelCount
        self.accountsPreview = accountsPreview
        self.poolSummary = poolSummary
        self.usageSummary = usageSummary
    }

    enum CodingKeys: String, CodingKey {
        case engine, displayName, shortName, iconKey, category, sortOrder, safetyTier, capabilities, modelPrefs
        case protocolKind = "protocol"
        case enabled, installed, version, activeAccountId, activeAccountName
        case routeKind, routeLabel, accountLabel, quotaState, quota, quotaError, modelCount
        case accountsPreview, accounts, poolSummary, usageSummary
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        engine = (try? c.decodeIfPresent(String.self, forKey: .engine)) ?? ""
        displayName = try? c.decodeIfPresent(String.self, forKey: .displayName)
        shortName = try? c.decodeIfPresent(String.self, forKey: .shortName)
        iconKey = try? c.decodeIfPresent(String.self, forKey: .iconKey)
        protocolKind = try? c.decodeIfPresent(EngineProtocol.self, forKey: .protocolKind)
        category = try? c.decodeIfPresent(String.self, forKey: .category)
        sortOrder = try? c.decodeIfPresent(Int.self, forKey: .sortOrder)
        safetyTier = try? c.decodeIfPresent(EngineSafetyTier.self, forKey: .safetyTier)
        capabilities = try? c.decodeIfPresent(EngineCapabilities.self, forKey: .capabilities)
        modelPrefs = try? c.decodeIfPresent(EngineModelPrefs.self, forKey: .modelPrefs)
        enabled = try? c.decodeIfPresent(Bool.self, forKey: .enabled)
        installed = try? c.decodeIfPresent(Bool.self, forKey: .installed)
        version = try? c.decodeIfPresent(String.self, forKey: .version)
        activeAccountId = try? c.decodeIfPresent(String.self, forKey: .activeAccountId)
        activeAccountName = try? c.decodeIfPresent(String.self, forKey: .activeAccountName)
        routeKind = (try? c.decodeIfPresent(EngineRouteKind.self, forKey: .routeKind)) ?? .unknown
        routeLabel = try? c.decodeIfPresent(String.self, forKey: .routeLabel)
        accountLabel = try? c.decodeIfPresent(String.self, forKey: .accountLabel)
        quotaState = (try? c.decodeIfPresent(EngineQuotaState.self, forKey: .quotaState)) ?? .unavailable
        quota = try? c.decodeIfPresent(CockpitEngineQuota.self, forKey: .quota)
        quotaError = try? c.decodeIfPresent(String.self, forKey: .quotaError)
        modelCount = (try? c.decodeIfPresent(Int.self, forKey: .modelCount)) ?? 0
        accountsPreview = c.decodeFirst([EngineAccountPreview].self, forKeys: [.accountsPreview, .accounts]) ?? []
        poolSummary = try? c.decodeIfPresent(EnginePoolSummary.self, forKey: .poolSummary)
        usageSummary = try? c.decodeIfPresent(AccountUsageSummary.self, forKey: .usageSummary)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(engine, forKey: .engine)
        try c.encodeIfPresent(displayName, forKey: .displayName)
        try c.encodeIfPresent(shortName, forKey: .shortName)
        try c.encodeIfPresent(iconKey, forKey: .iconKey)
        try c.encodeIfPresent(protocolKind, forKey: .protocolKind)
        try c.encodeIfPresent(category, forKey: .category)
        try c.encodeIfPresent(sortOrder, forKey: .sortOrder)
        try c.encodeIfPresent(safetyTier, forKey: .safetyTier)
        try c.encodeIfPresent(capabilities, forKey: .capabilities)
        try c.encodeIfPresent(modelPrefs, forKey: .modelPrefs)
        try c.encodeIfPresent(enabled, forKey: .enabled)
        try c.encodeIfPresent(installed, forKey: .installed)
        try c.encodeIfPresent(version, forKey: .version)
        try c.encodeIfPresent(activeAccountId, forKey: .activeAccountId)
        try c.encodeIfPresent(activeAccountName, forKey: .activeAccountName)
        try c.encode(routeKind, forKey: .routeKind)
        try c.encodeIfPresent(routeLabel, forKey: .routeLabel)
        try c.encodeIfPresent(accountLabel, forKey: .accountLabel)
        try c.encode(quotaState, forKey: .quotaState)
        try c.encodeIfPresent(quota, forKey: .quota)
        try c.encodeIfPresent(quotaError, forKey: .quotaError)
        try c.encode(modelCount, forKey: .modelCount)
        try c.encode(accountsPreview, forKey: .accountsPreview)
        try c.encodeIfPresent(poolSummary, forKey: .poolSummary)
        try c.encodeIfPresent(usageSummary, forKey: .usageSummary)
    }
}

public struct CockpitEngineFullView: Codable, Equatable, Identifiable, Sendable {
    public struct NestedStatus: Codable, Equatable, Sendable {
        public let routeKind: EngineRouteKind
        public let routeLabel: String?
        public let quotaState: EngineQuotaState
        public let quota: CockpitEngineQuota?
        public let quotaError: String?
        public let modelCount: Int

        public init(
            routeKind: EngineRouteKind = .unknown,
            routeLabel: String? = nil,
            quotaState: EngineQuotaState = .unavailable,
            quota: CockpitEngineQuota? = nil,
            quotaError: String? = nil,
            modelCount: Int = 0
        ) {
            self.routeKind = routeKind
            self.routeLabel = routeLabel
            self.quotaState = quotaState
            self.quota = quota
            self.quotaError = quotaError
            self.modelCount = modelCount
        }

        enum CodingKeys: String, CodingKey {
            case routeKind, routeLabel, quotaState, quota, quotaError, modelCount
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            routeKind = (try? c.decodeIfPresent(EngineRouteKind.self, forKey: .routeKind)) ?? .unknown
            routeLabel = try? c.decodeIfPresent(String.self, forKey: .routeLabel)
            quotaState = (try? c.decodeIfPresent(EngineQuotaState.self, forKey: .quotaState)) ?? .unavailable
            quota = try? c.decodeIfPresent(CockpitEngineQuota.self, forKey: .quota)
            quotaError = try? c.decodeIfPresent(String.self, forKey: .quotaError)
            modelCount = (try? c.decodeIfPresent(Int.self, forKey: .modelCount)) ?? 0
        }
    }

    public let engine: String
    public let kind: String?
    public let protocolKind: EngineProtocol?
    public let displayName: String?
    public let shortName: String?
    public let iconKey: String?
    public let category: String?
    public let sortOrder: Int?
    public let safetyTier: EngineSafetyTier?
    public let capabilities: EngineCapabilities?
    public let modelPrefs: EngineModelPrefs?
    public let enabled: Bool
    public let installed: Bool
    public let version: String?
    public let selectedPath: String?
    public let activeAccountId: String?
    public let accounts: [EngineAccountPreview]
    public let poolSummary: EnginePoolSummary?
    public let status: NestedStatus?

    public var id: String { engine }

    public var preferredDisplayName: String {
        for candidate in [shortName, displayName] {
            if let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return engine
    }

    public var resolvedSafetyTier: EngineSafetyTier? {
        safetyTier ?? capabilities?.collaboration.safetyTier
    }

    public init(
        engine: String,
        kind: String? = nil,
        protocolKind: EngineProtocol? = nil,
        displayName: String? = nil,
        shortName: String? = nil,
        iconKey: String? = nil,
        category: String? = nil,
        sortOrder: Int? = nil,
        safetyTier: EngineSafetyTier? = nil,
        capabilities: EngineCapabilities? = nil,
        modelPrefs: EngineModelPrefs? = nil,
        enabled: Bool = true,
        installed: Bool = true,
        version: String? = nil,
        selectedPath: String? = nil,
        activeAccountId: String? = nil,
        accounts: [EngineAccountPreview] = [],
        poolSummary: EnginePoolSummary? = nil,
        status: NestedStatus? = nil
    ) {
        self.engine = engine
        self.kind = kind
        self.protocolKind = protocolKind
        self.displayName = displayName
        self.shortName = shortName
        self.iconKey = iconKey
        self.category = category
        self.sortOrder = sortOrder
        self.safetyTier = safetyTier
        self.capabilities = capabilities
        self.modelPrefs = modelPrefs
        self.enabled = enabled
        self.installed = installed
        self.version = version
        self.selectedPath = selectedPath
        self.activeAccountId = activeAccountId
        self.accounts = accounts
        self.poolSummary = poolSummary
        self.status = status
    }

    enum CodingKeys: String, CodingKey {
        case engine, kind, displayName, shortName, iconKey, category, sortOrder, safetyTier, capabilities, modelPrefs
        case protocolKind = "protocol"
        case enabled, installed, version, selectedPath, activeAccountId, accounts, poolSummary, status
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        engine = (try? c.decodeIfPresent(String.self, forKey: .engine)) ?? ""
        kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        protocolKind = try? c.decodeIfPresent(EngineProtocol.self, forKey: .protocolKind)
        displayName = try? c.decodeIfPresent(String.self, forKey: .displayName)
        shortName = try? c.decodeIfPresent(String.self, forKey: .shortName)
        iconKey = try? c.decodeIfPresent(String.self, forKey: .iconKey)
        category = try? c.decodeIfPresent(String.self, forKey: .category)
        sortOrder = try? c.decodeIfPresent(Int.self, forKey: .sortOrder)
        safetyTier = try? c.decodeIfPresent(EngineSafetyTier.self, forKey: .safetyTier)
        capabilities = try? c.decodeIfPresent(EngineCapabilities.self, forKey: .capabilities)
        modelPrefs = try? c.decodeIfPresent(EngineModelPrefs.self, forKey: .modelPrefs)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        installed = (try? c.decodeIfPresent(Bool.self, forKey: .installed)) ?? false
        version = try? c.decodeIfPresent(String.self, forKey: .version)
        selectedPath = try? c.decodeIfPresent(String.self, forKey: .selectedPath)
        activeAccountId = try? c.decodeIfPresent(String.self, forKey: .activeAccountId)
        accounts = (try? c.decodeIfPresent([EngineAccountPreview].self, forKey: .accounts)) ?? []
        poolSummary = try? c.decodeIfPresent(EnginePoolSummary.self, forKey: .poolSummary)
        status = try? c.decodeIfPresent(NestedStatus.self, forKey: .status)
    }
}

public struct CockpitEnginesResponse: Codable, Equatable, Sendable {
    public let engines: [CockpitEngineFullView]

    public init(engines: [CockpitEngineFullView] = []) {
        self.engines = engines
    }

    enum CodingKeys: String, CodingKey {
        case engines
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let list = try? single.decode([CockpitEngineFullView].self) {
            engines = list
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        engines = (try? c.decodeIfPresent([CockpitEngineFullView].self, forKey: .engines)) ?? []
    }
}

public struct SessionContextUsage: Codable, Equatable, Sendable {
    public let usedTokens: Int
    public let contextWindowTokens: Int?
    public let source: ModelProtocolSource?
    public let updatedAt: String?
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let cacheReadTokens: Int?
    public let cacheWriteTokens: Int?
    public let cacheHitRate: Double?

    public init(
        usedTokens: Int,
        contextWindowTokens: Int? = nil,
        source: ModelProtocolSource? = nil,
        updatedAt: String? = nil,
        inputTokens: Int? = nil,
        outputTokens: Int? = nil,
        cacheReadTokens: Int? = nil,
        cacheWriteTokens: Int? = nil,
        cacheHitRate: Double? = nil
    ) {
        self.usedTokens = usedTokens
        self.contextWindowTokens = contextWindowTokens
        self.source = source
        self.updatedAt = updatedAt
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.cacheHitRate = cacheHitRate
    }

    enum CodingKeys: String, CodingKey {
        case usedTokens, contextWindowTokens, source, updatedAt
        case inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens, cacheHitRate
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        usedTokens = (try? c.decodeIfPresent(Int.self, forKey: .usedTokens)) ?? 0
        contextWindowTokens = try? c.decodeIfPresent(Int.self, forKey: .contextWindowTokens)
        source = try? c.decodeIfPresent(ModelProtocolSource.self, forKey: .source)
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
        inputTokens = try? c.decodeIfPresent(Int.self, forKey: .inputTokens)
        outputTokens = try? c.decodeIfPresent(Int.self, forKey: .outputTokens)
        cacheReadTokens = try? c.decodeIfPresent(Int.self, forKey: .cacheReadTokens)
        cacheWriteTokens = try? c.decodeIfPresent(Int.self, forKey: .cacheWriteTokens)
        cacheHitRate = try? c.decodeIfPresent(Double.self, forKey: .cacheHitRate)
    }
}

public struct SessionNativeAgentRecord: Codable, Equatable, Sendable {
    public let attempt: Int
    public let engine: String?
    public let lastRound: Int?
    public let model: String?
    public let effort: String?

    public init(
        attempt: Int,
        engine: String? = nil,
        lastRound: Int? = nil,
        model: String? = nil,
        effort: String? = nil
    ) {
        self.attempt = attempt
        self.engine = engine
        self.lastRound = lastRound
        self.model = model
        self.effort = effort
    }

    enum CodingKeys: String, CodingKey {
        case attempt, engine, lastRound, model, effort
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        attempt = (try? c.decodeIfPresent(Int.self, forKey: .attempt)) ?? 1
        engine = try? c.decodeIfPresent(String.self, forKey: .engine)
        lastRound = try? c.decodeIfPresent(Int.self, forKey: .lastRound)
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        effort = try? c.decodeIfPresent(String.self, forKey: .effort)
    }
}

public struct SessionGoalCapabilities: Codable, Equatable, Sendable {
    public let supported: Bool
    public let canPauseResume: Bool
    public let canEdit: Bool
    public let supportsTokenBudget: Bool
    public let stateSync: String?
    public let unsupportedReason: String?

    public init(
        supported: Bool = true,
        canPauseResume: Bool = false,
        canEdit: Bool = false,
        supportsTokenBudget: Bool = false,
        stateSync: String? = nil,
        unsupportedReason: String? = nil
    ) {
        self.supported = supported
        self.canPauseResume = canPauseResume
        self.canEdit = canEdit
        self.supportsTokenBudget = supportsTokenBudget
        self.stateSync = stateSync
        self.unsupportedReason = unsupportedReason
    }

    enum CodingKeys: String, CodingKey {
        case supported, canPauseResume, canEdit, supportsTokenBudget, stateSync, unsupportedReason
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        supported = (try? c.decodeIfPresent(Bool.self, forKey: .supported)) ?? true
        canPauseResume = (try? c.decodeIfPresent(Bool.self, forKey: .canPauseResume)) ?? false
        canEdit = (try? c.decodeIfPresent(Bool.self, forKey: .canEdit)) ?? false
        supportsTokenBudget = (try? c.decodeIfPresent(Bool.self, forKey: .supportsTokenBudget)) ?? false
        stateSync = try? c.decodeIfPresent(String.self, forKey: .stateSync)
        unsupportedReason = try? c.decodeIfPresent(String.self, forKey: .unsupportedReason)
    }
}

public struct SafetyRedlineHit: Codable, Equatable, Identifiable, Sendable {
    public let code: String
    public let label: String
    public let reason: String
    public let matchedTarget: String?

    public var id: String { "\(code):\(matchedTarget ?? reason)" }

    public init(code: String, label: String, reason: String, matchedTarget: String? = nil) {
        self.code = code
        self.label = label
        self.reason = reason
        self.matchedTarget = matchedTarget
    }

    enum CodingKeys: String, CodingKey {
        case code, label, reason, matchedTarget
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = (try? c.decodeIfPresent(String.self, forKey: .code)) ?? "redline"
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? code
        reason = (try? c.decodeIfPresent(String.self, forKey: .reason)) ?? ""
        matchedTarget = try? c.decodeIfPresent(String.self, forKey: .matchedTarget)
    }
}

public struct HandoffDegradationItem: Codable, Equatable, Identifiable, Sendable {
    public let code: String
    public let message: String

    public var id: String { "\(code):\(message)" }

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }

    enum CodingKeys: String, CodingKey {
        case code, message
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = (try? c.decodeIfPresent(String.self, forKey: .code)) ?? "degradation"
        message = (try? c.decodeIfPresent(String.self, forKey: .message)) ?? ""
    }
}

public struct HandoffPreflightResponse: Codable, Equatable, Sendable {
    public let mode: String
    public let sourceEngine: String
    public let targetEngine: String
    public let targetCapabilities: EngineCapabilities?
    public let nativeResumeAvailable: Bool
    public let forceFreshBriefing: Bool
    public let degradations: [HandoffDegradationItem]
    public let noticeText: String?

    public init(
        mode: String = "inplace",
        sourceEngine: String = "",
        targetEngine: String = "",
        targetCapabilities: EngineCapabilities? = nil,
        nativeResumeAvailable: Bool = false,
        forceFreshBriefing: Bool = false,
        degradations: [HandoffDegradationItem] = [],
        noticeText: String? = nil
    ) {
        self.mode = mode
        self.sourceEngine = sourceEngine
        self.targetEngine = targetEngine
        self.targetCapabilities = targetCapabilities
        self.nativeResumeAvailable = nativeResumeAvailable
        self.forceFreshBriefing = forceFreshBriefing
        self.degradations = degradations
        self.noticeText = noticeText
    }

    enum CodingKeys: String, CodingKey {
        case mode, sourceEngine, targetEngine, targetCapabilities
        case nativeResumeAvailable, forceFreshBriefing, degradations, noticeText
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = (try? c.decodeIfPresent(String.self, forKey: .mode)) ?? "inplace"
        sourceEngine = (try? c.decodeIfPresent(String.self, forKey: .sourceEngine)) ?? ""
        targetEngine = (try? c.decodeIfPresent(String.self, forKey: .targetEngine)) ?? ""
        targetCapabilities = try? c.decodeIfPresent(EngineCapabilities.self, forKey: .targetCapabilities)
        nativeResumeAvailable = (try? c.decodeIfPresent(Bool.self, forKey: .nativeResumeAvailable)) ?? false
        forceFreshBriefing = (try? c.decodeIfPresent(Bool.self, forKey: .forceFreshBriefing)) ?? false
        degradations = (try? c.decodeIfPresent([HandoffDegradationItem].self, forKey: .degradations)) ?? []
        let rawNotice = try? c.decodeIfPresent(String.self, forKey: .noticeText)
        if let rawNotice, !rawNotice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            noticeText = rawNotice
        } else if !degradations.isEmpty {
            noticeText = degradations.map(\.message).filter { !$0.isEmpty }.joined(separator: "；")
        } else {
            noticeText = nil
        }
    }
}

public struct CollaborationReviewerSpec: Codable, Equatable, Identifiable, Sendable {
    public let agentId: String
    public let accountId: String?
    public let routeLabel: String?
    public let model: String?
    public let effort: String?
    public let focus: String?

    public var id: String { "\(agentId):\(accountId ?? ""):\(focus ?? "")" }

    public init(
        agentId: String,
        accountId: String? = nil,
        routeLabel: String? = nil,
        model: String? = nil,
        effort: String? = nil,
        focus: String? = nil
    ) {
        self.agentId = agentId
        self.accountId = accountId
        self.routeLabel = routeLabel
        self.model = model
        self.effort = effort
        self.focus = focus
    }
}

public struct CollaborationPresetSlot: Codable, Equatable, Identifiable, Sendable {
    public let role: String
    public let agentId: String?
    public let engine: String
    public let model: String?
    public let effort: String?
    public let mode: String?

    public var id: String { "\(engine):\(agentId ?? ""):\(role)" }

    public init(
        role: String,
        agentId: String? = nil,
        engine: String,
        model: String? = nil,
        effort: String? = nil,
        mode: String? = "readonly"
    ) {
        self.role = role
        self.agentId = agentId
        self.engine = engine
        self.model = model
        self.effort = effort
        self.mode = mode
    }

    enum CodingKeys: String, CodingKey {
        case role, agentId, engine, model, effort, mode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? ""
        agentId = try? c.decodeIfPresent(String.self, forKey: .agentId)
        engine = (try? c.decodeIfPresent(String.self, forKey: .engine)) ?? ""
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        effort = try? c.decodeIfPresent(String.self, forKey: .effort)
        mode = try? c.decodeIfPresent(String.self, forKey: .mode)
    }
}

public struct CollaborationPreset: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let description: String?
    public let primaryEngine: String?
    public let strategy: CollaborationStrategy
    public let defaultScope: String
    public let slots: [CollaborationPresetSlot]
    public let isBuiltin: Bool
    public let sortOrder: Int
    public let createdAt: String?
    public let updatedAt: String?

    public init(
        id: String,
        name: String,
        description: String? = nil,
        primaryEngine: String? = nil,
        strategy: CollaborationStrategy = .auto,
        defaultScope: String = "turn",
        slots: [CollaborationPresetSlot] = [],
        isBuiltin: Bool = false,
        sortOrder: Int = 100,
        createdAt: String? = nil,
        updatedAt: String? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.primaryEngine = primaryEngine
        self.strategy = strategy
        self.defaultScope = defaultScope
        self.slots = slots
        self.isBuiltin = isBuiltin
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, label, description, primaryEngine, strategy, defaultScope, slots, isBuiltin, sortOrder, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let resolvedId = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        id = resolvedId
        name = c.decodeFirst(String.self, forKeys: [.name, .label]) ?? resolvedId
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        primaryEngine = try? c.decodeIfPresent(String.self, forKey: .primaryEngine)
        strategy = (try? c.decodeIfPresent(CollaborationStrategy.self, forKey: .strategy)) ?? .auto
        defaultScope = (try? c.decodeIfPresent(String.self, forKey: .defaultScope)) ?? "turn"
        slots = (try? c.decodeIfPresent([CollaborationPresetSlot].self, forKey: .slots)) ?? []
        isBuiltin = (try? c.decodeIfPresent(Bool.self, forKey: .isBuiltin)) ?? false
        sortOrder = (try? c.decodeIfPresent(Int.self, forKey: .sortOrder)) ?? 100
        createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(primaryEngine, forKey: .primaryEngine)
        try c.encode(strategy, forKey: .strategy)
        try c.encode(defaultScope, forKey: .defaultScope)
        try c.encode(slots, forKey: .slots)
        try c.encode(isBuiltin, forKey: .isBuiltin)
        try c.encode(sortOrder, forKey: .sortOrder)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }
}

public struct CollaborationPresetsResponse: Codable, Equatable, Sendable {
    public let presets: [CollaborationPreset]

    public init(presets: [CollaborationPreset] = []) {
        self.presets = presets
    }

    enum CodingKeys: String, CodingKey {
        case presets
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let list = try? single.decode([CollaborationPreset].self) {
            presets = list
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        presets = (try? c.decodeIfPresent([CollaborationPreset].self, forKey: .presets)) ?? []
    }
}

public struct ProjectSummary: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let path: String?
    public let isGitRepo: Bool
    /// Open engine-keyed project account policies (`accountPolicies[engineId]`).
    public let accountPolicies: [String: ProjectAccountPolicy]?

    public init(
        id: String,
        name: String,
        path: String? = nil,
        isGitRepo: Bool = true,
        accountPolicies: [String: ProjectAccountPolicy]? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.isGitRepo = isGitRepo
        self.accountPolicies = accountPolicies
    }

    enum CodingKeys: String, CodingKey {
        case id, projectId, name, title, path, rootPath, repoPath, gitRoot, workspaceDir, cwd, isGitRepo, isGit, gitRepo, accountPolicies
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedId = c.decodeFirst(String.self, forKeys: [.id, .projectId, .name]) ?? UUID().uuidString
        id = decodedId
        name = c.decodeFirst(String.self, forKeys: [.name, .title]) ?? decodedId
        path = c.decodeFirst(String.self, forKeys: [.path, .gitRoot, .workspaceDir, .rootPath, .repoPath, .cwd])
        isGitRepo = c.decodeFirst(Bool.self, forKeys: [.isGitRepo, .isGit, .gitRepo]) ?? true
        accountPolicies = try? c.decodeIfPresent([String: ProjectAccountPolicy].self, forKey: .accountPolicies)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(path, forKey: .path)
        try c.encode(isGitRepo, forKey: .isGitRepo)
        try c.encodeIfPresent(accountPolicies, forKey: .accountPolicies)
    }
}

public struct ModelDescriptor: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let supportedEfforts: [String]
    public let defaultEffort: String?
    public let serviceTiers: [SessionServiceTierOption]
    public let defaultServiceTier: String?

    public init(
        id: String,
        label: String,
        supportedEfforts: [String] = [],
        defaultEffort: String? = nil,
        serviceTiers: [SessionServiceTierOption] = [],
        defaultServiceTier: String? = nil
    ) {
        self.id = id
        self.label = label
        self.supportedEfforts = supportedEfforts
        self.defaultEffort = defaultEffort
        self.serviceTiers = serviceTiers
        self.defaultServiceTier = defaultServiceTier
    }

    enum CodingKeys: String, CodingKey {
        case id, value, model, modelId, slug, name, label, displayName, title
        case supportedEfforts, efforts, reasoningEfforts, effortOptions
        case defaultEffort, defaultReasoningEffort
        case serviceTiers, defaultServiceTier
    }

    private struct EffortOptionObj: Decodable {
        let id: String?
        let value: String?
        let label: String?
        let name: String?
        var resolved: String? { value ?? id ?? name ?? label }
    }

    public init(from decoder: Decoder) throws {
        // Handle plain string model entries (e.g. ["claude-sonnet-4-5", ...])
        if let single = try? decoder.singleValueContainer(),
           let rawString = try? single.decode(String.self) {
            id = rawString
            label = rawString
            supportedEfforts = []
            defaultEffort = nil
            serviceTiers = []
            defaultServiceTier = nil
            return
        }

        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedId = c.decodeFirst(String.self, forKeys: [.id, .value, .model, .modelId, .slug, .name, .label]) ?? "unknown-model"
        id = decodedId
        label = c.decodeFirst(String.self, forKeys: [.label, .displayName, .name, .title]) ?? decodedId

        if let arr = c.decodeFirst([String].self, forKeys: [.supportedEfforts, .efforts, .reasoningEfforts, .effortOptions]) {
            supportedEfforts = arr
        } else if let objs = c.decodeFirst([EffortOptionObj].self, forKeys: [.supportedEfforts, .efforts, .reasoningEfforts, .effortOptions]) {
            supportedEfforts = objs.compactMap(\.resolved)
        } else {
            supportedEfforts = []
        }

        defaultEffort = c.decodeFirst(String.self, forKeys: [.defaultEffort, .defaultReasoningEffort])
        serviceTiers = (try? c.decodeIfPresent([SessionServiceTierOption].self, forKey: .serviceTiers)) ?? []
        defaultServiceTier = try? c.decodeIfPresent(String.self, forKey: .defaultServiceTier)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encode(supportedEfforts, forKey: .supportedEfforts)
        try c.encodeIfPresent(defaultEffort, forKey: .defaultEffort)
        if !serviceTiers.isEmpty {
            try c.encode(serviceTiers, forKey: .serviceTiers)
        }
        try c.encodeIfPresent(defaultServiceTier, forKey: .defaultServiceTier)
    }
}

public struct AgentDescriptor: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let engine: String?
    public let displayName: String?
    public let shortName: String?
    public let iconKey: String?
    public let protocolKind: EngineProtocol?
    public let category: String?
    public let sortOrder: Int?
    public let safetyTier: EngineSafetyTier?
    public let capabilities: EngineCapabilities?
    public let permissionMode: PermissionMode?
    public let defaultModel: String?
    public let allowCustomModel: Bool?
    public let models: [ModelDescriptor]
    public let accounts: [String]
    /// Allowed project IDs from Mac Core `agents[].projectIds`. `nil` means unrestricted.
    public let projectIds: [String]?

    /// Normalized engine identifier (e.g. `"claude-code"`, `"dsh"`, `"omp"`, `"custom:corp"`).
    public var resolvedEngine: String {
        if let engine, !engine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return engine
        }
        let lower = id.lowercased()
        if lower == "local-claude" { return "claude-code" }
        if lower == "local-codex" { return "codex" }
        if lower == "local-agy" { return "agy" }
        if lower.hasPrefix("local-") {
            return String(id.dropFirst("local-".count))
        }
        return id
    }

    /// Preferred compact label per MA-02 spec: `shortName ?? displayName ?? name`.
    public var preferredDisplayName: String {
        for candidate in [shortName, displayName, name] {
            if let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return id
    }

    public var fullDisplayName: String {
        for candidate in [displayName, name, shortName] {
            if let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return id
    }

    public var resolvedIconKey: String {
        if let iconKey, !iconKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return iconKey
        }
        return resolvedEngine
    }

    public var resolvedSafetyTier: EngineSafetyTier? {
        safetyTier ?? capabilities?.collaboration.safetyTier
    }

    public init(
        id: String,
        name: String,
        engine: String? = nil,
        displayName: String? = nil,
        shortName: String? = nil,
        iconKey: String? = nil,
        protocolKind: EngineProtocol? = nil,
        category: String? = nil,
        sortOrder: Int? = nil,
        safetyTier: EngineSafetyTier? = nil,
        capabilities: EngineCapabilities? = nil,
        permissionMode: PermissionMode? = nil,
        defaultModel: String? = nil,
        allowCustomModel: Bool? = nil,
        models: [ModelDescriptor] = [],
        accounts: [String] = [],
        projectIds: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.engine = engine
        self.displayName = displayName
        self.shortName = shortName
        self.iconKey = iconKey
        self.protocolKind = protocolKind
        self.category = category
        self.sortOrder = sortOrder
        self.safetyTier = safetyTier
        self.capabilities = capabilities
        self.permissionMode = permissionMode
        self.defaultModel = defaultModel
        self.allowCustomModel = allowCustomModel
        self.models = models
        self.accounts = accounts
        self.projectIds = projectIds
    }

    /// Returns a copy enriched with engine-level metadata (e.g. `sortOrder` / `capabilities` from `CockpitSnapshot.engines`).
    public func enriched(with status: CockpitEngineStatus) -> AgentDescriptor {
        AgentDescriptor(
            id: id,
            name: name,
            engine: engine ?? status.engine,
            displayName: displayName ?? status.displayName,
            shortName: shortName ?? status.shortName,
            iconKey: iconKey ?? status.iconKey,
            protocolKind: protocolKind ?? status.protocolKind,
            category: category ?? status.category,
            sortOrder: sortOrder ?? status.sortOrder,
            safetyTier: safetyTier ?? status.safetyTier,
            capabilities: capabilities ?? status.capabilities,
            permissionMode: permissionMode,
            defaultModel: defaultModel,
            allowCustomModel: allowCustomModel,
            models: models,
            accounts: accounts,
            projectIds: projectIds
        )
    }

    /// Returns true if this agent is admitted for `projectId` (or if `projectIds` is unrestricted).
    public func supports(projectId: String) -> Bool {
        guard !projectId.isEmpty else { return true }
        guard let projectIds else { return true }
        return projectIds.contains(projectId)
    }

    enum CodingKeys: String, CodingKey {
        case id, agentId, engineId, key, name, label, displayName, shortName, title
        case engine, iconKey, category, sortOrder, safetyTier, capabilities
        case protocolKind = "protocol"
        case permissionMode, defaultModel, allowCustomModel
        case models, availableModels, supportedModels, accounts, projectIds, projects
    }

    private struct AccountObj: Decodable {
        let id: String?
        let name: String?
        let label: String?
        let email: String?
        var resolved: String? { name ?? email ?? label ?? id }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedId = c.decodeFirst(String.self, forKeys: [.id, .agentId, .engineId, .key, .name]) ?? "unknown-agent"
        id = decodedId
        name = c.decodeFirst(String.self, forKeys: [.name, .label, .displayName, .title]) ?? decodedId
        engine = c.decodeFirst(String.self, forKeys: [.engine])
        displayName = c.decodeFirst(String.self, forKeys: [.displayName])
        shortName = c.decodeFirst(String.self, forKeys: [.shortName])
        iconKey = c.decodeFirst(String.self, forKeys: [.iconKey])
        protocolKind = try? c.decodeIfPresent(EngineProtocol.self, forKey: .protocolKind)
        category = c.decodeFirst(String.self, forKeys: [.category])
        sortOrder = c.decodeFirst(Int.self, forKeys: [.sortOrder])
        safetyTier = try? c.decodeIfPresent(EngineSafetyTier.self, forKey: .safetyTier)
        capabilities = try? c.decodeIfPresent(EngineCapabilities.self, forKey: .capabilities)
        permissionMode = try? c.decodeIfPresent(PermissionMode.self, forKey: .permissionMode)
        defaultModel = c.decodeFirst(String.self, forKeys: [.defaultModel])
        allowCustomModel = c.decodeFirst(Bool.self, forKeys: [.allowCustomModel])
        models = c.decodeFirst([ModelDescriptor].self, forKeys: [.models, .availableModels, .supportedModels]) ?? []
        if let stringAccounts = c.decodeFirst([String].self, forKeys: [.accounts]) {
            accounts = stringAccounts
        } else if let objAccounts = c.decodeFirst([AccountObj].self, forKeys: [.accounts]) {
            accounts = objAccounts.compactMap(\.resolved)
        } else {
            accounts = []
        }
        projectIds = c.decodeFirst([String].self, forKeys: [.projectIds, .projects])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(engine, forKey: .engine)
        try c.encodeIfPresent(displayName, forKey: .displayName)
        try c.encodeIfPresent(shortName, forKey: .shortName)
        try c.encodeIfPresent(iconKey, forKey: .iconKey)
        try c.encodeIfPresent(protocolKind, forKey: .protocolKind)
        try c.encodeIfPresent(category, forKey: .category)
        try c.encodeIfPresent(sortOrder, forKey: .sortOrder)
        try c.encodeIfPresent(safetyTier, forKey: .safetyTier)
        try c.encodeIfPresent(capabilities, forKey: .capabilities)
        try c.encodeIfPresent(permissionMode, forKey: .permissionMode)
        try c.encodeIfPresent(defaultModel, forKey: .defaultModel)
        try c.encodeIfPresent(allowCustomModel, forKey: .allowCustomModel)
        try c.encode(models, forKey: .models)
        try c.encode(accounts, forKey: .accounts)
        try c.encodeIfPresent(projectIds, forKey: .projectIds)
    }
}

public struct PendingApproval: Codable, Equatable, Identifiable, Sendable {
    public let requestId: String
    public let toolName: String
    public let command: String?
    public let summary: String?
    public let riskLevel: String?
    public let createdAt: String?
    public let safetyHits: [SafetyRedlineHit]

    public var id: String { requestId }

    public init(
        requestId: String,
        toolName: String,
        command: String? = nil,
        summary: String? = nil,
        riskLevel: String? = nil,
        createdAt: String? = nil,
        safetyHits: [SafetyRedlineHit] = []
    ) {
        self.requestId = requestId
        self.toolName = toolName
        self.command = command
        self.summary = summary
        self.riskLevel = riskLevel
        self.createdAt = createdAt
        self.safetyHits = safetyHits
    }

    enum CodingKeys: String, CodingKey {
        case requestId, id, toolName, tool, name, command, summary, message, riskLevel, createdAt, safetyHits
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId: String? = c.decodeFirst(String.self, forKeys: [.requestId, .id])
            ?? c.decodeFirst(Int.self, forKeys: [.requestId, .id]).map(String.init)
        guard let trimmedId = rawId?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedId.isEmpty else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "PendingApproval requires a non-empty server requestId/id"
                )
            )
        }
        requestId = trimmedId
        toolName = c.decodeFirst(String.self, forKeys: [.toolName, .tool, .name]) ?? "Tool"
        command = c.decodeFirst(String.self, forKeys: [.command])
        summary = c.decodeFirst(String.self, forKeys: [.summary, .message])
        riskLevel = c.decodeFirst(String.self, forKeys: [.riskLevel])
        createdAt = c.decodeFirst(String.self, forKeys: [.createdAt])
        safetyHits = (try? c.decodeIfPresent([SafetyRedlineHit].self, forKey: .safetyHits)) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(requestId, forKey: .requestId)
        try c.encode(toolName, forKey: .toolName)
        try c.encodeIfPresent(command, forKey: .command)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encodeIfPresent(riskLevel, forKey: .riskLevel)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
        if !safetyHits.isEmpty {
            try c.encode(safetyHits, forKey: .safetyHits)
        }
    }
}

public struct StructuredQuestionOption: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let description: String?

    public init(id: String, label: String, description: String? = nil) {
        self.id = id
        self.label = label
        self.description = description
    }

    enum CodingKeys: String, CodingKey {
        case id, value, label, name, description
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let raw = try? single.decode(String.self) {
            id = raw
            label = raw
            description = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedLabel = c.decodeFirst(String.self, forKeys: [.label, .name, .value, .id]) ?? ""
        label = decodedLabel
        id = c.decodeFirst(String.self, forKeys: [.id, .value]) ?? decodedLabel
        description = c.decodeFirst(String.self, forKeys: [.description])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encodeIfPresent(description, forKey: .description)
    }
}

public struct StructuredQuestionItem: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let header: String?
    public let prompt: String
    public let options: [StructuredQuestionOption]
    public let allowCustomText: Bool
    public let isSecret: Bool

    public init(
        id: String,
        header: String? = nil,
        prompt: String,
        options: [StructuredQuestionOption] = [],
        allowCustomText: Bool = true,
        isSecret: Bool = false
    ) {
        self.id = id
        self.header = header
        self.prompt = prompt
        self.options = options
        self.allowCustomText = allowCustomText
        self.isSecret = isSecret
    }

    enum CodingKeys: String, CodingKey {
        case id, prompt, question, text, header, options, allowCustomText, isOther, isSecret
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        header = c.decodeFirst(String.self, forKeys: [.header])
        let text = c.decodeFirst(String.self, forKeys: [.prompt, .question, .text, .header]) ?? ""
        prompt = text
        id = c.decodeFirst(String.self, forKeys: [.id]) ?? text
        options = c.decodeFirst([StructuredQuestionOption].self, forKeys: [.options]) ?? []
        allowCustomText = c.decodeFirst(Bool.self, forKeys: [.allowCustomText, .isOther]) ?? true
        isSecret = c.decodeFirst(Bool.self, forKeys: [.isSecret]) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(header, forKey: .header)
        try c.encode(prompt, forKey: .prompt)
        try c.encode(options, forKey: .options)
        try c.encode(allowCustomText, forKey: .allowCustomText)
        if isSecret {
            try c.encode(isSecret, forKey: .isSecret)
        }
    }
}

public struct PendingQuestion: Codable, Equatable, Identifiable, Sendable {
    public let requestId: String
    public let title: String?
    public let questions: [StructuredQuestionItem]
    public let createdAt: String?

    public var id: String { requestId }

    public init(
        requestId: String,
        title: String? = nil,
        questions: [StructuredQuestionItem],
        createdAt: String? = nil
    ) {
        self.requestId = requestId
        self.title = title
        self.questions = questions
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case requestId, id, title, questions, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId: String? = c.decodeFirst(String.self, forKeys: [.requestId, .id])
            ?? c.decodeFirst(Int.self, forKeys: [.requestId, .id]).map(String.init)
        guard let trimmedId = rawId?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedId.isEmpty else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "PendingQuestion requires a non-empty server requestId/id"
                )
            )
        }
        requestId = trimmedId
        title = c.decodeFirst(String.self, forKeys: [.title])
        questions = c.decodeFirst([StructuredQuestionItem].self, forKeys: [.questions]) ?? []
        createdAt = c.decodeFirst(String.self, forKeys: [.createdAt])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(requestId, forKey: .requestId)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encode(questions, forKey: .questions)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
    }
}

public struct GoalState: Codable, Equatable, Sendable {
    public let active: Bool
    public let paused: Bool
    public let status: String?
    public let objective: String?
    public let startedAt: String?
    public let elapsedSeconds: Int
    public let tokenBudget: Int?
    public let tokensUsed: Int?
    public let capabilities: SessionGoalCapabilities?

    public init(
        active: Bool = false,
        paused: Bool = false,
        status: String? = nil,
        objective: String? = nil,
        startedAt: String? = nil,
        elapsedSeconds: Int = 0,
        tokenBudget: Int? = nil,
        tokensUsed: Int? = nil,
        capabilities: SessionGoalCapabilities? = nil
    ) {
        self.active = active
        self.paused = paused
        self.status = status
        self.objective = objective
        self.startedAt = startedAt
        self.elapsedSeconds = elapsedSeconds
        self.tokenBudget = tokenBudget
        self.tokensUsed = tokensUsed
        self.capabilities = capabilities
    }

    enum CodingKeys: String, CodingKey {
        case active, paused, status, objective, startedAt, elapsedSeconds, timeUsedSeconds, tokenBudget, tokensUsed, capabilities
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedStatus = try? c.decodeIfPresent(String.self, forKey: .status)
        status = decodedStatus
        if let explicitActive = try? c.decodeIfPresent(Bool.self, forKey: .active) {
            active = explicitActive
        } else if let decodedStatus {
            active = decodedStatus.lowercased() != "complete"
        } else {
            active = false
        }
        if let explicitPaused = try? c.decodeIfPresent(Bool.self, forKey: .paused) {
            paused = explicitPaused
        } else {
            paused = decodedStatus?.lowercased() == "paused"
        }
        objective = try? c.decodeIfPresent(String.self, forKey: .objective)
        startedAt = try? c.decodeIfPresent(String.self, forKey: .startedAt)
        elapsedSeconds = c.decodeFirst(Int.self, forKeys: [.elapsedSeconds, .timeUsedSeconds]) ?? 0
        tokenBudget = try? c.decodeIfPresent(Int.self, forKey: .tokenBudget)
        tokensUsed = try? c.decodeIfPresent(Int.self, forKey: .tokensUsed)
        capabilities = try? c.decodeIfPresent(SessionGoalCapabilities.self, forKey: .capabilities)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(active, forKey: .active)
        try c.encode(paused, forKey: .paused)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(objective, forKey: .objective)
        try c.encodeIfPresent(startedAt, forKey: .startedAt)
        try c.encode(elapsedSeconds, forKey: .elapsedSeconds)
        try c.encodeIfPresent(tokenBudget, forKey: .tokenBudget)
        try c.encodeIfPresent(tokensUsed, forKey: .tokensUsed)
        try c.encodeIfPresent(capabilities, forKey: .capabilities)
    }
}

/// Represents Mac Core `item.session.pendingSwitch` (agent handoff state).
public struct QueuedHandoff: Codable, Equatable, Sendable {
    public let requestId: String
    public let agentId: String
    public let fromAgentId: String?
    public let note: String?
    public let requestedAt: String?
    public let blocked: String?
    public let fresh: Bool?

    /// Compatibility alias for `agentId`.
    public var targetAgentId: String { agentId }

    public init(
        requestId: String,
        agentId: String,
        fromAgentId: String? = nil,
        note: String? = nil,
        requestedAt: String? = nil,
        blocked: String? = nil,
        fresh: Bool? = nil
    ) {
        self.requestId = requestId
        self.agentId = agentId
        self.fromAgentId = fromAgentId
        self.note = note
        self.requestedAt = requestedAt
        self.blocked = blocked
        self.fresh = fresh
    }

    public init(requestId: String, targetAgentId: String, note: String? = nil) {
        self.init(requestId: requestId, agentId: targetAgentId, note: note)
    }

    enum CodingKeys: String, CodingKey {
        case requestId, agentId, targetAgentId, fromAgentId, note, requestedAt, blocked, fresh
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestId = c.decodeFirst(String.self, forKeys: [.requestId]) ?? ""
        agentId = c.decodeFirst(String.self, forKeys: [.agentId, .targetAgentId]) ?? ""
        fromAgentId = c.decodeFirst(String.self, forKeys: [.fromAgentId])
        note = c.decodeFirst(String.self, forKeys: [.note])
        requestedAt = c.decodeFirst(String.self, forKeys: [.requestedAt])
        blocked = c.decodeFirst(String.self, forKeys: [.blocked])
        fresh = c.decodeFirst(Bool.self, forKeys: [.fresh])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(requestId, forKey: .requestId)
        try c.encode(agentId, forKey: .agentId)
        try c.encodeIfPresent(fromAgentId, forKey: .fromAgentId)
        try c.encodeIfPresent(note, forKey: .note)
        try c.encodeIfPresent(requestedAt, forKey: .requestedAt)
        try c.encodeIfPresent(blocked, forKey: .blocked)
        try c.encodeIfPresent(fresh, forKey: .fresh)
    }
}

// MARK: - Session Faults & Collaboration 3.0 Protocol Models

/// Backward-tolerant fault classification aligned with Core `SessionFaultKindSchema`.
/// Critically distinguishes `client_not_allowed` (403 channel rejected client) from `auth` (401 credential expired).
public enum SessionFaultKind: Codable, Equatable, Hashable, Sendable {
    case network
    case auth
    case quota
    case clientNotAllowed
    case forbidden
    case modelUnavailable
    case userCancelled
    case processFatal
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "network": self = .network
        case "auth": self = .auth
        case "quota": self = .quota
        case "client_not_allowed": self = .clientNotAllowed
        case "forbidden": self = .forbidden
        case "model_unavailable": self = .modelUnavailable
        case "user_cancelled": self = .userCancelled
        case "process_fatal": self = .processFatal
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .network: return "network"
        case .auth: return "auth"
        case .quota: return "quota"
        case .clientNotAllowed: return "client_not_allowed"
        case .forbidden: return "forbidden"
        case .modelUnavailable: return "model_unavailable"
        case .userCancelled: return "user_cancelled"
        case .processFatal: return "process_fatal"
        case .other(let raw): return raw
        }
    }

    /// True ONLY for genuine authentication/credential expiry (`401 auth`).
    /// Explicitly false for `client_not_allowed` and `forbidden` so UI never misleads the user to re-login.
    public var isCredentialFailure: Bool {
        self == .auth
    }

    public func displayTitle(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch self {
        case .clientNotAllowed: return language.t("403 · 渠道拒绝客户端", "403 · Channel Rejected Client")
        case .forbidden: return language.t("403 · 权限拒绝", "403 · Forbidden")
        case .auth: return language.t("401 · 认证失效", "401 · Auth Expired")
        case .quota: return language.t("429 · 额度不足", "429 · Quota Exceeded")
        case .modelUnavailable: return language.t("模型不可用", "Model Unavailable")
        case .network: return language.t("网络超时", "Network Timeout")
        case .userCancelled: return language.t("用户取消", "User Cancelled")
        case .processFatal: return language.t("异常中断", "Process Fatal")
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SessionFaultKind(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public struct SessionFault: Codable, Equatable, Sendable {
    public let kind: SessionFaultKind
    public let summary: String
    public let detail: String?
    public let at: String?
    public let recoverable: Bool
    public let recoveryMode: String?
    public let accountId: String?
    public let accountLabel: String?
    public let accountKind: String?

    public init(
        kind: SessionFaultKind,
        summary: String,
        detail: String? = nil,
        at: String? = nil,
        recoverable: Bool = false,
        recoveryMode: String? = nil,
        accountId: String? = nil,
        accountLabel: String? = nil,
        accountKind: String? = nil
    ) {
        self.kind = kind
        self.summary = summary
        self.detail = detail
        self.at = at
        self.recoverable = recoverable
        self.recoveryMode = recoveryMode
        self.accountId = accountId
        self.accountLabel = accountLabel
        self.accountKind = accountKind
    }

    enum CodingKeys: String, CodingKey {
        case kind, summary, detail, at, recoverable, recoveryMode, accountId, accountLabel, accountKind
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decodeIfPresent(SessionFaultKind.self, forKey: .kind)) ?? .other("unknown")
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        detail = try? c.decodeIfPresent(String.self, forKey: .detail)
        at = try? c.decodeIfPresent(String.self, forKey: .at)
        recoverable = (try? c.decodeIfPresent(Bool.self, forKey: .recoverable)) ?? false
        recoveryMode = try? c.decodeIfPresent(String.self, forKey: .recoveryMode)
        accountId = try? c.decodeIfPresent(String.self, forKey: .accountId)
        accountLabel = try? c.decodeIfPresent(String.self, forKey: .accountLabel)
        accountKind = try? c.decodeIfPresent(String.self, forKey: .accountKind)
    }
}

/// Pre-delegation user confirmation tier for Collaboration 3.0.
public enum CollaborationConfirmationMode: Codable, Equatable, Hashable, Sendable {
    case never
    case next
    case model
    case always
    case other(String)

    public static let standardCases: [CollaborationConfirmationMode] = [.never, .next, .model, .always]

    public init(rawValue: String) {
        switch rawValue {
        case "never": self = .never
        case "next": self = .next
        case "model": self = .model
        case "always": self = .always
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .never: return "never"
        case .next: return "next"
        case .model: return "model"
        case .always: return "always"
        case .other(let raw): return raw
        }
    }

    public func displayTitle(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch self {
        case .never: return language.t("不打扰", "Never")
        case .next: return language.t("下一次", "Next")
        case .model: return language.t("指定模型", "By Model")
        case .always: return language.t("每次", "Always")
        case .other(let raw): return raw
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CollaborationConfirmationMode(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

/// Read-only desensitized route entry from `GET /api/v1/collaboration/routes`.
public struct CollaborationRoute: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let agentId: String
    public let name: String
    public let engine: String
    public let tier: Int
    public let model: String
    public let effort: String?
    public let accountId: String?
    public let accountLabel: String
    public let routeLabel: String
    public let channel: String
    public let unavailable: String?
    public let unverified: Bool?
    public let cannotPinModel: Bool?
    public let fixedAccount: Bool?
    public let restrictedSince: String?

    public var isAvailable: Bool {
        unavailable?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
    }

    public func tierBadgeTitle(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch tier {
        case 1: return language.t("L1 沙箱", "L1 Sandbox")
        case 2: return language.t("L2 审批拦截", "L2 Host Gate")
        case 3: return language.t("L3 快照", "L3 Snapshot")
        default: return "L\(tier)"
        }
    }

    public init(
        id: String,
        agentId: String,
        name: String,
        engine: String,
        tier: Int = 2,
        model: String = "default",
        effort: String? = nil,
        accountId: String? = nil,
        accountLabel: String = "",
        routeLabel: String = "",
        channel: String = "unknown",
        unavailable: String? = nil,
        unverified: Bool? = nil,
        cannotPinModel: Bool? = nil,
        fixedAccount: Bool? = nil,
        restrictedSince: String? = nil
    ) {
        self.id = id
        self.agentId = agentId
        self.name = name
        self.engine = engine
        self.tier = tier
        self.model = model
        self.effort = effort
        self.accountId = accountId
        self.accountLabel = accountLabel
        self.routeLabel = routeLabel
        self.channel = channel
        self.unavailable = unavailable
        self.unverified = unverified
        self.cannotPinModel = cannotPinModel
        self.fixedAccount = fixedAccount
        self.restrictedSince = restrictedSince
    }

    enum CodingKeys: String, CodingKey {
        case id, agentId, name, engine, tier, model, effort, accountId
        case accountLabel, routeLabel, channel, unavailable, unverified
        case cannotPinModel, fixedAccount, restrictedSince
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let resolvedId = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        id = resolvedId
        agentId = (try? c.decodeIfPresent(String.self, forKey: .agentId)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? agentId
        engine = (try? c.decodeIfPresent(String.self, forKey: .engine)) ?? ""
        tier = (try? c.decodeIfPresent(Int.self, forKey: .tier)) ?? 2
        model = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? "default"
        effort = try? c.decodeIfPresent(String.self, forKey: .effort)
        accountId = try? c.decodeIfPresent(String.self, forKey: .accountId)
        accountLabel = (try? c.decodeIfPresent(String.self, forKey: .accountLabel)) ?? ""
        routeLabel = (try? c.decodeIfPresent(String.self, forKey: .routeLabel)) ?? ""
        channel = (try? c.decodeIfPresent(String.self, forKey: .channel)) ?? "unknown"
        unavailable = try? c.decodeIfPresent(String.self, forKey: .unavailable)
        unverified = try? c.decodeIfPresent(Bool.self, forKey: .unverified)
        cannotPinModel = try? c.decodeIfPresent(Bool.self, forKey: .cannotPinModel)
        fixedAccount = try? c.decodeIfPresent(Bool.self, forKey: .fixedAccount)
        restrictedSince = try? c.decodeIfPresent(String.self, forKey: .restrictedSince)
    }
}

public struct CollaborationRoutesResponse: Codable, Equatable, Sendable {
    public let routes: [CollaborationRoute]

    public init(routes: [CollaborationRoute] = []) {
        self.routes = routes
    }

    enum CodingKeys: String, CodingKey {
        case routes
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let list = try? single.decode([CollaborationRoute].self) {
            routes = list
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        routes = (try? c.decodeIfPresent([CollaborationRoute].self, forKey: .routes)) ?? []
    }
}

public struct CollaborationRouteLock: Codable, Equatable, Sendable {
    public let agentId: String?
    public let model: String?
    public let effort: String?
    public let accountId: String?
    public let routeLabel: String?

    public init(
        agentId: String? = nil,
        model: String? = nil,
        effort: String? = nil,
        accountId: String? = nil,
        routeLabel: String? = nil
    ) {
        self.agentId = agentId
        self.model = model
        self.effort = effort
        self.accountId = accountId
        self.routeLabel = routeLabel
    }

    public var isEmpty: Bool {
        agentId == nil && model == nil && effort == nil && accountId == nil && routeLabel == nil
    }
}

public struct CollaborationFinding: Codable, Equatable, Identifiable, Sendable {
    public let decision: String
    public let evidence: String
    public let reason: String
    public let verification: String?

    public var id: String { "\(decision):\(evidence):\(reason)" }

    public var isSatisfied: Bool {
        if decision == "rejected" { return true }
        if decision == "adopted" {
            return !(verification?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        return false
    }

    public init(decision: String, evidence: String, reason: String, verification: String? = nil) {
        self.decision = decision
        self.evidence = evidence
        self.reason = reason
        self.verification = verification
    }
}

public struct CollaborationSupplement: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let text: String
    public let at: String

    public init(id: String, text: String, at: String) {
        self.id = id
        self.text = text
        self.at = at
    }
}

/// Actual execution facts for a delegation attempt (`DelegationExecution` in Core).
public struct DelegationExecution: Codable, Equatable, Sendable {
    public let stageAttempt: Int
    public let inputSeq: Int
    public let requestedModel: String?
    public let requestedEffort: String?
    public let reportedModel: String?
    public let reportedEffort: String?
    public let accountLabel: String?
    public let routeLabel: String?
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let durationMs: Int?

    public init(
        stageAttempt: Int = 1,
        inputSeq: Int = 0,
        requestedModel: String? = nil,
        requestedEffort: String? = nil,
        reportedModel: String? = nil,
        reportedEffort: String? = nil,
        accountLabel: String? = nil,
        routeLabel: String? = nil,
        inputTokens: Int? = nil,
        outputTokens: Int? = nil,
        durationMs: Int? = nil
    ) {
        self.stageAttempt = stageAttempt
        self.inputSeq = inputSeq
        self.requestedModel = requestedModel
        self.requestedEffort = requestedEffort
        self.reportedModel = reportedModel
        self.reportedEffort = reportedEffort
        self.accountLabel = accountLabel
        self.routeLabel = routeLabel
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.durationMs = durationMs
    }

    enum CodingKeys: String, CodingKey {
        case stageAttempt, inputSeq, requestedModel, requestedEffort
        case reportedModel, reportedEffort, accountLabel, routeLabel
        case inputTokens, outputTokens, durationMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stageAttempt = (try? c.decodeIfPresent(Int.self, forKey: .stageAttempt)) ?? 1
        inputSeq = (try? c.decodeIfPresent(Int.self, forKey: .inputSeq)) ?? 0
        requestedModel = try? c.decodeIfPresent(String.self, forKey: .requestedModel)
        requestedEffort = try? c.decodeIfPresent(String.self, forKey: .requestedEffort)
        reportedModel = try? c.decodeIfPresent(String.self, forKey: .reportedModel)
        reportedEffort = try? c.decodeIfPresent(String.self, forKey: .reportedEffort)
        accountLabel = try? c.decodeIfPresent(String.self, forKey: .accountLabel)
        routeLabel = try? c.decodeIfPresent(String.self, forKey: .routeLabel)
        inputTokens = try? c.decodeIfPresent(Int.self, forKey: .inputTokens)
        outputTokens = try? c.decodeIfPresent(Int.self, forKey: .outputTokens)
        durationMs = try? c.decodeIfPresent(Int.self, forKey: .durationMs)
    }
}

/// Collaboration 3.0 per-delegation task metadata (`delegation.task`).
public struct CollaborationTask: Codable, Equatable, Sendable {
    public let revision: Int
    public let runNo: Int
    public let attemptNo: Int
    public let recoveries: Int
    public let policyRevision: Int?
    public let owner: String
    public let origin: String
    public let intent: String?
    public let expected: String?
    public let locks: CollaborationRouteLock?
    public let slot: String?
    public let reviewKey: String?
    public let route: CollaborationRoute?
    public let minProtection: Int
    public let relayStopped: Bool?
    public let hold: String?
    public let stopping: Bool?
    public let waived: Bool?
    public let startedCount: Int
    public let lastAction: String?
    public let lastFault: SessionFaultKind?
    public let findings: [CollaborationFinding]?
    public let supplements: [CollaborationSupplement]?
    public let approvedRevision: Int?
    public let safeToRepeat: Bool?
    public let recoveryReserved: Bool?
    public let stopped: Bool?
    public let evidence: String?

    public var isUserOwned: Bool { owner == "user" }

    public var isHandled: Bool {
        guard let findings, !findings.isEmpty else { return false }
        return findings.allSatisfy(\.isSatisfied)
    }

    public init(
        revision: Int = 1,
        runNo: Int = 1,
        attemptNo: Int = 1,
        recoveries: Int = 0,
        policyRevision: Int? = nil,
        owner: String = "agent",
        origin: String = "auto",
        intent: String? = nil,
        expected: String? = nil,
        locks: CollaborationRouteLock? = nil,
        slot: String? = nil,
        reviewKey: String? = nil,
        route: CollaborationRoute? = nil,
        minProtection: Int = 2,
        relayStopped: Bool? = nil,
        hold: String? = nil,
        stopping: Bool? = nil,
        waived: Bool? = nil,
        startedCount: Int = 0,
        lastAction: String? = nil,
        lastFault: SessionFaultKind? = nil,
        findings: [CollaborationFinding]? = nil,
        supplements: [CollaborationSupplement]? = nil,
        approvedRevision: Int? = nil,
        safeToRepeat: Bool? = nil,
        recoveryReserved: Bool? = nil,
        stopped: Bool? = nil,
        evidence: String? = nil
    ) {
        self.revision = revision
        self.runNo = runNo
        self.attemptNo = attemptNo
        self.recoveries = recoveries
        self.policyRevision = policyRevision
        self.owner = owner
        self.origin = origin
        self.intent = intent
        self.expected = expected
        self.locks = locks
        self.slot = slot
        self.reviewKey = reviewKey
        self.route = route
        self.minProtection = minProtection
        self.relayStopped = relayStopped
        self.hold = hold
        self.stopping = stopping
        self.waived = waived
        self.startedCount = startedCount
        self.lastAction = lastAction
        self.lastFault = lastFault
        self.findings = findings
        self.supplements = supplements
        self.approvedRevision = approvedRevision
        self.safeToRepeat = safeToRepeat
        self.recoveryReserved = recoveryReserved
        self.stopped = stopped
        self.evidence = evidence
    }

    /// Returns a copy with `hold` cleared (used exclusively by local start-approval tombstone sanitization
    /// for the matching `(revision, runNo, attemptNo)` so `primaryAttention` does not resurface the same start hold).
    public func clearingHold() -> CollaborationTask {
        guard hold != nil else { return self }
        return CollaborationTask(
            revision: revision,
            runNo: runNo,
            attemptNo: attemptNo,
            recoveries: recoveries,
            policyRevision: policyRevision,
            owner: owner,
            origin: origin,
            intent: intent,
            expected: expected,
            locks: locks,
            slot: slot,
            reviewKey: reviewKey,
            route: route,
            minProtection: minProtection,
            relayStopped: relayStopped,
            hold: nil,
            stopping: stopping,
            waived: waived,
            startedCount: startedCount,
            lastAction: lastAction,
            lastFault: lastFault,
            findings: findings,
            supplements: supplements,
            approvedRevision: approvedRevision,
            safeToRepeat: safeToRepeat,
            recoveryReserved: recoveryReserved,
            stopped: stopped,
            evidence: evidence
        )
    }

    enum CodingKeys: String, CodingKey {
        case revision, runNo, attemptNo, recoveries, policyRevision, owner, origin
        case intent, expected, locks, slot, reviewKey, route, minProtection
        case relayStopped, hold, stopping, waived, startedCount, lastAction, lastFault
        case findings, supplements, approvedRevision, safeToRepeat, recoveryReserved, stopped, evidence
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        revision = (try? c.decodeIfPresent(Int.self, forKey: .revision)) ?? 1
        runNo = (try? c.decodeIfPresent(Int.self, forKey: .runNo)) ?? 1
        attemptNo = (try? c.decodeIfPresent(Int.self, forKey: .attemptNo)) ?? 1
        recoveries = (try? c.decodeIfPresent(Int.self, forKey: .recoveries)) ?? 0
        policyRevision = try? c.decodeIfPresent(Int.self, forKey: .policyRevision)
        owner = (try? c.decodeIfPresent(String.self, forKey: .owner)) ?? "agent"
        origin = (try? c.decodeIfPresent(String.self, forKey: .origin)) ?? "auto"
        intent = try? c.decodeIfPresent(String.self, forKey: .intent)
        expected = try? c.decodeIfPresent(String.self, forKey: .expected)
        locks = try? c.decodeIfPresent(CollaborationRouteLock.self, forKey: .locks)
        slot = try? c.decodeIfPresent(String.self, forKey: .slot)
        reviewKey = try? c.decodeIfPresent(String.self, forKey: .reviewKey)
        route = try? c.decodeIfPresent(CollaborationRoute.self, forKey: .route)
        minProtection = (try? c.decodeIfPresent(Int.self, forKey: .minProtection)) ?? 2
        relayStopped = try? c.decodeIfPresent(Bool.self, forKey: .relayStopped)
        hold = try? c.decodeIfPresent(String.self, forKey: .hold)
        stopping = try? c.decodeIfPresent(Bool.self, forKey: .stopping)
        waived = try? c.decodeIfPresent(Bool.self, forKey: .waived)
        startedCount = (try? c.decodeIfPresent(Int.self, forKey: .startedCount)) ?? 0
        lastAction = try? c.decodeIfPresent(String.self, forKey: .lastAction)
        lastFault = try? c.decodeIfPresent(SessionFaultKind.self, forKey: .lastFault)
        findings = try? c.decodeIfPresent([CollaborationFinding].self, forKey: .findings)
        supplements = try? c.decodeIfPresent([CollaborationSupplement].self, forKey: .supplements)
        approvedRevision = try? c.decodeIfPresent(Int.self, forKey: .approvedRevision)
        safeToRepeat = try? c.decodeIfPresent(Bool.self, forKey: .safeToRepeat)
        recoveryReserved = try? c.decodeIfPresent(Bool.self, forKey: .recoveryReserved)
        stopped = try? c.decodeIfPresent(Bool.self, forKey: .stopped)
        evidence = try? c.decodeIfPresent(String.self, forKey: .evidence)
    }
}

public struct CollaborationUsageSummary: Codable, Equatable, Sendable {
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let measuredAttempts: Int
    public let unknownAttempts: Int

    public init(
        inputTokens: Int? = nil,
        outputTokens: Int? = nil,
        measuredAttempts: Int = 0,
        unknownAttempts: Int = 0
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.measuredAttempts = measuredAttempts
        self.unknownAttempts = unknownAttempts
    }

    enum CodingKeys: String, CodingKey {
        case inputTokens, outputTokens, measuredAttempts, unknownAttempts
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        inputTokens = try? c.decodeIfPresent(Int.self, forKey: .inputTokens)
        outputTokens = try? c.decodeIfPresent(Int.self, forKey: .outputTokens)
        measuredAttempts = (try? c.decodeIfPresent(Int.self, forKey: .measuredAttempts)) ?? 0
        unknownAttempts = (try? c.decodeIfPresent(Int.self, forKey: .unknownAttempts)) ?? 0
    }
}

public struct ChainExecutionSummary: Codable, Equatable, Sendable {
    public let chainId: String
    public let used: Int
    public let limit: Int
    public let startedCount: Int
    public let usage: CollaborationUsageSummary

    public init(
        chainId: String,
        used: Int = 0,
        limit: Int = 6,
        startedCount: Int = 0,
        usage: CollaborationUsageSummary = CollaborationUsageSummary()
    ) {
        self.chainId = chainId
        self.used = used
        self.limit = limit
        self.startedCount = startedCount
        self.usage = usage
    }

    enum CodingKeys: String, CodingKey {
        case chainId, used, limit, startedCount, usage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        chainId = (try? c.decodeIfPresent(String.self, forKey: .chainId)) ?? ""
        used = (try? c.decodeIfPresent(Int.self, forKey: .used)) ?? 0
        limit = (try? c.decodeIfPresent(Int.self, forKey: .limit)) ?? 6
        startedCount = (try? c.decodeIfPresent(Int.self, forKey: .startedCount)) ?? 0
        usage = (try? c.decodeIfPresent(CollaborationUsageSummary.self, forKey: .usage)) ?? CollaborationUsageSummary()
    }
}

public enum TaskCommandAction: String, Codable, Equatable, Sendable {
    case takeover
    case handback
    case returnResult = "return"
    case stopRelay = "stop-relay"
    case cancel
    case approve
    case deny
    case reassign
    case process
    case waive

    public func displayTitle(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch self {
        case .takeover: return language.t("接管", "Take Over")
        case .handback: return language.t("交还继续", "Hand Back")
        case .returnResult: return language.t("回传结果", "Return Result")
        case .stopRelay: return language.t("停止接力", "Stop Relay")
        case .cancel: return language.t("终止任务", "Cancel")
        case .approve: return language.t("批准本次", "Approve")
        case .deny: return language.t("拒绝", "Deny")
        case .reassign: return language.t("本次改派", "Reassign")
        case .process: return language.t("记录处理结论", "Process")
        case .waive: return language.t("撤销要求", "Waive")
        }
    }
}

/// Strict wire body for `POST /api/v1/delegations/:id/control` (`TaskCommandSchema.strict()`).
public struct TaskCommand: Codable, Equatable, Sendable {
    public let requestId: String
    public let revision: Int
    public let runNo: Int
    public let attemptNo: Int
    public let action: TaskCommandAction
    public let reason: String?
    public let routeId: String?
    public let findings: [CollaborationFinding]?

    public init(
        requestId: String = UUID().uuidString,
        revision: Int,
        runNo: Int,
        attemptNo: Int,
        action: TaskCommandAction,
        reason: String? = nil,
        routeId: String? = nil,
        findings: [CollaborationFinding]? = nil
    ) {
        self.requestId = requestId
        self.revision = revision
        self.runNo = runNo
        self.attemptNo = attemptNo
        self.action = action
        self.reason = reason
        self.routeId = routeId
        self.findings = findings
    }

    enum CodingKeys: String, CodingKey {
        case requestId, revision, runNo, attemptNo, action, reason, routeId, findings
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(requestId, forKey: .requestId)
        try c.encode(revision, forKey: .revision)
        try c.encode(runNo, forKey: .runNo)
        try c.encode(attemptNo, forKey: .attemptNo)
        try c.encode(action, forKey: .action)
        if let reason, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try c.encode(reason, forKey: .reason)
        }
        if let routeId, !routeId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try c.encode(routeId, forKey: .routeId)
        }
        if let findings, !findings.isEmpty {
            try c.encode(findings, forKey: .findings)
        }
    }
}

/// Version vector attached to `POST /api/v1/stages/:childStageId/input` for V3 child sessions.
public struct StageInputDelegationVersion: Codable, Equatable, Sendable {
    public let revision: Int
    public let runNo: Int
    public let attemptNo: Int

    public init(revision: Int, runNo: Int, attemptNo: Int) {
        self.revision = revision
        self.runNo = runNo
        self.attemptNo = attemptNo
    }
}

public struct DelegationControlLogEntry: Codable, Equatable, Identifiable, Sendable {
    public let actor: String
    public let at: String
    public let command: TaskCommand

    public var id: String { "\(command.requestId):\(at)" }

    public init(actor: String, at: String, command: TaskCommand) {
        self.actor = actor
        self.at = at
        self.command = command
    }
}

public struct DelegationDetailResponse: Codable, Equatable, Sendable {
    public let delegation: CollaborationDelegation
    public let childSession: CockpitSession?
    public let attempts: [CollaborationDelegation]
    public let controls: [DelegationControlLogEntry]
    public let chainSummary: ChainExecutionSummary?

    public init(
        delegation: CollaborationDelegation,
        childSession: CockpitSession? = nil,
        attempts: [CollaborationDelegation] = [],
        controls: [DelegationControlLogEntry] = [],
        chainSummary: ChainExecutionSummary? = nil
    ) {
        self.delegation = delegation
        self.childSession = childSession
        self.attempts = attempts
        self.controls = controls
        self.chainSummary = chainSummary
    }

    enum CodingKeys: String, CodingKey {
        case delegation, childSession, workItem, attempts, controls, chainSummary
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        delegation = try c.decode(CollaborationDelegation.self, forKey: .delegation)
        if let explicit = try? c.decodeIfPresent(CockpitSession.self, forKey: .childSession) {
            childSession = explicit
        } else if c.contains(.workItem) {
            childSession = try? CockpitSession(from: decoder)
        } else {
            childSession = nil
        }
        attempts = (try? c.decodeIfPresent([CollaborationDelegation].self, forKey: .attempts)) ?? []
        controls = (try? c.decodeIfPresent([DelegationControlLogEntry].self, forKey: .controls)) ?? []
        chainSummary = try? c.decodeIfPresent(ChainExecutionSummary.self, forKey: .chainSummary)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(delegation, forKey: .delegation)
        try c.encodeIfPresent(childSession, forKey: .childSession)
        if !attempts.isEmpty {
            try c.encode(attempts, forKey: .attempts)
        }
        if !controls.isEmpty {
            try c.encode(controls, forKey: .controls)
        }
        try c.encodeIfPresent(chainSummary, forKey: .chainSummary)
    }

    public func updating(delegation: CollaborationDelegation) -> DelegationDetailResponse {
        DelegationDetailResponse(
            delegation: delegation,
            childSession: childSession,
            attempts: attempts,
            controls: controls,
            chainSummary: chainSummary
        )
    }
}

public struct DelegationActionResponse: Codable, Equatable, Sendable {
    public let delegation: CollaborationDelegation?
    public let collaboration: SessionCollaborationState?

    public init(delegation: CollaborationDelegation? = nil, collaboration: SessionCollaborationState? = nil) {
        self.delegation = delegation
        self.collaboration = collaboration
    }
}

/// Collaboration strategy supported by Mac Core (`PATCH /api/v1/stages/:stageId/collaboration`).
public enum CollaborationStrategy: String, Codable, CaseIterable, Equatable, Sendable {
    case auto = "auto"
    case verify = "verify"
    case dualReview = "dual_review"

    public var displayTitle: String {
        switch self {
        case .auto: return armilText("按需自主", "Auto")
        case .verify: return armilText("兜底校验", "Verify")
        case .dualReview: return armilText("双引擎复核", "Dual Review")
        }
    }

    public var subtitle: String {
        switch self {
        case .auto: return armilText("由主 Agent 按需决定是否派发子任务", "Main agent decides when to delegate subtasks")
        case .verify: return armilText("完成后自动派发校验子任务兜底检查", "Auto-dispatch a verifier subtask upon completion")
        case .dualReview: return armilText("派发双引擎交叉复核关键改动", "Dispatch two engines to cross-review changes")
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "auto"
        self = CollaborationStrategy(rawValue: raw) ?? .auto
    }
}

/// Represents a child delegation task in `item.session.collaboration.delegations[]`.
public struct CollaborationDelegation: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let childWorkItemId: String?
    public let childStageId: String?
    public let chainId: String?
    public let attempt: Int?
    public let agentId: String?
    public let engine: String?
    public let model: String?
    public let targetModel: String?
    public let targetEffort: String?
    public let role: String?
    public let mode: String?
    public let title: String
    public let instruction: String?
    public let triggerReason: String?
    public let status: String
    public let summary: String?
    public let conclusion: String?
    public let error: String?
    public let livePreview: String?
    public let startApprovalStatus: String?
    public let startApprovalReason: String?
    public let readonlyVerification: String?
    public let readonlyBreachFiles: [String]?
    public let changedFilesCount: Int?
    public let deliveredToParent: Bool?
    public let deliveredAt: String?
    public let faultKind: SessionFaultKind?
    public let execution: DelegationExecution?
    public let task: CollaborationTask?
    public let createdAt: String?
    public let startedAt: String?
    public let finishedAt: String?
    public let updatedAt: String?

    public var isV3: Bool { task != nil }

    public var isTerminal: Bool {
        switch status.lowercased() {
        case "completed", "needs_clarification", "failed", "cancelled", "canceled", "aborted", "stopped":
            return true
        default:
            return false
        }
    }

    public var isActive: Bool {
        switch status.lowercased() {
        case "running", "queued", "pending", "starting", "in_progress", "active",
             "waiting_approval", "waiting_question", "rate_limited", "stop_unconfirmed":
            return true
        default:
            return false
        }
    }

    public var statusDisplayTitle: String {
        switch status.lowercased() {
        case "running", "in_progress", "active", "starting": return armilText("运行中", "Running")
        case "queued", "pending": return armilText("排队中", "Queued")
        case "waiting_approval": return armilText("待审批", "Approval")
        case "waiting_question": return armilText("待回答", "Question")
        case "rate_limited": return armilText("限流等待", "Rate Limited")
        case "stop_unconfirmed": return armilText("停止未确认", "Stop Unconfirmed")
        case "needs_clarification": return armilText("待澄清", "Needs Clarification")
        case "completed", "done", "succeeded", "accepted", "review", "ready_review": return armilText("已完成", "Done")
        case "failed", "error": return armilText("失败", "Failed")
        case "cancelled", "canceled", "aborted", "stopped", "interrupted": return armilText("已取消", "Cancelled")
        default: return status
        }
    }

    /// Mirrors Desktop `taskStatus()` in `collaboration-inspector.ts` for V3 tasks.
    public func v3StatusTitle(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        guard let t = task else { return statusDisplayTitle }
        if t.waived == true { return language.t("要求已撤销", "Waived") }
        let lower = status.lowercased()
        if lower == "stop_unconfirmed" { return language.t("停止未确认", "Stop Unconfirmed") }
        if t.owner == "user" { return language.t("由你接管", "Taken Over") }
        if t.stopping == true { return language.t("正在停止", "Stopping") }
        if !(t.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) || startApprovalStatus == "pending" {
            return language.t("等你确认", "Needs Confirmation")
        }
        if lower == "completed" {
            if deliveredToParent != true { return language.t("待回传", "Pending Return") }
            return t.isHandled ? language.t("已处理", "Handled") : language.t("已返回 · 待处理", "Returned · Pending")
        }
        if lower == "running", t.stopped == true {
            return language.t("接力中", "Relaying")
        }
        return statusDisplayTitle
    }

    /// Returns a copy with pending start approval (and its start hold, if present) cleared locally
    /// while a confirmed or in-flight start-approval decision is settling.
    public func withStartApprovalResolved() -> CollaborationDelegation {
        let hadPendingStart = startApprovalStatus == "pending"
        guard hadPendingStart else { return self }
        return CollaborationDelegation(
            id: id,
            childWorkItemId: childWorkItemId,
            childStageId: childStageId,
            chainId: chainId,
            attempt: attempt,
            agentId: agentId,
            engine: engine,
            model: model,
            targetModel: targetModel,
            targetEffort: targetEffort,
            role: role,
            mode: mode,
            title: title,
            instruction: instruction,
            triggerReason: triggerReason,
            status: status,
            summary: summary,
            conclusion: conclusion,
            error: error,
            livePreview: livePreview,
            startApprovalStatus: nil,
            startApprovalReason: startApprovalReason,
            readonlyVerification: readonlyVerification,
            readonlyBreachFiles: readonlyBreachFiles,
            changedFilesCount: changedFilesCount,
            deliveredToParent: deliveredToParent,
            deliveredAt: deliveredAt,
            faultKind: faultKind,
            execution: execution,
            task: task?.clearingHold(),
            createdAt: createdAt,
            startedAt: startedAt,
            finishedAt: finishedAt,
            updatedAt: updatedAt
        )
    }

    public init(
        id: String,
        childWorkItemId: String? = nil,
        childStageId: String? = nil,
        chainId: String? = nil,
        attempt: Int? = nil,
        agentId: String? = nil,
        engine: String? = nil,
        model: String? = nil,
        targetModel: String? = nil,
        targetEffort: String? = nil,
        role: String? = nil,
        mode: String? = nil,
        title: String,
        instruction: String? = nil,
        triggerReason: String? = nil,
        status: String = "running",
        summary: String? = nil,
        conclusion: String? = nil,
        error: String? = nil,
        livePreview: String? = nil,
        startApprovalStatus: String? = nil,
        startApprovalReason: String? = nil,
        readonlyVerification: String? = nil,
        readonlyBreachFiles: [String]? = nil,
        changedFilesCount: Int? = nil,
        deliveredToParent: Bool? = nil,
        deliveredAt: String? = nil,
        faultKind: SessionFaultKind? = nil,
        execution: DelegationExecution? = nil,
        task: CollaborationTask? = nil,
        createdAt: String? = nil,
        startedAt: String? = nil,
        finishedAt: String? = nil,
        updatedAt: String? = nil
    ) {
        self.id = id
        self.childWorkItemId = childWorkItemId
        self.childStageId = childStageId
        self.chainId = chainId
        self.attempt = attempt
        self.agentId = agentId
        self.engine = engine
        self.model = model
        self.targetModel = targetModel ?? model
        self.targetEffort = targetEffort
        self.role = role
        self.mode = mode
        self.title = title
        self.instruction = instruction
        self.triggerReason = triggerReason
        self.status = status
        self.summary = summary
        self.conclusion = conclusion
        self.error = error
        self.livePreview = livePreview
        self.startApprovalStatus = startApprovalStatus
        self.startApprovalReason = startApprovalReason
        self.readonlyVerification = readonlyVerification
        self.readonlyBreachFiles = readonlyBreachFiles
        self.changedFilesCount = changedFilesCount
        self.deliveredToParent = deliveredToParent
        self.deliveredAt = deliveredAt
        self.faultKind = faultKind
        self.execution = execution
        self.task = task
        self.createdAt = createdAt
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, delegationId
        case childWorkItemId, childStageId, stageId, chainId
        case attempt, attempts
        case agentId, targetAgentId, engineId, agent
        case engine, targetEngine
        case model, modelId, targetModel, targetEffort
        case role, kind, type, focus, mode, strategy
        case title, objective, goal, task, instruction, triggerReason, prompt, name
        case status, state
        case summary, conclusion, result, output, error, livePreview
        case startApprovalStatus, startApprovalReason
        case readonlyVerification, readonlyBreachFiles, changedFilesCount
        case deliveredToParent, deliveredAt
        case faultKind, execution
        case createdAt, startedAt, finishedAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId: String? = c.decodeFirst(String.self, forKeys: [.id, .delegationId])
            ?? c.decodeFirst(Int.self, forKeys: [.id, .delegationId]).map(String.init)
        guard let trimmedId = rawId?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedId.isEmpty else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "CollaborationDelegation requires a non-empty server id/delegationId"
                )
            )
        }
        id = trimmedId
        childWorkItemId = c.decodeFirst(String.self, forKeys: [.childWorkItemId])
        childStageId = c.decodeFirst(String.self, forKeys: [.childStageId, .stageId])
        chainId = c.decodeFirst(String.self, forKeys: [.chainId])
        attempt = c.decodeFirst(Int.self, forKeys: [.attempt, .attempts])
        agentId = c.decodeFirst(String.self, forKeys: [.agentId, .targetAgentId, .engineId, .agent])
        engine = c.decodeFirst(String.self, forKeys: [.targetEngine, .engine])
        let decodedTargetModel = c.decodeFirst(String.self, forKeys: [.targetModel])
        let decodedModel = c.decodeFirst(String.self, forKeys: [.model, .targetModel, .modelId])
        model = decodedModel
        targetModel = decodedTargetModel ?? decodedModel
        targetEffort = c.decodeFirst(String.self, forKeys: [.targetEffort])
        role = c.decodeFirst(String.self, forKeys: [.role, .focus, .kind, .strategy, .type])
        mode = c.decodeFirst(String.self, forKeys: [.mode])
        let decodedTask = try? c.decodeIfPresent(CollaborationTask.self, forKey: .task)
        task = decodedTask
        let legacyTaskString = decodedTask == nil ? c.decodeFirst(String.self, forKeys: [.task]) : nil
        title = c.decodeFirst(String.self, forKeys: [.title, .objective, .goal, .prompt, .name, .summary]) ?? legacyTaskString ?? "协作子任务"
        instruction = c.decodeFirst(String.self, forKeys: [.instruction])
        triggerReason = c.decodeFirst(String.self, forKeys: [.triggerReason])
        status = c.decodeFirst(String.self, forKeys: [.status, .state]) ?? "running"
        let decodedConclusion = c.decodeFirst(String.self, forKeys: [.conclusion])
        let decodedError = c.decodeFirst(String.self, forKeys: [.error])
        conclusion = decodedConclusion
        error = decodedError
        summary = c.decodeFirst(String.self, forKeys: [.conclusion, .summary, .result, .output, .error])
        livePreview = c.decodeFirst(String.self, forKeys: [.livePreview])
        startApprovalStatus = c.decodeFirst(String.self, forKeys: [.startApprovalStatus])
        startApprovalReason = c.decodeFirst(String.self, forKeys: [.startApprovalReason])
        readonlyVerification = c.decodeFirst(String.self, forKeys: [.readonlyVerification])
        readonlyBreachFiles = try? c.decodeIfPresent([String].self, forKey: .readonlyBreachFiles)
        changedFilesCount = c.decodeFirst(Int.self, forKeys: [.changedFilesCount])
        deliveredToParent = c.decodeFirst(Bool.self, forKeys: [.deliveredToParent])
        deliveredAt = c.decodeFirst(String.self, forKeys: [.deliveredAt])
        faultKind = try? c.decodeIfPresent(SessionFaultKind.self, forKey: .faultKind)
        execution = try? c.decodeIfPresent(DelegationExecution.self, forKey: .execution)
        createdAt = c.decodeFirst(String.self, forKeys: [.createdAt])
        startedAt = c.decodeFirst(String.self, forKeys: [.startedAt])
        finishedAt = c.decodeFirst(String.self, forKeys: [.finishedAt])
        updatedAt = c.decodeFirst(String.self, forKeys: [.updatedAt])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(childWorkItemId, forKey: .childWorkItemId)
        try c.encodeIfPresent(childStageId, forKey: .childStageId)
        try c.encodeIfPresent(chainId, forKey: .chainId)
        try c.encodeIfPresent(attempt, forKey: .attempt)
        try c.encodeIfPresent(agentId, forKey: .agentId)
        try c.encodeIfPresent(engine, forKey: .engine)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(targetModel, forKey: .targetModel)
        try c.encodeIfPresent(targetEffort, forKey: .targetEffort)
        try c.encodeIfPresent(role, forKey: .role)
        try c.encodeIfPresent(mode, forKey: .mode)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(instruction, forKey: .instruction)
        try c.encodeIfPresent(triggerReason, forKey: .triggerReason)
        try c.encode(status, forKey: .status)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encodeIfPresent(conclusion, forKey: .conclusion)
        try c.encodeIfPresent(error, forKey: .error)
        try c.encodeIfPresent(livePreview, forKey: .livePreview)
        try c.encodeIfPresent(startApprovalStatus, forKey: .startApprovalStatus)
        try c.encodeIfPresent(startApprovalReason, forKey: .startApprovalReason)
        try c.encodeIfPresent(readonlyVerification, forKey: .readonlyVerification)
        try c.encodeIfPresent(readonlyBreachFiles, forKey: .readonlyBreachFiles)
        try c.encodeIfPresent(changedFilesCount, forKey: .changedFilesCount)
        try c.encodeIfPresent(deliveredToParent, forKey: .deliveredToParent)
        try c.encodeIfPresent(deliveredAt, forKey: .deliveredAt)
        try c.encodeIfPresent(faultKind, forKey: .faultKind)
        try c.encodeIfPresent(execution, forKey: .execution)
        try c.encodeIfPresent(task, forKey: .task)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(startedAt, forKey: .startedAt)
        try c.encodeIfPresent(finishedAt, forKey: .finishedAt)
        try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }
}

/// Represents a child delegation's pending approval in `item.session.collaboration.pendingApprovals[]`.
/// Reuses `POST /api/v1/stages/:childStageId/approvals/:approvalId?attempt=N`.
public struct DelegationPendingApproval: Codable, Equatable, Identifiable, Sendable {
    public let approvalId: String
    public let childStageId: String
    public let attempt: Int
    public let delegationId: String?
    public let delegationTitle: String?
    public let agentId: String?
    public let engine: String?
    public let toolName: String
    public let command: String?
    public let summary: String?
    public let kind: String?
    public let questions: [StructuredQuestionItem]
    public let safetyHits: [SafetyRedlineHit]
    public let createdAt: String?

    public var id: String { "\(childStageId):\(approvalId)" }

    /// True when this item is a pre-start confirmation (`delegation_start` in V3 or `write_delegation` in V2/V3)
    /// rather than an in-flight tool permission prompt inside the child stage.
    public var isStartApproval: Bool {
        kind == "delegation_start" || kind == "write_delegation"
    }

    /// Converts to a `PendingApproval` so existing `ApprovalCard` renders it cleanly.
    public var asPendingApproval: PendingApproval {
        PendingApproval(
            requestId: approvalId,
            toolName: toolName,
            command: command,
            summary: summary,
            createdAt: createdAt,
            safetyHits: safetyHits
        )
    }

    public var asPendingQuestion: PendingQuestion? {
        guard !questions.isEmpty else { return nil }
        return PendingQuestion(
            requestId: approvalId,
            title: delegationTitle ?? summary ?? toolName,
            questions: questions,
            createdAt: createdAt
        )
    }

    public init(
        approvalId: String,
        childStageId: String,
        attempt: Int = 1,
        delegationId: String? = nil,
        delegationTitle: String? = nil,
        agentId: String? = nil,
        engine: String? = nil,
        toolName: String,
        command: String? = nil,
        summary: String? = nil,
        kind: String? = nil,
        questions: [StructuredQuestionItem] = [],
        safetyHits: [SafetyRedlineHit] = [],
        createdAt: String? = nil
    ) {
        self.approvalId = approvalId
        self.childStageId = childStageId
        self.attempt = attempt
        self.delegationId = delegationId
        self.delegationTitle = delegationTitle
        self.agentId = agentId
        self.engine = engine
        self.toolName = toolName
        self.command = command
        self.summary = summary
        self.kind = kind
        self.questions = questions
        self.safetyHits = safetyHits
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case approvalId, requestId, id
        case childStageId, stageId
        case attempt, childAttempt, attempts
        case delegationId, delegationTitle, delegationSummary, taskTitle, title
        case agentId, targetAgentId, childAgentId, engineId
        case engine, targetEngine
        case toolName, tool, name
        case command, detail, summary, message, reason
        case kind, questions, safetyHits
        case at, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedKind = c.decodeFirst(String.self, forKeys: [.kind])
        let decodedDelegationId = c.decodeFirst(String.self, forKeys: [.delegationId])?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isStartKind = decodedKind == "delegation_start" || decodedKind == "write_delegation"
        if isStartKind, (decodedDelegationId?.isEmpty ?? true) {
            // Start approvals MUST carry a real server delegationId; never fall back to approvalId
            // (e.g. `start_del_v3_1` != `del_v3_1`) or dispatch a wrong V2/V3 control request.
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Start approval is missing a real server delegationId"
                )
            )
        }
        let explicitId: String?
        if let strId = c.decodeFirst(String.self, forKeys: [.approvalId, .requestId, .id])?.trimmingCharacters(in: .whitespacesAndNewlines),
           !strId.isEmpty {
            explicitId = strId
        } else if let intId = c.decodeFirst(Int.self, forKeys: [.approvalId, .requestId, .id]) {
            explicitId = String(intId)
        } else if isStartKind,
                  let did = decodedDelegationId, !did.isEmpty {
            explicitId = did
        } else {
            explicitId = nil
        }
        guard let resolvedApprovalId = explicitId, !resolvedApprovalId.isEmpty else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "DelegationPendingApproval is missing a real approvalId/requestId"
                )
            )
        }
        approvalId = resolvedApprovalId
        childStageId = c.decodeFirst(String.self, forKeys: [.childStageId, .stageId]) ?? ""
        attempt = c.decodeFirst(Int.self, forKeys: [.attempt, .childAttempt, .attempts]) ?? 1
        delegationId = (decodedDelegationId?.isEmpty == false) ? decodedDelegationId : nil
        delegationTitle = c.decodeFirst(String.self, forKeys: [.delegationTitle, .delegationSummary, .taskTitle, .title])
        agentId = c.decodeFirst(String.self, forKeys: [.agentId, .targetAgentId, .childAgentId, .engineId])
        engine = c.decodeFirst(String.self, forKeys: [.targetEngine, .engine])
        toolName = c.decodeFirst(String.self, forKeys: [.toolName, .tool, .name]) ?? "Tool"
        command = c.decodeFirst(String.self, forKeys: [.command, .detail])
        summary = c.decodeFirst(String.self, forKeys: [.summary, .message, .reason])
        kind = decodedKind
        questions = c.decodeFirst([StructuredQuestionItem].self, forKeys: [.questions]) ?? []
        safetyHits = (try? c.decodeIfPresent([SafetyRedlineHit].self, forKey: .safetyHits)) ?? []
        createdAt = c.decodeFirst(String.self, forKeys: [.at, .createdAt])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(approvalId, forKey: .approvalId)
        try c.encode(childStageId, forKey: .childStageId)
        try c.encode(attempt, forKey: .attempt)
        try c.encodeIfPresent(delegationId, forKey: .delegationId)
        try c.encodeIfPresent(delegationTitle, forKey: .delegationTitle)
        try c.encodeIfPresent(agentId, forKey: .agentId)
        try c.encodeIfPresent(engine, forKey: .engine)
        try c.encode(toolName, forKey: .toolName)
        try c.encodeIfPresent(command, forKey: .command)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encodeIfPresent(kind, forKey: .kind)
        if !questions.isEmpty {
            try c.encode(questions, forKey: .questions)
        }
        if !safetyHits.isEmpty {
            try c.encode(safetyHits, forKey: .safetyHits)
        }
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
    }
}

/// Represents Mac Core `item.session.collaboration.policy` (V2 + V3).
public struct SessionCollaborationPolicy: Codable, Equatable, Sendable {
    public let enabled: Bool
    public let version: Int?
    public let revision: Int?
    public let processEnabled: Bool?
    public let strategy: CollaborationStrategy
    public let strategyScope: String?
    public let reviewers: [CollaborationReviewerSpec]?
    public let allowedAgentIds: [String]?
    public let excludedAgentIds: [String]?
    public let allowedRoutes: [String: [String]]?
    public let preferredRoutes: [String: String]?
    public let confirmation: CollaborationConfirmationMode?
    public let confirmModels: [String]?
    public let relayLimit: Int?
    public let maxRecoveries: Int?
    public let maxDelegationsPerChain: Int?
    public let paused: Bool?

    public var isV3: Bool { version == 3 }
    public var effectiveProcessEnabled: Bool { processEnabled ?? (enabled && strategy == .auto) }
    public var effectiveConfirmation: CollaborationConfirmationMode { confirmation ?? .never }
    public var effectiveRelayLimit: Int { relayLimit ?? 4 }
    public var effectiveMaxRecoveries: Int { maxRecoveries ?? 2 }

    public init(
        enabled: Bool,
        version: Int? = nil,
        revision: Int? = nil,
        processEnabled: Bool? = nil,
        strategy: CollaborationStrategy = .auto,
        strategyScope: String? = nil,
        reviewers: [CollaborationReviewerSpec]? = nil,
        allowedAgentIds: [String]? = nil,
        excludedAgentIds: [String]? = nil,
        allowedRoutes: [String: [String]]? = nil,
        preferredRoutes: [String: String]? = nil,
        confirmation: CollaborationConfirmationMode? = nil,
        confirmModels: [String]? = nil,
        relayLimit: Int? = nil,
        maxRecoveries: Int? = nil,
        maxDelegationsPerChain: Int? = nil,
        paused: Bool? = nil
    ) {
        self.enabled = enabled
        self.version = version
        self.revision = revision
        self.processEnabled = processEnabled
        self.strategy = strategy
        self.strategyScope = strategyScope
        self.reviewers = reviewers
        self.allowedAgentIds = allowedAgentIds
        self.excludedAgentIds = excludedAgentIds
        self.allowedRoutes = allowedRoutes
        self.preferredRoutes = preferredRoutes
        self.confirmation = confirmation
        self.confirmModels = confirmModels
        self.relayLimit = relayLimit
        self.maxRecoveries = maxRecoveries
        self.maxDelegationsPerChain = maxDelegationsPerChain
        self.paused = paused
    }

    enum CodingKeys: String, CodingKey {
        case enabled, version, revision, processEnabled, strategy, strategyScope, reviewers
        case allowedAgentIds, excludedAgentIds, allowedRoutes, preferredRoutes
        case confirmation, confirmModels, relayLimit, maxRecoveries, maxDelegationsPerChain, paused
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        version = try? c.decodeIfPresent(Int.self, forKey: .version)
        revision = try? c.decodeIfPresent(Int.self, forKey: .revision)
        processEnabled = try? c.decodeIfPresent(Bool.self, forKey: .processEnabled)
        if let rawStrategy = try? c.decodeIfPresent(String.self, forKey: .strategy),
           let parsed = CollaborationStrategy(rawValue: rawStrategy) {
            strategy = parsed
        } else {
            strategy = .auto
        }
        strategyScope = try? c.decodeIfPresent(String.self, forKey: .strategyScope)
        reviewers = try? c.decodeIfPresent([CollaborationReviewerSpec].self, forKey: .reviewers)
        allowedAgentIds = try? c.decodeIfPresent([String].self, forKey: .allowedAgentIds)
        excludedAgentIds = try? c.decodeIfPresent([String].self, forKey: .excludedAgentIds)
        allowedRoutes = try? c.decodeIfPresent([String: [String]].self, forKey: .allowedRoutes)
        preferredRoutes = try? c.decodeIfPresent([String: String].self, forKey: .preferredRoutes)
        confirmation = try? c.decodeIfPresent(CollaborationConfirmationMode.self, forKey: .confirmation)
        confirmModels = try? c.decodeIfPresent([String].self, forKey: .confirmModels)
        relayLimit = try? c.decodeIfPresent(Int.self, forKey: .relayLimit)
        maxRecoveries = try? c.decodeIfPresent(Int.self, forKey: .maxRecoveries)
        maxDelegationsPerChain = try? c.decodeIfPresent(Int.self, forKey: .maxDelegationsPerChain)
        paused = try? c.decodeIfPresent(Bool.self, forKey: .paused)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encodeIfPresent(version, forKey: .version)
        try c.encodeIfPresent(revision, forKey: .revision)
        try c.encodeIfPresent(processEnabled, forKey: .processEnabled)
        try c.encode(strategy, forKey: .strategy)
        try c.encodeIfPresent(strategyScope, forKey: .strategyScope)
        try c.encodeIfPresent(reviewers, forKey: .reviewers)
        try c.encodeIfPresent(allowedAgentIds, forKey: .allowedAgentIds)
        try c.encodeIfPresent(excludedAgentIds, forKey: .excludedAgentIds)
        try c.encodeIfPresent(allowedRoutes, forKey: .allowedRoutes)
        try c.encodeIfPresent(preferredRoutes, forKey: .preferredRoutes)
        try c.encodeIfPresent(confirmation, forKey: .confirmation)
        try c.encodeIfPresent(confirmModels, forKey: .confirmModels)
        try c.encodeIfPresent(relayLimit, forKey: .relayLimit)
        try c.encodeIfPresent(maxRecoveries, forKey: .maxRecoveries)
        try c.encodeIfPresent(maxDelegationsPerChain, forKey: .maxDelegationsPerChain)
        try c.encodeIfPresent(paused, forKey: .paused)
    }
}

/// Dismiss categories accepted by `POST /api/v1/stages/{stageId}/collaboration/dismiss`.
public enum CollaborationDismissKind: String, Codable, Equatable, Sendable {
    case consecutiveFailures = "consecutive_failures"
    case rateLimited = "rate_limited"
    case limitReached = "limit_reached"
    case loopDetected = "loop_detected"
    case heldTasks = "held_tasks"
}

/// Strict request body for `POST /api/v1/stages/{stageId}/collaboration/dismiss`.
/// Core enforces a strict schema — only defined non-nil fields are serialized.
public struct CollaborationDismissRequest: Encodable, Equatable, Sendable {
    public let kind: CollaborationDismissKind?
    public let delegationIds: [String]?
    public let reason: String?
    public let resumeParent: Bool?

    public init(
        kind: CollaborationDismissKind? = nil,
        delegationIds: [String]? = nil,
        reason: String? = nil,
        resumeParent: Bool? = nil
    ) {
        self.kind = kind
        let cleanedIds = delegationIds?
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self.delegationIds = (cleanedIds?.isEmpty == false) ? cleanedIds : nil
        let cleanedReason = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.reason = (cleanedReason?.isEmpty == false) ? cleanedReason : nil
        self.resumeParent = resumeParent
    }

    /// Core contract: `resumeParent` is `true` ONLY when `kind` is `.consecutiveFailures` or `.rateLimited`
    /// AND the parent session is idle (`status != .running`). When the parent is running, returns `false`.
    public static func shouldResumeParent(
        kind: CollaborationDismissKind,
        parentStatus: SessionStatus
    ) -> Bool {
        switch kind {
        case .consecutiveFailures, .rateLimited:
            return parentStatus != .running
        case .limitReached, .loopDetected, .heldTasks:
            return false
        }
    }
}

/// Represents Mac Core `item.session.collaboration` (`SessionCollaborationState`).
public struct SessionCollaborationState: Codable, Equatable, Sendable {
    public let deliveryGap: String?
    public let policy: SessionCollaborationPolicy
    public let activeChainId: String?
    public let activeChainLimit: Int?
    public let activeChainSummary: ChainExecutionSummary?
    public let waitingForDelegations: Bool
    public let envReady: Bool?
    public let pendingRestartNotice: String?
    public let paused: Bool
    public let limitReached: Bool
    public let blockedReason: String?
    public let blockedDetail: String?
    /// Concrete delegation IDs that caused the current `blockedReason` (optional for backward compatibility with older Cores).
    public let blockedDelegationIds: [String]?
    public let consecutiveFailures: Int?
    public let chainDelegationsUsed: Int?
    public let delegations: [CollaborationDelegation]
    public let pendingApprovals: [DelegationPendingApproval]
    /// True when one or more pending delegations or child approvals lacked a real server ID during decode
    /// and were skipped instead of fabricating a random UUID (triggers non-actionable `.syncingApproval` + resync).
    public let hasUnidentifiedPendingItem: Bool

    public var hasDeliveryGap: Bool {
        !(deliveryGap?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    /// Compact `(used, limit)` quota pair for display pills (`0/6`, `6/6`) and `limit_reached` fingerprints.
    public var quotaPair: (used: Int, limit: Int)? {
        let limit = activeChainSummary?.limit ?? activeChainLimit ?? policy.maxDelegationsPerChain
        guard let limit, limit > 0 else { return nil }
        let used = activeChainSummary?.used ?? chainDelegationsUsed ?? 0
        return (used: max(0, used), limit: limit)
    }

    /// Resolves the delegation IDs responsible for a blocked reason:
    /// prefers Core-supplied `blockedDelegationIds` when `reason` matches `self.blockedReason` (or is omitted),
    /// and gracefully falls back to deriving from `delegations` on older Cores.
    public func effectiveBlockedDelegationIds(for reason: String? = nil) -> [String] {
        let normalizedCurrent = blockedReason?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedRequested = reason?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedRequested == nil || normalizedRequested == normalizedCurrent {
            let cleanedExplicit = (blockedDelegationIds ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !cleanedExplicit.isEmpty {
                return cleanedExplicit
            }
        }

        let targetReason = normalizedRequested ?? normalizedCurrent ?? ""
        let activeCandidates = delegations.filter { $0.task?.waived != true && $0.deliveredToParent != true }

        switch targetReason {
        case "stop_unconfirmed":
            return activeCandidates
                .filter { $0.status.lowercased() == "stop_unconfirmed" }
                .map(\.id)
        case "rate_limited":
            let direct = activeCandidates.filter { item in
                let lower = item.status.lowercased()
                return lower == "rate_limited"
                    || item.faultKind == .quota
                    || item.task?.lastFault == .quota
            }
            if !direct.isEmpty { return direct.map(\.id) }
            return activeCandidates
                .filter { !($0.task?.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
                .map(\.id)
        case "consecutive_failures":
            let failed = activeCandidates.filter { item in
                let lower = item.status.lowercased()
                return lower == "failed" || lower == "error"
            }
            if !failed.isEmpty { return failed.map(\.id) }
            return activeCandidates
                .filter { !($0.task?.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
                .map(\.id)
        case "held_tasks":
            return activeCandidates
                .filter { item in
                    item.task?.stopping != true
                        && !(item.task?.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                }
                .map(\.id)
        case "loop_detected", "limit_reached":
            let inChain = activeChainId.map { cid in activeCandidates.filter { $0.chainId == cid } } ?? activeCandidates
            let scoped = inChain.isEmpty ? activeCandidates : inChain
            return scoped.filter { item in
                let lower = item.status.lowercased()
                return item.isActive
                    || lower == "failed"
                    || lower == "error"
                    || !(item.task?.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            }.map(\.id)
        default:
            return []
        }
    }

    /// Unwaived, undelivered failed/held delegations eligible for one-tap waiver on static `deliveryGap`.
    public var unwaivedFailedDelegationIds: [String] {
        delegations.compactMap { item in
            guard item.task?.waived != true, item.deliveredToParent != true else { return nil }
            let lower = item.status.lowercased()
            let hasHold = !(item.task?.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            if lower == "failed" || lower == "error" || lower == "rate_limited" || hasHold {
                return item.id
            }
            return nil
        }
    }

    public init(
        deliveryGap: String? = nil,
        policy: SessionCollaborationPolicy,
        activeChainId: String? = nil,
        activeChainLimit: Int? = nil,
        activeChainSummary: ChainExecutionSummary? = nil,
        waitingForDelegations: Bool = false,
        envReady: Bool? = nil,
        pendingRestartNotice: String? = nil,
        paused: Bool = false,
        limitReached: Bool = false,
        blockedReason: String? = nil,
        blockedDetail: String? = nil,
        blockedDelegationIds: [String]? = nil,
        consecutiveFailures: Int? = nil,
        chainDelegationsUsed: Int? = nil,
        delegations: [CollaborationDelegation] = [],
        pendingApprovals: [DelegationPendingApproval] = [],
        hasUnidentifiedPendingItem: Bool = false
    ) {
        self.deliveryGap = deliveryGap
        self.policy = policy
        self.activeChainId = activeChainId
        self.activeChainLimit = activeChainLimit
        self.activeChainSummary = activeChainSummary
        self.waitingForDelegations = waitingForDelegations
        self.envReady = envReady
        self.pendingRestartNotice = pendingRestartNotice
        self.paused = paused
        self.limitReached = limitReached
        self.blockedReason = blockedReason
        self.blockedDetail = blockedDetail
        let cleanedBlockedIds = blockedDelegationIds?
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self.blockedDelegationIds = (cleanedBlockedIds?.isEmpty == false) ? cleanedBlockedIds : nil
        self.consecutiveFailures = consecutiveFailures
        self.chainDelegationsUsed = chainDelegationsUsed
        self.delegations = delegations
        self.pendingApprovals = pendingApprovals
        self.hasUnidentifiedPendingItem = hasUnidentifiedPendingItem
    }

    public func applyingApprovalTombstones(_ keys: Set<ApprovalTombstoneKey>) -> SessionCollaborationState {
        guard !keys.isEmpty else { return self }

        let delegationsById = Dictionary(delegations.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })

        func matchesDelegationStart(
            delegationId: String,
            delegation: CollaborationDelegation?,
            key: ApprovalTombstoneKey
        ) -> Bool {
            guard case .delegationStart(_, let keyDelegationId, let keyRev, let keyRun, let keyAtt) = key else {
                return false
            }
            guard keyDelegationId == delegationId else { return false }
            if let task = delegation?.task {
                if let keyRev, task.revision != keyRev { return false }
                if let keyRun, task.runNo != keyRun { return false }
                if let keyAtt, task.attemptNo != keyAtt { return false }
            }
            return true
        }

        let filteredApprovals = pendingApprovals.filter { item in
            if item.isStartApproval {
                let targetDelegationId = item.delegationId ?? item.approvalId
                let matchedDelegation = delegationsById[targetDelegationId]
                let suppressed = keys.contains { key in
                    matchesDelegationStart(
                        delegationId: targetDelegationId,
                        delegation: matchedDelegation,
                        key: key
                    )
                }
                return !suppressed
            }
            // Non-start child tool/question approvals MUST ONLY match `.childApproval` keys,
            // never a `.delegationStart` tombstone for the same delegation.
            let suppressed = keys.contains { key in
                guard case .childApproval(_, let keyStageId, let keyAttempt, let keyApprovalId) = key else {
                    return false
                }
                guard keyApprovalId == item.approvalId else { return false }
                if !keyStageId.isEmpty && !item.childStageId.isEmpty && keyStageId != item.childStageId {
                    return false
                }
                if let keyAttempt, keyAttempt != item.attempt {
                    return false
                }
                return true
            }
            return !suppressed
        }

        var delegationsChanged = false
        let sanitizedDelegations = delegations.map { delegation -> CollaborationDelegation in
            guard delegation.startApprovalStatus == "pending" else { return delegation }
            let suppressed = keys.contains { key in
                matchesDelegationStart(delegationId: delegation.id, delegation: delegation, key: key)
            }
            if suppressed {
                delegationsChanged = true
                return delegation.withStartApprovalResolved()
            }
            return delegation
        }

        guard filteredApprovals.count != pendingApprovals.count || delegationsChanged else {
            return self
        }
        return SessionCollaborationState(
            deliveryGap: deliveryGap,
            policy: policy,
            activeChainId: activeChainId,
            activeChainLimit: activeChainLimit,
            activeChainSummary: activeChainSummary,
            waitingForDelegations: waitingForDelegations,
            envReady: envReady,
            pendingRestartNotice: pendingRestartNotice,
            paused: paused,
            limitReached: limitReached,
            blockedReason: blockedReason,
            blockedDetail: blockedDetail,
            blockedDelegationIds: blockedDelegationIds,
            consecutiveFailures: consecutiveFailures,
            chainDelegationsUsed: chainDelegationsUsed,
            delegations: sanitizedDelegations,
            pendingApprovals: filteredApprovals,
            hasUnidentifiedPendingItem: hasUnidentifiedPendingItem
        )
    }

    public init(
        enabled: Bool,
        strategy: CollaborationStrategy = .auto,
        envReady: Bool? = nil,
        pendingRestartNotice: String? = nil,
        paused: Bool = false,
        limitReached: Bool = false,
        delegations: [CollaborationDelegation] = [],
        pendingApprovals: [DelegationPendingApproval] = []
    ) {
        self.init(
            policy: SessionCollaborationPolicy(enabled: enabled, strategy: strategy),
            envReady: envReady,
            pendingRestartNotice: pendingRestartNotice,
            paused: paused,
            limitReached: limitReached,
            delegations: delegations,
            pendingApprovals: pendingApprovals
        )
    }

    enum CodingKeys: String, CodingKey {
        case deliveryGap, policy, enabled, strategy, envReady, pendingRestartNotice
        case activeChainId, activeChainSummary, waitingForDelegations
        case paused, reflowPaused, autoReflowPaused, autoResumePaused
        case limitReached, chainLimitReached, blockedReason, blockedDetail, blockedDelegationIds, consecutiveFailures
        case delegationsUsed, chainDelegationsUsed, activeChainUsed, activeChainLimit, chainCount
        case delegations, pendingApprovals
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deliveryGap = try? c.decodeIfPresent(String.self, forKey: .deliveryGap)
        let decodedPolicy: SessionCollaborationPolicy
        if let p = try? c.decodeIfPresent(SessionCollaborationPolicy.self, forKey: .policy) {
            decodedPolicy = p
        } else {
            let fallbackEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
            let fallbackStrategy = (try? c.decodeIfPresent(String.self, forKey: .strategy)).flatMap(CollaborationStrategy.init(rawValue:)) ?? .auto
            decodedPolicy = SessionCollaborationPolicy(enabled: fallbackEnabled, strategy: fallbackStrategy)
        }
        policy = decodedPolicy
        activeChainId = try? c.decodeIfPresent(String.self, forKey: .activeChainId)
        activeChainSummary = try? c.decodeIfPresent(ChainExecutionSummary.self, forKey: .activeChainSummary)
        waitingForDelegations = (try? c.decodeIfPresent(Bool.self, forKey: .waitingForDelegations)) ?? false
        envReady = try? c.decodeIfPresent(Bool.self, forKey: .envReady)
        pendingRestartNotice = try? c.decodeIfPresent(String.self, forKey: .pendingRestartNotice)
        paused = c.decodeFirst(Bool.self, forKeys: [.paused, .autoResumePaused, .reflowPaused, .autoReflowPaused]) ?? decodedPolicy.paused ?? false
        let used = c.decodeFirst(Int.self, forKeys: [.chainDelegationsUsed, .activeChainUsed, .delegationsUsed, .chainCount])
        chainDelegationsUsed = used
        let decodedChainLimit = c.decodeFirst(Int.self, forKeys: [.activeChainLimit])
        activeChainLimit = decodedChainLimit ?? decodedPolicy.maxDelegationsPerChain
        let explicitLimit = c.decodeFirst(Bool.self, forKeys: [.limitReached, .chainLimitReached])
        let decodedBlockedReason = try? c.decodeIfPresent(String.self, forKey: .blockedReason)
        blockedReason = decodedBlockedReason
        blockedDetail = try? c.decodeIfPresent(String.self, forKey: .blockedDetail)
        if let rawBlockedIds = try? c.decodeIfPresent([String].self, forKey: .blockedDelegationIds) {
            let cleaned = rawBlockedIds
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            blockedDelegationIds = cleaned.isEmpty ? nil : cleaned
        } else {
            blockedDelegationIds = nil
        }
        consecutiveFailures = try? c.decodeIfPresent(Int.self, forKey: .consecutiveFailures)
        let effectiveMax = decodedPolicy.maxDelegationsPerChain ?? decodedChainLimit
        if let explicitLimit {
            limitReached = explicitLimit
        } else if decodedBlockedReason == "limit_reached" {
            limitReached = true
        } else if let used, let maxLimit = effectiveMax, maxLimit > 0 {
            limitReached = used >= maxLimit
        } else {
            limitReached = false
        }
        struct SkippedElement: Decodable {
            let startApprovalStatus: String?
            let status: String?
            let hold: String?
            enum CodingKeys: String, CodingKey { case startApprovalStatus, status, task }
            enum TaskKeys: String, CodingKey { case hold }
            init(from decoder: Decoder) throws {
                if let c = try? decoder.container(keyedBy: CodingKeys.self) {
                    startApprovalStatus = try? c.decodeIfPresent(String.self, forKey: .startApprovalStatus)
                    status = try? c.decodeIfPresent(String.self, forKey: .status)
                    if let tc = try? c.nestedContainer(keyedBy: TaskKeys.self, forKey: .task) {
                        hold = try? tc.decodeIfPresent(String.self, forKey: .hold)
                    } else {
                        hold = nil
                    }
                } else {
                    startApprovalStatus = nil
                    status = nil
                    hold = nil
                }
            }
            var looksPending: Bool {
                startApprovalStatus == "pending"
                    || (status ?? "").lowercased() == "pending"
                    || !(hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            }
        }

        var sawUnidentifiedPending = false
        if var delArr = try? c.nestedUnkeyedContainer(forKey: .delegations) {
            var validDelegations: [CollaborationDelegation] = []
            while !delArr.isAtEnd {
                if let item = try? delArr.decode(CollaborationDelegation.self) {
                    validDelegations.append(item)
                } else if let skipped = try? delArr.decode(SkippedElement.self) {
                    if skipped.looksPending {
                        sawUnidentifiedPending = true
                    }
                } else {
                    break
                }
            }
            delegations = validDelegations
        } else {
            delegations = []
        }

        if var arr = try? c.nestedUnkeyedContainer(forKey: .pendingApprovals) {
            var validApprovals: [DelegationPendingApproval] = []
            while !arr.isAtEnd {
                if let item = try? arr.decode(DelegationPendingApproval.self) {
                    validApprovals.append(item)
                } else if (try? arr.decode(SkippedElement.self)) != nil {
                    sawUnidentifiedPending = true
                } else {
                    break
                }
            }
            pendingApprovals = validApprovals
        } else {
            pendingApprovals = []
        }
        hasUnidentifiedPendingItem = sawUnidentifiedPending
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(deliveryGap, forKey: .deliveryGap)
        try c.encode(policy, forKey: .policy)
        try c.encodeIfPresent(activeChainId, forKey: .activeChainId)
        try c.encodeIfPresent(activeChainLimit, forKey: .activeChainLimit)
        try c.encodeIfPresent(activeChainSummary, forKey: .activeChainSummary)
        if waitingForDelegations {
            try c.encode(waitingForDelegations, forKey: .waitingForDelegations)
        }
        try c.encodeIfPresent(envReady, forKey: .envReady)
        try c.encodeIfPresent(pendingRestartNotice, forKey: .pendingRestartNotice)
        try c.encode(paused, forKey: .paused)
        try c.encode(limitReached, forKey: .limitReached)
        try c.encodeIfPresent(blockedReason, forKey: .blockedReason)
        try c.encodeIfPresent(blockedDetail, forKey: .blockedDetail)
        try c.encodeIfPresent(blockedDelegationIds, forKey: .blockedDelegationIds)
        try c.encodeIfPresent(consecutiveFailures, forKey: .consecutiveFailures)
        try c.encodeIfPresent(chainDelegationsUsed, forKey: .chainDelegationsUsed)
        try c.encode(delegations, forKey: .delegations)
        try c.encode(pendingApprovals, forKey: .pendingApprovals)
    }
}

public struct AgentSwitchResponse: Codable, Equatable, Sendable {
    public let accepted: Bool
    public let pending: Bool
    public let degradations: [String]

    public init(accepted: Bool = true, pending: Bool = false, degradations: [String] = []) {
        self.accepted = accepted
        self.pending = pending
        self.degradations = degradations
    }

    enum CodingKeys: String, CodingKey {
        case accepted, pending, degradations
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accepted = (try? c.decodeIfPresent(Bool.self, forKey: .accepted)) ?? true
        pending = (try? c.decodeIfPresent(Bool.self, forKey: .pending)) ?? false
        degradations = (try? c.decodeIfPresent([String].self, forKey: .degradations)) ?? []
    }
}

public struct CancelSwitchResponse: Codable, Equatable, Sendable {
    public let cancelled: Bool

    public init(cancelled: Bool = true) {
        self.cancelled = cancelled
    }

    enum CodingKeys: String, CodingKey {
        case cancelled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cancelled = (try? c.decodeIfPresent(Bool.self, forKey: .cancelled)) ?? true
    }
}

public struct CollaborationPatchResponse: Codable, Equatable, Sendable {
    public let collaboration: SessionCollaborationState?

    public init(collaboration: SessionCollaborationState?) {
        self.collaboration = collaboration
    }

    enum CodingKeys: String, CodingKey {
        case collaboration
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if c.contains(.collaboration) {
            collaboration = try c.decodeIfPresent(SessionCollaborationState.self, forKey: .collaboration)
        } else {
            collaboration = try? SessionCollaborationState(from: decoder)
        }
    }
}

/// Strict decoder for SSE `session.snapshot` frames (`{ revision?, item: { workItem, stage, session } }`
/// or an explicit session payload containing a real `workItem.id` / `workItemId`).
/// Rejects partial/identity-less payloads (e.g. `{"revision":1}`) instead of fabricating a random `workItemId`.
public struct SessionSnapshotEventPayload: Equatable, Sendable, Decodable {
    public let revision: Int?
    public let session: CockpitSession

    private enum CodingKeys: String, CodingKey {
        case revision, item, workItem, workItemId, id
    }

    private struct WorkItemIdProbe: Decodable {
        let id: String?
    }

    private struct ItemProbe: Decodable {
        let workItem: WorkItemIdProbe?
        let workItemId: String?
        let id: String?

        var resolvedWorkItemId: String? {
            if let wi = workItem?.id, !wi.isEmpty { return wi }
            if let wi = workItemId, !wi.isEmpty { return wi }
            if let id, !id.isEmpty { return id }
            return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        revision = try? c.decodeIfPresent(Int.self, forKey: .revision)

        let explicitWorkItemId: String?
        if c.contains(.item) {
            let probe = try? c.decode(ItemProbe.self, forKey: .item)
            explicitWorkItemId = probe?.resolvedWorkItemId
        } else if let wi = try? c.decodeIfPresent(WorkItemIdProbe.self, forKey: .workItem),
                  let id = wi.id, !id.isEmpty {
            explicitWorkItemId = id
        } else if let wi = c.decodeFirst(String.self, forKeys: [.workItemId, .id]), !wi.isEmpty {
            explicitWorkItemId = wi
        } else {
            explicitWorkItemId = nil
        }

        guard let explicitWorkItemId, !explicitWorkItemId.isEmpty else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "session.snapshot payload is missing an explicit workItemId"
                )
            )
        }

        let decodedSession: CockpitSession
        if c.contains(.item) {
            decodedSession = try c.decode(CockpitSession.self, forKey: .item)
        } else {
            decodedSession = try CockpitSession(from: decoder)
        }
        guard decodedSession.workItemId == explicitWorkItemId else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Decoded session workItemId did not match explicit payload workItemId"
                )
            )
        }
        session = decodedSession
    }
}

/// Decodes incremental SSE `session.patch` frames (including explicit `null` vs omitted keys).
public struct SessionPatchEventPayload: Equatable, Sendable, Decodable {
    public let revision: Int?
    public let attempt: Int?
    public let workItemId: String?
    public let stageId: String?
    public let status: SessionStatus?
    public let hasCanAcceptPatch: Bool
    public let canAccept: Bool?
    public let hasApprovalsPatch: Bool
    public let pendingApproval: PendingApproval?
    public let pendingQuestion: PendingQuestion?
    public let needsAuthoritativeResync: Bool
    public let hasRoundPatch: Bool
    public let hasCollaborationPatch: Bool
    public let collaboration: SessionCollaborationState?
    public let hasPendingSwitchPatch: Bool
    public let pendingSwitch: QueuedHandoff?
    public let hasGoalPatch: Bool
    public let goal: GoalState?
    public let hasFaultPatch: Bool
    public let fault: SessionFault?
    public let hasContextUsagePatch: Bool
    public let contextUsage: SessionContextUsage?

    enum CodingKeys: String, CodingKey {
        case revision, attempt, workItemId, stageId, state, canAccept, approvals, round, collaboration, pendingSwitch, goal, fault, contextUsage, patch
    }

    private struct PatchApprovalDTO: Decodable {
        let id: String?
        let tool: String?
        let detail: String?
        let summary: String?
        let status: String?
        let at: String?
        let questions: [StructuredQuestionItem]?
        let safetyHits: [SafetyRedlineHit]?

        enum CodingKeys: String, CodingKey {
            case id, requestId, tool, toolName, detail, command, summary, status, at, createdAt, questions, safetyHits
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let s = c.decodeFirst(String.self, forKeys: [.requestId, .id]) {
                id = s
            } else if let n = c.decodeFirst(Int.self, forKeys: [.requestId, .id]) {
                id = String(n)
            } else {
                id = nil
            }
            tool = c.decodeFirst(String.self, forKeys: [.toolName, .tool])
            detail = c.decodeFirst(String.self, forKeys: [.command, .detail])
            summary = c.decodeFirst(String.self, forKeys: [.summary])
            status = c.decodeFirst(String.self, forKeys: [.status])
            at = c.decodeFirst(String.self, forKeys: [.at, .createdAt])
            questions = try? c.decodeIfPresent([StructuredQuestionItem].self, forKey: .questions)
            safetyHits = try? c.decodeIfPresent([SafetyRedlineHit].self, forKey: .safetyHits)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let nested = try? c.nestedContainer(keyedBy: CodingKeys.self, forKey: .patch)
        let source = nested ?? c

        revision = c.decodeFirst(Int.self, forKeys: [.revision]) ?? source.decodeFirst(Int.self, forKeys: [.revision])
        attempt = source.decodeFirst(Int.self, forKeys: [.attempt]) ?? c.decodeFirst(Int.self, forKeys: [.attempt])
        workItemId = c.decodeFirst(String.self, forKeys: [.workItemId]) ?? source.decodeFirst(String.self, forKeys: [.workItemId])
        stageId = c.decodeFirst(String.self, forKeys: [.stageId]) ?? source.decodeFirst(String.self, forKeys: [.stageId])

        if let rawState = source.decodeFirst(String.self, forKeys: [.state]) ?? c.decodeFirst(String.self, forKeys: [.state]) {
            status = SessionStatus.fromCoreState(rawState)
        } else {
            status = nil
        }

        if source.contains(.canAccept) {
            hasCanAcceptPatch = true
            canAccept = (try? source.decodeNil(forKey: .canAccept)) == true ? nil : (try? source.decodeIfPresent(Bool.self, forKey: .canAccept))
        } else if c.contains(.canAccept) {
            hasCanAcceptPatch = true
            canAccept = (try? c.decodeNil(forKey: .canAccept)) == true ? nil : (try? c.decodeIfPresent(Bool.self, forKey: .canAccept))
        } else {
            hasCanAcceptPatch = false
            canAccept = nil
        }

        hasRoundPatch = source.contains(.round) || c.contains(.round)

        var decodeNeedsResync = false
        if source.contains(.approvals) || c.contains(.approvals) {
            let decodedApprovals: [PatchApprovalDTO]?
            if source.contains(.approvals) {
                decodedApprovals = (try? source.decodeNil(forKey: .approvals)) == true
                    ? []
                    : (try? source.decode([PatchApprovalDTO].self, forKey: .approvals))
            } else {
                decodedApprovals = (try? c.decodeNil(forKey: .approvals)) == true
                    ? []
                    : (try? c.decode([PatchApprovalDTO].self, forKey: .approvals))
            }
            if let rawApprovals = decodedApprovals {
                let pending = rawApprovals.filter { ($0.status ?? "").lowercased() == "pending" }
                let validPending = pending.filter { item in
                    guard let rawId = item.id?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
                    return !rawId.isEmpty
                }
                if !pending.isEmpty && validPending.isEmpty {
                    // Pending approval(s) present without a real server requestId:
                    // NEVER fabricate a random UUID that would submit an invalid requestId; trigger authoritative resync.
                    hasApprovalsPatch = true
                    pendingApproval = nil
                    pendingQuestion = nil
                    decodeNeedsResync = true
                } else {
                    hasApprovalsPatch = true
                    if let q = validPending.first(where: { !($0.questions?.isEmpty ?? true) }),
                       let qId = q.id?.trimmingCharacters(in: .whitespacesAndNewlines), !qId.isEmpty {
                        pendingQuestion = PendingQuestion(
                            requestId: qId,
                            title: q.summary ?? q.tool,
                            questions: q.questions ?? [],
                            createdAt: q.at
                        )
                        pendingApproval = nil
                    } else if let a = validPending.first,
                              let aId = a.id?.trimmingCharacters(in: .whitespacesAndNewlines), !aId.isEmpty {
                        pendingApproval = PendingApproval(
                            requestId: aId,
                            toolName: a.tool ?? "Tool",
                            command: a.detail,
                            summary: a.summary,
                            createdAt: a.at,
                            safetyHits: a.safetyHits ?? []
                        )
                        pendingQuestion = nil
                    } else {
                        pendingApproval = nil
                        pendingQuestion = nil
                    }
                }
            } else {
                // Malformed approvals payload must NOT silently wipe an active approval; trigger authoritative resync.
                hasApprovalsPatch = false
                pendingApproval = nil
                pendingQuestion = nil
                decodeNeedsResync = true
            }
        } else {
            hasApprovalsPatch = false
            pendingApproval = nil
            pendingQuestion = nil
        }

        if source.contains(.collaboration) {
            hasCollaborationPatch = true
            collaboration = (try? source.decodeNil(forKey: .collaboration)) == true
                ? nil
                : (try? source.decodeIfPresent(SessionCollaborationState.self, forKey: .collaboration))
        } else if c.contains(.collaboration) {
            hasCollaborationPatch = true
            collaboration = (try? c.decodeNil(forKey: .collaboration)) == true
                ? nil
                : (try? c.decodeIfPresent(SessionCollaborationState.self, forKey: .collaboration))
        } else {
            hasCollaborationPatch = false
            collaboration = nil
        }
        if collaboration?.hasUnidentifiedPendingItem == true {
            decodeNeedsResync = true
        }

        if source.contains(.pendingSwitch) {
            hasPendingSwitchPatch = true
            pendingSwitch = (try? source.decodeNil(forKey: .pendingSwitch)) == true
                ? nil
                : (try? source.decodeIfPresent(QueuedHandoff.self, forKey: .pendingSwitch))
        } else if c.contains(.pendingSwitch) {
            hasPendingSwitchPatch = true
            pendingSwitch = (try? c.decodeNil(forKey: .pendingSwitch)) == true
                ? nil
                : (try? c.decodeIfPresent(QueuedHandoff.self, forKey: .pendingSwitch))
        } else {
            hasPendingSwitchPatch = false
            pendingSwitch = nil
        }

        if source.contains(.goal) {
            hasGoalPatch = true
            goal = (try? source.decodeNil(forKey: .goal)) == true ? nil : (try? source.decodeIfPresent(GoalState.self, forKey: .goal))
        } else if c.contains(.goal) {
            hasGoalPatch = true
            goal = (try? c.decodeNil(forKey: .goal)) == true ? nil : (try? c.decodeIfPresent(GoalState.self, forKey: .goal))
        } else {
            hasGoalPatch = false
            goal = nil
        }

        if source.contains(.fault) {
            hasFaultPatch = true
            fault = (try? source.decodeNil(forKey: .fault)) == true ? nil : (try? source.decodeIfPresent(SessionFault.self, forKey: .fault))
        } else if c.contains(.fault) {
            hasFaultPatch = true
            fault = (try? c.decodeNil(forKey: .fault)) == true ? nil : (try? c.decodeIfPresent(SessionFault.self, forKey: .fault))
        } else {
            hasFaultPatch = false
            fault = nil
        }

        if source.contains(.contextUsage) {
            hasContextUsagePatch = true
            contextUsage = (try? source.decodeNil(forKey: .contextUsage)) == true
                ? nil
                : (try? source.decodeIfPresent(SessionContextUsage.self, forKey: .contextUsage))
        } else if c.contains(.contextUsage) {
            hasContextUsagePatch = true
            contextUsage = (try? c.decodeNil(forKey: .contextUsage)) == true
                ? nil
                : (try? c.decodeIfPresent(SessionContextUsage.self, forKey: .contextUsage))
        } else {
            hasContextUsagePatch = false
            contextUsage = nil
        }

        needsAuthoritativeResync = decodeNeedsResync
    }
}

/// Lightweight routing hint extracted from global `/api/v1/events` SSE frames.
public struct GlobalSSEEventHint: Equatable, Sendable {
    public let eventType: String
    public let workItemId: String?
    public let stageId: String?

    public static func parse(eventName: String, data: String) -> GlobalSSEEventHint {
        guard let raw = data.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
            return GlobalSSEEventHint(eventType: eventName, workItemId: nil, stageId: nil)
        }
        let type = (obj["type"] as? String) ?? eventName
        let payload = (obj["payload"] as? [String: Any]) ?? obj
        let wiDict = payload["workItem"] as? [String: Any]
        let stDict = (payload["stageTask"] as? [String: Any]) ?? (payload["stage"] as? [String: Any])
        let workItemId = (payload["parentWorkItemId"] as? String)
            ?? (wiDict?["parentWorkItemId"] as? String)
            ?? (payload["workItemId"] as? String)
            ?? (wiDict?["id"] as? String)
            ?? (stDict?["workItemId"] as? String)
        let stageId = (payload["stageId"] as? String) ?? (stDict?["id"] as? String)
        return GlobalSSEEventHint(eventType: type, workItemId: workItemId, stageId: stageId)
    }
}

public struct DiffSummary: Codable, Equatable, Sendable {
    public let filesChanged: Int
    public let insertions: Int
    public let deletions: Int

    public init(filesChanged: Int = 0, insertions: Int = 0, deletions: Int = 0) {
        self.filesChanged = filesChanged
        self.insertions = insertions
        self.deletions = deletions
    }
}

public struct TurnAttachmentRef: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let mimeType: String?
    public let sizeBytes: Int?

    public var isImage: Bool {
        if let mime = mimeType?.lowercased(), mime.hasPrefix("image/") {
            return true
        }
        let ext = (name as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif"].contains(ext)
    }

    public init(id: String, name: String, mimeType: String? = nil, sizeBytes: Int? = nil) {
        self.id = id
        self.name = name
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
    }

    enum CodingKeys: String, CodingKey {
        case id, attachmentId, name, fileName, originalName, filename, mimeType, contentType, sizeBytes, size
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let rawId = try? single.decode(String.self) {
            id = rawId
            name = rawId
            mimeType = nil
            sizeBytes = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let resolvedId = c.decodeFirst(String.self, forKeys: [.id, .attachmentId]) ?? UUID().uuidString
        id = resolvedId
        name = c.decodeFirst(String.self, forKeys: [.name, .fileName, .originalName, .filename]) ?? resolvedId
        mimeType = c.decodeFirst(String.self, forKeys: [.mimeType, .contentType])
        sizeBytes = c.decodeFirst(Int.self, forKeys: [.sizeBytes, .size])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(mimeType, forKey: .mimeType)
        try c.encodeIfPresent(sizeBytes, forKey: .sizeBytes)
    }
}

public struct TurnEventItem: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: String // "user", "commentary", "assistant", "tool", "thinking", "system", "error"
    public let text: String
    public let toolName: String?
    public let detail: String?
    public let timestamp: String?
    public let actor: String?
    public let attachments: [TurnAttachmentRef]

    public init(
        id: String = UUID().uuidString,
        kind: String,
        text: String,
        toolName: String? = nil,
        detail: String? = nil,
        timestamp: String? = nil,
        actor: String? = nil,
        attachments: [TurnAttachmentRef] = []
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.toolName = toolName
        self.detail = detail
        self.timestamp = timestamp
        self.actor = actor
        self.attachments = attachments
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, type, role, text, content, message, body, toolName, tool, name, detail, command, timestamp, createdAt, at, actor, sourceActor, attachments, files
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeFirst(String.self, forKeys: [.id]) ?? UUID().uuidString
        let rawKind = c.decodeFirst(String.self, forKeys: [.kind, .type, .role])
        let decodedTool = c.decodeFirst(String.self, forKeys: [.toolName, .tool])
        kind = Self.normalizeKind(rawKind, hasTool: decodedTool != nil)
        text = c.decodeFirst(String.self, forKeys: [.text, .content, .message, .body]) ?? ""
        toolName = decodedTool
        detail = c.decodeFirst(String.self, forKeys: [.detail, .command])
        timestamp = c.decodeFirst(String.self, forKeys: [.timestamp, .at, .createdAt])
        actor = c.decodeFirst(String.self, forKeys: [.actor, .sourceActor])
        attachments = c.decodeFirst([TurnAttachmentRef].self, forKeys: [.attachments, .files]) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(text, forKey: .text)
        try c.encodeIfPresent(toolName, forKey: .toolName)
        try c.encodeIfPresent(detail, forKey: .detail)
        try c.encodeIfPresent(timestamp, forKey: .timestamp)
        try c.encodeIfPresent(actor, forKey: .actor)
        if !attachments.isEmpty {
            try c.encode(attachments, forKey: .attachments)
        }
    }

    static func normalizeKind(_ raw: String?, hasTool: Bool) -> String {
        guard let lower = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !lower.isEmpty else {
            return hasTool ? "tool" : "assistant"
        }
        switch lower {
        case "user", "human", "input":
            return "user"
        case "tool", "tool_call", "tool_use", "action", "command", "exec", "step":
            return "tool"
        case "thinking", "thought", "reasoning":
            return "thinking"
        case "commentary", "narrative", "narration", "note", "progress", "status_text", "text", "assistant_text", "assistant_message", "agent_message", "message", "delta", "interim", "output_text", "markdown", "prose", "comment", "say", "speak":
            return "commentary"
        case "assistant", "conclusion", "reply", "answer", "final":
            return "assistant"
        case "error", "failure":
            return "error"
        case "system", "notice", "receipt":
            return "system"
        default:
            return hasTool ? "tool" : lower
        }
    }
}

/// Shared decoder for Mac Core round objects (`{ number, inputs[], steps[], notes[]/timeline[], conclusion }`),
/// preserving chronological interleaving of intermediate agent narratives and tool executions.
enum RoundTimelineDecoder {
    struct InputDTO: Decodable {
        let text: String?
        let at: String?
        let seq: Int?
        let actor: String?
        let attachments: [TurnAttachmentRef]?
    }

    struct NarrativeDTO: Decodable {
        let id: String?
        let text: String?
        let at: String?
        let seq: Int?
        let afterStep: Int?
        let stepIndex: Int?
        let kind: String?
        let attachments: [TurnAttachmentRef]?

        enum CodingKeys: String, CodingKey {
            case id, text, content, message, body, markdown, at, timestamp, createdAt, seq, order, index, afterStep, stepIndex, kind, type, role, attachments, files
        }

        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(),
               let rawText = try? single.decode(String.self) {
                id = nil
                text = rawText
                at = nil
                seq = nil
                afterStep = nil
                stepIndex = nil
                kind = "commentary"
                attachments = nil
                return
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = c.decodeFirst(String.self, forKeys: [.id])
            text = c.decodeFirst(String.self, forKeys: [.text, .content, .message, .body, .markdown])
            at = c.decodeFirst(String.self, forKeys: [.at, .timestamp, .createdAt])
            seq = c.decodeFirst(Int.self, forKeys: [.seq, .order, .index])
            afterStep = c.decodeFirst(Int.self, forKeys: [.afterStep])
            stepIndex = c.decodeFirst(Int.self, forKeys: [.stepIndex])
            kind = c.decodeFirst(String.self, forKeys: [.kind, .type, .role])
            attachments = c.decodeFirst([TurnAttachmentRef].self, forKeys: [.attachments, .files])
        }
    }

    struct StepDTO: Decodable {
        let id: String?
        let kind: String?
        let tool: String?
        let name: String?
        let title: String?
        let summary: String?
        let text: String?
        let commentary: String?
        let detail: String?
        let command: String?
        let status: String?
        let at: String?
        let seq: Int?
        let attachments: [TurnAttachmentRef]?

        enum CodingKeys: String, CodingKey {
            case id, kind, type, role, tool, toolName, name, action
            case title, label, summary, description
            case text, content, message, body, markdown, commentary, narrative, delta
            case command, detail, path, filePath, target
            case status, state, at, timestamp, createdAt, seq, order
            case input, args, arguments, attachments, files
        }

        private struct ContentBlockDTO: Decodable {
            let type: String?
            let text: String?
        }

        private struct StepInputDTO: Decodable {
            let CommandLine: String?
            let command: String?
            let toolSummary: String?
            let description: String?
            let Path: String?
            let path: String?
            let filePath: String?
            let file_path: String?
            let TargetFile: String?
            let pattern: String?
            let query: String?
            let Query: String?
            let url: String?
            let Url: String?
            let title: String?

            var bestCommandOrTarget: String? {
                let candidates: [String?] = [
                    CommandLine, command, Path, path, file_path, filePath,
                    TargetFile, query, Query, pattern, url, Url, title
                ]
                return candidates.compactMap { $0 }.first
            }
        }

        private static let narrativeKinds: Set<String> = [
            "text", "assistant", "assistant_text", "assistant_message", "agent_message", "agent",
            "message", "commentary", "narrative", "narration", "note", "progress", "status_text",
            "reply", "answer", "delta", "interim", "output_text", "markdown", "prose", "comment",
            "say", "speak", "update"
        ]

        private static let narrativePseudoTools: Set<String> = [
            "say", "speak", "commentary", "narrative", "narration", "message", "text", "assistant", "note", "progress", "reply"
        ]

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = c.decodeFirst(String.self, forKeys: [.id])
            kind = c.decodeFirst(String.self, forKeys: [.kind, .type, .role])
            tool = c.decodeFirst(String.self, forKeys: [.tool, .toolName, .action])
            name = c.decodeFirst(String.self, forKeys: [.name, .label])
            let nested = (try? c.decodeIfPresent(StepInputDTO.self, forKey: .input))
                ?? (try? c.decodeIfPresent(StepInputDTO.self, forKey: .args))
                ?? (try? c.decodeIfPresent(StepInputDTO.self, forKey: .arguments))
            let rawStringInput = c.decodeFirst(String.self, forKeys: [.input, .args, .arguments])
            title = c.decodeFirst(String.self, forKeys: [.title, .label]) ?? nested?.toolSummary ?? nested?.description
            summary = c.decodeFirst(String.self, forKeys: [.summary, .description])

            var decodedText = c.decodeFirst(String.self, forKeys: [.text, .content, .message, .body, .markdown, .delta])
            if decodedText == nil,
               let blocks = try? c.decodeIfPresent([ContentBlockDTO].self, forKey: .content) {
                let joined = blocks
                    .compactMap { $0.text?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n\n")
                if !joined.isEmpty {
                    decodedText = joined
                }
            }
            text = decodedText
            commentary = c.decodeFirst(String.self, forKeys: [.commentary, .narrative])
            detail = c.decodeFirst(String.self, forKeys: [.detail])
            command = c.decodeFirst(String.self, forKeys: [.command, .path, .filePath, .target])
                ?? nested?.bestCommandOrTarget
                ?? rawStringInput
            status = c.decodeFirst(String.self, forKeys: [.status, .state])
            at = c.decodeFirst(String.self, forKeys: [.at, .timestamp, .createdAt])
            seq = c.decodeFirst(Int.self, forKeys: [.seq, .order])
            attachments = c.decodeFirst([TurnAttachmentRef].self, forKeys: [.attachments, .files])
        }

        var isUserStep: Bool {
            let lowerKind = (kind ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return ["user", "human", "input"].contains(lowerKind)
        }

        var isNarrativeStep: Bool {
            let lowerKind = (kind ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let lowerTool = (tool ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !lowerTool.isEmpty && Self.narrativePseudoTools.contains(lowerTool) {
                return true
            }
            let hasRealTool = !lowerTool.isEmpty && !Self.narrativePseudoTools.contains(lowerTool)
            if Self.narrativeKinds.contains(lowerKind) && !hasRealTool {
                return true
            }
            let hasToolIdentity = hasRealTool
                || !(name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !(command ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasBodyText = !(text ?? commentary ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !hasToolIdentity && hasBodyText && !["tool", "tool_call", "tool_use", "tool_result", "thinking", "thought", "reasoning", "error", "failure", "user", "human", "input", "system"].contains(lowerKind) {
                return true
            }
            return false
        }

        var isThinkingStep: Bool {
            let lowerKind = (kind ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return ["thinking", "thought", "reasoning"].contains(lowerKind)
        }

        var isErrorStep: Bool {
            let lowerKind = (kind ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return ["error", "failure"].contains(lowerKind)
        }
    }

    private struct OrderedEvent {
        let item: TurnEventItem
        let sortSeq: Int?
        let sortTimestamp: String?
        let anchorStepIndex: Int?
        let fallbackOrder: Int
    }

    static func buildTurn(
        roundNum: Int,
        explicitSummary: String?,
        createdAt: String?,
        agentId: String? = nil,
        agentEngine: String? = nil,
        inputs: [InputDTO]?,
        timeline: [StepDTO]?,
        steps: [StepDTO]?,
        narratives: [NarrativeDTO]?,
        conclusion: String?
    ) -> SessionTurn {
        var events: [TurnEventItem] = []

        if let inputs {
            for (idx, inp) in inputs.enumerated() {
                let cleanedText = inp.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let inputAttachments = inp.attachments ?? []
                if !cleanedText.isEmpty || !inputAttachments.isEmpty {
                    events.append(
                        TurnEventItem(
                            id: "r\(roundNum)-in-\(inp.seq ?? idx)",
                            kind: "user",
                            text: inp.text ?? "",
                            timestamp: inp.at,
                            actor: inp.actor,
                            attachments: inputAttachments
                        )
                    )
                }
            }
        }

        // Convert timeline (preferred when provided) or steps[] + sibling narratives[] into chronologically ordered items
        let sourceSteps = (timeline?.isEmpty == false) ? timeline : steps
        var middleItems: [OrderedEvent] = []
        var orderCounter = 0

        if let sourceSteps {
            for (idx, step) in sourceSteps.enumerated() {
                // Optional accompanying narrative before a tool step
                if !step.isNarrativeStep,
                   let comm = step.commentary?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !comm.isEmpty {
                    middleItems.append(
                        OrderedEvent(
                            item: TurnEventItem(
                                id: "\(step.id ?? "r\(roundNum)-step-\(idx)")-note",
                                kind: "commentary",
                                text: comm,
                                timestamp: step.at
                            ),
                            sortSeq: step.seq,
                            sortTimestamp: step.at,
                            anchorStepIndex: idx,
                            fallbackOrder: orderCounter
                        )
                    )
                    orderCounter += 1
                }

                if step.isUserStep {
                    // Only include user step from unified timeline if inputs[] did not already supply it
                    let hasInputs = !(inputs?.isEmpty ?? true)
                    let body = (step.text ?? step.detail ?? step.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let atts = step.attachments ?? []
                    if !hasInputs && (!body.isEmpty || !atts.isEmpty) {
                        middleItems.append(
                            OrderedEvent(
                                item: TurnEventItem(
                                    id: step.id ?? "r\(roundNum)-usr-\(idx)",
                                    kind: "user",
                                    text: body,
                                    timestamp: step.at,
                                    attachments: atts
                                ),
                                sortSeq: step.seq,
                                sortTimestamp: step.at,
                                anchorStepIndex: idx,
                                fallbackOrder: orderCounter
                            )
                        )
                        orderCounter += 1
                    }
                } else if step.isErrorStep {
                    let body = (step.text ?? step.detail ?? step.summary ?? step.title ?? step.command ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !body.isEmpty {
                        middleItems.append(
                            OrderedEvent(
                                item: TurnEventItem(
                                    id: step.id ?? "r\(roundNum)-err-\(idx)",
                                    kind: "error",
                                    text: body,
                                    timestamp: step.at
                                ),
                                sortSeq: step.seq,
                                sortTimestamp: step.at,
                                anchorStepIndex: idx,
                                fallbackOrder: orderCounter
                            )
                        )
                        orderCounter += 1
                    }
                } else if step.isNarrativeStep {
                    let body = (step.text ?? step.commentary ?? step.detail ?? step.summary ?? step.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let atts = step.attachments ?? []
                    if !body.isEmpty || !atts.isEmpty {
                        middleItems.append(
                            OrderedEvent(
                                item: TurnEventItem(
                                    id: step.id ?? "r\(roundNum)-text-\(idx)",
                                    kind: "commentary",
                                    text: body,
                                    timestamp: step.at,
                                    attachments: atts
                                ),
                                sortSeq: step.seq,
                                sortTimestamp: step.at,
                                anchorStepIndex: idx,
                                fallbackOrder: orderCounter
                            )
                        )
                        orderCounter += 1
                    }
                } else if step.isThinkingStep {
                    let body = (step.text ?? step.detail ?? step.summary ?? step.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !body.isEmpty {
                        middleItems.append(
                            OrderedEvent(
                                item: TurnEventItem(
                                    id: step.id ?? "r\(roundNum)-think-\(idx)",
                                    kind: "thinking",
                                    text: body,
                                    timestamp: step.at
                                ),
                                sortSeq: step.seq,
                                sortTimestamp: step.at,
                                anchorStepIndex: idx,
                                fallbackOrder: orderCounter
                            )
                        )
                        orderCounter += 1
                    }
                } else {
                    let resolvedTool = step.tool ?? step.name
                    let primary = (step.title ?? step.summary ?? step.detail ?? step.command ?? step.text ?? resolvedTool ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let rawDetail = (step.command ?? step.detail)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !primary.isEmpty {
                        middleItems.append(
                            OrderedEvent(
                                item: TurnEventItem(
                                    id: step.id ?? "r\(roundNum)-step-\(idx)",
                                    kind: "tool",
                                    text: primary,
                                    toolName: resolvedTool,
                                    detail: (rawDetail?.isEmpty == false && rawDetail != primary) ? rawDetail : nil,
                                    timestamp: step.at
                                ),
                                sortSeq: step.seq,
                                sortTimestamp: step.at,
                                anchorStepIndex: idx,
                                fallbackOrder: orderCounter
                            )
                        )
                        orderCounter += 1
                    }
                }
            }
        }

        if let narratives, !narratives.isEmpty {
            for (idx, note) in narratives.enumerated() {
                let body = note.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let atts = note.attachments ?? []
                guard !body.isEmpty || !atts.isEmpty else { continue }
                let resolvedKind = TurnEventItem.normalizeKind(note.kind ?? "commentary", hasTool: false)
                middleItems.append(
                    OrderedEvent(
                        item: TurnEventItem(
                            id: note.id ?? "r\(roundNum)-note-\(note.seq ?? idx)",
                            kind: resolvedKind == "assistant" ? "commentary" : resolvedKind,
                            text: body,
                            timestamp: note.at,
                            attachments: atts
                        ),
                        sortSeq: note.seq,
                        sortTimestamp: note.at,
                        anchorStepIndex: note.afterStep ?? note.stepIndex,
                        fallbackOrder: orderCounter
                    )
                )
                orderCounter += 1
            }

            // Interleave sibling narratives into steps when explicit sequence, step anchor, or timestamps exist
            let canSortBySeq = middleItems.allSatisfy { $0.sortSeq != nil }
            let hasStepAnchors = narratives.contains { ($0.afterStep ?? $0.stepIndex) != nil }
            let canSortByTimestamp = middleItems.allSatisfy { ($0.sortTimestamp?.isEmpty == false) }

            if canSortBySeq {
                middleItems.sort { ($0.sortSeq ?? 0, $0.fallbackOrder) < ($1.sortSeq ?? 0, $1.fallbackOrder) }
            } else if hasStepAnchors {
                middleItems.sort {
                    let la = $0.anchorStepIndex ?? Int.max
                    let ra = $1.anchorStepIndex ?? Int.max
                    if la != ra { return la < ra }
                    return $0.fallbackOrder < $1.fallbackOrder
                }
            } else if canSortByTimestamp {
                middleItems.sort {
                    let lt = $0.sortTimestamp ?? ""
                    let rt = $1.sortTimestamp ?? ""
                    if lt != rt { return lt < rt }
                    return $0.fallbackOrder < $1.fallbackOrder
                }
            }
        }

        events.append(contentsOf: middleItems.map(\.item))

        if let conclusion {
            let trimmedConclusion = conclusion.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedConclusion.isEmpty {
                // Avoid duplicating conclusion if the last intermediate narrative already holds the exact same text
                if let lastIdx = events.indices.last,
                   events[lastIdx].kind == "commentary",
                   events[lastIdx].text.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedConclusion {
                    let existing = events[lastIdx]
                    events[lastIdx] = TurnEventItem(
                        id: existing.id,
                        kind: "assistant",
                        text: conclusion,
                        timestamp: existing.timestamp,
                        attachments: existing.attachments
                    )
                } else {
                    events.append(
                        TurnEventItem(
                            id: "r\(roundNum)-conclusion",
                            kind: "assistant",
                            text: conclusion
                        )
                    )
                }
            }
        }

        let firstUserLine = inputs?.first?.text?
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init)
        let firstConclusionLine = conclusion?
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init)
        let resolvedSummary = explicitSummary ?? firstUserLine ?? firstConclusionLine ?? "Round \(roundNum)"

        return SessionTurn(
            round: roundNum,
            summary: resolvedSummary,
            events: events,
            createdAt: createdAt ?? inputs?.first?.at,
            agentId: agentId,
            agentEngine: agentEngine
        )
    }
}

public struct SessionTurn: Codable, Equatable, Identifiable, Sendable {
    public let round: Int
    public let summary: String
    public let events: [TurnEventItem]
    public let createdAt: String?
    public let agentId: String?
    public let agentEngine: String?

    public var id: Int { round }

    public init(
        round: Int,
        summary: String,
        events: [TurnEventItem] = [],
        createdAt: String? = nil,
        agentId: String? = nil,
        agentEngine: String? = nil
    ) {
        self.round = round
        self.summary = summary
        self.events = events
        self.createdAt = createdAt
        self.agentId = agentId
        self.agentEngine = agentEngine
    }

    enum CodingKeys: String, CodingKey {
        case round, number, index, summary, title, events, messages, inputs, steps, timeline, entries, items, blocks, segments, parts, activities, chunks
        case notes, commentary, narratives, updates, progress, assistantMessages, texts, replies, outputs, conclusion, createdAt
        case agent, agentId, agentEngine
    }

    private struct RoundAgentDTO: Decodable {
        let id: String?
        let engine: String?
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let roundNum = c.decodeFirst(Int.self, forKeys: [.number, .round, .index]) ?? 1
        let inputs = c.decodeFirst([RoundTimelineDecoder.InputDTO].self, forKeys: [.inputs])
        let conclusion = c.decodeFirst(String.self, forKeys: [.conclusion])
        let roundAgent = try? c.decodeIfPresent(RoundAgentDTO.self, forKey: .agent)
        let resolvedAgentId = roundAgent?.id ?? c.decodeFirst(String.self, forKeys: [.agentId])
        let resolvedAgentEngine = roundAgent?.engine ?? c.decodeFirst(String.self, forKeys: [.agentEngine])

        // Flat cached/fixture SessionTurn (no separate `inputs` / `conclusion` envelope)
        if inputs == nil, conclusion == nil,
           let directEvents = c.decodeFirst([TurnEventItem].self, forKeys: [.events]), !directEvents.isEmpty {
            round = roundNum
            events = directEvents
            summary = c.decodeFirst(String.self, forKeys: [.summary, .title]) ?? "Round \(roundNum)"
            createdAt = c.decodeFirst(String.self, forKeys: [.createdAt])
            agentId = resolvedAgentId
            agentEngine = resolvedAgentEngine
            return
        }

        let timeline = c.decodeFirst([RoundTimelineDecoder.StepDTO].self, forKeys: [.timeline, .entries, .items, .blocks, .segments, .parts, .activities, .chunks, .events])
        let steps = c.decodeFirst([RoundTimelineDecoder.StepDTO].self, forKeys: [.steps])
        let narratives = c.decodeFirst(
            [RoundTimelineDecoder.NarrativeDTO].self,
            forKeys: [.notes, .commentary, .narratives, .updates, .progress, .assistantMessages, .texts, .messages, .replies, .outputs]
        )

        let built = RoundTimelineDecoder.buildTurn(
            roundNum: roundNum,
            explicitSummary: c.decodeFirst(String.self, forKeys: [.summary, .title]),
            createdAt: c.decodeFirst(String.self, forKeys: [.createdAt]),
            agentId: resolvedAgentId,
            agentEngine: resolvedAgentEngine,
            inputs: inputs,
            timeline: timeline,
            steps: steps,
            narratives: narratives,
            conclusion: conclusion
        )
        self = built
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(round, forKey: .round)
        try c.encode(summary, forKey: .summary)
        try c.encode(events, forKey: .events)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(agentId, forKey: .agentId)
        try c.encodeIfPresent(agentEngine, forKey: .agentEngine)
    }
}

public struct CockpitSession: Codable, Equatable, Identifiable, Sendable {
    public let workItemId: String
    public let stageId: String
    public let callsign: String
    public let title: String
    public let projectId: String
    public let projectName: String
    public let status: SessionStatus
    public let attempts: Int
    public let agentId: String
    public let model: String
    public let modelSource: ModelProtocolSource?
    public let effort: String?
    public let effortSupported: [String]
    public let serviceTier: SessionServiceTierState?
    public let contextUsage: SessionContextUsage?
    public let accountId: String?
    public let account: String?
    public let permissionMode: PermissionMode
    public let workspaceMode: WorkspaceMode
    public let collaboration: SessionCollaborationState?
    public let collaborationEnabled: Bool
    public let worktreeApplied: Bool
    public let pendingApproval: PendingApproval?
    public let pendingQuestion: PendingQuestion?
    public let goal: GoalState?
    /// Maps to Mac Core `item.session.pendingSwitch`.
    public let queuedHandoff: QueuedHandoff?
    /// Maps to Mac Core `item.session.nativeAgents` (keyed by agentId).
    public let nativeAgents: [String: SessionNativeAgentRecord]
    public let diffSummary: DiffSummary?
    public let turns: [SessionTurn]
    public let hasMoreHistory: Bool
    public let updatedAt: String?
    public let isArchivedExplicit: Bool
    public let serverCanAccept: Bool?
    public let isHibernated: Bool
    public let fault: SessionFault?
    /// Optional per-session `actorLabels` returned by `GET /api/v1/cockpit/sessions/:id` (`mobile:<id>` / `desktop:<id>` -> display name).
    public let actorLabels: [String: String]?

    public var id: String { workItemId }

    /// Convenience alias matching Mac Core naming (`item.session.pendingSwitch`).
    public var pendingSwitch: QueuedHandoff? { queuedHandoff }

    /// Returns a copy with selectively patched fields.
    public func updating(
        projectName: String? = nil,
        status: SessionStatus? = nil,
        collaborationPatch: (Bool, SessionCollaborationState?) = (false, nil),
        pendingSwitchPatch: (Bool, QueuedHandoff?) = (false, nil),
        pendingApprovalPatch: (Bool, PendingApproval?) = (false, nil),
        pendingQuestionPatch: (Bool, PendingQuestion?) = (false, nil),
        goalPatch: (Bool, GoalState?) = (false, nil),
        faultPatch: (Bool, SessionFault?) = (false, nil),
        contextUsagePatch: (Bool, SessionContextUsage?) = (false, nil),
        attempts: Int? = nil,
        serverCanAcceptPatch: (Bool, Bool?) = (false, nil),
        turns: [SessionTurn]? = nil,
        hasMoreHistory: Bool? = nil,
        actorLabels: [String: String]? = nil
    ) -> CockpitSession {
        let nextCollaboration = collaborationPatch.0 ? collaborationPatch.1 : self.collaboration
        let nextCollaborationEnabled = collaborationPatch.0
            ? (collaborationPatch.1?.policy.enabled ?? false)
            : self.collaborationEnabled
        let nextHandoff = pendingSwitchPatch.0 ? pendingSwitchPatch.1 : self.queuedHandoff
        let nextApproval = pendingApprovalPatch.0 ? pendingApprovalPatch.1 : self.pendingApproval
        let nextQuestion = pendingQuestionPatch.0 ? pendingQuestionPatch.1 : self.pendingQuestion
        let nextGoal = goalPatch.0 ? goalPatch.1 : self.goal
        let nextFault = faultPatch.0 ? faultPatch.1 : self.fault
        let nextContextUsage = contextUsagePatch.0 ? contextUsagePatch.1 : self.contextUsage
        let nextServerCanAccept = serverCanAcceptPatch.0 ? serverCanAcceptPatch.1 : self.serverCanAccept
        var resolvedStatus = status ?? self.status
        if nextServerCanAccept == true && resolvedStatus == .idle {
            resolvedStatus = .readyReview
        }
        return CockpitSession(
            workItemId: workItemId,
            stageId: stageId,
            callsign: callsign,
            title: title,
            projectId: projectId,
            projectName: projectName ?? self.projectName,
            status: resolvedStatus,
            attempts: attempts ?? self.attempts,
            agentId: agentId,
            model: model,
            modelSource: modelSource,
            effort: effort,
            effortSupported: effortSupported,
            serviceTier: serviceTier,
            contextUsage: nextContextUsage,
            accountId: accountId,
            account: account,
            permissionMode: permissionMode,
            workspaceMode: workspaceMode,
            collaboration: nextCollaboration,
            collaborationEnabled: nextCollaborationEnabled,
            worktreeApplied: worktreeApplied,
            pendingApproval: nextApproval,
            pendingQuestion: nextQuestion,
            goal: nextGoal,
            queuedHandoff: nextHandoff,
            nativeAgents: nativeAgents,
            diffSummary: diffSummary,
            turns: turns ?? self.turns,
            hasMoreHistory: hasMoreHistory ?? self.hasMoreHistory,
            updatedAt: updatedAt,
            isArchivedExplicit: isArchivedExplicit,
            serverCanAccept: nextServerCanAccept,
            isHibernated: isHibernated,
            fault: nextFault,
            actorLabels: actorLabels ?? self.actorLabels
        )
    }

    /// Strips any scoped main approval, structured question, child approval, or delegation start approval
    /// whose composite key is currently active in `ApprovalResolutionGuard`.
    /// Prevents stale in-flight snapshots or single-session responses from resurrecting already-decided cards
    /// without colliding across sessions or swallowing subsequent tool approvals.
    public func applyingApprovalTombstones(_ keys: Set<ApprovalTombstoneKey>) -> CockpitSession {
        let scopedKeys = keys.filter { $0.workItemId == workItemId }
        guard !scopedKeys.isEmpty else { return self }

        let clearedMainApproval: Bool
        if let approval = pendingApproval {
            clearedMainApproval = scopedKeys.contains { key in
                guard case .toolApproval(_, let keyStageId, let keyAttempt, let keyRequestId) = key else {
                    return false
                }
                guard keyStageId == stageId, keyRequestId == approval.requestId else { return false }
                if let keyAttempt, keyAttempt != attempts { return false }
                return true
            }
        } else {
            clearedMainApproval = false
        }

        let clearedMainQuestion: Bool
        if let question = pendingQuestion {
            clearedMainQuestion = scopedKeys.contains { key in
                guard case .question(_, let keyStageId, let keyAttempt, let keyRequestId) = key else {
                    return false
                }
                guard keyStageId == stageId, keyRequestId == question.requestId else { return false }
                if let keyAttempt, keyAttempt != attempts { return false }
                return true
            }
        } else {
            clearedMainQuestion = false
        }

        let nextCollab = collaboration?.applyingApprovalTombstones(scopedKeys)
        let collabChanged = nextCollab != collaboration
        guard clearedMainApproval || clearedMainQuestion || collabChanged else {
            return self
        }

        let remainingMainApproval = clearedMainApproval ? nil : pendingApproval
        let remainingMainQuestion = clearedMainQuestion ? nil : pendingQuestion
        let remainingChildApprovals = nextCollab?.pendingApprovals ?? []
        let nextStatus: SessionStatus
        if status == .waitingApproval && remainingMainApproval == nil && remainingChildApprovals.isEmpty {
            nextStatus = .running
        } else if status == .waitingQuestion && remainingMainQuestion == nil && remainingChildApprovals.isEmpty {
            nextStatus = .running
        } else {
            nextStatus = status
        }

        return updating(
            status: nextStatus,
            collaborationPatch: collabChanged ? (true, nextCollab) : (false, nil),
            pendingApprovalPatch: clearedMainApproval ? (true, nil) : (false, nil),
            pendingQuestionPatch: clearedMainQuestion ? (true, nil) : (false, nil)
        )
    }

    /// Latest assistant reply, intermediate commentary, or round summary for Queue card preview.
    public var latestAssistantPreview: String? {
        for turn in turns.reversed() {
            if let reply = turn.events.reversed().first(where: {
                ($0.kind == "assistant" || $0.kind == "commentary")
                    && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) {
                return reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let summary = turn.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            if !summary.isEmpty && !summary.hasPrefix("Round ") {
                return summary
            }
        }
        return nil
    }

    public init(
        workItemId: String,
        stageId: String,
        callsign: String,
        title: String,
        projectId: String,
        projectName: String,
        status: SessionStatus,
        attempts: Int = 1,
        agentId: String = "local-claude",
        model: String = "claude-sonnet-4-5",
        modelSource: ModelProtocolSource? = nil,
        effort: String? = "medium",
        effortSupported: [String] = [],
        serviceTier: SessionServiceTierState? = nil,
        contextUsage: SessionContextUsage? = nil,
        accountId: String? = nil,
        account: String? = nil,
        permissionMode: PermissionMode = .auto,
        workspaceMode: WorkspaceMode = .local,
        collaboration: SessionCollaborationState? = nil,
        collaborationEnabled: Bool? = nil,
        worktreeApplied: Bool = false,
        pendingApproval: PendingApproval? = nil,
        pendingQuestion: PendingQuestion? = nil,
        goal: GoalState? = nil,
        queuedHandoff: QueuedHandoff? = nil,
        nativeAgents: [String: SessionNativeAgentRecord] = [:],
        diffSummary: DiffSummary? = nil,
        turns: [SessionTurn] = [],
        hasMoreHistory: Bool = false,
        updatedAt: String? = nil,
        isArchivedExplicit: Bool = false,
        serverCanAccept: Bool? = nil,
        isHibernated: Bool = false,
        fault: SessionFault? = nil,
        actorLabels: [String: String]? = nil
    ) {
        self.workItemId = workItemId
        self.stageId = stageId
        self.callsign = callsign
        self.title = title
        self.projectId = projectId
        self.projectName = projectName
        self.status = status
        self.attempts = attempts
        self.agentId = agentId
        self.model = model
        self.modelSource = modelSource
        self.effort = effort
        self.effortSupported = effortSupported
        self.serviceTier = serviceTier
        self.contextUsage = contextUsage
        self.accountId = accountId
        self.account = account
        self.permissionMode = permissionMode
        self.workspaceMode = workspaceMode
        self.collaboration = collaboration
        self.collaborationEnabled = collaboration?.policy.enabled ?? collaborationEnabled ?? false
        self.worktreeApplied = worktreeApplied
        self.pendingApproval = pendingApproval
        self.pendingQuestion = pendingQuestion
        self.goal = goal
        self.queuedHandoff = queuedHandoff
        self.nativeAgents = nativeAgents
        self.diffSummary = diffSummary
        self.turns = turns
        self.hasMoreHistory = hasMoreHistory
        self.updatedAt = updatedAt
        self.isArchivedExplicit = isArchivedExplicit
        self.serverCanAccept = serverCanAccept
        self.isHibernated = isHibernated
        self.fault = fault
        self.actorLabels = actorLabels
    }

    enum CodingKeys: String, CodingKey {
        case item, workItem, stage, session, actorLabels, stages, requestedAgents
        case workItemId, id, stageId, currentStageId, callsign, shortId, title, name, summary, body
        case projectId, projectName, status, state, attempts, attempt
        case agentId, engineId, agent, model, modelId, modelSource, effort, reasoningEffort, effortSupported
        case serviceTier, contextUsage, accountId, account
        case permissionMode, workspaceMode, collaboration, collaborationEnabled, worktreeApplied
        case pendingApproval, pendingQuestion, goal, goalMode, pendingSwitch, queuedHandoff, nativeAgents, diffSummary
        case turns, history, rounds, hasMoreHistory, updatedAt, archived, archivedAt, isArchivedExplicit, canAccept, serverCanAccept, isHibernated, hibernated, fault
    }

    // MARK: - Mac Core Nested Envelope Decoders (`{ workItem, stage, session }`)

    private struct CoreWorkItemDTO: Decodable {
        let id: String?
        let title: String?
        let goal: String?
        let projectId: String?
        let status: String?
        let requestedAgents: [String: String]?
        let model: String?
        let effort: String?
        let accountId: String?
        let workspaceMode: WorkspaceMode?
        let permissionMode: PermissionMode?
        let updatedAt: String?
        let createdAt: String?
        let archived: Bool?
        let archivedAt: String?
    }

    private struct CoreStageDTO: Decodable {
        let id: String?
        let workItemId: String?
        let agentId: String?
        let attempts: Int?
        let status: String?
        let updatedAt: String?
    }

    private struct CoreSessionModelDTO: Decodable {
        let value: String?
        let requested: String?
        let source: ModelProtocolSource?
    }

    private struct CoreSessionEffortDTO: Decodable {
        let value: String?
        let requested: String?
        let defaultEffort: String?
        let supported: [String]?
    }

    private struct CoreSessionAccountDTO: Decodable {
        let id: String?
        let label: String?
        let accountLabel: String?
    }

    private struct CoreSessionChangesDTO: Decodable {
        let files: Int?
        let additions: Int?
        let deletions: Int?
    }

    private struct CoreSessionHistoryDTO: Decodable {
        let hasEarlier: Bool?
        let totalRounds: Int?
    }

    private struct CoreSessionWorkspaceDTO: Decodable {
        let mode: WorkspaceMode?
    }

    private struct CoreApprovalDTO: Decodable {
        let id: String?
        let tool: String?
        let detail: String?
        let summary: String?
        let status: String?
        let at: String?
        let questions: [StructuredQuestionItem]?
        let safetyHits: [SafetyRedlineHit]?

        enum CodingKeys: String, CodingKey {
            case id, requestId, tool, toolName, detail, command, summary, status, at, createdAt, questions, safetyHits
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let s = c.decodeFirst(String.self, forKeys: [.requestId, .id]) {
                id = s
            } else if let n = c.decodeFirst(Int.self, forKeys: [.requestId, .id]) {
                id = String(n)
            } else {
                id = nil
            }
            tool = c.decodeFirst(String.self, forKeys: [.toolName, .tool])
            detail = c.decodeFirst(String.self, forKeys: [.command, .detail])
            summary = c.decodeFirst(String.self, forKeys: [.summary])
            status = c.decodeFirst(String.self, forKeys: [.status])
            at = c.decodeFirst(String.self, forKeys: [.at, .createdAt])
            questions = c.decodeFirst([StructuredQuestionItem].self, forKeys: [.questions])
            safetyHits = try? c.decodeIfPresent([SafetyRedlineHit].self, forKey: .safetyHits)
        }
    }

    private struct CoreRoundAgentDTO: Decodable {
        let id: String?
        let engine: String?
    }

    private struct CoreRoundDTO: Decodable {
        let number: Int?
        let round: Int?
        let conclusion: String?
        let summary: String?
        let inputs: [RoundTimelineDecoder.InputDTO]?
        let timeline: [RoundTimelineDecoder.StepDTO]?
        let steps: [RoundTimelineDecoder.StepDTO]?
        let narratives: [RoundTimelineDecoder.NarrativeDTO]?
        let state: String?
        let createdAt: String?
        let agent: CoreRoundAgentDTO?

        enum CodingKeys: String, CodingKey {
            case number, round, index, conclusion, summary, title, inputs, steps, timeline, entries, items, blocks, segments, parts, activities, chunks, events
            case notes, commentary, narratives, updates, progress, assistantMessages, texts, messages, replies, outputs, state, createdAt, agent
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            number = c.decodeFirst(Int.self, forKeys: [.number])
            round = c.decodeFirst(Int.self, forKeys: [.round, .index])
            conclusion = c.decodeFirst(String.self, forKeys: [.conclusion])
            summary = c.decodeFirst(String.self, forKeys: [.summary, .title])
            inputs = c.decodeFirst([RoundTimelineDecoder.InputDTO].self, forKeys: [.inputs])
            timeline = c.decodeFirst([RoundTimelineDecoder.StepDTO].self, forKeys: [.timeline, .entries, .items, .blocks, .segments, .parts, .activities, .chunks, .events])
            steps = c.decodeFirst([RoundTimelineDecoder.StepDTO].self, forKeys: [.steps])
            narratives = c.decodeFirst(
                [RoundTimelineDecoder.NarrativeDTO].self,
                forKeys: [.notes, .commentary, .narratives, .updates, .progress, .assistantMessages, .texts, .messages, .replies, .outputs]
            )
            state = c.decodeFirst(String.self, forKeys: [.state])
            createdAt = c.decodeFirst(String.self, forKeys: [.createdAt])
            agent = try? c.decodeIfPresent(CoreRoundAgentDTO.self, forKey: .agent)
        }

        func toSessionTurn(fallbackIndex: Int) -> SessionTurn {
            RoundTimelineDecoder.buildTurn(
                roundNum: number ?? round ?? fallbackIndex,
                explicitSummary: summary,
                createdAt: createdAt,
                agentId: agent?.id,
                agentEngine: agent?.engine,
                inputs: inputs,
                timeline: timeline,
                steps: steps,
                narratives: narratives,
                conclusion: conclusion
            )
        }
    }

    private struct CoreSessionDTO: Decodable {
        let stageId: String?
        let attempt: Int?
        let state: String?
        let canAccept: Bool?
        let permissionMode: PermissionMode?
        let workspace: CoreSessionWorkspaceDTO?
        let model: CoreSessionModelDTO?
        let effort: CoreSessionEffortDTO?
        let serviceTier: SessionServiceTierState?
        let contextUsage: SessionContextUsage?
        let account: CoreSessionAccountDTO?
        let changes: CoreSessionChangesDTO?
        let history: CoreSessionHistoryDTO?
        let approvals: [CoreApprovalDTO]?
        let rounds: [CoreRoundDTO]?
        let goal: GoalState?
        let pendingSwitch: QueuedHandoff?
        let queuedHandoff: QueuedHandoff?
        let nativeAgents: [String: SessionNativeAgentRecord]?
        let collaboration: SessionCollaborationState?
        let collaborationEnabled: Bool?
        let worktreeApplied: Bool?
        let waitingSince: String?
        let isHibernated: Bool
        let fault: SessionFault?

        enum CodingKeys: String, CodingKey {
            case stageId, attempt, state, canAccept, permissionMode, workspace, model, effort, serviceTier, contextUsage, account
            case changes, history, approvals, rounds, goal, pendingSwitch, queuedHandoff, nativeAgents
            case collaboration, collaborationEnabled, worktreeApplied, waitingSince, hibernated, fault
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            stageId = try? c.decodeIfPresent(String.self, forKey: .stageId)
            attempt = try? c.decodeIfPresent(Int.self, forKey: .attempt)
            state = try? c.decodeIfPresent(String.self, forKey: .state)
            canAccept = try? c.decodeIfPresent(Bool.self, forKey: .canAccept)
            permissionMode = try? c.decodeIfPresent(PermissionMode.self, forKey: .permissionMode)
            workspace = try? c.decodeIfPresent(CoreSessionWorkspaceDTO.self, forKey: .workspace)
            model = try? c.decodeIfPresent(CoreSessionModelDTO.self, forKey: .model)
            effort = try? c.decodeIfPresent(CoreSessionEffortDTO.self, forKey: .effort)
            serviceTier = try? c.decodeIfPresent(SessionServiceTierState.self, forKey: .serviceTier)
            contextUsage = try? c.decodeIfPresent(SessionContextUsage.self, forKey: .contextUsage)
            account = try? c.decodeIfPresent(CoreSessionAccountDTO.self, forKey: .account)
            changes = try? c.decodeIfPresent(CoreSessionChangesDTO.self, forKey: .changes)
            history = try? c.decodeIfPresent(CoreSessionHistoryDTO.self, forKey: .history)
            approvals = try? c.decodeIfPresent([CoreApprovalDTO].self, forKey: .approvals)
            rounds = try? c.decodeIfPresent([CoreRoundDTO].self, forKey: .rounds)
            goal = try? c.decodeIfPresent(GoalState.self, forKey: .goal)
            pendingSwitch = try? c.decodeIfPresent(QueuedHandoff.self, forKey: .pendingSwitch)
            queuedHandoff = try? c.decodeIfPresent(QueuedHandoff.self, forKey: .queuedHandoff)
            nativeAgents = try? c.decodeIfPresent([String: SessionNativeAgentRecord].self, forKey: .nativeAgents)
            collaboration = try? c.decodeIfPresent(SessionCollaborationState.self, forKey: .collaboration)
            collaborationEnabled = try? c.decodeIfPresent(Bool.self, forKey: .collaborationEnabled)
            worktreeApplied = try? c.decodeIfPresent(Bool.self, forKey: .worktreeApplied)
            waitingSince = try? c.decodeIfPresent(String.self, forKey: .waitingSince)
            if c.contains(.hibernated) {
                isHibernated = ((try? c.decodeNil(forKey: .hibernated)) == false)
            } else {
                isHibernated = false
            }
            fault = try? c.decodeIfPresent(SessionFault.self, forKey: .fault)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)

        // Single-session wrapper `{ item: { workItem, stage, session }, actorLabels?: { ... } }`
        if c.contains(.item), let wrapped = try? c.decode(CockpitSession.self, forKey: .item) {
            let outerActorLabels = try? c.decodeIfPresent([String: String].self, forKey: .actorLabels)
            if let outerActorLabels, !outerActorLabels.isEmpty {
                self = wrapped.updating(actorLabels: outerActorLabels)
            } else {
                self = wrapped
            }
            return
        }

        // Nested Mac Core envelope: `{ workItem, stage, session }`
        if let wi = try? c.decodeIfPresent(CoreWorkItemDTO.self, forKey: .workItem) {
            let st = try? c.decodeIfPresent(CoreStageDTO.self, forKey: .stage)
            let se = try? c.decodeIfPresent(CoreSessionDTO.self, forKey: .session)

            let resolvedWorkItemId = wi.id ?? st?.workItemId ?? UUID().uuidString
            workItemId = resolvedWorkItemId
            stageId = se?.stageId ?? st?.id ?? resolvedWorkItemId
            callsign = String(resolvedWorkItemId.prefix(4)).uppercased()
            title = wi.title ?? wi.goal ?? "Untitled Session"
            projectId = wi.projectId ?? ""
            projectName = wi.projectId ?? ""

            let rawState = se?.state ?? st?.status ?? wi.status ?? "idle"
            var resolvedStatus = SessionStatus.fromCoreState(rawState)
            if se?.canAccept == true && resolvedStatus == .idle {
                resolvedStatus = .readyReview
            }
            status = resolvedStatus

            attempts = se?.attempt ?? st?.attempts ?? 1
            agentId = st?.agentId ?? wi.requestedAgents?["develop"] ?? wi.requestedAgents?.values.first ?? "local-claude"
            model = se?.model?.value ?? se?.model?.requested ?? wi.model ?? ""
            modelSource = se?.model?.source
            effort = se?.effort?.value ?? se?.effort?.requested ?? se?.effort?.defaultEffort ?? wi.effort
            effortSupported = se?.effort?.supported ?? []
            serviceTier = se?.serviceTier
            contextUsage = se?.contextUsage
            accountId = se?.account?.id ?? wi.accountId
            account = se?.account?.accountLabel ?? se?.account?.label ?? se?.account?.id ?? wi.accountId
            permissionMode = se?.permissionMode ?? wi.permissionMode ?? .auto
            workspaceMode = se?.workspace?.mode ?? wi.workspaceMode ?? .local
            collaboration = se?.collaboration
            collaborationEnabled = se?.collaboration?.policy.enabled ?? se?.collaborationEnabled ?? false
            worktreeApplied = se?.worktreeApplied ?? false

            // Engine-agnostic structured question routing: strictly based on `!(questions?.isEmpty ?? true)`
            // AND strictly requiring a real non-empty server `id` (never fabricate a random UUID that can be submitted).
            let pendingApprovals = (se?.approvals ?? []).filter { item in
                guard (item.status ?? "").lowercased() == "pending" else { return false }
                guard let rawId = item.id?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
                return !rawId.isEmpty
            }
            if let q = pendingApprovals.first(where: { !($0.questions?.isEmpty ?? true) }),
               let qId = q.id?.trimmingCharacters(in: .whitespacesAndNewlines), !qId.isEmpty {
                pendingQuestion = PendingQuestion(
                    requestId: qId,
                    title: q.summary ?? q.tool,
                    questions: q.questions ?? [],
                    createdAt: q.at
                )
                pendingApproval = nil
            } else if let a = pendingApprovals.first,
                      let aId = a.id?.trimmingCharacters(in: .whitespacesAndNewlines), !aId.isEmpty {
                pendingApproval = PendingApproval(
                    requestId: aId,
                    toolName: a.tool ?? "Tool",
                    command: a.detail,
                    summary: a.summary,
                    createdAt: a.at,
                    safetyHits: a.safetyHits ?? []
                )
                pendingQuestion = nil
            } else {
                pendingApproval = nil
                pendingQuestion = nil
            }

            goal = se?.goal
            queuedHandoff = se?.pendingSwitch ?? se?.queuedHandoff
            nativeAgents = se?.nativeAgents ?? [:]
            if let changes = se?.changes {
                diffSummary = DiffSummary(
                    filesChanged: changes.files ?? 0,
                    insertions: changes.additions ?? 0,
                    deletions: changes.deletions ?? 0
                )
            } else {
                diffSummary = nil
            }
            turns = (se?.rounds ?? []).enumerated().map { idx, round in
                round.toSessionTurn(fallbackIndex: idx + 1)
            }
            hasMoreHistory = se?.history?.hasEarlier ?? false
            updatedAt = wi.updatedAt ?? st?.updatedAt ?? se?.waitingSince ?? wi.createdAt
            isArchivedExplicit = (wi.archived == true) || (wi.archivedAt?.isEmpty == false)
            serverCanAccept = se?.canAccept
            isHibernated = se?.isHibernated ?? false
            fault = se?.fault
            actorLabels = try? c.decodeIfPresent([String: String].self, forKey: .actorLabels)
            return
        }

        // Flat session payload (unit test fixtures, cached snapshots, and `POST /api/v1/work-items` 201 `WorkItemDetail`)
        let flatStages = try? c.decodeIfPresent([CoreStageDTO].self, forKey: .stages)
        let primaryStage = flatStages?.first
        let flatRequestedAgents = try? c.decodeIfPresent([String: String].self, forKey: .requestedAgents)

        let resolvedWorkItemId = c.decodeFirst(String.self, forKeys: [.workItemId, .id]) ?? UUID().uuidString
        workItemId = resolvedWorkItemId
        stageId = c.decodeFirst(String.self, forKeys: [.stageId, .currentStageId]) ?? primaryStage?.id ?? resolvedWorkItemId
        callsign = c.decodeFirst(String.self, forKeys: [.callsign, .shortId]) ?? String(resolvedWorkItemId.prefix(4)).uppercased()
        title = c.decodeFirst(String.self, forKeys: [.title, .name, .summary, .body]) ?? "Untitled Session"
        projectId = c.decodeFirst(String.self, forKeys: [.projectId]) ?? ""
        projectName = c.decodeFirst(String.self, forKeys: [.projectName]) ?? projectId
        if let rawStatus = c.decodeFirst(String.self, forKeys: [.status, .state]) {
            if flatStages != nil && rawStatus.lowercased() == "pending" {
                status = .running
            } else {
                status = SessionStatus.fromCoreState(rawStatus)
            }
        } else {
            status = .idle
        }
        attempts = c.decodeFirst(Int.self, forKeys: [.attempts, .attempt]) ?? primaryStage?.attempts ?? 1
        agentId = c.decodeFirst(String.self, forKeys: [.agentId, .engineId, .agent])
            ?? primaryStage?.agentId
            ?? flatRequestedAgents?["develop"]
            ?? flatRequestedAgents?.values.first
            ?? "local-claude"
        model = c.decodeFirst(String.self, forKeys: [.model, .modelId]) ?? ""
        modelSource = try? c.decodeIfPresent(ModelProtocolSource.self, forKey: .modelSource)
        effort = c.decodeFirst(String.self, forKeys: [.effort, .reasoningEffort])
        effortSupported = (try? c.decodeIfPresent([String].self, forKey: .effortSupported)) ?? []
        serviceTier = try? c.decodeIfPresent(SessionServiceTierState.self, forKey: .serviceTier)
        contextUsage = try? c.decodeIfPresent(SessionContextUsage.self, forKey: .contextUsage)
        accountId = c.decodeFirst(String.self, forKeys: [.accountId])
        account = c.decodeFirst(String.self, forKeys: [.account])
        permissionMode = c.decodeFirst(PermissionMode.self, forKeys: [.permissionMode]) ?? .auto
        workspaceMode = c.decodeFirst(WorkspaceMode.self, forKeys: [.workspaceMode]) ?? .local
        let decodedCollab = c.decodeFirst(SessionCollaborationState.self, forKeys: [.collaboration])
        collaboration = decodedCollab
        collaborationEnabled = decodedCollab?.policy.enabled ?? c.decodeFirst(Bool.self, forKeys: [.collaborationEnabled]) ?? false
        worktreeApplied = c.decodeFirst(Bool.self, forKeys: [.worktreeApplied]) ?? false
        pendingApproval = c.decodeFirst(PendingApproval.self, forKeys: [.pendingApproval])
        pendingQuestion = c.decodeFirst(PendingQuestion.self, forKeys: [.pendingQuestion])
        goal = c.decodeFirst(GoalState.self, forKeys: [.goal, .goalMode])
        queuedHandoff = c.decodeFirst(QueuedHandoff.self, forKeys: [.pendingSwitch, .queuedHandoff])
        nativeAgents = (try? c.decodeIfPresent([String: SessionNativeAgentRecord].self, forKey: .nativeAgents)) ?? [:]
        diffSummary = c.decodeFirst(DiffSummary.self, forKeys: [.diffSummary])
        turns = c.decodeFirst([SessionTurn].self, forKeys: [.turns, .rounds, .history]) ?? []
        hasMoreHistory = c.decodeFirst(Bool.self, forKeys: [.hasMoreHistory]) ?? false
        updatedAt = c.decodeFirst(String.self, forKeys: [.updatedAt])
        let archivedFlag = c.decodeFirst(Bool.self, forKeys: [.isArchivedExplicit, .archived]) ?? false
        let archivedDate = c.decodeFirst(String.self, forKeys: [.archivedAt])
        isArchivedExplicit = archivedFlag || (archivedDate?.isEmpty == false)
        serverCanAccept = c.decodeFirst(Bool.self, forKeys: [.serverCanAccept, .canAccept])
        if let hibFlag = c.decodeFirst(Bool.self, forKeys: [.isHibernated]) {
            isHibernated = hibFlag
        } else if c.contains(.hibernated) {
            isHibernated = ((try? c.decodeNil(forKey: .hibernated)) == false)
        } else {
            isHibernated = false
        }
        fault = try? c.decodeIfPresent(SessionFault.self, forKey: .fault)
        actorLabels = try? c.decodeIfPresent([String: String].self, forKey: .actorLabels)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(workItemId, forKey: .workItemId)
        try c.encode(stageId, forKey: .stageId)
        try c.encode(callsign, forKey: .callsign)
        try c.encode(title, forKey: .title)
        try c.encode(projectId, forKey: .projectId)
        try c.encode(projectName, forKey: .projectName)
        try c.encode(status, forKey: .status)
        try c.encode(attempts, forKey: .attempts)
        try c.encode(agentId, forKey: .agentId)
        try c.encode(model, forKey: .model)
        try c.encodeIfPresent(modelSource, forKey: .modelSource)
        try c.encodeIfPresent(effort, forKey: .effort)
        if !effortSupported.isEmpty {
            try c.encode(effortSupported, forKey: .effortSupported)
        }
        try c.encodeIfPresent(serviceTier, forKey: .serviceTier)
        try c.encodeIfPresent(contextUsage, forKey: .contextUsage)
        try c.encodeIfPresent(accountId, forKey: .accountId)
        try c.encodeIfPresent(account, forKey: .account)
        try c.encode(permissionMode, forKey: .permissionMode)
        try c.encode(workspaceMode, forKey: .workspaceMode)
        try c.encodeIfPresent(collaboration, forKey: .collaboration)
        try c.encode(collaborationEnabled, forKey: .collaborationEnabled)
        try c.encode(worktreeApplied, forKey: .worktreeApplied)
        try c.encodeIfPresent(pendingApproval, forKey: .pendingApproval)
        try c.encodeIfPresent(pendingQuestion, forKey: .pendingQuestion)
        try c.encodeIfPresent(goal, forKey: .goal)
        try c.encodeIfPresent(queuedHandoff, forKey: .pendingSwitch)
        if !nativeAgents.isEmpty {
            try c.encode(nativeAgents, forKey: .nativeAgents)
        }
        try c.encodeIfPresent(diffSummary, forKey: .diffSummary)
        try c.encode(turns, forKey: .turns)
        try c.encode(hasMoreHistory, forKey: .hasMoreHistory)
        try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
        try c.encode(isArchivedExplicit, forKey: .isArchivedExplicit)
        try c.encodeIfPresent(serverCanAccept, forKey: .serverCanAccept)
        try c.encode(isHibernated, forKey: .isHibernated)
        try c.encodeIfPresent(fault, forKey: .fault)
        if let actorLabels, !actorLabels.isEmpty {
            try c.encode(actorLabels, forKey: .actorLabels)
        }
    }
}

public struct CockpitSnapshot: Codable, Equatable, Sendable {
    public let projects: [ProjectSummary]
    public let agents: [AgentDescriptor]
    public let engines: [CockpitEngineStatus]
    public let sessions: [CockpitSession]
    public let latestEventSeq: Int?
    public let actorLabels: [String: String]

    public init(
        projects: [ProjectSummary] = [],
        agents: [AgentDescriptor] = [],
        engines: [CockpitEngineStatus] = [],
        sessions: [CockpitSession] = [],
        latestEventSeq: Int? = nil,
        actorLabels: [String: String] = [:]
    ) {
        self.projects = projects
        self.agents = agents
        self.engines = engines
        self.sessions = sessions
        self.latestEventSeq = latestEventSeq
        self.actorLabels = actorLabels
    }

    /// Returns a copy with updated `sessions` while preserving all snapshot metadata (including `latestEventSeq` & `actorLabels`).
    public func replacingSessions(_ sessions: [CockpitSession]) -> CockpitSnapshot {
        CockpitSnapshot(
            projects: projects,
            agents: agents,
            engines: engines,
            sessions: sessions,
            latestEventSeq: latestEventSeq,
            actorLabels: actorLabels
        )
    }

    enum CodingKeys: String, CodingKey {
        case projects, agents, engines, sessions, items, workItems, latestEventSeq, actorLabels
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        latestEventSeq = try? c.decodeIfPresent(Int.self, forKey: .latestEventSeq)
        actorLabels = (try? c.decodeIfPresent([String: String].self, forKey: .actorLabels)) ?? [:]
        let decodedProjects = c.decodeFirst([ProjectSummary].self, forKeys: [.projects]) ?? []
        projects = decodedProjects

        let decodedEngines = (try? c.decodeIfPresent([CockpitEngineStatus].self, forKey: .engines)) ?? []
        engines = decodedEngines
        let engineStatusById = Dictionary(decodedEngines.map { ($0.engine, $0) }, uniquingKeysWith: { _, latest in latest })

        let rawAgents: [AgentDescriptor]
        if c.contains(.agents) {
            rawAgents = (try? c.decodeIfPresent([AgentDescriptor].self, forKey: .agents)) ?? []
        } else {
            rawAgents = c.decodeFirst([AgentDescriptor].self, forKeys: [.engines]) ?? []
        }

        let enrichedAgents = rawAgents.map { agent -> AgentDescriptor in
            guard let status = engineStatusById[agent.resolvedEngine] else { return agent }
            return agent.enriched(with: status)
        }
        // Preserve Core `sortOrder` when present while keeping original relative order for ties/legacy Cores.
        agents = enrichedAgents.enumerated()
            .sorted { lhs, rhs in
                let lo = lhs.element.sortOrder ?? Int.max
                let ro = rhs.element.sortOrder ?? Int.max
                if lo != ro { return lo < ro }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        let projectNameById = Dictionary(uniqueKeysWithValues: decodedProjects.map { ($0.id, $0.name) })
        let rawSessions = c.decodeFirst([CockpitSession].self, forKeys: [.sessions, .items, .workItems]) ?? []
        sessions = rawSessions
            .map { s in
                guard let resolvedName = projectNameById[s.projectId], resolvedName != s.projectName else {
                    return s
                }
                return s.updating(projectName: resolvedName)
            }
            .sorted { lhs, rhs in
                (lhs.updatedAt ?? "") > (rhs.updatedAt ?? "")
            }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(projects, forKey: .projects)
        try c.encode(agents, forKey: .agents)
        if !engines.isEmpty {
            try c.encode(engines, forKey: .engines)
        }
        try c.encode(sessions, forKey: .sessions)
        try c.encodeIfPresent(latestEventSeq, forKey: .latestEventSeq)
        if !actorLabels.isEmpty {
            try c.encode(actorLabels, forKey: .actorLabels)
        }
    }
}

public struct SessionHistoryResponse: Codable, Equatable, Sendable {
    public let turns: [SessionTurn]
    public let hasMore: Bool

    public init(turns: [SessionTurn], hasMore: Bool) {
        self.turns = turns
        self.hasMore = hasMore
    }

    enum CodingKeys: String, CodingKey {
        case turns, rounds, items, history, hasMore, hasEarlier
    }

    private struct NestedHistoryDTO: Decodable {
        let turns: [SessionTurn]?
        let rounds: [SessionTurn]?
        let hasMore: Bool?
        let hasEarlier: Bool?
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let array = try? single.decode([SessionTurn].self) {
            turns = array
            hasMore = false
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let nested = try? c.decodeIfPresent(NestedHistoryDTO.self, forKey: .history)
        turns = c.decodeFirst([SessionTurn].self, forKeys: [.turns, .rounds, .items])
            ?? nested?.turns
            ?? nested?.rounds
            ?? []
        hasMore = c.decodeFirst(Bool.self, forKeys: [.hasMore, .hasEarlier])
            ?? nested?.hasMore
            ?? nested?.hasEarlier
            ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(turns, forKey: .turns)
        try c.encode(hasMore, forKey: .hasMore)
    }
}

public struct SlashCommandDescriptor: Codable, Equatable, Identifiable, Sendable {
    public let name: String
    public let description: String
    public let argsHint: String?

    public var id: String { name }

    public init(name: String, description: String, argsHint: String? = nil) {
        self.name = Self.normalizeName(name)
        self.description = description
        self.argsHint = argsHint
    }

    enum CodingKeys: String, CodingKey {
        case name, command, slash, cmd, id
        case description, summary, detail, hint, help, label
        case argsHint, argumentHint, args, usage, placeholder
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let raw = try? single.decode(String.self) {
            self.name = Self.normalizeName(raw)
            self.description = ""
            self.argsHint = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawName = c.decodeFirst(String.self, forKeys: [.name, .command, .slash, .cmd, .id]) ?? ""
        self.name = Self.normalizeName(rawName)
        self.description = c.decodeFirst(String.self, forKeys: [.description, .summary, .detail, .hint, .help, .label]) ?? ""
        self.argsHint = c.decodeFirst(String.self, forKeys: [.argsHint, .argumentHint, .args, .usage, .placeholder])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(description, forKey: .description)
        try c.encodeIfPresent(argsHint, forKey: .argsHint)
    }

    public static func normalizeName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("/") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }
}

public struct SlashCatalogResponse: Codable, Equatable, Sendable {
    public let commandsByAgent: [String: [SlashCommandDescriptor]]

    public init(commandsByAgent: [String: [SlashCommandDescriptor]] = [:]) {
        self.commandsByAgent = commandsByAgent
    }

    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int?
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { self.intValue = intValue; self.stringValue = String(intValue) }
    }

    private struct EngineBucketDTO: Decodable {
        let id: String?
        let agentId: String?
        let engine: String?
        let engineId: String?
        let commands: [SlashCommandDescriptor]?
        let slashCommands: [SlashCommandDescriptor]?
        let skills: [SlashCommandDescriptor]?
        let builtin: [SlashCommandDescriptor]?
        let items: [SlashCommandDescriptor]?

        var resolvedKey: String? {
            agentId ?? engine ?? engineId ?? id
        }

        var mergedCommands: [SlashCommandDescriptor] {
            var seen = Set<String>()
            var result: [SlashCommandDescriptor] = []
            for list in [commands, slashCommands, builtin, skills, items] {
                for item in list ?? [] where !item.name.isEmpty {
                    let k = item.name.lowercased()
                    if seen.insert(k).inserted {
                        result.append(item)
                    }
                }
            }
            return result
        }
    }

    private struct FlatCommandDTO: Decodable {
        let descriptor: SlashCommandDescriptor
        let agentId: String?
        let engine: String?
        let engines: [String]?

        enum CodingKeys: String, CodingKey {
            case agentId, engine, engineId, engines
        }

        init(from decoder: Decoder) throws {
            self.descriptor = try SlashCommandDescriptor(from: decoder)
            if let c = try? decoder.container(keyedBy: CodingKeys.self) {
                self.agentId = c.decodeFirst(String.self, forKeys: [.agentId, .engineId])
                self.engine = c.decodeFirst(String.self, forKeys: [.engine])
                self.engines = c.decodeFirst([String].self, forKeys: [.engines])
            } else {
                self.agentId = nil
                self.engine = nil
                self.engines = nil
            }
        }
    }

    private enum TopKeys: String, CodingKey {
        case commandsByAgent, commandsByEngine, byAgent, byEngine, engines, agents, catalog, commands, items, data
    }

    public init(from decoder: Decoder) throws {
        // Shape A: Top-level flat array `[SlashCommand]`
        if let single = try? decoder.singleValueContainer(),
           let flat = try? single.decode([FlatCommandDTO].self) {
            self.commandsByAgent = Self.bucketFlatCommands(flat)
            return
        }

        let keyed = try decoder.container(keyedBy: TopKeys.self)
        var map: [String: [SlashCommandDescriptor]] = [:]

        // Shape B: Wrapped dict/array under known envelope keys
        for key in [TopKeys.commandsByAgent, .commandsByEngine, .byAgent, .byEngine, .engines, .agents, .catalog, .commands, .items, .data] {
            guard keyed.contains(key) else { continue }
            if let directDict = try? keyed.decode([String: [SlashCommandDescriptor]].self, forKey: key) {
                Self.merge(directDict, into: &map)
            } else if let bucketDict = try? keyed.decode([String: EngineBucketDTO].self, forKey: key) {
                for (dictKey, bucket) in bucketDict {
                    Self.append(bucket.mergedCommands, forKey: dictKey, into: &map)
                }
            } else if let nestedCatalog = try? keyed.decode(SlashCatalogResponse.self, forKey: key),
                      !nestedCatalog.commandsByAgent.isEmpty {
                Self.merge(nestedCatalog.commandsByAgent, into: &map)
            } else if let bucketArray = try? keyed.decode([EngineBucketDTO].self, forKey: key),
                      bucketArray.contains(where: { $0.resolvedKey != nil && !$0.mergedCommands.isEmpty }) {
                for bucket in bucketArray {
                    if let k = bucket.resolvedKey {
                        Self.append(bucket.mergedCommands, forKey: k, into: &map)
                    }
                }
            } else if let flatArray = try? keyed.decode([FlatCommandDTO].self, forKey: key) {
                Self.merge(Self.bucketFlatCommands(flatArray), into: &map)
            }
        }

        // Shape C: Top-level map directly `{ "agy": [...], "claude": { "commands": [...] } }`
        if map.isEmpty, let dynamic = try? decoder.container(keyedBy: DynamicKey.self) {
            for key in dynamic.allKeys {
                if let list = try? dynamic.decode([SlashCommandDescriptor].self, forKey: key) {
                    Self.append(list, forKey: key.stringValue, into: &map)
                } else if let bucket = try? dynamic.decode(EngineBucketDTO.self, forKey: key) {
                    Self.append(bucket.mergedCommands, forKey: key.stringValue, into: &map)
                }
            }
        }

        self.commandsByAgent = map
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: TopKeys.self)
        try c.encode(commandsByAgent, forKey: .commandsByAgent)
    }

    /// Resolves slash commands for a session's `agentId` and optional `engine` (e.g. `"local-dsh"` / `"dsh"` / `"custom:corp"`, plus global `"*"` commands).
    public func commands(forAgentId agentId: String, engine: String? = nil) -> [SlashCommandDescriptor] {
        let lowerId = agentId.lowercased()
        let stripped = lowerId.hasPrefix("local-") ? String(lowerId.dropFirst("local-".count)) : lowerId

        var candidateKeys: [String] = [lowerId, stripped]
        if let engine, !engine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lowerEngine = engine.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            candidateKeys.append(lowerEngine)
            candidateKeys.append("local-\(lowerEngine)")
        }
        if stripped == "claude" || stripped == "claude-code" || lowerId == "local-claude" {
            candidateKeys.append(contentsOf: ["claude", "claude-code", "local-claude"])
        } else if stripped == "codex" || stripped == "openai-codex" || lowerId == "local-codex" {
            candidateKeys.append(contentsOf: ["codex", "openai-codex", "local-codex"])
        } else if stripped == "agy" || stripped == "antigravity" || lowerId == "local-agy" {
            candidateKeys.append(contentsOf: ["agy", "antigravity", "local-agy"])
        }
        candidateKeys.append(contentsOf: ["*", "all", "default", "common", "global"])

        let normalizedMap = Dictionary(
            commandsByAgent.map { ($0.key.lowercased(), $0.value) },
            uniquingKeysWith: { lhs, rhs in lhs + rhs }
        )

        var seen = Set<String>()
        var result: [SlashCommandDescriptor] = []
        for key in candidateKeys {
            for cmd in normalizedMap[key] ?? [] where !cmd.name.isEmpty {
                if seen.insert(cmd.name.lowercased()).inserted {
                    result.append(cmd)
                }
            }
        }
        return result
    }

    /// Engine-appropriate built-in fallback commands when server catalog is empty or unavailable.
    public static func fallbackCommands(forAgentId agentId: String, engine: String? = nil) -> [SlashCommandDescriptor] {
        let lower = (engine ?? agentId).lowercased()
        if lower == "claude-code" || lower == "claude" || lower == "local-claude" {
            return [
                SlashCommandDescriptor(name: "compact", description: armilText("压缩当前上下文，释放对话窗口", "Compact context to free window space")),
                SlashCommandDescriptor(name: "plan", description: armilText("先制定分步计划再执行", "Create a step-by-step plan first")),
                SlashCommandDescriptor(name: "review", description: armilText("审查当前代码改动与风险", "Review current code changes & risks")),
                SlashCommandDescriptor(name: "clear", description: armilText("清空当前会话上下文", "Clear current session context")),
                SlashCommandDescriptor(name: "cost", description: armilText("查看当前会话 Token 与费用统计", "Show token & cost summary")),
            ]
        }
        if lower == "codex" || lower == "local-codex" {
            return [
                SlashCommandDescriptor(name: "compact", description: armilText("压缩当前上下文，释放对话窗口", "Compact context to free window space")),
                SlashCommandDescriptor(name: "plan", description: armilText("先规划方案再实施修改", "Plan approach before editing")),
                SlashCommandDescriptor(name: "review", description: armilText("审查当前工作区代码改动", "Review workspace diff")),
                SlashCommandDescriptor(name: "status", description: armilText("查看当前会话与环境状态", "Show session & environment status")),
            ]
        }
        if lower == "agy" || lower == "antigravity" || lower == "local-agy" {
            return [
                SlashCommandDescriptor(name: "plan", description: armilText("复杂任务先做分步规划再执行", "Step-by-step planning before execution")),
                SlashCommandDescriptor(name: "compact", description: armilText("压缩并总结上下文以释放空间", "Summarize context to free window space")),
                SlashCommandDescriptor(name: "goal", description: armilText("进入目标模式持续推进直到达成", "Run in Goal Mode until objective is met")),
                SlashCommandDescriptor(name: "grill-me", description: armilText("通过交互提问把方案细节对齐", "Stress-test design choices interactively")),
                SlashCommandDescriptor(name: "boost", description: armilText("深度思考、多视角规划与严格验证", "Deep planning, multi-perspective review & verification")),
                SlashCommandDescriptor(name: "learn", description: armilText("把当前约定沉淀为长期规则", "Persist current workflow as a long-term rule")),
            ]
        }
        return [
            SlashCommandDescriptor(name: "compact", description: armilText("压缩当前上下文，释放对话窗口", "Compact context to free window space")),
            SlashCommandDescriptor(name: "plan", description: armilText("先制定分步计划再执行", "Plan approach before editing")),
            SlashCommandDescriptor(name: "review", description: armilText("审查当前工作区改动", "Review workspace diff")),
            SlashCommandDescriptor(name: "status", description: armilText("查看当前会话状态", "Show session status")),
        ]
    }

    private static func bucketFlatCommands(_ flat: [FlatCommandDTO]) -> [String: [SlashCommandDescriptor]] {
        var map: [String: [SlashCommandDescriptor]] = [:]
        for item in flat where !item.descriptor.name.isEmpty {
            if let engines = item.engines, !engines.isEmpty {
                for eng in engines {
                    append([item.descriptor], forKey: eng, into: &map)
                }
            } else if let key = item.agentId ?? item.engine, !key.isEmpty {
                append([item.descriptor], forKey: key, into: &map)
            } else {
                append([item.descriptor], forKey: "*", into: &map)
            }
        }
        return map
    }

    private static func merge(_ source: [String: [SlashCommandDescriptor]], into target: inout [String: [SlashCommandDescriptor]]) {
        for (key, list) in source {
            append(list, forKey: key, into: &target)
        }
    }

    private static func append(_ list: [SlashCommandDescriptor], forKey key: String, into target: inout [String: [SlashCommandDescriptor]]) {
        let valid = list.filter { !$0.name.isEmpty }
        guard !valid.isEmpty else { return }
        var existing = target[key] ?? []
        var seen = Set(existing.map { $0.name.lowercased() })
        for cmd in valid where seen.insert(cmd.name.lowercased()).inserted {
            existing.append(cmd)
        }
        target[key] = existing
    }
}

// MARK: - Mutations, Diffs, Attachments, Host & Push

public struct CreateWorkItemRequest: Codable, Equatable, Sendable {
    public let template: String
    public let projectId: String
    public let title: String
    public let goal: String
    public let workspaceMode: WorkspaceMode
    public let agents: [String: String]
    public let model: String?
    public let effort: String?
    public let serviceTier: String?
    public let permissionMode: PermissionMode
    public let goalMode: GoalModeCreatePayload?

    /// Back-compat alias returning the full prompt (`goal`).
    public var body: String { goal }

    public init(
        projectId: String,
        workspaceMode: WorkspaceMode,
        developAgentId: String,
        model: String? = nil,
        effort: String? = nil,
        serviceTier: String? = nil,
        permissionMode: PermissionMode = .auto,
        goalMode: GoalModeCreatePayload? = nil,
        body: String,
        title: String? = nil
    ) {
        let trimmedGoal = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicitTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let derivedTitle: String
        if let explicitTitle, !explicitTitle.isEmpty {
            derivedTitle = String(explicitTitle.prefix(80))
        } else {
            let firstNonEmptyLine = trimmedGoal
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty }) ?? trimmedGoal
            derivedTitle = String(firstNonEmptyLine.prefix(80))
        }

        self.template = "session"
        self.projectId = projectId
        self.title = derivedTitle
        self.goal = trimmedGoal
        self.workspaceMode = workspaceMode
        self.agents = ["develop": developAgentId]
        self.model = Self.normalizedOptionalWireOption(model)
        self.effort = Self.normalizedOptionalWireOption(effort)
        self.serviceTier = Self.normalizedOptionalWireOption(serviceTier)
        self.permissionMode = permissionMode
        self.goalMode = goalMode
    }

    private static func normalizedOptionalWireOption(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.lowercased() != "default" else {
            return nil
        }
        return trimmed
    }
}

public struct GoalModeCreatePayload: Codable, Equatable, Sendable {
    public let enabled: Bool
    public let objective: String
    public let tokenBudget: Int?

    public init(enabled: Bool = true, objective: String, tokenBudget: Int? = nil) {
        self.enabled = enabled
        self.objective = objective
        self.tokenBudget = tokenBudget
    }
}

public struct AttachmentUploadResponse: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let sizeBytes: Int?
    public let mimeType: String?

    public var isImage: Bool {
        if let mime = mimeType?.lowercased(), mime.hasPrefix("image/") {
            return true
        }
        let ext = (name as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif"].contains(ext)
    }

    public init(id: String, name: String, sizeBytes: Int? = nil, mimeType: String? = nil) {
        self.id = id
        self.name = name
        self.sizeBytes = sizeBytes
        self.mimeType = mimeType
    }

    enum CodingKeys: String, CodingKey {
        case id, attachmentId, name, fileName, originalName, filename, sizeBytes, size, mimeType, contentType
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let resolvedId = c.decodeFirst(String.self, forKeys: [.id, .attachmentId]) ?? UUID().uuidString
        id = resolvedId
        name = c.decodeFirst(String.self, forKeys: [.name, .fileName, .originalName, .filename]) ?? resolvedId
        sizeBytes = c.decodeFirst(Int.self, forKeys: [.sizeBytes, .size])
        mimeType = c.decodeFirst(String.self, forKeys: [.mimeType, .contentType])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(sizeBytes, forKey: .sizeBytes)
        try c.encodeIfPresent(mimeType, forKey: .mimeType)
    }
}

public struct DiffFileEntry: Codable, Equatable, Identifiable, Sendable {
    public let path: String
    public let status: String // "modified", "added", "deleted", "renamed"
    public let insertions: Int
    public let deletions: Int
    public let hunks: [DiffHunk]

    public var id: String { path }

    public init(path: String, status: String = "modified", insertions: Int = 0, deletions: Int = 0, hunks: [DiffHunk] = []) {
        self.path = path
        self.status = UnifiedDiffParser.normalizeFileStatus(status)
        self.insertions = insertions
        self.deletions = deletions
        self.hunks = hunks
    }

    enum CodingKeys: String, CodingKey {
        case path, filePath, file, newPath, name
        case status, changeType, kind
        case insertions, additions, added
        case deletions, removed
        case hunks, patch, diff, unifiedDiff
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = c.decodeFirst(String.self, forKeys: [.path, .filePath, .file, .newPath, .name]) ?? "unknown"
        status = UnifiedDiffParser.normalizeFileStatus(c.decodeFirst(String.self, forKeys: [.status, .changeType, .kind]))

        let decodedHunks = c.decodeFirst([DiffHunk].self, forKeys: [.hunks]) ?? []
        let rawPatch = c.decodeFirst(String.self, forKeys: [.patch, .diff, .unifiedDiff])

        let resolvedHunks: [DiffHunk]
        let parsedCounts: (insertions: Int, deletions: Int)
        if !decodedHunks.isEmpty {
            resolvedHunks = decodedHunks
            parsedCounts = (0, 0)
        } else if let rawPatch, !rawPatch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = UnifiedDiffParser.parseSingleFileHunks(rawPatch)
            resolvedHunks = parsed.hunks
            parsedCounts = (parsed.insertions, parsed.deletions)
        } else {
            resolvedHunks = []
            parsedCounts = (0, 0)
        }

        hunks = resolvedHunks
        insertions = c.decodeFirst(Int.self, forKeys: [.insertions, .additions, .added]) ?? parsedCounts.insertions
        deletions = c.decodeFirst(Int.self, forKeys: [.deletions, .removed]) ?? parsedCounts.deletions
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(path, forKey: .path)
        try c.encode(status, forKey: .status)
        try c.encode(insertions, forKey: .insertions)
        try c.encode(deletions, forKey: .deletions)
        try c.encode(hunks, forKey: .hunks)
    }
}

public struct DiffHunk: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let header: String
    public let lines: [DiffLine]

    public init(id: String = UUID().uuidString, header: String, lines: [DiffLine]) {
        self.id = id
        self.header = header
        self.lines = lines
    }

    enum CodingKeys: String, CodingKey {
        case id, header, lines
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        header = (try? c.decodeIfPresent(String.self, forKey: .header)) ?? "@@"
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? header
        lines = (try? c.decodeIfPresent([DiffLine].self, forKey: .lines)) ?? []
    }
}

public struct DiffLine: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable {
        case context
        case addition
        case deletion

        public init(from decoder: Decoder) throws {
            let raw = ((try? decoder.singleValueContainer().decode(String.self)) ?? "context").lowercased()
            switch raw {
            case "addition", "add", "added", "insert", "insertion", "+":
                self = .addition
            case "deletion", "del", "delete", "deleted", "remove", "removed", "-":
                self = .deletion
            default:
                self = .context
            }
        }
    }

    public let id: String
    public let kind: Kind
    public let oldLineNumber: Int?
    public let newLineNumber: Int?
    public let content: String

    public init(
        id: String = UUID().uuidString,
        kind: Kind,
        oldLineNumber: Int? = nil,
        newLineNumber: Int? = nil,
        content: String
    ) {
        self.id = id
        self.kind = kind
        self.oldLineNumber = oldLineNumber
        self.newLineNumber = newLineNumber
        self.content = content
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, type, oldLineNumber, oldLine, newLineNumber, newLine, content, text
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.decodeFirst(Kind.self, forKeys: [.kind, .type]) ?? .context
        oldLineNumber = c.decodeFirst(Int.self, forKeys: [.oldLineNumber, .oldLine])
        newLineNumber = c.decodeFirst(Int.self, forKeys: [.newLineNumber, .newLine])
        content = c.decodeFirst(String.self, forKeys: [.content, .text]) ?? ""
        id = c.decodeFirst(String.self, forKeys: [.id]) ?? "\(kind.rawValue)-\(oldLineNumber ?? -1)-\(newLineNumber ?? -1)-\(content.hashValue)"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(oldLineNumber, forKey: .oldLineNumber)
        try c.encodeIfPresent(newLineNumber, forKey: .newLineNumber)
        try c.encode(content, forKey: .content)
    }
}

public struct RoundDiffEntry: Codable, Equatable, Identifiable, Sendable {
    public let round: Int
    public let label: String?
    public let files: [DiffFileEntry]

    public var id: Int { round }

    public init(round: Int, label: String? = nil, files: [DiffFileEntry]) {
        self.round = round
        self.label = label
        self.files = files
    }

    enum CodingKeys: String, CodingKey {
        case round, number, index, label, title, files, changedFiles, patch, diff, unifiedDiff
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        round = c.decodeFirst(Int.self, forKeys: [.round, .number, .index]) ?? 1
        label = c.decodeFirst(String.self, forKeys: [.label, .title])
        let decodedFiles = c.decodeFirst([DiffFileEntry].self, forKeys: [.files, .changedFiles]) ?? []
        let rawDiff = c.decodeFirst(String.self, forKeys: [.patch, .diff, .unifiedDiff])
        files = StageDiffsResponse.resolveFiles(decodedFiles: decodedFiles, rawDiff: rawDiff)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(round, forKey: .round)
        try c.encodeIfPresent(label, forKey: .label)
        try c.encode(files, forKey: .files)
    }
}

public struct StageDiffsResponse: Codable, Equatable, Sendable {
    public let scopeLabel: String?
    public let files: [DiffFileEntry]
    public let rounds: [RoundDiffEntry]

    public init(scopeLabel: String? = nil, files: [DiffFileEntry] = [], rounds: [RoundDiffEntry] = []) {
        self.scopeLabel = scopeLabel
        self.files = files
        self.rounds = rounds
    }

    enum CodingKeys: String, CodingKey {
        case scopeLabel, scope, files, changedFiles, entries, patch, diff, unifiedDiff, rawDiff, cumulative, rounds, perRound
    }

    private struct CumulativeDTO: Decodable {
        let files: [DiffFileEntry]?
        let changedFiles: [DiffFileEntry]?
        let patch: String?
        let diff: String?
        let unifiedDiff: String?
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let rawText = try? single.decode(String.self) {
            scopeLabel = nil
            files = UnifiedDiffParser.parseMultiFileDiff(rawText)
            rounds = []
            return
        }

        let c = try decoder.container(keyedBy: CodingKeys.self)
        scopeLabel = c.decodeFirst(String.self, forKeys: [.scopeLabel, .scope])
        rounds = c.decodeFirst([RoundDiffEntry].self, forKeys: [.rounds, .perRound]) ?? []

        let topFiles = c.decodeFirst([DiffFileEntry].self, forKeys: [.files, .changedFiles, .entries]) ?? []
        let topPatch = c.decodeFirst(String.self, forKeys: [.patch, .diff, .unifiedDiff, .rawDiff])

        if !topFiles.isEmpty || topPatch != nil {
            files = Self.resolveFiles(decodedFiles: topFiles, rawDiff: topPatch)
        } else if let cum = try? c.decodeIfPresent(CumulativeDTO.self, forKey: .cumulative) {
            let cumFiles = cum.files ?? cum.changedFiles ?? []
            let cumPatch = cum.patch ?? cum.diff ?? cum.unifiedDiff
            files = Self.resolveFiles(decodedFiles: cumFiles, rawDiff: cumPatch)
        } else if let latestRound = rounds.last {
            files = latestRound.files
        } else {
            files = []
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(scopeLabel, forKey: .scopeLabel)
        try c.encode(files, forKey: .files)
        try c.encode(rounds, forKey: .rounds)
    }

    static func resolveFiles(decodedFiles: [DiffFileEntry], rawDiff: String?) -> [DiffFileEntry] {
        guard let rawDiff, !rawDiff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return decodedFiles
        }
        let parsed = UnifiedDiffParser.parseMultiFileDiff(rawDiff)
        if decodedFiles.isEmpty {
            return parsed
        }
        // Merge parsed hunks into metadata-only file entries if any file had empty hunks
        let parsedByPath = Dictionary(uniqueKeysWithValues: parsed.map { ($0.path, $0) })
        return decodedFiles.map { entry in
            if !entry.hunks.isEmpty { return entry }
            guard let matched = parsedByPath[entry.path] else { return entry }
            return DiffFileEntry(
                path: entry.path,
                status: entry.status,
                insertions: entry.insertions > 0 ? entry.insertions : matched.insertions,
                deletions: entry.deletions > 0 ? entry.deletions : matched.deletions,
                hunks: matched.hunks
            )
        }
    }
}

public struct WorktreeApplyReceipt: Codable, Equatable, Sendable {
    public let applied: Bool
    public let message: String?
    public let filesApplied: Int?

    public init(applied: Bool, message: String? = nil, filesApplied: Int? = nil) {
        self.applied = applied
        self.message = message
        self.filesApplied = filesApplied
    }

    enum CodingKeys: String, CodingKey {
        case applied, ok, message, filesApplied
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        applied = c.decodeFirst(Bool.self, forKeys: [.applied, .ok]) ?? true
        message = c.decodeFirst(String.self, forKeys: [.message])
        filesApplied = c.decodeFirst(Int.self, forKeys: [.filesApplied])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(applied, forKey: .applied)
        try c.encodeIfPresent(message, forKey: .message)
        try c.encodeIfPresent(filesApplied, forKey: .filesApplied)
    }
}

public struct HostKeepAwakeStatus: Codable, Equatable, Sendable {
    public let supported: Bool
    public let enabled: Bool
    public let active: Bool
    public let acPower: Bool

    public init(supported: Bool, enabled: Bool, active: Bool, acPower: Bool) {
        self.supported = supported
        self.enabled = enabled
        self.active = active
        self.acPower = acPower
    }

    enum CodingKeys: String, CodingKey {
        case supported, enabled, active, running, acPower, onAcPower, onAC
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        supported = c.decodeFirst(Bool.self, forKeys: [.supported]) ?? true
        enabled = c.decodeFirst(Bool.self, forKeys: [.enabled]) ?? false
        active = c.decodeFirst(Bool.self, forKeys: [.active, .running]) ?? enabled
        acPower = c.decodeFirst(Bool.self, forKeys: [.acPower, .onAcPower, .onAC]) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(supported, forKey: .supported)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(active, forKey: .active)
        try c.encode(acPower, forKey: .acPower)
    }
}

public struct PushRelaySettings: Codable, Equatable, Sendable {
    public let provider: String
    public let enabled: Bool
    public let redacted: Bool
    public let suppressWhenDesktopActiveSeconds: Int
    public let maskedTarget: String?
    public let includeHostName: Bool

    public init(
        provider: String = "ntfy",
        enabled: Bool = false,
        redacted: Bool = true,
        suppressWhenDesktopActiveSeconds: Int = 60,
        maskedTarget: String? = nil,
        includeHostName: Bool = false
    ) {
        self.provider = provider
        self.enabled = enabled
        self.redacted = redacted
        self.suppressWhenDesktopActiveSeconds = suppressWhenDesktopActiveSeconds
        self.maskedTarget = maskedTarget
        self.includeHostName = includeHostName
    }

    enum CodingKeys: String, CodingKey {
        case provider, kind, enabled, redacted, redact, suppressWhenDesktopActiveSeconds, suppressSeconds, maskedTarget, target, includeHostName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = c.decodeFirst(String.self, forKeys: [.provider, .kind]) ?? "none"
        enabled = c.decodeFirst(Bool.self, forKeys: [.enabled]) ?? false
        redacted = c.decodeFirst(Bool.self, forKeys: [.redacted, .redact]) ?? true
        suppressWhenDesktopActiveSeconds = c.decodeFirst(Int.self, forKeys: [.suppressWhenDesktopActiveSeconds, .suppressSeconds]) ?? 60
        maskedTarget = c.decodeFirst(String.self, forKeys: [.maskedTarget, .target])
        includeHostName = c.decodeFirst(Bool.self, forKeys: [.includeHostName]) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(provider, forKey: .provider)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(redacted, forKey: .redacted)
        try c.encode(suppressWhenDesktopActiveSeconds, forKey: .suppressWhenDesktopActiveSeconds)
        try c.encodeIfPresent(maskedTarget, forKey: .maskedTarget)
        if includeHostName {
            try c.encode(includeHostName, forKey: .includeHostName)
        }
    }
}

public struct PushRelayPatchRequest: Codable, Equatable, Sendable {
    public let enabled: Bool?
    public let redacted: Bool?
    public let confirmFullPreview: Bool?
    public let suppressWhenDesktopActiveSeconds: Int?
    public let includeHostName: Bool?

    public init(
        enabled: Bool? = nil,
        redacted: Bool? = nil,
        confirmFullPreview: Bool? = nil,
        suppressWhenDesktopActiveSeconds: Int? = nil,
        includeHostName: Bool? = nil
    ) {
        self.enabled = enabled
        self.redacted = redacted
        self.confirmFullPreview = confirmFullPreview
        self.suppressWhenDesktopActiveSeconds = suppressWhenDesktopActiveSeconds
        self.includeHostName = includeHostName
    }

    /// Strips `includeHostName` when talking to legacy Cores (`capabilities.multiHost != true`)
    /// so `.strict()` schema validation on legacy Cores never rejects the request with HTTP 400.
    public func sanitized(supportsMultiHost: Bool) -> PushRelayPatchRequest {
        guard !supportsMultiHost, includeHostName != nil else { return self }
        return PushRelayPatchRequest(
            enabled: enabled,
            redacted: redacted,
            confirmFullPreview: confirmFullPreview,
            suppressWhenDesktopActiveSeconds: suppressWhenDesktopActiveSeconds,
            includeHostName: nil
        )
    }
}

// MARK: - SSE Event

public struct SSEEvent: Equatable, Sendable {
    public let id: String?
    public let event: String
    public let data: String
    public let hasExplicitId: Bool

    public init(id: String?, event: String, data: String, hasExplicitId: Bool = true) {
        self.id = id
        self.event = event
        self.data = data
        self.hasExplicitId = hasExplicitId
    }
}

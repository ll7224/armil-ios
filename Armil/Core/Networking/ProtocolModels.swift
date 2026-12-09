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

    public init(mobilePairing: Bool = true, keepAwake: Bool = true, pushRelay: Bool = true) {
        self.mobilePairing = mobilePairing
        self.keepAwake = keepAwake
        self.pushRelay = pushRelay
    }
}

public struct HealthResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let protocolVersion: Int
    public let capabilities: HealthCapabilities?

    public init(ok: Bool, protocolVersion: Int, capabilities: HealthCapabilities? = nil) {
        self.ok = ok
        self.protocolVersion = protocolVersion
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
    public let actor: String
    public let token: String
    public let protocolVersion: Int

    public init(deviceId: String, deviceName: String, actor: String, token: String, protocolVersion: Int) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.actor = actor
        self.token = token
        self.protocolVersion = protocolVersion
    }
}

public struct WhoAmIResponse: Codable, Equatable, Sendable {
    public let kind: String
    public let actor: String
    public let deviceId: String
    public let deviceName: String
    public let hostName: String
    public let protocolVersion: Int

    public init(
        kind: String = "device",
        actor: String,
        deviceId: String,
        deviceName: String,
        hostName: String,
        protocolVersion: Int = 1
    ) {
        self.kind = kind
        self.actor = actor
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.hostName = hostName
        self.protocolVersion = protocolVersion
    }

    enum CodingKeys: String, CodingKey {
        case kind, actor, deviceId, deviceName, hostName, protocolVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "device"
        deviceId = try c.decodeIfPresent(String.self, forKey: .deviceId) ?? ""
        actor = try c.decodeIfPresent(String.self, forKey: .actor) ?? (deviceId.isEmpty ? "mobile:device" : "mobile:\(deviceId)")
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? "iPhone"
        hostName = try c.decodeIfPresent(String.self, forKey: .hostName) ?? "Mac"
        protocolVersion = try c.decodeIfPresent(Int.self, forKey: .protocolVersion) ?? 1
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

public enum EngineKind: String, Codable, CaseIterable, Equatable, Sendable {
    case localClaude = "local-claude"
    case localCodex = "local-codex"
    case localAgy = "local-agy"

    public var displayName: String {
        switch self {
        case .localClaude: return "Claude"
        case .localCodex: return "Codex"
        case .localAgy: return "Antigravity"
        }
    }
}

public struct ProjectSummary: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let path: String?
    public let isGitRepo: Bool

    public init(id: String, name: String, path: String? = nil, isGitRepo: Bool = true) {
        self.id = id
        self.name = name
        self.path = path
        self.isGitRepo = isGitRepo
    }

    enum CodingKeys: String, CodingKey {
        case id, projectId, name, title, path, rootPath, repoPath, gitRoot, workspaceDir, cwd, isGitRepo, isGit, gitRepo
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedId = c.decodeFirst(String.self, forKeys: [.id, .projectId, .name]) ?? UUID().uuidString
        id = decodedId
        name = c.decodeFirst(String.self, forKeys: [.name, .title]) ?? decodedId
        path = c.decodeFirst(String.self, forKeys: [.path, .gitRoot, .workspaceDir, .rootPath, .repoPath, .cwd])
        isGitRepo = c.decodeFirst(Bool.self, forKeys: [.isGitRepo, .isGit, .gitRepo]) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(path, forKey: .path)
        try c.encode(isGitRepo, forKey: .isGitRepo)
    }
}

public struct ModelDescriptor: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let supportedEfforts: [String]
    public let defaultEffort: String?

    public init(id: String, label: String, supportedEfforts: [String] = [], defaultEffort: String? = nil) {
        self.id = id
        self.label = label
        self.supportedEfforts = supportedEfforts
        self.defaultEffort = defaultEffort
    }

    enum CodingKeys: String, CodingKey {
        case id, value, model, modelId, slug, name, label, displayName, title
        case supportedEfforts, efforts, reasoningEfforts, effortOptions
        case defaultEffort, defaultReasoningEffort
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
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encode(supportedEfforts, forKey: .supportedEfforts)
        try c.encodeIfPresent(defaultEffort, forKey: .defaultEffort)
    }
}

public struct AgentDescriptor: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let models: [ModelDescriptor]
    public let accounts: [String]
    /// Allowed project IDs from Mac Core `agents[].projectIds`. `nil` means unrestricted.
    public let projectIds: [String]?

    public init(
        id: String,
        name: String,
        models: [ModelDescriptor] = [],
        accounts: [String] = [],
        projectIds: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.models = models
        self.accounts = accounts
        self.projectIds = projectIds
    }

    /// Returns true if this agent is admitted for `projectId` (or if `projectIds` is unrestricted).
    public func supports(projectId: String) -> Bool {
        guard !projectId.isEmpty else { return true }
        guard let projectIds else { return true }
        return projectIds.contains(projectId)
    }

    enum CodingKeys: String, CodingKey {
        case id, agentId, engineId, key, name, label, displayName, title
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

    public var id: String { requestId }

    public init(
        requestId: String,
        toolName: String,
        command: String? = nil,
        summary: String? = nil,
        riskLevel: String? = nil,
        createdAt: String? = nil
    ) {
        self.requestId = requestId
        self.toolName = toolName
        self.command = command
        self.summary = summary
        self.riskLevel = riskLevel
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case requestId, id, toolName, tool, name, command, summary, message, riskLevel, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestId = c.decodeFirst(String.self, forKeys: [.requestId, .id]) ?? UUID().uuidString
        toolName = c.decodeFirst(String.self, forKeys: [.toolName, .tool, .name]) ?? "Tool"
        command = c.decodeFirst(String.self, forKeys: [.command])
        summary = c.decodeFirst(String.self, forKeys: [.summary, .message])
        riskLevel = c.decodeFirst(String.self, forKeys: [.riskLevel])
        createdAt = c.decodeFirst(String.self, forKeys: [.createdAt])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(requestId, forKey: .requestId)
        try c.encode(toolName, forKey: .toolName)
        try c.encodeIfPresent(command, forKey: .command)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encodeIfPresent(riskLevel, forKey: .riskLevel)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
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
    public let prompt: String
    public let options: [StructuredQuestionOption]
    public let allowCustomText: Bool

    public init(
        id: String,
        prompt: String,
        options: [StructuredQuestionOption] = [],
        allowCustomText: Bool = true
    ) {
        self.id = id
        self.prompt = prompt
        self.options = options
        self.allowCustomText = allowCustomText
    }

    enum CodingKeys: String, CodingKey {
        case id, prompt, question, text, header, options, allowCustomText
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let text = c.decodeFirst(String.self, forKeys: [.prompt, .question, .text, .header]) ?? ""
        prompt = text
        id = c.decodeFirst(String.self, forKeys: [.id]) ?? text
        options = c.decodeFirst([StructuredQuestionOption].self, forKeys: [.options]) ?? []
        allowCustomText = c.decodeFirst(Bool.self, forKeys: [.allowCustomText]) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(prompt, forKey: .prompt)
        try c.encode(options, forKey: .options)
        try c.encode(allowCustomText, forKey: .allowCustomText)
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
        requestId = c.decodeFirst(String.self, forKeys: [.requestId, .id]) ?? UUID().uuidString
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
    public let objective: String?
    public let startedAt: String?
    public let elapsedSeconds: Int
    public let tokenBudget: Int?
    public let tokensUsed: Int?

    public init(
        active: Bool = false,
        paused: Bool = false,
        objective: String? = nil,
        startedAt: String? = nil,
        elapsedSeconds: Int = 0,
        tokenBudget: Int? = nil,
        tokensUsed: Int? = nil
    ) {
        self.active = active
        self.paused = paused
        self.objective = objective
        self.startedAt = startedAt
        self.elapsedSeconds = elapsedSeconds
        self.tokenBudget = tokenBudget
        self.tokensUsed = tokensUsed
    }

    enum CodingKeys: String, CodingKey {
        case active, paused, objective, startedAt, elapsedSeconds, tokenBudget, tokensUsed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? false
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        objective = try c.decodeIfPresent(String.self, forKey: .objective)
        startedAt = try c.decodeIfPresent(String.self, forKey: .startedAt)
        elapsedSeconds = try c.decodeIfPresent(Int.self, forKey: .elapsedSeconds) ?? 0
        tokenBudget = try c.decodeIfPresent(Int.self, forKey: .tokenBudget)
        tokensUsed = try c.decodeIfPresent(Int.self, forKey: .tokensUsed)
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
}

/// Represents a child delegation task in `item.session.collaboration.delegations[]`.
public struct CollaborationDelegation: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let childStageId: String?
    public let attempt: Int?
    public let agentId: String?
    public let model: String?
    public let role: String?
    public let title: String
    public let status: String
    public let summary: String?
    public let createdAt: String?
    public let updatedAt: String?

    public var isActive: Bool {
        switch status.lowercased() {
        case "running", "queued", "pending", "starting", "in_progress", "active", "waiting_approval", "waiting_question":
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
        case "completed", "done", "succeeded", "accepted", "review", "ready_review": return armilText("已完成", "Done")
        case "failed", "error": return armilText("失败", "Failed")
        case "cancelled", "canceled", "aborted", "stopped", "interrupted": return armilText("已取消", "Cancelled")
        default: return status
        }
    }

    public init(
        id: String,
        childStageId: String? = nil,
        attempt: Int? = nil,
        agentId: String? = nil,
        model: String? = nil,
        role: String? = nil,
        title: String,
        status: String = "running",
        summary: String? = nil,
        createdAt: String? = nil,
        updatedAt: String? = nil
    ) {
        self.id = id
        self.childStageId = childStageId
        self.attempt = attempt
        self.agentId = agentId
        self.model = model
        self.role = role
        self.title = title
        self.status = status
        self.summary = summary
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, delegationId
        case childStageId, stageId
        case attempt, attempts
        case agentId, targetAgentId, engineId, agent
        case model, modelId
        case role, kind, type, focus, mode, strategy
        case title, objective, goal, task, prompt, name
        case status, state
        case summary, conclusion, result, output, error
        case createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let resolvedId = c.decodeFirst(String.self, forKeys: [.id, .delegationId]) ?? UUID().uuidString
        id = resolvedId
        childStageId = c.decodeFirst(String.self, forKeys: [.childStageId, .stageId])
        attempt = c.decodeFirst(Int.self, forKeys: [.attempt, .attempts])
        agentId = c.decodeFirst(String.self, forKeys: [.agentId, .targetAgentId, .engineId, .agent])
        model = c.decodeFirst(String.self, forKeys: [.model, .modelId])
        role = c.decodeFirst(String.self, forKeys: [.role, .focus, .kind, .mode, .strategy, .type])
        title = c.decodeFirst(String.self, forKeys: [.title, .objective, .goal, .task, .prompt, .name, .summary]) ?? "协作子任务"
        status = c.decodeFirst(String.self, forKeys: [.status, .state]) ?? "running"
        summary = c.decodeFirst(String.self, forKeys: [.conclusion, .summary, .result, .output, .error])
        createdAt = c.decodeFirst(String.self, forKeys: [.createdAt])
        updatedAt = c.decodeFirst(String.self, forKeys: [.updatedAt])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(childStageId, forKey: .childStageId)
        try c.encodeIfPresent(attempt, forKey: .attempt)
        try c.encodeIfPresent(agentId, forKey: .agentId)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(role, forKey: .role)
        try c.encode(title, forKey: .title)
        try c.encode(status, forKey: .status)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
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
    public let toolName: String
    public let command: String?
    public let summary: String?
    public let createdAt: String?

    public var id: String { "\(childStageId):\(approvalId)" }

    /// Converts to a `PendingApproval` so existing `ApprovalCard` renders it cleanly.
    public var asPendingApproval: PendingApproval {
        PendingApproval(
            requestId: approvalId,
            toolName: toolName,
            command: command,
            summary: summary,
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
        toolName: String,
        command: String? = nil,
        summary: String? = nil,
        createdAt: String? = nil
    ) {
        self.approvalId = approvalId
        self.childStageId = childStageId
        self.attempt = attempt
        self.delegationId = delegationId
        self.delegationTitle = delegationTitle
        self.agentId = agentId
        self.toolName = toolName
        self.command = command
        self.summary = summary
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case approvalId, requestId, id
        case childStageId, stageId
        case attempt, childAttempt, attempts
        case delegationId, delegationTitle, delegationSummary, taskTitle, title
        case agentId, childAgentId, engineId
        case toolName, tool, name
        case command, detail, summary, message, reason
        case at, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let strId = c.decodeFirst(String.self, forKeys: [.approvalId, .requestId, .id]) {
            approvalId = strId
        } else if let intId = c.decodeFirst(Int.self, forKeys: [.approvalId, .requestId, .id]) {
            approvalId = String(intId)
        } else {
            approvalId = UUID().uuidString
        }
        childStageId = c.decodeFirst(String.self, forKeys: [.childStageId, .stageId]) ?? ""
        attempt = c.decodeFirst(Int.self, forKeys: [.attempt, .childAttempt, .attempts]) ?? 1
        delegationId = c.decodeFirst(String.self, forKeys: [.delegationId])
        delegationTitle = c.decodeFirst(String.self, forKeys: [.delegationTitle, .delegationSummary, .taskTitle, .title])
        agentId = c.decodeFirst(String.self, forKeys: [.agentId, .childAgentId, .engineId])
        toolName = c.decodeFirst(String.self, forKeys: [.toolName, .tool, .name]) ?? "Tool"
        command = c.decodeFirst(String.self, forKeys: [.command, .detail])
        summary = c.decodeFirst(String.self, forKeys: [.summary, .message, .reason])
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
        try c.encode(toolName, forKey: .toolName)
        try c.encodeIfPresent(command, forKey: .command)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
    }
}

/// Represents Mac Core `item.session.collaboration.policy`.
public struct SessionCollaborationPolicy: Codable, Equatable, Sendable {
    public let enabled: Bool
    public let strategy: CollaborationStrategy
    public let maxDelegationsPerChain: Int?
    public let paused: Bool?

    public init(
        enabled: Bool,
        strategy: CollaborationStrategy = .auto,
        maxDelegationsPerChain: Int? = nil,
        paused: Bool? = nil
    ) {
        self.enabled = enabled
        self.strategy = strategy
        self.maxDelegationsPerChain = maxDelegationsPerChain
        self.paused = paused
    }

    enum CodingKeys: String, CodingKey {
        case enabled, strategy, maxDelegationsPerChain, paused
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        if let rawStrategy = try? c.decodeIfPresent(String.self, forKey: .strategy),
           let parsed = CollaborationStrategy(rawValue: rawStrategy) {
            strategy = parsed
        } else {
            strategy = .auto
        }
        maxDelegationsPerChain = try? c.decodeIfPresent(Int.self, forKey: .maxDelegationsPerChain)
        paused = try? c.decodeIfPresent(Bool.self, forKey: .paused)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(strategy, forKey: .strategy)
        try c.encodeIfPresent(maxDelegationsPerChain, forKey: .maxDelegationsPerChain)
        try c.encodeIfPresent(paused, forKey: .paused)
    }
}

/// Represents Mac Core `item.session.collaboration` (`SessionCollaborationState`).
public struct SessionCollaborationState: Codable, Equatable, Sendable {
    public let policy: SessionCollaborationPolicy
    public let envReady: Bool?
    public let pendingRestartNotice: String?
    public let paused: Bool
    public let limitReached: Bool
    public let chainDelegationsUsed: Int?
    public let delegations: [CollaborationDelegation]
    public let pendingApprovals: [DelegationPendingApproval]

    public init(
        policy: SessionCollaborationPolicy,
        envReady: Bool? = nil,
        pendingRestartNotice: String? = nil,
        paused: Bool = false,
        limitReached: Bool = false,
        chainDelegationsUsed: Int? = nil,
        delegations: [CollaborationDelegation] = [],
        pendingApprovals: [DelegationPendingApproval] = []
    ) {
        self.policy = policy
        self.envReady = envReady
        self.pendingRestartNotice = pendingRestartNotice
        self.paused = paused
        self.limitReached = limitReached
        self.chainDelegationsUsed = chainDelegationsUsed
        self.delegations = delegations
        self.pendingApprovals = pendingApprovals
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
        case policy, enabled, strategy, envReady, pendingRestartNotice
        case paused, reflowPaused, autoReflowPaused
        case limitReached, chainLimitReached, delegationsUsed, chainDelegationsUsed, chainCount
        case delegations, pendingApprovals
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedPolicy: SessionCollaborationPolicy
        if let p = try? c.decodeIfPresent(SessionCollaborationPolicy.self, forKey: .policy) {
            decodedPolicy = p
        } else {
            let fallbackEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
            let fallbackStrategy = (try? c.decodeIfPresent(String.self, forKey: .strategy)).flatMap(CollaborationStrategy.init(rawValue:)) ?? .auto
            decodedPolicy = SessionCollaborationPolicy(enabled: fallbackEnabled, strategy: fallbackStrategy)
        }
        policy = decodedPolicy
        envReady = try? c.decodeIfPresent(Bool.self, forKey: .envReady)
        pendingRestartNotice = try? c.decodeIfPresent(String.self, forKey: .pendingRestartNotice)
        paused = c.decodeFirst(Bool.self, forKeys: [.paused, .reflowPaused, .autoReflowPaused]) ?? decodedPolicy.paused ?? false
        let used = c.decodeFirst(Int.self, forKeys: [.chainDelegationsUsed, .delegationsUsed, .chainCount])
        chainDelegationsUsed = used
        let explicitLimit = c.decodeFirst(Bool.self, forKeys: [.limitReached, .chainLimitReached])
        if let explicitLimit {
            limitReached = explicitLimit
        } else if let used, let maxLimit = decodedPolicy.maxDelegationsPerChain, maxLimit > 0 {
            limitReached = used >= maxLimit
        } else {
            limitReached = false
        }
        delegations = (try? c.decodeIfPresent([CollaborationDelegation].self, forKey: .delegations)) ?? []
        pendingApprovals = (try? c.decodeIfPresent([DelegationPendingApproval].self, forKey: .pendingApprovals)) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(policy, forKey: .policy)
        try c.encodeIfPresent(envReady, forKey: .envReady)
        try c.encodeIfPresent(pendingRestartNotice, forKey: .pendingRestartNotice)
        try c.encode(paused, forKey: .paused)
        try c.encode(limitReached, forKey: .limitReached)
        try c.encodeIfPresent(chainDelegationsUsed, forKey: .chainDelegationsUsed)
        try c.encode(delegations, forKey: .delegations)
        try c.encode(pendingApprovals, forKey: .pendingApprovals)
    }
}

public struct AgentSwitchResponse: Codable, Equatable, Sendable {
    public let accepted: Bool
    public let pending: Bool

    public init(accepted: Bool = true, pending: Bool = false) {
        self.accepted = accepted
        self.pending = pending
    }

    enum CodingKeys: String, CodingKey {
        case accepted, pending
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accepted = (try? c.decodeIfPresent(Bool.self, forKey: .accepted)) ?? true
        pending = (try? c.decodeIfPresent(Bool.self, forKey: .pending)) ?? false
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

/// Decodes incremental SSE `session.patch` frames (including explicit `null` vs omitted keys).
public struct SessionPatchEventPayload: Equatable, Sendable, Decodable {
    public let workItemId: String?
    public let stageId: String?
    public let hasCollaborationPatch: Bool
    public let collaboration: SessionCollaborationState?
    public let hasPendingSwitchPatch: Bool
    public let pendingSwitch: QueuedHandoff?

    enum CodingKeys: String, CodingKey {
        case workItemId, stageId, collaboration, pendingSwitch, patch
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let nested = try? c.nestedContainer(keyedBy: CodingKeys.self, forKey: .patch)
        let source = nested ?? c

        workItemId = c.decodeFirst(String.self, forKeys: [.workItemId]) ?? source.decodeFirst(String.self, forKeys: [.workItemId])
        stageId = c.decodeFirst(String.self, forKeys: [.stageId]) ?? source.decodeFirst(String.self, forKeys: [.stageId])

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
    public let attachments: [TurnAttachmentRef]

    public init(
        id: String = UUID().uuidString,
        kind: String,
        text: String,
        toolName: String? = nil,
        detail: String? = nil,
        timestamp: String? = nil,
        attachments: [TurnAttachmentRef] = []
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.toolName = toolName
        self.detail = detail
        self.timestamp = timestamp
        self.attachments = attachments
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, type, role, text, content, message, body, toolName, tool, name, detail, command, timestamp, createdAt, at, attachments, files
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
            createdAt: createdAt ?? inputs?.first?.at
        )
    }
}

public struct SessionTurn: Codable, Equatable, Identifiable, Sendable {
    public let round: Int
    public let summary: String
    public let events: [TurnEventItem]
    public let createdAt: String?

    public var id: Int { round }

    public init(round: Int, summary: String, events: [TurnEventItem] = [], createdAt: String? = nil) {
        self.round = round
        self.summary = summary
        self.events = events
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case round, number, index, summary, title, events, messages, inputs, steps, timeline, entries, items, blocks, segments, parts, activities, chunks
        case notes, commentary, narratives, updates, progress, assistantMessages, texts, replies, outputs, conclusion, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let roundNum = c.decodeFirst(Int.self, forKeys: [.number, .round, .index]) ?? 1
        let inputs = c.decodeFirst([RoundTimelineDecoder.InputDTO].self, forKeys: [.inputs])
        let conclusion = c.decodeFirst(String.self, forKeys: [.conclusion])

        // Flat cached/fixture SessionTurn (no separate `inputs` / `conclusion` envelope)
        if inputs == nil, conclusion == nil,
           let directEvents = c.decodeFirst([TurnEventItem].self, forKeys: [.events]), !directEvents.isEmpty {
            round = roundNum
            events = directEvents
            summary = c.decodeFirst(String.self, forKeys: [.summary, .title]) ?? "Round \(roundNum)"
            createdAt = c.decodeFirst(String.self, forKeys: [.createdAt])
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
    public let effort: String?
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
    public let diffSummary: DiffSummary?
    public let turns: [SessionTurn]
    public let hasMoreHistory: Bool
    public let updatedAt: String?
    public let isArchivedExplicit: Bool
    public let serverCanAccept: Bool?
    public let isHibernated: Bool

    public var id: String { workItemId }

    /// Convenience alias matching Mac Core naming (`item.session.pendingSwitch`).
    public var pendingSwitch: QueuedHandoff? { queuedHandoff }

    /// Returns a copy with selectively patched fields.
    public func updating(
        projectName: String? = nil,
        collaborationPatch: (Bool, SessionCollaborationState?) = (false, nil),
        pendingSwitchPatch: (Bool, QueuedHandoff?) = (false, nil),
        turns: [SessionTurn]? = nil,
        hasMoreHistory: Bool? = nil
    ) -> CockpitSession {
        let nextCollaboration = collaborationPatch.0 ? collaborationPatch.1 : self.collaboration
        let nextCollaborationEnabled = collaborationPatch.0
            ? (collaborationPatch.1?.policy.enabled ?? false)
            : self.collaborationEnabled
        let nextHandoff = pendingSwitchPatch.0 ? pendingSwitchPatch.1 : self.queuedHandoff
        return CockpitSession(
            workItemId: workItemId,
            stageId: stageId,
            callsign: callsign,
            title: title,
            projectId: projectId,
            projectName: projectName ?? self.projectName,
            status: status,
            attempts: attempts,
            agentId: agentId,
            model: model,
            effort: effort,
            account: account,
            permissionMode: permissionMode,
            workspaceMode: workspaceMode,
            collaboration: nextCollaboration,
            collaborationEnabled: nextCollaborationEnabled,
            worktreeApplied: worktreeApplied,
            pendingApproval: pendingApproval,
            pendingQuestion: pendingQuestion,
            goal: goal,
            queuedHandoff: nextHandoff,
            diffSummary: diffSummary,
            turns: turns ?? self.turns,
            hasMoreHistory: hasMoreHistory ?? self.hasMoreHistory,
            updatedAt: updatedAt,
            isArchivedExplicit: isArchivedExplicit,
            serverCanAccept: serverCanAccept,
            isHibernated: isHibernated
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
        effort: String? = "medium",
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
        diffSummary: DiffSummary? = nil,
        turns: [SessionTurn] = [],
        hasMoreHistory: Bool = false,
        updatedAt: String? = nil,
        isArchivedExplicit: Bool = false,
        serverCanAccept: Bool? = nil,
        isHibernated: Bool = false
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
        self.effort = effort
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
        self.diffSummary = diffSummary
        self.turns = turns
        self.hasMoreHistory = hasMoreHistory
        self.updatedAt = updatedAt
        self.isArchivedExplicit = isArchivedExplicit
        self.serverCanAccept = serverCanAccept
        self.isHibernated = isHibernated
    }

    enum CodingKeys: String, CodingKey {
        case item, workItem, stage, session
        case workItemId, id, stageId, currentStageId, callsign, shortId, title, name, summary, body
        case projectId, projectName, status, state, attempts, attempt
        case agentId, engineId, agent, model, modelId, effort, reasoningEffort, account
        case permissionMode, workspaceMode, collaboration, collaborationEnabled, worktreeApplied
        case pendingApproval, pendingQuestion, goal, goalMode, pendingSwitch, queuedHandoff, diffSummary
        case turns, history, rounds, hasMoreHistory, updatedAt, archived, archivedAt, isArchivedExplicit, canAccept, serverCanAccept, isHibernated, hibernated
    }

    // MARK: - Mac Core Nested Envelope Decoders (`{ workItem, stage, session }`)

    private struct CoreWorkItemDTO: Decodable {
        let id: String?
        let title: String?
        let goal: String?
        let projectId: String?
        let status: String?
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
    }

    private struct CoreSessionEffortDTO: Decodable {
        let value: String?
        let requested: String?
        let defaultEffort: String?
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

        enum CodingKeys: String, CodingKey {
            case id, requestId, tool, toolName, detail, command, summary, status, at, createdAt, questions
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let s = c.decodeFirst(String.self, forKeys: [.requestId, .id]) {
                id = s
            } else if let n = c.decodeFirst(Int.self, forKeys: [.id]) {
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
        }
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

        enum CodingKeys: String, CodingKey {
            case number, round, index, conclusion, summary, title, inputs, steps, timeline, entries, items, blocks, segments, parts, activities, chunks, events
            case notes, commentary, narratives, updates, progress, assistantMessages, texts, messages, replies, outputs, state, createdAt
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
        }

        func toSessionTurn(fallbackIndex: Int) -> SessionTurn {
            RoundTimelineDecoder.buildTurn(
                roundNum: number ?? round ?? fallbackIndex,
                explicitSummary: summary,
                createdAt: createdAt,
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
        let account: CoreSessionAccountDTO?
        let changes: CoreSessionChangesDTO?
        let history: CoreSessionHistoryDTO?
        let approvals: [CoreApprovalDTO]?
        let rounds: [CoreRoundDTO]?
        let goal: GoalState?
        let pendingSwitch: QueuedHandoff?
        let queuedHandoff: QueuedHandoff?
        let collaboration: SessionCollaborationState?
        let collaborationEnabled: Bool?
        let worktreeApplied: Bool?
        let waitingSince: String?
        let isHibernated: Bool

        enum CodingKeys: String, CodingKey {
            case stageId, attempt, state, canAccept, permissionMode, workspace, model, effort, account
            case changes, history, approvals, rounds, goal, pendingSwitch, queuedHandoff
            case collaboration, collaborationEnabled, worktreeApplied, waitingSince, hibernated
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
            account = try? c.decodeIfPresent(CoreSessionAccountDTO.self, forKey: .account)
            changes = try? c.decodeIfPresent(CoreSessionChangesDTO.self, forKey: .changes)
            history = try? c.decodeIfPresent(CoreSessionHistoryDTO.self, forKey: .history)
            approvals = try? c.decodeIfPresent([CoreApprovalDTO].self, forKey: .approvals)
            rounds = try? c.decodeIfPresent([CoreRoundDTO].self, forKey: .rounds)
            goal = try? c.decodeIfPresent(GoalState.self, forKey: .goal)
            pendingSwitch = try? c.decodeIfPresent(QueuedHandoff.self, forKey: .pendingSwitch)
            queuedHandoff = try? c.decodeIfPresent(QueuedHandoff.self, forKey: .queuedHandoff)
            collaboration = try? c.decodeIfPresent(SessionCollaborationState.self, forKey: .collaboration)
            collaborationEnabled = try? c.decodeIfPresent(Bool.self, forKey: .collaborationEnabled)
            worktreeApplied = try? c.decodeIfPresent(Bool.self, forKey: .worktreeApplied)
            waitingSince = try? c.decodeIfPresent(String.self, forKey: .waitingSince)
            if c.contains(.hibernated) {
                isHibernated = ((try? c.decodeNil(forKey: .hibernated)) == false)
            } else {
                isHibernated = false
            }
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)

        // Single-session wrapper `{ item: { workItem, stage, session } }`
        if c.contains(.item), let wrapped = try? c.decode(CockpitSession.self, forKey: .item) {
            self = wrapped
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
            agentId = st?.agentId ?? "local-claude"
            model = se?.model?.value ?? se?.model?.requested ?? ""
            effort = se?.effort?.value ?? se?.effort?.requested ?? se?.effort?.defaultEffort
            account = se?.account?.accountLabel ?? se?.account?.label ?? se?.account?.id
            permissionMode = se?.permissionMode ?? wi.permissionMode ?? .auto
            workspaceMode = se?.workspace?.mode ?? wi.workspaceMode ?? .local
            collaboration = se?.collaboration
            collaborationEnabled = se?.collaboration?.policy.enabled ?? se?.collaborationEnabled ?? false
            worktreeApplied = se?.worktreeApplied ?? false

            let pendingApprovals = (se?.approvals ?? []).filter { ($0.status ?? "").lowercased() == "pending" }
            if let q = pendingApprovals.first(where: { !($0.questions?.isEmpty ?? true) }) {
                pendingQuestion = PendingQuestion(
                    requestId: q.id ?? UUID().uuidString,
                    title: q.summary ?? q.tool,
                    questions: q.questions ?? [],
                    createdAt: q.at
                )
                pendingApproval = nil
            } else if let a = pendingApprovals.first {
                pendingApproval = PendingApproval(
                    requestId: a.id ?? UUID().uuidString,
                    toolName: a.tool ?? "Tool",
                    command: a.detail,
                    summary: a.summary,
                    createdAt: a.at
                )
                pendingQuestion = nil
            } else {
                pendingApproval = nil
                pendingQuestion = nil
            }

            goal = se?.goal
            queuedHandoff = se?.pendingSwitch ?? se?.queuedHandoff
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
            return
        }

        // Flat session payload (unit test fixtures & cached snapshots)
        let resolvedWorkItemId = c.decodeFirst(String.self, forKeys: [.workItemId, .id]) ?? UUID().uuidString
        workItemId = resolvedWorkItemId
        stageId = c.decodeFirst(String.self, forKeys: [.stageId, .currentStageId]) ?? resolvedWorkItemId
        callsign = c.decodeFirst(String.self, forKeys: [.callsign, .shortId]) ?? String(resolvedWorkItemId.prefix(4)).uppercased()
        title = c.decodeFirst(String.self, forKeys: [.title, .name, .summary, .body]) ?? "Untitled Session"
        projectId = c.decodeFirst(String.self, forKeys: [.projectId]) ?? ""
        projectName = c.decodeFirst(String.self, forKeys: [.projectName]) ?? projectId
        status = c.decodeFirst(SessionStatus.self, forKeys: [.status, .state]) ?? .idle
        attempts = c.decodeFirst(Int.self, forKeys: [.attempts, .attempt]) ?? 1
        agentId = c.decodeFirst(String.self, forKeys: [.agentId, .engineId, .agent]) ?? "local-claude"
        model = c.decodeFirst(String.self, forKeys: [.model, .modelId]) ?? ""
        effort = c.decodeFirst(String.self, forKeys: [.effort, .reasoningEffort])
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
        try c.encodeIfPresent(effort, forKey: .effort)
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
        try c.encodeIfPresent(diffSummary, forKey: .diffSummary)
        try c.encode(turns, forKey: .turns)
        try c.encode(hasMoreHistory, forKey: .hasMoreHistory)
        try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
        try c.encode(isArchivedExplicit, forKey: .isArchivedExplicit)
        try c.encodeIfPresent(serverCanAccept, forKey: .serverCanAccept)
        try c.encode(isHibernated, forKey: .isHibernated)
    }
}

public struct CockpitSnapshot: Codable, Equatable, Sendable {
    public let projects: [ProjectSummary]
    public let agents: [AgentDescriptor]
    public let sessions: [CockpitSession]

    public init(
        projects: [ProjectSummary] = [],
        agents: [AgentDescriptor] = [],
        sessions: [CockpitSession] = []
    ) {
        self.projects = projects
        self.agents = agents
        self.sessions = sessions
    }

    enum CodingKeys: String, CodingKey {
        case projects, agents, engines, sessions, items, workItems
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedProjects = c.decodeFirst([ProjectSummary].self, forKeys: [.projects]) ?? []
        projects = decodedProjects
        agents = c.decodeFirst([AgentDescriptor].self, forKeys: [.agents, .engines]) ?? []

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
        try c.encode(sessions, forKey: .sessions)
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

    /// Resolves slash commands for a session's `agentId` (e.g. `"local-agy"` matches `"local-agy"`, `"agy"`, `"antigravity"`, plus global `"*"` commands).
    public func commands(forAgentId agentId: String) -> [SlashCommandDescriptor] {
        let lowerId = agentId.lowercased()
        let stripped = lowerId.hasPrefix("local-") ? String(lowerId.dropFirst("local-".count)) : lowerId

        var candidateKeys: [String] = [lowerId, stripped]
        if stripped.contains("claude") {
            candidateKeys.append(contentsOf: ["claude", "claude-code", "local-claude"])
        } else if stripped.contains("codex") {
            candidateKeys.append(contentsOf: ["codex", "openai-codex", "local-codex"])
        } else if stripped.contains("agy") || stripped.contains("antigravity") {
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
    public static func fallbackCommands(forAgentId agentId: String) -> [SlashCommandDescriptor] {
        let lower = agentId.lowercased()
        if lower.contains("claude") {
            return [
                SlashCommandDescriptor(name: "compact", description: armilText("压缩当前上下文，释放对话窗口", "Compact context to free window space")),
                SlashCommandDescriptor(name: "plan", description: armilText("先制定分步计划再执行", "Create a step-by-step plan first")),
                SlashCommandDescriptor(name: "review", description: armilText("审查当前代码改动与风险", "Review current code changes & risks")),
                SlashCommandDescriptor(name: "clear", description: armilText("清空当前会话上下文", "Clear current session context")),
                SlashCommandDescriptor(name: "cost", description: armilText("查看当前会话 Token 与费用统计", "Show token & cost summary")),
            ]
        }
        if lower.contains("codex") {
            return [
                SlashCommandDescriptor(name: "compact", description: armilText("压缩当前上下文，释放对话窗口", "Compact context to free window space")),
                SlashCommandDescriptor(name: "plan", description: armilText("先规划方案再实施修改", "Plan approach before editing")),
                SlashCommandDescriptor(name: "review", description: armilText("审查当前工作区代码改动", "Review workspace diff")),
                SlashCommandDescriptor(name: "status", description: armilText("查看当前会话与环境状态", "Show session & environment status")),
            ]
        }
        return [
            SlashCommandDescriptor(name: "plan", description: armilText("复杂任务先做分步规划再执行", "Step-by-step planning before execution")),
            SlashCommandDescriptor(name: "compact", description: armilText("压缩并总结上下文以释放空间", "Summarize context to free window space")),
            SlashCommandDescriptor(name: "goal", description: armilText("进入目标模式持续推进直到达成", "Run in Goal Mode until objective is met")),
            SlashCommandDescriptor(name: "grill-me", description: armilText("通过交互提问把方案细节对齐", "Stress-test design choices interactively")),
            SlashCommandDescriptor(name: "boost", description: armilText("深度思考、多视角规划与严格验证", "Deep planning, multi-perspective review & verification")),
            SlashCommandDescriptor(name: "learn", description: armilText("把当前约定沉淀为长期规则", "Persist current workflow as a long-term rule")),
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
    public let workspaceMode: WorkspaceMode
    public let agents: [String: String]
    public let model: String
    public let effort: String?
    public let permissionMode: PermissionMode
    public let goalMode: GoalModeCreatePayload?
    public let body: String

    public init(
        projectId: String,
        workspaceMode: WorkspaceMode,
        developAgentId: String,
        model: String,
        effort: String? = nil,
        permissionMode: PermissionMode = .auto,
        goalMode: GoalModeCreatePayload? = nil,
        body: String
    ) {
        self.template = "session"
        self.projectId = projectId
        self.workspaceMode = workspaceMode
        self.agents = ["develop": developAgentId]
        self.model = model
        self.effort = effort
        self.permissionMode = permissionMode
        self.goalMode = goalMode
        self.body = body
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

    public init(
        provider: String = "ntfy",
        enabled: Bool = false,
        redacted: Bool = true,
        suppressWhenDesktopActiveSeconds: Int = 60,
        maskedTarget: String? = nil
    ) {
        self.provider = provider
        self.enabled = enabled
        self.redacted = redacted
        self.suppressWhenDesktopActiveSeconds = suppressWhenDesktopActiveSeconds
        self.maskedTarget = maskedTarget
    }

    enum CodingKeys: String, CodingKey {
        case provider, kind, enabled, redacted, redact, suppressWhenDesktopActiveSeconds, suppressSeconds, maskedTarget, target
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = c.decodeFirst(String.self, forKeys: [.provider, .kind]) ?? "none"
        enabled = c.decodeFirst(Bool.self, forKeys: [.enabled]) ?? false
        redacted = c.decodeFirst(Bool.self, forKeys: [.redacted, .redact]) ?? true
        suppressWhenDesktopActiveSeconds = c.decodeFirst(Int.self, forKeys: [.suppressWhenDesktopActiveSeconds, .suppressSeconds]) ?? 60
        maskedTarget = c.decodeFirst(String.self, forKeys: [.maskedTarget, .target])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(provider, forKey: .provider)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(redacted, forKey: .redacted)
        try c.encode(suppressWhenDesktopActiveSeconds, forKey: .suppressWhenDesktopActiveSeconds)
        try c.encodeIfPresent(maskedTarget, forKey: .maskedTarget)
    }
}

public struct PushRelayPatchRequest: Codable, Equatable, Sendable {
    public let enabled: Bool?
    public let redacted: Bool?
    public let confirmFullPreview: Bool?
    public let suppressWhenDesktopActiveSeconds: Int?

    public init(
        enabled: Bool? = nil,
        redacted: Bool? = nil,
        confirmFullPreview: Bool? = nil,
        suppressWhenDesktopActiveSeconds: Int? = nil
    ) {
        self.enabled = enabled
        self.redacted = redacted
        self.confirmFullPreview = confirmFullPreview
        self.suppressWhenDesktopActiveSeconds = suppressWhenDesktopActiveSeconds
    }
}

// MARK: - SSE Event

public struct SSEEvent: Equatable, Sendable {
    public let id: String?
    public let event: String
    public let data: String

    public init(id: String?, event: String, data: String) {
        self.id = id
        self.event = event
        self.data = data
    }
}

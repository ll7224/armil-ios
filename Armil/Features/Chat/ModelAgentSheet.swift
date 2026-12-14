#if canImport(SwiftUI)
import SwiftUI

private struct ActiveDelegationConfirmContext: Equatable {
    let targetAgentId: String
    let targetAgentName: String
    let note: String?
    let message: String
    let delegations: [ActiveDelegationSummary]
}

/// Model, Effort & Agent Handoff Sheet (`docs/SPEC.md` M-IOS-04 + Mac Core real schema):
/// - Lists all models supported by the current Agent.
/// - Per-model effort chips dynamically reflect current model and adapt via `adaptEffortForModel` on model switch.
/// - Agent Handoff reads `item.session.pendingSwitch` (including `fromAgentId`, `note`, `blocked`, `fresh`),
///   dynamically filters Mac Core `agents[]` by `projectIds`, passes `&requestId=` on cancel, handles
///   `409 ACTIVE_DELEGATIONS` confirmation + `&stopActiveDelegations=1` retry, and allows direct switch on hibernated sessions.
public struct ModelAgentSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    public let workItemId: String
    @State private var handoffNote: String = ""
    @State private var agentSearchQuery: String = ""
    @State private var selectedTargetAgentId: String? = nil
    @State private var preflightResult: HandoffPreflightResponse? = nil
    @State private var isLoadingPreflight: Bool = false
    @State private var preflightTask: Task<Void, Never>? = nil
    @State private var isSubmittingHandoff: Bool = false
    @State private var activeDelegationPrompt: ActiveDelegationConfirmContext?

    public init(workItemId: String) {
        self.workItemId = workItemId
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                if let session = appState.session(by: workItemId) {
                    let currentAgent = appState.agentDescriptor(for: session.agentId)
                    let currentModel = currentAgent?.models.first(where: { $0.id == session.model })
                    let isReadOnly = session.status == .accepted || appState.isMutatingDisabled

                    VStack(spacing: 0) {
                        if let conflict = appState.conflictBannerMessage {
                            ArmilAlertBanner(message: conflict, actionTitle: appState.t("同步", "Sync"), isStopTone: true) {
                                appState.dismissConflictBannerAndSync()
                            }
                        }

                        if let notice = appState.transientStatusNotice {
                            ArmilAlertBanner(message: notice, actionTitle: appState.t("关闭", "Dismiss"), isStopTone: false) {
                                appState.transientStatusNotice = nil
                            }
                        }

                        ScrollView {
                            VStack(alignment: .leading, spacing: ArmilSpacing.lg) {
                                // Section 1: Compact Model Selector + Quick Switch Strip -> Drill-Down Picker
                                ModelCompactSelectorSection(
                                    sectionTitle: "\(appState.t("模型", "Model")) · \(currentAgent?.preferredDisplayName ?? session.agentId)",
                                    agentName: currentAgent?.preferredDisplayName ?? session.agentId,
                                    agentId: session.agentId,
                                    models: currentAgent?.models ?? [],
                                    selectedModelId: session.model,
                                    pinnedModelIds: appState.pinnedModelIds(for: session.agentId),
                                    recentModelIds: appState.recentModelIds(for: session.agentId),
                                    isDisabled: isReadOnly,
                                    onSelectModel: { model in
                                        guard model.id != session.model else { return }
                                        Task { await appState.switchModel(session: session, targetModel: model) }
                                    },
                                    onTogglePin: { modelId in
                                        appState.togglePinnedModel(modelId, for: session.agentId)
                                    }
                                )

                                // Section 2: Effort (capability-driven per session / model)
                                let supportedEfforts = SessionCapabilityPolicy.supportedEfforts(
                                    session: session,
                                    agent: currentAgent,
                                    model: currentModel
                                )
                                if !supportedEfforts.isEmpty {
                                    VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                                        Text(appState.t("推理强度", "Effort"))
                                            .font(ArmilTypography.bodyMedium)
                                            .foregroundStyle(ArmilColors.textSecondary)

                                        HStack(spacing: ArmilSpacing.xs) {
                                            ForEach(supportedEfforts, id: \.self) { effort in
                                                let isSelected = session.effort == effort
                                                Button {
                                                    guard !isSelected else { return }
                                                    Task { await appState.switchEffort(session: session, effort: effort) }
                                                } label: {
                                                    Text(effort.capitalized)
                                                        .font(ArmilTypography.bodyMedium)
                                                        .foregroundStyle(isSelected ? ArmilColors.onAccent : ArmilColors.textPrimary)
                                                        .frame(maxWidth: .infinity)
                                                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                                                        .background(
                                                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                                .fill(isSelected ? ArmilColors.accent : ArmilColors.surface)
                                                        )
                                                        .overlay(
                                                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                                .strokeBorder(isSelected ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
                                                        )
                                                }
                                                .buttonStyle(.plain)
                                                .disabled(isReadOnly)
                                            }
                                        }
                                    }
                                }

                                // Section 2.5: Service Tier (when supported by engine / model)
                                let supportedTiers = SessionCapabilityPolicy.supportedServiceTiers(
                                    session: session,
                                    agent: currentAgent,
                                    model: currentModel
                                )
                                if !supportedTiers.isEmpty {
                                    let activeTierId = session.serviceTier?.value ?? session.serviceTier?.requested
                                    let tierDisabled = isReadOnly || (session.serviceTier?.switchable == false)
                                    VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                                        HStack {
                                            Text(appState.t("速度档位", "Service Tier"))
                                                .font(ArmilTypography.bodyMedium)
                                                .foregroundStyle(ArmilColors.textSecondary)
                                            Spacer()
                                            if let state = session.serviceTier?.state, state == "cooldown" {
                                                ArmilTag(appState.t("冷却中", "Cooldown"), tone: .neutral)
                                            }
                                        }

                                        HStack(spacing: ArmilSpacing.xs) {
                                            ForEach(supportedTiers) { tier in
                                                let isSelected = activeTierId == tier.id
                                                Button {
                                                    guard !isSelected else { return }
                                                    Task { await appState.switchServiceTier(session: session, serviceTier: tier.id) }
                                                } label: {
                                                    Text(tier.name)
                                                        .font(ArmilTypography.bodyMedium)
                                                        .foregroundStyle(isSelected ? ArmilColors.onAccent : ArmilColors.textPrimary)
                                                        .lineLimit(1)
                                                        .frame(maxWidth: .infinity)
                                                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                                                        .background(
                                                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                                .fill(isSelected ? ArmilColors.accent : ArmilColors.surface)
                                                        )
                                                        .overlay(
                                                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                                .strokeBorder(isSelected ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
                                                        )
                                                }
                                                .buttonStyle(.plain)
                                                .disabled(tierDisabled)
                                            }
                                        }

                                        if let reason = session.serviceTier?.disabledReason, !reason.isEmpty {
                                            Text(reason)
                                                .font(ArmilTypography.body)
                                                .foregroundStyle(ArmilColors.textSecondary)
                                        }
                                    }
                                }

                                // Section 3: Agent Handoff (`item.session.pendingSwitch`)
                                handoffSection(session: session, isReadOnly: isReadOnly)
                            }
                            .padding(.horizontal, ArmilSpacing.md)
                            .padding(.top, ArmilSpacing.md)
                            .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                        }
                    }
                }
            }
            .navigationTitle(appState.t("模型与交接", "Model & Handoff"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("完成", "Done")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
            }
        }
    }

    @ViewBuilder
    private func handoffSection(session: CockpitSession, isReadOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            Text(appState.t(
                "交接（Agent Handoff）· 保留 \(session.permissionMode.displayTitle)",
                "Agent Handoff · Preserves \(session.permissionMode.displayTitle)"
            ))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)

            if let pending = session.pendingSwitch {
                VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                    let fromName = pending.fromAgentId.map { agentDisplayName(for: $0) }
                    let toName = agentDisplayName(for: pending.agentId)
                    let routeText = fromName.map { "\($0) → \(toName)" } ?? appState.t("交接至 \(toName)", "Switch to \(toName)")

                    HStack(spacing: ArmilSpacing.xs) {
                        ArmilTag(
                            pending.blocked == nil
                                ? appState.t("等待交接", "Queued")
                                : appState.t("交接阻塞", "Blocked"),
                            tone: pending.blocked == nil ? .accent : .stop
                        )
                        Text(routeText)
                            .font(ArmilTypography.bodyLgMedium)
                            .foregroundStyle(ArmilColors.textPrimary)
                            .lineLimit(1)
                    }

                    if let note = pending.note, !note.isEmpty {
                        Text(appState.t("交接备注：\(note)", "Note: \(note)"))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                    }

                    if let blocked = pending.blocked, !blocked.isEmpty {
                        Text(appState.t("暂无法交接：\(blocked)", "Blocked: \(blocked)"))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.stop)
                            .padding(ArmilSpacing.xs)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(ArmilColors.stopSoft)
                            )
                    } else {
                        Text(appState.t(
                            "当前轮次结束后将自动交接至 \(toName)。",
                            "Will hand off to \(toName) once the current turn ends."
                        ))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                    }

                    Button {
                        Task { await appState.cancelAgentHandoff(session: session) }
                    } label: {
                        Text(appState.t("取消交接", "Cancel Handoff"))
                            .font(ArmilTypography.bodyLgMedium)
                            .foregroundStyle(ArmilColors.stop)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.stopSoft)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .strokeBorder(ArmilColors.stop, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isReadOnly)
                }
                .padding(ArmilSpacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .strokeBorder(pending.blocked == nil ? ArmilColors.border : ArmilColors.stop.opacity(0.4), lineWidth: 1)
                )
            } else {
                // 409 ACTIVE_DELEGATIONS inline confirmation box
                if let prompt = activeDelegationPrompt {
                    VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                        HStack(spacing: ArmilSpacing.xs) {
                            ArmilTag(appState.t("活跃协作子任务", "Active Subtasks"), tone: .stop)
                            Text(appState.t("交接至 \(prompt.targetAgentName)", "Switch to \(prompt.targetAgentName)"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.textPrimary)
                        }

                        Text(prompt.message)
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textPrimary)

                        if !prompt.delegations.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(prompt.delegations) { item in
                                    HStack(spacing: ArmilSpacing.xs) {
                                        Text("• \(item.title)")
                                            .font(ArmilTypography.body)
                                            .foregroundStyle(ArmilColors.textPrimary)
                                            .lineLimit(2)
                                        Spacer()
                                        if let agent = item.agentId, !agent.isEmpty {
                                            Text(agent)
                                                .font(ArmilTypography.code)
                                                .foregroundStyle(ArmilColors.textSecondary)
                                        }
                                    }
                                }
                            }
                            .padding(ArmilSpacing.xs)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(ArmilColors.canvas)
                            )
                        }

                        HStack(spacing: ArmilSpacing.xs) {
                            Button {
                                activeDelegationPrompt = nil
                            } label: {
                                Text(appState.t("取消", "Cancel"))
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: ArmilSpacing.minTouchTarget)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                            .fill(ArmilColors.canvas)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                            .strokeBorder(ArmilColors.border, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(isSubmittingHandoff)

                            Button {
                                triggerHandoff(
                                    session: session,
                                    targetAgentId: prompt.targetAgentId,
                                    targetAgentName: prompt.targetAgentName,
                                    note: prompt.note,
                                    stopActiveDelegations: true
                                )
                            } label: {
                                Group {
                                    if isSubmittingHandoff {
                                        ProgressView()
                                            .tint(ArmilColors.onStop)
                                    } else {
                                        Text(appState.t("中止子任务并交接", "Stop Subtasks & Switch"))
                                            .font(ArmilTypography.bodyMedium)
                                            .foregroundStyle(ArmilColors.onStop)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.stop)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(isSubmittingHandoff || isReadOnly)
                        }
                    }
                    .padding(ArmilSpacing.sm)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                            .fill(ArmilColors.stopSoft)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                            .strokeBorder(ArmilColors.stop, lineWidth: 1)
                    )
                }

                let generalGate = SessionPolicy.canRequestSwitch(session: session)
                switch generalGate {
                case .blocked(let reason):
                    Text(reason)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .padding(ArmilSpacing.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.surface)
                        )

                case .allowed(let willQueue):
                    if session.isHibernated {
                        Text(appState.t(
                            "会话当前已休眠，可直接发起交接，无需先唤醒。",
                            "Session is hibernated — you can switch directly without waking it first."
                        ))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                    } else if willQueue {
                        Text(appState.t(
                            "会话正在运行中 — 选择目标 Agent 将排队并在本轮结束后自动交接。",
                            "Session is running — selecting an agent queues handoff cleanly after this turn."
                        ))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                    }

                    TextField(appState.t("可选交接备注…", "Optional handoff note…"), text: $handoffNote)
                        .font(ArmilTypography.body)
                        .padding(ArmilSpacing.sm)
                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .strokeBorder(ArmilColors.border, lineWidth: 1)
                        )
                        .disabled(isReadOnly || isSubmittingHandoff)

                    let agents = availableAgentsForHandoff(session: session)
                    if agents.isEmpty {
                        Text(appState.t("当前项目未配置可交接的 Agent。", "No eligible agents configured for this project."))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .padding(ArmilSpacing.sm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.surface)
                            )
                    } else {
                        if AgentPickerPolicy.shouldShowSearchBar(agentCount: agents.count) {
                            HStack(spacing: ArmilSpacing.xs) {
                                Reicon("magnifyingglass", color: ArmilColors.textSecondary)
                                TextField(
                                    appState.t("搜索目标引擎（名称 / 标识）…", "Search target agent…"),
                                    text: $agentSearchQuery
                                )
                                .font(ArmilTypography.body)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                                if !agentSearchQuery.isEmpty {
                                    Button {
                                        agentSearchQuery = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .frame(width: 28, height: 28)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, ArmilSpacing.sm)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.surface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .strokeBorder(ArmilColors.border, lineWidth: 1)
                            )
                        }

                        let filteredAgents = AgentPickerPolicy.filter(agents: agents, query: agentSearchQuery)
                        let partitioned = AgentPickerPolicy.partitionForHandoff(agents: filteredAgents, session: session)

                        if partitioned.isEmpty {
                            Text(appState.t("未找到匹配的引擎", "No matching agents"))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .padding(.vertical, ArmilSpacing.xs)
                        } else {
                            VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                                if let current = partitioned.current {
                                    handoffAgentRow(
                                        agent: current,
                                        session: session,
                                        isCurrent: true,
                                        isPicked: false,
                                        isParticipated: false,
                                        isReadOnly: isReadOnly
                                    )
                                }

                                if !partitioned.previouslyParticipated.isEmpty {
                                    Text(appState.t("曾参与本会话（优先原生接回）", "Previously in Session (Native Resume)"))
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                        .padding(.top, 2)

                                    VStack(spacing: ArmilSpacing.xs) {
                                        ForEach(partitioned.previouslyParticipated, id: \.id) { agent in
                                            handoffAgentRow(
                                                agent: agent,
                                                session: session,
                                                isCurrent: false,
                                                isPicked: selectedTargetAgentId == agent.id,
                                                isParticipated: true,
                                                isReadOnly: isReadOnly
                                            )
                                        }
                                    }
                                }

                                if !partitioned.otherEnabled.isEmpty {
                                    if !partitioned.previouslyParticipated.isEmpty {
                                        Text(appState.t("其他已启用引擎", "Other Enabled Agents"))
                                            .font(ArmilTypography.body)
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .padding(.top, 2)
                                    }

                                    VStack(spacing: ArmilSpacing.xs) {
                                        ForEach(partitioned.otherEnabled, id: \.id) { agent in
                                            handoffAgentRow(
                                                agent: agent,
                                                session: session,
                                                isCurrent: false,
                                                isPicked: selectedTargetAgentId == agent.id,
                                                isParticipated: false,
                                                isReadOnly: isReadOnly
                                            )
                                        }
                                    }
                                }
                            }
                        }

                        // Single-line neutral preflight degradation notice (zero space when empty) + Confirm button
                        if let targetId = selectedTargetAgentId,
                           let targetAgent = agents.first(where: { $0.id == targetId }),
                           targetAgent.id != session.agentId {
                            VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                                if let notice = preflightResult?.noticeText, !notice.isEmpty {
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: "info.circle")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .padding(.top, 2)
                                        Text(notice)
                                            .font(ArmilTypography.body)
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .lineLimit(2)
                                    }
                                    .padding(ArmilSpacing.xs)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .fill(ArmilColors.surface)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .strokeBorder(ArmilColors.border, lineWidth: 1)
                                    )
                                }

                                Button {
                                    let cleaned = handoffNote.trimmingCharacters(in: .whitespacesAndNewlines)
                                    triggerHandoff(
                                        session: session,
                                        targetAgentId: targetAgent.id,
                                        targetAgentName: targetAgent.preferredDisplayName,
                                        note: cleaned.isEmpty ? nil : cleaned,
                                        stopActiveDelegations: false
                                    )
                                } label: {
                                    HStack(spacing: ArmilSpacing.xs) {
                                        if isSubmittingHandoff || isLoadingPreflight {
                                            ProgressView()
                                                .tint(ArmilColors.onAccent)
                                                .controlSize(.small)
                                        }
                                        Text(willQueue
                                             ? appState.t("排队交接至 \(targetAgent.preferredDisplayName)", "Queue Handoff to \(targetAgent.preferredDisplayName)")
                                             : appState.t("确认交接至 \(targetAgent.preferredDisplayName)", "Switch to \(targetAgent.preferredDisplayName)"))
                                            .font(ArmilTypography.bodyLgMedium)
                                    }
                                    .foregroundStyle(ArmilColors.onAccent)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: ArmilSpacing.minTouchTarget)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                            .fill(ArmilColors.accent)
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(isReadOnly || isSubmittingHandoff)
                            }
                            .padding(.top, ArmilSpacing.xs)
                        }
                    }
                }
            }
        }
    }

    private func handoffAgentRow(
        agent: AgentDescriptor,
        session: CockpitSession,
        isCurrent: Bool,
        isPicked: Bool,
        isParticipated: Bool,
        isReadOnly: Bool
    ) -> some View {
        let canNative = AgentPickerPolicy.canNativeResume(agent: agent, in: session)
        let isSummaryOnly = agent.capabilities?.nativeResume == NativeResumeCapability.none
        let safetyTier = agent.resolvedSafetyTier ?? appState.engineStatus(for: agent.resolvedEngine)?.safetyTier

        return Button {
            guard !isCurrent else { return }
            selectTargetForPreflight(session: session, agent: agent)
        } label: {
            HStack(spacing: ArmilSpacing.sm) {
                AgentBrandIconView(
                    agent: agent,
                    size: 18,
                    color: (isCurrent || isPicked) ? ArmilColors.accent : ArmilColors.textPrimary
                )
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(agent.preferredDisplayName)
                            .font(ArmilTypography.bodyLgMedium)
                            .foregroundStyle((isCurrent || isPicked) ? ArmilColors.accent : ArmilColors.textPrimary)
                            .lineLimit(1)
                        if let safetyTier {
                            ArmilTag(safetyTier.badgeTitle(language: appState.language), tone: .neutral)
                        }
                    }
                    HStack(spacing: 6) {
                        Text(agent.resolvedEngine)
                            .font(ArmilTypography.code)
                            .foregroundStyle(ArmilColors.textSecondary)
                        if isParticipated {
                            Text(canNative
                                 ? appState.t("· 原生接回", "· Native resume")
                                 : appState.t("· 16K 摘要接力", "· 16K briefing"))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                        } else if isSummaryOnly {
                            Text(appState.t("· 16K 摘要接力", "· 16K briefing"))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                        }
                    }
                }
                Spacer()
                if isCurrent {
                    ArmilTag(appState.t("当前", "Active"), tone: .accent)
                } else if isPicked {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(ArmilColors.accent)
                } else {
                    Image(systemName: "circle")
                        .foregroundStyle(ArmilColors.border)
                }
            }
            .padding(ArmilSpacing.sm)
            .frame(minHeight: ArmilSpacing.minTouchTarget)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(isPicked ? ArmilColors.accentSoft : ArmilColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .strokeBorder((isCurrent || isPicked) ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(isCurrent || isReadOnly || isSubmittingHandoff)
    }

    private func selectTargetForPreflight(session: CockpitSession, agent: AgentDescriptor) {
        selectedTargetAgentId = agent.id
        preflightResult = nil
        preflightTask?.cancel()
        isLoadingPreflight = true
        let targetId = agent.id
        preflightTask = Task {
            let result = await appState.fetchHandoffPreflight(
                session: session,
                targetAgentId: targetId,
                mode: "inplace"
            )
            guard !Task.isCancelled, selectedTargetAgentId == targetId else { return }
            preflightResult = result
            isLoadingPreflight = false
        }
    }

    private func triggerHandoff(
        session: CockpitSession,
        targetAgentId: String,
        targetAgentName: String,
        note: String?,
        stopActiveDelegations: Bool
    ) {
        guard !isSubmittingHandoff else { return }
        isSubmittingHandoff = true
        Task {
            defer { isSubmittingHandoff = false }
            let outcome = await appState.requestAgentHandoff(
                session: session,
                targetAgentId: targetAgentId,
                note: note,
                stopActiveDelegations: stopActiveDelegations
            )
            switch outcome {
            case .accepted:
                handoffNote = ""
                selectedTargetAgentId = nil
                preflightResult = nil
                activeDelegationPrompt = nil
            case .requiresStopActiveDelegations(let message, let delegations):
                activeDelegationPrompt = ActiveDelegationConfirmContext(
                    targetAgentId: targetAgentId,
                    targetAgentName: targetAgentName,
                    note: note,
                    message: message,
                    delegations: delegations
                )
            case .failed:
                break
            }
        }
    }

    private func agentDisplayName(for agentId: String) -> String {
        appState.agentDescriptor(for: agentId)?.preferredDisplayName ?? agentId
    }

    private func availableAgentsForHandoff(session: CockpitSession) -> [AgentDescriptor] {
        SessionPolicy.eligibleAgents(
            from: appState.snapshot.agents,
            forProjectId: session.projectId,
            includingAgentId: session.agentId
        )
    }
}
#endif

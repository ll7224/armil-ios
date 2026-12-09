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
                                    sectionTitle: "\(appState.t("模型", "Model")) · \(currentAgent?.name ?? session.agentId)",
                                    agentName: currentAgent?.name ?? session.agentId,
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

                                // Section 2: Effort (per-model supported efforts)
                                if let supportedEfforts = currentModel?.supportedEfforts, !supportedEfforts.isEmpty {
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
                        VStack(spacing: ArmilSpacing.xs) {
                            ForEach(agents, id: \.id) { agent in
                                let isCurrent = agent.id == session.agentId
                                Button {
                                    guard !isCurrent else { return }
                                    let cleaned = handoffNote.trimmingCharacters(in: .whitespacesAndNewlines)
                                    triggerHandoff(
                                        session: session,
                                        targetAgentId: agent.id,
                                        targetAgentName: agent.name,
                                        note: cleaned.isEmpty ? nil : cleaned,
                                        stopActiveDelegations: false
                                    )
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(agent.name)
                                                .font(ArmilTypography.bodyLgMedium)
                                                .foregroundStyle(isCurrent ? ArmilColors.accent : ArmilColors.textPrimary)
                                            Text(agent.id)
                                                .font(ArmilTypography.code)
                                                .foregroundStyle(ArmilColors.textSecondary)
                                        }
                                        Spacer()
                                        if isCurrent {
                                            ArmilTag(appState.t("当前", "Active"), tone: .accent)
                                        } else if isSubmittingHandoff {
                                            ProgressView()
                                                .controlSize(.small)
                                        } else {
                                            Text(willQueue
                                                 ? appState.t("排队交接", "Queue")
                                                 : appState.t("立即交接", "Switch"))
                                                .font(ArmilTypography.bodyMedium)
                                                .foregroundStyle(ArmilColors.accent)
                                        }
                                    }
                                    .padding(ArmilSpacing.sm)
                                    .frame(minHeight: ArmilSpacing.minTouchTarget)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                            .fill(ArmilColors.surface)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                            .strokeBorder(isCurrent ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(isCurrent || isReadOnly || isSubmittingHandoff)
                            }
                        }
                    }
                }
            }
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
        appState.agentDescriptor(for: agentId)?.name ?? agentId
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

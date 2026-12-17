#if canImport(SwiftUI)
import SwiftUI

/// Session Controls Sheet (`docs/SPEC.md` M-IOS-04):
/// - Permission Mode: strictly Core's 3 modes (`default` / `auto` / `bypassPermissions`;
///   switching to `bypassPermissions` requires inline 2-step confirmation).
/// - Account Switch (`POST /api/v1/cockpit/sessions/:stageId/switch-account`).
/// - Goal Mode: per-session independent live 1s timer, mandatory `objective` when enabling,
///   Codex pause/resume support, inline 2-step interrupt confirm when clearing a running `agy` Goal.
/// - Collaboration Toggle (`PATCH /api/v1/stages/:stageId/collaboration`).
/// - Secondary Interrupt when running, gated by inline 2-step confirmation.
public struct ControlsSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    public let workItemId: String

    @State private var goalObjectiveInput: String = ""
    @State private var codexTokenBudgetText: String = ""
    @State private var showSubtasksOverview: Bool = false

    public init(workItemId: String) {
        self.workItemId = workItemId
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                if let session = appState.session(by: workItemId) {
                    let isReadOnly = session.status == .accepted || appState.isMutatingDisabled
                    let agent = appState.agentDescriptor(for: session.agentId)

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
                                // 1. Permission Mode (capability-driven per agent; L3 hint for Pi/OMP)
                                permissionModeSection(session: session, agent: agent, isReadOnly: isReadOnly)

                                // 2. Account Switch (adaptive to `accountPool`: full-isolated / env-profiles / host-only)
                                let resolvedAccounts = resolvedAccountItems(for: session, agent: agent)
                                let engineView = appState.engineFullView(for: session.agentId)
                                let engineStat = appState.engineStatus(for: session.agentId)
                                let accountPool = agent?.capabilities?.accountPool ?? engineView?.capabilities?.accountPool ?? engineStat?.capabilities?.accountPool
                                let engineQuota = engineView?.status?.quota ?? engineStat?.quota
                                if !resolvedAccounts.isEmpty || SessionCapabilityPolicy.shouldShowQuotaBars(accountPool: accountPool, quota: engineQuota) {
                                    accountSwitchSection(
                                        session: session,
                                        accounts: resolvedAccounts,
                                        accountPool: accountPool,
                                        quota: engineQuota,
                                        isReadOnly: isReadOnly
                                    )
                                }

                                // 3. Goal Mode with live 1s independent timer (hidden if unsupported and inactive)
                                if SessionCapabilityPolicy.supportsGoalMode(agent: agent) || session.goal?.active == true {
                                    goalModeSection(session: session, agent: agent, isReadOnly: isReadOnly)
                                }

                                // 4. Collaboration Toggle, Presets & L1/L2/L3 Safety Badges
                                collaborationSection(session: session, agent: agent, isReadOnly: isReadOnly)

                                // 5. Secondary Interrupt (only while running, 2-step confirmation)
                                if session.status == .running {
                                    VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                                        Text(appState.t("运行中轮次", "Active Turn"))
                                            .font(ArmilTypography.bodyMedium)
                                            .foregroundStyle(ArmilColors.textSecondary)

                                        TwoStepConfirmButton(
                                            title: appState.t("打断当前会话", "Interrupt Session"),
                                            confirmTitle: appState.t("再次点击确认打断", "Tap Again to Confirm Interrupt"),
                                            isDestructive: true,
                                            isDisabled: appState.isMutatingDisabled
                                        ) {
                                            Task {
                                                await appState.interruptSession(session)
                                                dismiss()
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, ArmilSpacing.md)
                            .padding(.top, ArmilSpacing.md)
                            .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                        }
                    }
                }
            }
            .navigationTitle(appState.t("会话控制", "Session Controls"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("完成", "Done")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
            }
            .task {
                async let enginesTask: Void = appState.refreshEngines()
                async let presetsTask: Void = appState.refreshCollaborationPresets()
                _ = await (enginesTask, presetsTask)
                if let stageId = appState.session(by: workItemId)?.stageId, appState.supportsCollaborationV3 {
                    _ = await appState.refreshCollaborationRoutes(stageId: stageId)
                }
            }
            .sheet(isPresented: $showSubtasksOverview) {
                SubtasksOverviewSheet(workItemId: workItemId)
                    .environment(appState)
            }
        }
    }

    // MARK: - Sections

    private func permissionModeSection(session: CockpitSession, agent: AgentDescriptor?, isReadOnly: Bool) -> some View {
        let allowedModes = SessionCapabilityPolicy.availablePermissionModes(for: agent)
        return VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            Text(appState.t("权限模式", "Permission Mode"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)

            VStack(spacing: ArmilSpacing.xs) {
                ForEach(allowedModes, id: \.self) { mode in
                    let isSelected = session.permissionMode == mode
                    if mode == .bypassPermissions && !isSelected {
                        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mode.displayTitle)
                                        .font(ArmilTypography.bodyLgMedium)
                                        .foregroundStyle(ArmilColors.stop)
                                    Text(mode.subtitle)
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                }
                                Spacer()
                            }

                            TwoStepConfirmButton(
                                title: appState.t("启用跳过审批", "Enable Bypass Permissions"),
                                confirmTitle: appState.t("再次点击确认跳过审批", "Confirm Bypass Permissions"),
                                isDestructive: true,
                                isDisabled: isReadOnly
                            ) {
                                Task { await appState.setPermissionMode(session: session, mode: .bypassPermissions) }
                            }
                        }
                        .padding(ArmilSpacing.sm)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .strokeBorder(ArmilColors.border, lineWidth: 1)
                        )
                    } else {
                        Button {
                            guard !isSelected else { return }
                            Task { await appState.setPermissionMode(session: session, mode: mode) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mode.displayTitle)
                                        .font(ArmilTypography.bodyLgMedium)
                                        .foregroundStyle(
                                            isSelected
                                                ? (mode == .bypassPermissions ? ArmilColors.stop : ArmilColors.accent)
                                                : ArmilColors.textPrimary
                                        )
                                    Text(mode.subtitle)
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(mode == .bypassPermissions ? ArmilColors.stop : ArmilColors.accent)
                                }
                            }
                            .padding(ArmilSpacing.sm)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(
                                        isSelected
                                            ? (mode == .bypassPermissions ? ArmilColors.stopSoft : ArmilColors.accentSoft)
                                            : ArmilColors.surface
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .strokeBorder(
                                        isSelected
                                            ? (mode == .bypassPermissions ? ArmilColors.stop : ArmilColors.accent)
                                            : ArmilColors.border,
                                        lineWidth: 1
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isReadOnly)
                    }
                }
            }

            if SessionCapabilityPolicy.showsL3SnapshotPermissionHint(for: agent) {
                Text(appState.t(
                    "当前引擎仅支持自动执行 · L3 Git 快照审计（无宿主工具审批）",
                    "This engine runs in Auto mode only · L3 Git snapshot audit (no host tool approval)"
                ))
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textSecondary)
                .padding(.top, 2)
            }
        }
    }

    private struct ResolvedAccountRow: Identifiable {
        let id: String
        let label: String
        let subtitle: String?
        let kind: AccountKind?
    }

    private func resolvedAccountItems(for session: CockpitSession, agent: AgentDescriptor?) -> [ResolvedAccountRow] {
        let fullAccounts = appState.engineFullView(for: session.agentId)?.accounts ?? []
        let previewAccounts = fullAccounts.isEmpty
            ? (appState.engineStatus(for: session.agentId)?.accountsPreview ?? [])
            : fullAccounts
        if !previewAccounts.isEmpty {
            return previewAccounts.map { acct in
                let sub = [acct.accountLabel, acct.routeLabel, acct.kind.displayTitle(language: appState.language)]
                    .compactMap { $0 }
                    .filter { !$0.isEmpty && $0 != acct.label }
                    .joined(separator: " · ")
                return ResolvedAccountRow(
                    id: acct.id,
                    label: acct.label,
                    subtitle: sub.isEmpty ? nil : sub,
                    kind: acct.kind
                )
            }
        }
        return (agent?.accounts ?? []).map { raw in
            ResolvedAccountRow(id: raw, label: raw, subtitle: nil, kind: nil)
        }
    }

    private func accountSwitchSection(
        session: CockpitSession,
        accounts: [ResolvedAccountRow],
        accountPool: AccountPoolCapability?,
        quota: CockpitEngineQuota?,
        isReadOnly: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            HStack {
                Text(accountPool == .envProfiles
                     ? appState.t("环境配置（Env Profiles）", "Env Profiles")
                     : appState.t("引擎账号", "Engine Account"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textSecondary)
                Spacer()
                if accountPool == .hostOnly {
                    Text(appState.t("沿用本机凭据", "Host Default"))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                }
            }

            // 5H/7D Quota Bars ONLY for `full-isolated` engines (never empty bars on `env-profiles` or `host-only`)
            if SessionCapabilityPolicy.shouldShowQuotaBars(accountPool: accountPool, quota: quota),
               let windows = quota?.windows {
                VStack(spacing: 6) {
                    ForEach(windows, id: \.label) { win in
                        HStack(spacing: ArmilSpacing.xs) {
                            Text(win.label)
                                .font(ArmilTypography.code)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .frame(width: 36, alignment: .leading)
                            GeometryReader { geo in
                                let fraction = min(1.0, max(0.0, win.usedPercent / 100.0))
                                ZStack(alignment: .leading) {
                                    Capsule().fill(ArmilColors.border)
                                    Capsule()
                                        .fill(fraction >= 0.9 ? ArmilColors.stop : ArmilColors.accent)
                                        .frame(width: max(2, geo.size.width * fraction))
                                }
                            }
                            .frame(height: 5)
                            Text("\(Int(win.usedPercent.rounded()))%")
                                .font(ArmilTypography.code)
                                .monospacedDigit()
                                .foregroundStyle(ArmilColors.textSecondary)
                                .frame(width: 36, alignment: .trailing)
                        }
                    }
                }
                .padding(ArmilSpacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                )
            }

            if !accounts.isEmpty {
                VStack(spacing: ArmilSpacing.xs) {
                    ForEach(accounts) { acct in
                        let isSelected = (session.accountId != nil && session.accountId == acct.id)
                            || (session.accountId == nil && (session.account == acct.id || session.account == acct.label))
                        Button {
                            guard !isSelected else { return }
                            Task { await appState.switchAccount(session: session, account: acct.id) }
                        } label: {
                            HStack(spacing: ArmilSpacing.sm) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(acct.label)
                                        .font(ArmilTypography.bodyLg)
                                        .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textPrimary)
                                    if let sub = acct.subtitle {
                                        Text(sub)
                                            .font(ArmilTypography.body)
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark")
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
                                    .strokeBorder(isSelected ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isReadOnly || accounts.count <= 1)
                    }
                }
            }
        }
    }

    private func goalModeSection(session: CockpitSession, agent: AgentDescriptor?, isReadOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            Text(appState.t("目标模式（Goal）", "Goal Mode"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)

            if let goal = session.goal, goal.active {
                VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                    HStack {
                        ArmilTag(
                            goal.paused ? appState.t("已暂停", "Paused") : appState.t("目标运行中", "Active Goal"),
                            tone: goal.paused ? .neutral : .accent
                        )
                        Spacer()
                        GoalLiveTimerText(
                            baseElapsedSeconds: goal.elapsedSeconds,
                            startedAtISO8601: goal.startedAt,
                            isPaused: goal.paused
                        )
                    }

                    if let objective = goal.objective, !objective.isEmpty {
                        Text(objective)
                            .font(ArmilTypography.bodyLg)
                            .foregroundStyle(ArmilColors.textPrimary)
                    }

                    if let budget = goal.tokenBudget {
                        Text(appState.t("Token 预算：\(goal.tokensUsed ?? 0) / \(budget)", "Token budget: \(goal.tokensUsed ?? 0) / \(budget)"))
                            .font(ArmilTypography.code)
                            .monospacedDigit()
                            .foregroundStyle(ArmilColors.textSecondary)
                    }

                    // Pause / Resume support (capability-driven via `goal.capabilities.canPauseResume`)
                    if SessionCapabilityPolicy.supportsGoalPauseResume(session: session, agent: agent) {
                        Button {
                            Task {
                                if goal.paused {
                                    await appState.resumeGoal(session: session)
                                } else {
                                    await appState.pauseGoal(session: session)
                                }
                            }
                        } label: {
                            Text(goal.paused ? appState.t("恢复目标", "Resume Goal") : appState.t("暂停目标", "Pause Goal"))
                                .font(ArmilTypography.bodyLgMedium)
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
                        .disabled(isReadOnly)
                    }

                    // Clear Goal (inline 2-step interrupt confirm when clearing a running inferred-sync Goal)
                    if SessionCapabilityPolicy.requiresInterruptConfirmToClearGoal(session: session, agent: agent) {
                        TwoStepConfirmButton(
                            title: appState.t("清除运行中的目标", "Clear Running Goal"),
                            confirmTitle: appState.t("确认打断并清除目标", "Confirm Interrupt & Clear Goal"),
                            isDestructive: true,
                            isDisabled: isReadOnly
                        ) {
                            Task { await appState.clearGoal(session: session, confirmInterrupt: true) }
                        }
                    } else {
                        Button {
                            Task { await appState.clearGoal(session: session, confirmInterrupt: false) }
                        } label: {
                            Text(appState.t("清除目标", "Clear Goal"))
                                .font(ArmilTypography.bodyLgMedium)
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
                        .disabled(isReadOnly)
                    }
                }
                .padding(ArmilSpacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.surface)
                )
            } else {
                VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                    TextField(appState.t("必填：描述目标终点…", "Mandatory goal objective…"), text: $goalObjectiveInput, axis: .vertical)
                        .font(ArmilTypography.body)
                        .lineLimit(2...4)
                        .padding(ArmilSpacing.sm)
                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.canvas)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .strokeBorder(ArmilColors.border, lineWidth: 1)
                        )
                        .disabled(isReadOnly)

                    if SessionCapabilityPolicy.supportsGoalTokenBudget(session: session, agent: agent) {
                        TextField(appState.t("可选：Token 预算（如 200000）", "Optional token budget (e.g. 200000)"), text: $codexTokenBudgetText)
                            .font(ArmilTypography.code)
                            .keyboardType(.numberPad)
                            .padding(ArmilSpacing.sm)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.canvas)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .strokeBorder(ArmilColors.border, lineWidth: 1)
                            )
                            .disabled(isReadOnly)
                    }

                    let canStart = !isReadOnly && !goalObjectiveInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button {
                        let objective = goalObjectiveInput
                        let budget = Int(codexTokenBudgetText.trimmingCharacters(in: .whitespacesAndNewlines))
                        Task {
                            await appState.startGoal(session: session, objective: objective, tokenBudget: budget)
                            goalObjectiveInput = ""
                            codexTokenBudgetText = ""
                        }
                    } label: {
                        Text(appState.t("启动目标模式", "Start Goal"))
                            .font(ArmilTypography.bodyLgMedium)
                            .foregroundStyle(ArmilColors.onAccent)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.accent)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canStart)
                    .opacity(canStart ? 1.0 : 0.45)
                }
                .padding(ArmilSpacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.surface)
                )
            }
        }
    }

    private func collaborationSection(session: CockpitSession, agent: AgentDescriptor?, isReadOnly: Bool) -> some View {
        let collab = session.collaboration
        let isV3Mode = (collab?.policy.isV3 == true) || appState.supportsCollaborationV3
        let isEnabled = collab?.policy.enabled ?? session.collaborationEnabled
        let currentStrategy = collab?.policy.strategy ?? .auto
        let isPaused = collab?.paused ?? false
        let limitReached = collab?.limitReached ?? false
        let configuredReviewers = collab?.policy.reviewers ?? []
        let parentChannel = agent?.capabilities?.collaboration.asParent
            ?? appState.engineStatus(for: session.agentId)?.capabilities?.collaboration.asParent
        let hasSubtaskActivity: Bool = {
            guard let collab else { return false }
            return !collab.delegations.isEmpty
                || !collab.pendingApprovals.isEmpty
                || collab.hasDeliveryGap
                || collab.blockedReason != nil
                || collab.paused
                || collab.limitReached
        }()
        let restartNotice: String? = {
            if let notice = collab?.pendingRestartNotice?.trimmingCharacters(in: .whitespacesAndNewlines), !notice.isEmpty {
                return notice
            }
            if isEnabled && collab?.envReady == false {
                return appState.t(
                    "首次热开启协作，将在本轮结束或会话休眠后生效。",
                    "Collaboration hot-enabled — takes effect after this turn ends or hibernates."
                )
            }
            return nil
        }()

        return VStack(alignment: .leading, spacing: ArmilSpacing.md) {
            // 1. Subtasks & Approvals Entry Card (flat single-layer navigation card opening SubtasksOverviewSheet)
            if let collab, hasSubtaskActivity {
                let summary = CollaborationDockSummary.build(
                    session: session,
                    collab: collab,
                    language: appState.language
                )

                VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                    Text(appState.t("子任务与审批", "Subtasks & Approvals"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)

                    Button {
                        ArmilHaptics.tap()
                        showSubtasksOverview = true
                    } label: {
                        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                            HStack(spacing: ArmilSpacing.xs) {
                                if !summary.avatars.isEmpty {
                                    SubAgentAvatarCluster(avatars: summary.avatars)
                                } else {
                                    Image(systemName: "person.2")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(ArmilColors.accent)
                                }
                                Text(summary.headline)
                                    .font(ArmilTypography.bodyLgMedium)
                                    .monospacedDigit()
                                    .foregroundStyle(ArmilColors.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: ArmilSpacing.xs)
                                if let badge = summary.primaryBadge {
                                    ArmilTag(badge.title, tone: badge.tone.tagTone)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(ArmilColors.textSecondary)
                            }

                            if let gap = collab.deliveryGap?.trimmingCharacters(in: .whitespacesAndNewlines), !gap.isEmpty {
                                Text(gap)
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.stop)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            } else if let blocked = collab.blockedDetail?.trimmingCharacters(in: .whitespacesAndNewlines), !blocked.isEmpty {
                                Text(blocked)
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.stop)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            } else if let chain = collab.activeChainSummary {
                                let usageStr = CollaborationV3Formatter.compactChainUsageValue(for: chain, language: appState.language)
                                Text(appState.t(
                                    "委派额度 \(chain.used)/\(chain.limit) · 累计启动 \(chain.startedCount) 次 · 用量 \(usageStr)",
                                    "Quota \(chain.used)/\(chain.limit) · \(chain.startedCount) runs · Usage \(usageStr)"
                                ))
                                .font(ArmilTypography.code)
                                .monospacedDigit()
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                            }
                        }
                        .padding(ArmilSpacing.sm)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .strokeBorder(
                                    summary.primaryBadge?.tone == .stop ? ArmilColors.stop.opacity(0.35) : ArmilColors.border,
                                    lineWidth: 1
                                )
                        )
                    }
                    .buttonStyle(.armilCardPress)
                }
            }

            // 2. Collaboration Policy & Guardrails (flat single-layer surface, zero nested subtask cards)
            VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                HStack {
                    Text(isV3Mode
                         ? appState.t("自主协作策略", "Collaboration Policy")
                         : appState.t("多 Agent 协作", "Collaboration"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)
                    Spacer()
                    if let used = collab?.chainDelegationsUsed, let maxCount = collab?.policy.maxDelegationsPerChain ?? collab?.activeChainLimit {
                        Text(appState.t("额度 \(used)/\(maxCount)", "Quota \(used)/\(maxCount)"))
                            .font(ArmilTypography.code)
                            .monospacedDigit()
                            .foregroundStyle(limitReached ? ArmilColors.stop : ArmilColors.textSecondary)
                    }
                }

                VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                    if isV3Mode {
                        collaborationV3SettingsContent(
                            session: session,
                            policy: collab?.policy,
                            isReadOnly: isReadOnly
                        )
                    } else {
                        // Legacy V2 Master Enable Toggle
                        HStack(spacing: ArmilSpacing.sm) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(appState.t("开启协作模式", "Enable Collaboration"))
                                    .font(ArmilTypography.bodyLgMedium)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                Text(appState.t("允许当前会话调度并管理其他协作子任务", "Allow delegating and verifying subtasks across agents"))
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textSecondary)
                            }
                            Spacer()
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { isEnabled },
                                    set: { enabled in
                                        Task { await appState.setCollaboration(session: session, enabled: enabled) }
                                    }
                                )
                            )
                            .labelsHidden()
                            .tint(ArmilColors.accent)
                            .disabled(isReadOnly)
                        }
                    }

                    // Hot-enable pending restart notice
                    if let restartNotice {
                        HStack(alignment: .top, spacing: ArmilSpacing.xs) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(ArmilColors.accent)
                                .padding(.top, 2)
                            Text(restartNotice)
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(ArmilSpacing.xs)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                .fill(ArmilColors.accentSoft)
                        )
                    }

                    if !isV3Mode && isEnabled {
                        if !appState.collaborationPresets.isEmpty {
                            collaborationPresetsStrip(session: session, isReadOnly: isReadOnly)
                        }
                        if !configuredReviewers.isEmpty {
                            configuredReviewersSection(reviewers: configuredReviewers)
                        }

                        Rectangle()
                            .fill(ArmilColors.border)
                            .frame(height: 1)

                        // Legacy V2 Strategy 3-way selector (auto / verify / dual_review)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(appState.t("协作策略", "Strategy"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.textSecondary)

                            HStack(spacing: 6) {
                                ForEach(CollaborationStrategy.allCases, id: \.self) { strategy in
                                    let isSelected = currentStrategy == strategy
                                    Button {
                                        guard !isSelected else { return }
                                        Task { await appState.setCollaboration(session: session, strategy: strategy) }
                                    } label: {
                                        Text(strategy.displayTitle)
                                            .font(ArmilTypography.bodyMedium)
                                            .foregroundStyle(isSelected ? ArmilColors.onAccent : ArmilColors.textPrimary)
                                            .frame(maxWidth: .infinity)
                                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                                            .background(
                                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                    .fill(isSelected ? ArmilColors.accent : ArmilColors.canvas)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isReadOnly)
                                }
                            }

                            Text(currentStrategy.subtitle)
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                        }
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
                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                )

                // Parent channel & safety tier clean footnote
                if let parentChannel {
                    let tierText = (agent?.resolvedSafetyTier ?? appState.engineStatus(for: session.agentId)?.safetyTier)?
                        .badgeTitle(language: appState.language)
                    let footnote = [
                        appState.t(
                            "主控协作通道：\(parentChannel.displayTitle(language: appState.language))",
                            "Parent channel: \(parentChannel.displayTitle(language: appState.language))"
                        ),
                        tierText
                    ].compactMap { $0 }.joined(separator: " · ")

                    Text(footnote)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .padding(.top, 2)
                }
            }

            // 3. Quick Dispatch & Chain Controls (clean sibling controls, zero card nesting)
            if isEnabled {
                VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                    Text(appState.t("快捷调度与流控", "Quick Dispatch & Flow"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)

                    HStack(spacing: ArmilSpacing.xs) {
                        Button {
                            ArmilHaptics.tap()
                            Task { await appState.dispatchDelegation(session: session, strategy: .verify) }
                        } label: {
                            Text(appState.t("补派兜底校验", "Dispatch Verify"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.accent)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.accentSoft)
                                )
                        }
                        .buttonStyle(.armilPress)
                        .disabled(isReadOnly)

                        Button {
                            ArmilHaptics.tap()
                            Task { await appState.dispatchDelegation(session: session, strategy: .dualReview) }
                        } label: {
                            Text(appState.t("补派双引擎复核", "Dual Review"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.accent)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.accentSoft)
                                )
                        }
                        .buttonStyle(.armilPress)
                        .disabled(isReadOnly)
                    }

                    HStack(spacing: ArmilSpacing.xs) {
                        Button {
                            ArmilHaptics.tap()
                            Task { await appState.setCollaborationPaused(session: session, paused: !isPaused) }
                        } label: {
                            Text(isPaused
                                 ? appState.t("恢复自动回流", "Resume Reflow")
                                 : appState.t("暂停自动回流", "Pause Reflow"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.textPrimary)
                                .frame(maxWidth: .infinity)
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
                        .buttonStyle(.armilPress)
                        .disabled(isReadOnly)

                        Button {
                            ArmilHaptics.tap()
                            Task { await appState.extendCollaborationLimit(session: session) }
                        } label: {
                            Text(limitReached
                                 ? appState.t("已达上限 · 追加额度", "Limit · Extend")
                                 : appState.t("追加委派额度", "Extend Quota"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(limitReached ? ArmilColors.onAccent : ArmilColors.textPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(limitReached ? ArmilColors.accent : ArmilColors.surface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .strokeBorder(limitReached ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.armilPress)
                        .disabled(isReadOnly)
                    }
                }
            }
        }
    }

    // MARK: - Stage 3 Streamlined V3 Collaboration Settings (Two Orthogonal Axes)

    @ViewBuilder
    private func collaborationV3SettingsContent(
        session: CockpitSession,
        policy: SessionCollaborationPolicy?,
        isReadOnly: Bool
    ) -> some View {
        let processOn = policy?.effectiveProcessEnabled ?? false
        let currentStrategy = policy?.strategy ?? .auto
        let currentScope = policy?.strategyScope ?? "turn"
        let confirmation = policy?.effectiveConfirmation ?? .never
        let relayLimit = policy?.effectiveRelayLimit ?? 4
        let maxRecoveries = policy?.effectiveMaxRecoveries ?? 2
        let configuredReviewers = policy?.reviewers ?? []

        // Axis 1: Autonomous Collaboration (`processEnabled`) — strictly decoupled from Delivery Review
        HStack(spacing: ArmilSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(appState.t("自主协作（过程委派）", "Autonomous Collaboration"))
                    .font(ArmilTypography.bodyLgMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                Text(appState.t("允许主 Agent 在执行中按需派发子任务，不影响交付复核", "Let main agent delegate subtasks on demand without changing delivery review"))
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
            }
            Spacer()
            Toggle(
                "",
                isOn: Binding(
                    get: { processOn },
                    set: { enabled in
                        Task { await appState.patchCollaborationV3(session: session, processEnabled: enabled) }
                    }
                )
            )
            .labelsHidden()
            .tint(ArmilColors.accent)
            .disabled(isReadOnly)
        }

        Rectangle().fill(ArmilColors.border).frame(height: 1)

        // Axis 2: Delivery Review (`strategy` / `strategyScope` / `reviewers`) — never alters `processEnabled`
        VStack(alignment: .leading, spacing: 6) {
            Text(appState.t("交付复核", "Delivery Review"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)

            HStack(spacing: 6) {
                ForEach(CollaborationStrategy.allCases, id: \.self) { strategy in
                    let isSelected = currentStrategy == strategy
                    let title: String = {
                        switch strategy {
                        case .auto: return appState.t("自主判断", "Auto")
                        case .verify: return appState.t("指定复核", "Verify")
                        case .dualReview: return appState.t("双引擎复核", "Dual Review")
                        }
                    }()
                    Button {
                        guard !isSelected else { return }
                        Task {
                            await appState.patchCollaborationV3(
                                session: session,
                                strategy: strategy,
                                strategyScope: strategy == .auto ? nil : currentScope
                            )
                        }
                    } label: {
                        Text(title)
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(isSelected ? ArmilColors.onAccent : ArmilColors.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(isSelected ? ArmilColors.accent : ArmilColors.canvas)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isReadOnly)
                }
            }

            if currentStrategy != .auto {
                HStack(spacing: 6) {
                    ForEach(["turn", "session"], id: \.self) { scope in
                        let isSelected = currentScope == scope
                        Button {
                            guard !isSelected else { return }
                            Task { await appState.patchCollaborationV3(session: session, strategyScope: scope) }
                        } label: {
                            Text(scope == "turn"
                                 ? appState.t("仅本轮", "This Turn")
                                 : appState.t("持续生效", "Whole Session"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .fill(isSelected ? ArmilColors.accentSoft : ArmilColors.canvas)
                                )
                                .overlay {
                                    if isSelected {
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .strokeBorder(ArmilColors.accent, lineWidth: 1)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .disabled(isReadOnly)
                    }
                }
            }

            if !configuredReviewers.isEmpty {
                configuredReviewersSection(reviewers: configuredReviewers)
            }

            if !appState.collaborationPresets.isEmpty {
                collaborationPresetsStrip(session: session, isReadOnly: isReadOnly)
            }
        }

        Rectangle().fill(ArmilColors.border).frame(height: 1)

        // High-frequency V3 guardrails: Pre-confirmation tier + Auto-relay & recovery cap
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            Text(appState.t("委派前确认（只读）", "Pre-Confirmation (Readonly)"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)

            HStack(spacing: 6) {
                ForEach(CollaborationConfirmationMode.standardCases, id: \.self) { mode in
                    let isSelected = confirmation == mode
                    Button {
                        guard !isSelected else { return }
                        Task { await appState.patchCollaborationV3(session: session, confirmation: mode) }
                    } label: {
                        Text(mode.displayTitle(language: appState.language))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(isSelected ? ArmilColors.onAccent : ArmilColors.textPrimary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(isSelected ? ArmilColors.accent : ArmilColors.canvas)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isReadOnly)
                }
            }

            Text(appState.t("可写委派始终先确认。", "Write delegations always require confirmation."))
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textSecondary)
        }

        Rectangle().fill(ArmilColors.border).frame(height: 1)

        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            HStack(spacing: ArmilSpacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(appState.t("故障自动接力", "Auto Relay on Fault"))
                        .font(ArmilTypography.bodyLgMedium)
                        .foregroundStyle(ArmilColors.textPrimary)
                    Text(relayLimit >= 0
                         ? appState.t("遇到网络、限流或 403 拒绝时自动按授权切换重试", "Automatically relay to authorized fallback routes on fault")
                         : appState.t("已关闭，子任务遇故障后挂起等你决定", "Off — subtasks pause for your decision on fault"))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                }
                Spacer()
                Toggle(
                    "",
                    isOn: Binding(
                        get: { relayLimit >= 0 },
                        set: { on in
                            Task { await appState.patchCollaborationV3(session: session, relayLimit: on ? 4 : -1) }
                        }
                    )
                )
                .labelsHidden()
                .tint(ArmilColors.accent)
                .disabled(isReadOnly)
            }

            HStack(spacing: ArmilSpacing.sm) {
                Text(appState.t("每轮自动恢复上限", "Max Recoveries / Run"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                Spacer()
                HStack(spacing: ArmilSpacing.xs) {
                    Button {
                        let next = max(0, maxRecoveries - 1)
                        guard next != maxRecoveries else { return }
                        Task { await appState.patchCollaborationV3(session: session, maxRecoveries: next) }
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ArmilColors.textPrimary)
                            .frame(width: ArmilSpacing.minTouchTarget, height: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(ArmilColors.canvas)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isReadOnly || maxRecoveries <= 0)

                    Text("\(maxRecoveries)")
                        .font(ArmilTypography.code)
                        .monospacedDigit()
                        .foregroundStyle(ArmilColors.textPrimary)
                        .frame(minWidth: 28, alignment: .center)

                    Button {
                        let next = min(6, maxRecoveries + 1)
                        guard next != maxRecoveries else { return }
                        Task { await appState.patchCollaborationV3(session: session, maxRecoveries: next) }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ArmilColors.textPrimary)
                            .frame(width: ArmilSpacing.minTouchTarget, height: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(ArmilColors.canvas)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isReadOnly || maxRecoveries >= 6)
                }
            }

            Text(appState.t(
                "引擎账号与渠道增删改请在 Mac 桌面端「接入中心」管理。",
                "Manage engine accounts and channels in Mac Desktop Integrations."
            ))
            .font(ArmilTypography.body)
            .foregroundStyle(ArmilColors.textSecondary)
        }
    }

    @ViewBuilder
    private func collaborationPresetsStrip(session: CockpitSession, isReadOnly: Bool) -> some View {
        Rectangle()
            .fill(ArmilColors.border)
            .frame(height: 1)

        VStack(alignment: .leading, spacing: 6) {
            Text(appState.t("常用分工预设", "Collaboration Presets"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ArmilSpacing.xs) {
                    ForEach(appState.collaborationPresets) { preset in
                        Button {
                            applyCollaborationPreset(preset, to: session)
                        } label: {
                            HStack(spacing: 6) {
                                Text(preset.name)
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                    .lineLimit(1)
                                if !preset.slots.isEmpty {
                                    HStack(spacing: 3) {
                                        ForEach(Array(preset.slots.prefix(3).enumerated()), id: \.offset) { _, slot in
                                            AgentBrandIconView(
                                                engine: slot.engine,
                                                size: 12,
                                                color: ArmilColors.textSecondary
                                            )
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, ArmilSpacing.sm)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                Capsule()
                                    .fill(ArmilColors.canvas)
                            )
                        }
                        .buttonStyle(.armilPress)
                        .disabled(isReadOnly)
                    }
                }
            }
        }
    }

    private func configuredReviewersSection(reviewers: [CollaborationReviewerSpec]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(appState.t("已配置复核席位", "Configured Reviewers"))
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textSecondary)

            VStack(spacing: 6) {
                ForEach(Array(reviewers.enumerated()), id: \.offset) { _, reviewer in
                    configuredReviewerRow(reviewer)
                }
            }
        }
    }

    private func configuredReviewerRow(_ reviewer: CollaborationReviewerSpec) -> some View {
        let reviewerAgent = appState.agentDescriptor(for: reviewer.agentId)
        let reviewerTier = reviewerAgent?.resolvedSafetyTier
            ?? appState.engineStatus(for: reviewer.agentId)?.safetyTier
        let displayName = reviewerAgent?.preferredDisplayName ?? reviewer.agentId
        return HStack(spacing: ArmilSpacing.xs) {
            AgentBrandIconView(
                agent: reviewerAgent,
                fallbackAgentId: reviewer.agentId,
                size: 14,
                color: ArmilColors.textPrimary
            )
            Text(displayName)
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textPrimary)
                .lineLimit(1)
            if let focus = reviewer.focus, !focus.isEmpty {
                Text("· \(focus)")
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            if let reviewerTier {
                ArmilTag(reviewerTier.badgeTitle(language: appState.language), tone: .neutral)
            }
        }
        .padding(.horizontal, ArmilSpacing.xs)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                .fill(ArmilColors.canvas)
        )
    }

    private func applyCollaborationPreset(_ preset: CollaborationPreset, to session: CockpitSession) {
        let eligible = SessionPolicy.eligibleAgents(
            from: appState.snapshot.agents,
            forProjectId: session.projectId
        )
        let matched = CollaborationPresetMatcher.match(
            preset: preset,
            eligibleAgents: eligible,
            currentAgentId: session.agentId
        )
        Task {
            if session.collaboration?.policy.isV3 == true || appState.supportsCollaborationV3 {
                await appState.patchCollaborationV3(
                    session: session,
                    strategy: preset.strategy,
                    strategyScope: preset.defaultScope,
                    reviewers: matched.reviewers.isEmpty ? nil : matched.reviewers
                )
            } else {
                await appState.setCollaboration(
                    session: session,
                    enabled: true,
                    strategy: preset.strategy,
                    strategyScope: preset.defaultScope,
                    reviewers: matched.reviewers.isEmpty ? nil : matched.reviewers
                )
            }
            if !matched.skippedEngines.isEmpty {
                let skippedList = matched.skippedEngines.joined(separator: ", ")
                appState.transientStatusNotice = appState.t(
                    "已应用预设「\(preset.name)」，以下未启用引擎已跳过：\(skippedList)",
                    "Applied \"\(preset.name)\"; skipped disabled engines: \(skippedList)"
                )
            } else {
                appState.transientStatusNotice = appState.t(
                    "已应用协作预设「\(preset.name)」",
                    "Applied preset \"\(preset.name)\""
                )
            }
        }
    }
}

/// Independent per-session live 1s Goal Mode timer (`docs/SPEC.md` M-IOS-04 & `DESIGN.md` §2 tabular numerals).
private struct GoalLiveTimerText: View {
    let baseElapsedSeconds: Int
    let startedAtISO8601: String?
    let isPaused: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            Text(formattedDuration(at: context.date))
                .font(ArmilTypography.code)
                .monospacedDigit()
                .foregroundStyle(ArmilColors.textPrimary)
        }
    }

    private func formattedDuration(at now: Date) -> String {
        let totalSeconds: Int
        if isPaused {
            totalSeconds = max(0, baseElapsedSeconds)
        } else if let iso = startedAtISO8601, let startDate = ISO8601DateFormatter().date(from: iso) {
            totalSeconds = max(baseElapsedSeconds, Int(now.timeIntervalSince(startDate)))
        } else {
            totalSeconds = max(0, baseElapsedSeconds)
        }

        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
#endif

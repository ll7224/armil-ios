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
                                // 1. Permission Mode (strictly default / auto / bypassPermissions)
                                permissionModeSection(session: session, isReadOnly: isReadOnly)

                                // 2. Account Switch
                                if let accounts = agent?.accounts, !accounts.isEmpty {
                                    accountSwitchSection(session: session, accounts: accounts, isReadOnly: isReadOnly)
                                }

                                // 3. Goal Mode with live 1s independent timer
                                goalModeSection(session: session, isReadOnly: isReadOnly)

                                // 4. Collaboration Toggle (`item.session.collaboration`)
                                collaborationSection(session: session, isReadOnly: isReadOnly)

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
        }
    }

    // MARK: - Sections

    private func permissionModeSection(session: CockpitSession, isReadOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            Text(appState.t("权限模式", "Permission Mode"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)

            VStack(spacing: ArmilSpacing.xs) {
                ForEach(PermissionMode.allCases, id: \.self) { mode in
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
        }
    }

    private func accountSwitchSection(session: CockpitSession, accounts: [String], isReadOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            Text(appState.t("引擎账号", "Engine Account"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)

            VStack(spacing: ArmilSpacing.xs) {
                ForEach(accounts, id: \.self) { account in
                    let isSelected = session.account == account
                    Button {
                        guard !isSelected else { return }
                        Task { await appState.switchAccount(session: session, account: account) }
                    } label: {
                        HStack {
                            Text(account)
                                .font(ArmilTypography.bodyLg)
                                .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textPrimary)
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
                    .disabled(isReadOnly)
                }
            }
        }
    }

    private func goalModeSection(session: CockpitSession, isReadOnly: Bool) -> some View {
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

                    // Codex Pause / Resume support
                    if session.agentId == EngineKind.localCodex.rawValue {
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

                    // Clear Goal (inline 2-step interrupt confirm when clearing a running `agy` Goal)
                    if SessionPolicy.requiresInterruptConfirmToClearGoal(session: session) {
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

                    if session.agentId == EngineKind.localCodex.rawValue {
                        TextField(appState.t("可选：Codex Token 预算（如 200000）", "Optional Codex token budget (e.g. 200000)"), text: $codexTokenBudgetText)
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

    private func collaborationSection(session: CockpitSession, isReadOnly: Bool) -> some View {
        let collab = session.collaboration
        let isEnabled = collab?.policy.enabled ?? session.collaborationEnabled
        let currentStrategy = collab?.policy.strategy ?? .auto
        let isPaused = collab?.paused ?? false
        let limitReached = collab?.limitReached ?? false
        let delegations = collab?.delegations ?? []
        let pendingApprovals = collab?.pendingApprovals ?? []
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

        return VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            HStack {
                Text(appState.t("多 Agent 协作", "Collaboration"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textSecondary)
                Spacer()
                if let used = collab?.chainDelegationsUsed, let maxCount = collab?.policy.maxDelegationsPerChain {
                    Text(appState.t("额度 \(used)/\(maxCount)", "Limit \(used)/\(maxCount)"))
                        .font(ArmilTypography.code)
                        .monospacedDigit()
                        .foregroundStyle(limitReached ? ArmilColors.stop : ArmilColors.textSecondary)
                }
            }

            VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                // 1. Master Enable Toggle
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

                if isEnabled {
                    Rectangle()
                        .fill(ArmilColors.border)
                        .frame(height: 1)

                    // 2. Strategy 3-way selector (auto / verify / dual_review)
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
                                        .overlay(
                                            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                .strokeBorder(isSelected ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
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

                    Rectangle()
                        .fill(ArmilColors.border)
                        .frame(height: 1)

                    // 3. One-tap Dispatch Verification / Dual Review
                    VStack(alignment: .leading, spacing: 6) {
                        Text(appState.t("一键补派", "Dispatch Now"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.textSecondary)

                        HStack(spacing: ArmilSpacing.xs) {
                            Button {
                                Task { await appState.dispatchDelegation(session: session, strategy: .verify) }
                            } label: {
                                Text(appState.t("补派兜底校验", "Dispatch Verify"))
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.accent)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: ArmilSpacing.minTouchTarget)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .fill(ArmilColors.accentSoft)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .strokeBorder(ArmilColors.accent.opacity(0.3), lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(isReadOnly)

                            Button {
                                Task { await appState.dispatchDelegation(session: session, strategy: .dualReview) }
                            } label: {
                                Text(appState.t("补派双引擎复核", "Dispatch Dual Review"))
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.accent)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: ArmilSpacing.minTouchTarget)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .fill(ArmilColors.accentSoft)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .strokeBorder(ArmilColors.accent.opacity(0.3), lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(isReadOnly)
                        }
                    }

                    // 4. Pause/Resume Auto-Reflow + Extend Limit
                    HStack(spacing: ArmilSpacing.xs) {
                        Button {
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
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .fill(ArmilColors.canvas)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(isReadOnly)

                        Button {
                            Task { await appState.extendCollaborationLimit(session: session) }
                        } label: {
                            Text(limitReached
                                 ? appState.t("已达上限 · 追加额度", "Limit Reached · Extend")
                                 : appState.t("追加额度", "Extend Limit"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(limitReached ? ArmilColors.onAccent : ArmilColors.textPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .fill(limitReached ? ArmilColors.accent : ArmilColors.canvas)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .strokeBorder(limitReached ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(isReadOnly)
                    }
                }

                // 5. Pending Delegation Approvals summary
                if !pendingApprovals.isEmpty {
                    Rectangle()
                        .fill(ArmilColors.border)
                        .frame(height: 1)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(appState.t("子任务待审批（\(pendingApprovals.count)）", "Pending Subtask Approvals (\(pendingApprovals.count))"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.stop)

                        ForEach(pendingApprovals) { approval in
                            HStack(spacing: ArmilSpacing.xs) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(approval.toolName)
                                        .font(ArmilTypography.code)
                                        .foregroundStyle(ArmilColors.textPrimary)
                                    if let detail = approval.command ?? approval.summary {
                                        Text(detail)
                                            .font(ArmilTypography.body)
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Button(appState.t("拒绝", "Deny")) {
                                    Task { await appState.denyDelegationTool(session: session, approval: approval, reason: nil) }
                                }
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.stop)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 34)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .fill(ArmilColors.stopSoft)
                                )
                                .buttonStyle(.plain)
                                .disabled(isReadOnly)

                                Button(appState.t("批准", "Approve")) {
                                    Task { await appState.approveDelegationTool(session: session, approval: approval) }
                                }
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.onAccent)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 34)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .fill(ArmilColors.accent)
                                )
                                .buttonStyle(.plain)
                                .disabled(isReadOnly)
                            }
                            .padding(ArmilSpacing.xs)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(ArmilColors.canvas)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .strokeBorder(ArmilColors.stop.opacity(0.35), lineWidth: 1)
                            )
                        }
                    }
                }

                // 6. Active & Recent Delegations List
                if !delegations.isEmpty {
                    Rectangle()
                        .fill(ArmilColors.border)
                        .frame(height: 1)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(appState.t("协作子任务（\(delegations.count)）", "Subtasks (\(delegations.count))"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.textSecondary)

                        ForEach(delegations) { item in
                            HStack(alignment: .top, spacing: ArmilSpacing.xs) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        ArmilTag(
                                            item.statusDisplayTitle,
                                            tone: item.isActive ? .accent : (item.status.lowercased() == "failed" ? .stop : .neutral)
                                        )
                                        if let agent = item.agentId, !agent.isEmpty {
                                            Text(agent)
                                                .font(ArmilTypography.code)
                                                .foregroundStyle(ArmilColors.textSecondary)
                                        }
                                    }
                                    Text(item.title)
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textPrimary)
                                        .lineLimit(2)
                                    if let summary = item.summary, !summary.isEmpty, summary != item.title {
                                        Text(ArmilMarkdownParser.plainSummary(summary))
                                            .font(ArmilTypography.body)
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer()
                                if item.isActive {
                                    Button(appState.t("取消", "Cancel")) {
                                        Task { await appState.cancelDelegation(session: session, delegationId: item.id) }
                                    }
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.stop)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 34)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .fill(ArmilColors.stopSoft)
                                    )
                                    .buttonStyle(.plain)
                                    .disabled(isReadOnly)
                                }
                            }
                            .padding(ArmilSpacing.xs)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(ArmilColors.canvas)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .strokeBorder(ArmilColors.border, lineWidth: 1)
                            )
                        }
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

#if canImport(SwiftUI)
import SwiftUI

/// Collaboration 3.0 Subtask Inspector & Intervention Sheet (§4.1, §5.2, §7.2):
/// - History tab: Chain execution summary, first-vs-current comparison, attempt execution facts
///   (requested vs engine-reported model, route tagged "上游未确认", usage strictly "未知" when absent, never 0),
///   fault classification (`403 client_not_allowed` never shown as credential expired), and findings.
/// - Basis tab: Collaboration origin, intent, expected outcome, locks, protection tier, and control audit log
///   (`mobile:*` displayed as "你（移动端）").
/// - Chat tab: Child session transcript + versioned supplementary input (`clientMessageId` + `{ revision, runNo, attemptNo }`)
///   supporting multi-turn follow-up while `task.owner == "user"` on `completed` / `needs_clarification`.
/// - Unified Intervention Bar via `POST /api/v1/delegations/:id/control` (`approve`, `deny`, `takeover`, `handback`,
///   `return`, `stop-relay`, `cancel`, `waive`, `reassign` from read-only `GET /api/v1/collaboration/routes`).
public struct DelegationInspectorSheet: View {
    public enum Tab: String, CaseIterable, Identifiable {
        case history
        case basis
        case chat

        public var id: String { rawValue }
    }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    public let workItemId: String
    public let delegationId: String

    @State private var selectedTab: Tab = .history
    @State private var isLoadingDetail: Bool = false
    @State private var showComparison: Bool = false
    @State private var showMoreActions: Bool = false
    @State private var showReassignPicker: Bool = false
    @State private var isLoadingRoutes: Bool = false
    @State private var showWaiveForm: Bool = false
    @State private var waiveReason: String = ""
    @State private var showReturnConfirm: Bool = false

    // Child supplementary input state (reuses `clientMessageId` across retries for idempotency)
    @State private var supplementText: String = ""
    @State private var pendingClientMessageId: String = UUID().uuidString
    @State private var isSendingSupplement: Bool = false

    public init(workItemId: String, delegationId: String) {
        self.workItemId = workItemId
        self.delegationId = delegationId
    }

    private var parentSession: CockpitSession? {
        appState.session(by: workItemId)
    }

    private var detail: DelegationDetailResponse? {
        appState.delegationDetailsById[delegationId]
    }

    private var currentDelegation: CollaborationDelegation? {
        let fromDetail = detail?.delegation
        let fromParent = parentSession?.collaboration?.delegations.first(where: { $0.id == delegationId })
        let chosen: CollaborationDelegation?
        if let fromDetail, let fromParent {
            let detailVer = (fromDetail.task?.revision ?? 0, fromDetail.task?.runNo ?? 0, fromDetail.task?.attemptNo ?? 0)
            let parentVer = (fromParent.task?.revision ?? 0, fromParent.task?.runNo ?? 0, fromParent.task?.attemptNo ?? 0)
            if parentVer > detailVer {
                chosen = fromParent
            } else if parentVer == detailVer,
                      fromDetail.startApprovalStatus == "pending",
                      fromParent.startApprovalStatus != "pending" {
                chosen = fromParent
            } else {
                chosen = fromDetail
            }
        } else {
            chosen = fromDetail ?? fromParent
        }
        guard let chosen else { return nil }
        return appState.sanitizedDelegation(chosen, workItemId: workItemId)
    }

    private var isReadOnly: Bool {
        parentSession?.status == .accepted || appState.isMutatingDisabled
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                if let session = parentSession, let delegation = currentDelegation {
                    VStack(spacing: 0) {
                        if let notice = appState.transientStatusNotice {
                            ArmilAlertBanner(message: notice, actionTitle: appState.t("关闭", "Dismiss"), isStopTone: false) {
                                appState.transientStatusNotice = nil
                            }
                        }

                        inspectorHeader(delegation: delegation)
                        tabSelectorBar()

                        Divider().overlay(ArmilColors.border)

                        ScrollView {
                            VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                                switch selectedTab {
                                case .history:
                                    historyTabContent(session: session, delegation: delegation)
                                case .basis:
                                    basisTabContent(delegation: delegation)
                                case .chat:
                                    childChatTabContent(delegation: delegation)
                                }
                            }
                            .padding(.horizontal, ArmilSpacing.md)
                            .padding(.vertical, ArmilSpacing.md)
                        }

                        if selectedTab == .chat, CollaborationV3Policy.canSupplementChildInput(delegation: delegation), !isReadOnly {
                            childSupplementComposer(session: session, delegation: delegation)
                        }

                        if delegation.isV3, !isReadOnly {
                            interventionFooter(session: session, delegation: delegation)
                        }
                    }
                } else if isLoadingDetail {
                    VStack(spacing: ArmilSpacing.sm) {
                        ProgressView()
                        Text(appState.t("正在加载协作子任务详情…", "Loading subtask details…"))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                    }
                } else {
                    VStack(spacing: ArmilSpacing.sm) {
                        Text(appState.t("未找到该协作子任务。", "Subtask not found."))
                            .font(ArmilTypography.bodyLg)
                            .foregroundStyle(ArmilColors.textSecondary)
                        Button(appState.t("刷新", "Refresh")) {
                            Task { await reloadAll() }
                        }
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.accent)
                    }
                }
            }
            .navigationTitle(appState.t("子任务透视", "Subtask Inspector"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("关闭", "Close")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await reloadAll() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .disabled(isLoadingDetail)
                    .accessibilityLabel(appState.t("刷新详情", "Refresh details"))
                }
            }
            .task {
                await reloadAll()
            }
        }
    }

    private func reloadAll() async {
        isLoadingDetail = true
        defer { isLoadingDetail = false }
        _ = await appState.refreshDelegationDetail(delegationId: delegationId)
        if let stageId = parentSession?.stageId {
            _ = await appState.refreshCollaborationRoutes(stageId: stageId)
        }
    }

    // MARK: - Header & Tab Switcher

    private func inspectorHeader(delegation: CollaborationDelegation) -> some View {
        let childAgent = delegation.agentId.flatMap { appState.agentDescriptor(for: $0) }
        let agentName = childAgent?.preferredDisplayName ?? delegation.task?.route?.name ?? delegation.agentId ?? delegation.engine ?? "Agent"
        let statusText = delegation.v3StatusTitle(language: appState.language)
        let statusTone: ArmilTag.Tone = {
            if delegation.status.lowercased() == "stop_unconfirmed" || delegation.status.lowercased() == "failed" || delegation.faultKind != nil {
                return .stop
            }
            if delegation.task?.isUserOwned == true || delegation.isActive || delegation.startApprovalStatus == "pending" || !(delegation.task?.hold?.isEmpty ?? true) {
                return .accent
            }
            return .neutral
        }()
        let modeText = delegation.mode == "write"
            ? appState.t("可写", "Write")
            : appState.t("只读", "Readonly")

        return VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            HStack(spacing: 6) {
                AgentBrandIconView(
                    agent: childAgent,
                    fallbackAgentId: delegation.engine ?? delegation.agentId ?? "",
                    size: 15,
                    color: ArmilColors.textPrimary
                )
                Text(agentName)
                    .font(ArmilTypography.bodyLgMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(1)
                ArmilTag(statusText, tone: statusTone)
                ArmilTag(modeText, tone: delegation.mode == "write" ? .stop : .neutral)
                if let route = delegation.task?.route {
                    ArmilTag(route.tierBadgeTitle(language: appState.language), tone: .neutral)
                }
                Spacer(minLength: 0)
            }

            Text(delegation.title)
                .font(ArmilTypography.bodyLg)
                .foregroundStyle(ArmilColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if let fault = delegation.faultKind ?? delegation.task?.lastFault {
                HStack(spacing: 6) {
                    ArmilTag(fault.displayTitle(language: appState.language), tone: .stop)
                    if fault == .clientNotAllowed {
                        Text(appState.t("渠道拒绝当前客户端，并非账号凭据失效", "Channel rejected client — not an auth expiry"))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if let hold = delegation.task?.hold?.trimmingCharacters(in: .whitespacesAndNewlines), !hold.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(ArmilColors.stop)
                        .padding(.top, 2)
                    Text(appState.t("挂起待确认：\(hold)", "On hold: \(hold)"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.stop)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(ArmilSpacing.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                        .fill(ArmilColors.stopSoft)
                )
            }
        }
        .padding(.horizontal, ArmilSpacing.md)
        .padding(.top, ArmilSpacing.sm)
        .padding(.bottom, ArmilSpacing.xs)
    }

    private func tabSelectorBar() -> some View {
        HStack(spacing: 6) {
            tabPill(.history, title: appState.t("执行历史", "History"))
            tabPill(.basis, title: appState.t("决策与审计", "Basis & Log"))
            tabPill(.chat, title: appState.t("子会话", "Child Chat"))
        }
        .padding(.horizontal, ArmilSpacing.md)
        .padding(.bottom, ArmilSpacing.xs)
    }

    private func tabPill(_ tab: Tab, title: String) -> some View {
        let isSelected = selectedTab == tab
        return Button {
            withAnimation(.easeOut(duration: 0.14)) {
                selectedTab = tab
            }
        } label: {
            Text(title)
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(isSelected ? ArmilColors.onAccent : ArmilColors.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 38)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                        .fill(isSelected ? ArmilColors.accent : ArmilColors.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                        .strokeBorder(isSelected ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tab 1: Execution History

    @ViewBuilder
    private func historyTabContent(session: CockpitSession, delegation: CollaborationDelegation) -> some View {
        let attempts = resolvedAttempts(current: delegation)
        let summary = detail?.chainSummary ?? session.collaboration?.activeChainSummary

        if let summary {
            VStack(alignment: .leading, spacing: 4) {
                Text(appState.t("协作链统计", "Chain Execution Summary"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textSecondary)
                Text(CollaborationV3Formatter.chainHeaderText(
                    summary: summary,
                    activeRecoveries: delegation.task?.recoveries,
                    maxRecoveries: session.collaboration?.policy.effectiveMaxRecoveries,
                    language: appState.language
                ))
                .font(ArmilTypography.code)
                .monospacedDigit()
                .foregroundStyle(ArmilColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(ArmilSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .strokeBorder(ArmilColors.border, lineWidth: 1)
            )
        }

        if attempts.count > 1, let first = attempts.first, let latest = attempts.last {
            firstVsCurrentCard(first: first, latest: latest)
        }

        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            Text(appState.t("执行记录（\(attempts.count) 次）", "Attempts (\(attempts.count))"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)

            ForEach(Array(attempts.enumerated()), id: \.offset) { index, item in
                attemptCard(item, index: index, isLatest: index == attempts.count - 1)
            }
        }
    }

    private func resolvedAttempts(current: CollaborationDelegation) -> [CollaborationDelegation] {
        if let list = detail?.attempts, !list.isEmpty {
            return list
        }
        return [current]
    }

    private func firstVsCurrentCard(first: CollaborationDelegation, latest: CollaborationDelegation) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    showComparison.toggle()
                }
            } label: {
                HStack {
                    Text(appState.t("首次 vs 当前对比", "First vs Current"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textPrimary)
                    Spacer()
                    Image(systemName: showComparison ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ArmilColors.textSecondary)
                }
                .frame(minHeight: 36)
            }
            .buttonStyle(.plain)

            if showComparison {
                VStack(alignment: .leading, spacing: 6) {
                    comparisonRow(
                        label: appState.t("首次", "First"),
                        model: CollaborationV3Formatter.modelSummary(for: first, language: appState.language),
                        route: CollaborationV3Formatter.routeSummary(for: first, language: appState.language),
                        usage: CollaborationV3Formatter.attemptUsageText(for: first, language: appState.language)
                    )
                    Divider().overlay(ArmilColors.border)
                    comparisonRow(
                        label: appState.t("当前", "Current"),
                        model: CollaborationV3Formatter.modelSummary(for: latest, language: appState.language),
                        route: CollaborationV3Formatter.routeSummary(for: latest, language: appState.language),
                        usage: CollaborationV3Formatter.attemptUsageText(for: latest, language: appState.language)
                    )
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

    private func comparisonRow(label: String, model: String, route: String, usage: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.accent)
            Text(model)
                .font(ArmilTypography.code)
                .foregroundStyle(ArmilColors.textPrimary)
            Text(route)
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textSecondary)
            Text(usage)
                .font(ArmilTypography.code)
                .monospacedDigit()
                .foregroundStyle(ArmilColors.textSecondary)
        }
    }

    private func attemptCard(_ item: CollaborationDelegation, index: Int, isLatest: Bool) -> some View {
        let runLabel: String = {
            if let t = item.task {
                return appState.t("第 \(t.runNo) 轮 · 尝试 #\(t.attemptNo)", "Run \(t.runNo) · Attempt #\(t.attemptNo)")
            }
            return appState.t("尝试 #\(index + 1)", "Attempt #\(index + 1)")
        }()
        let modelLine = CollaborationV3Formatter.modelSummary(for: item, language: appState.language)
        let routeLine = CollaborationV3Formatter.routeSummary(for: item, language: appState.language)
        let usageLine = CollaborationV3Formatter.attemptUsageText(for: item, language: appState.language)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(runLabel)
                    .font(ArmilTypography.code)
                    .monospacedDigit()
                    .foregroundStyle(ArmilColors.textSecondary)
                if isLatest {
                    ArmilTag(appState.t("当前", "Current"), tone: .accent)
                }
                Spacer()
                ArmilTag(
                    item.v3StatusTitle(language: appState.language),
                    tone: item.faultKind != nil || item.status.lowercased() == "failed" || item.status.lowercased() == "stop_unconfirmed"
                        ? .stop
                        : (item.isActive ? .accent : .neutral)
                )
            }

            if let fault = item.faultKind ?? item.task?.lastFault {
                ArmilTag(fault.displayTitle(language: appState.language), tone: .stop)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(modelLine)
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(routeLine)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(usageLine)
                    .font(ArmilTypography.code)
                    .monospacedDigit()
                    .foregroundStyle(ArmilColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let actionNote = item.task?.lastAction, !actionNote.isEmpty {
                Text(appState.t("调度动作：\(actionNote)", "Action: \(actionNote)"))
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
            }

            if let err = item.error?.trimmingCharacters(in: .whitespacesAndNewlines), !err.isEmpty {
                Text(err)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.stop)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let conclusion = item.conclusion?.trimmingCharacters(in: .whitespacesAndNewlines), !conclusion.isEmpty {
                Text(ArmilMarkdownParser.plainSummary(conclusion))
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(4)
            }

            if let findings = item.task?.findings, !findings.isEmpty {
                Divider().overlay(ArmilColors.border)
                VStack(alignment: .leading, spacing: 4) {
                    Text(appState.t("主 Agent 处理记录（\(findings.count)）", "Findings (\(findings.count))"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)
                    ForEach(findings) { finding in
                        findingRow(finding)
                    }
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
                .strokeBorder(isLatest ? ArmilColors.accent.opacity(0.4) : ArmilColors.border, lineWidth: 1)
        )
    }

    private func findingRow(_ finding: CollaborationFinding) -> some View {
        let badge: String = {
            switch finding.decision {
            case "adopted": return appState.t("已采纳", "Adopted")
            case "rejected": return appState.t("不采纳", "Rejected")
            default: return appState.t("待处理", "Pending")
            }
        }()
        let tone: ArmilTag.Tone = finding.isSatisfied ? .accent : .neutral

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                ArmilTag(badge, tone: tone)
                Text(finding.evidence)
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(2)
            }
            if !finding.reason.isEmpty {
                Text(finding.reason)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
            }
            if let verification = finding.verification, !verification.isEmpty {
                Text(appState.t("验证：\(verification)", "Verification: \(verification)"))
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textSecondary)
            }
        }
        .padding(ArmilSpacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                .fill(ArmilColors.canvas)
        )
    }

    // MARK: - Tab 2: Decision Basis & Control Audit Log

    @ViewBuilder
    private func basisTabContent(delegation: CollaborationDelegation) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            Text(appState.t("决策依据", "Decision Basis"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)

            VStack(alignment: .leading, spacing: 8) {
                if let t = delegation.task {
                    basisLine(appState.t("发起来源", "Origin"), CollaborationV3Formatter.originDisplayName(t.origin, language: appState.language))
                    basisLine(appState.t("当前控制权", "Owner"), t.isUserOwned ? appState.t("由你接管", "User (Taken Over)") : appState.t("主 Agent / 自动协调", "Main Agent"))
                    basisLine(appState.t("任务版本", "Version"), "v\(t.revision) · run \(t.runNo) · attempt #\(t.attemptNo)")
                    basisLine(appState.t("自动接力", "Auto Relay"), t.relayStopped == true ? appState.t("已停止接力", "Stopped") : appState.t("启用（已恢复 \(t.recoveries) 次）", "Active (\(t.recoveries) recoveries)"))
                    basisLine(appState.t("最低保护等级", "Min Protection"), "L\(t.minProtection)")
                    if let locks = t.locks, !locks.isEmpty {
                        let lockParts = [
                            locks.agentId.map { "agent=\($0)" },
                            locks.model.map { "model=\($0)" },
                            locks.effort.map { "effort=\($0)" },
                            locks.routeLabel.map { "route=\($0)" }
                        ].compactMap { $0 }.joined(separator: " · ")
                        basisLine(appState.t("锁定约束", "Locks"), lockParts)
                    }
                    if let intent = t.intent, !intent.isEmpty {
                        basisLine(appState.t("委派意图", "Intent"), intent)
                    }
                    if let expected = t.expected, !expected.isEmpty {
                        basisLine(appState.t("预期产出", "Expected"), expected)
                    }
                }
                if let trigger = delegation.triggerReason, !trigger.isEmpty {
                    basisLine(appState.t("触发原因", "Trigger"), trigger)
                }
                if let verification = delegation.readonlyVerification {
                    basisLine(appState.t("只读核验", "Readonly Check"), verification)
                }
                if let breaches = delegation.readonlyBreachFiles, !breaches.isEmpty {
                    basisLine(appState.t("越界改动", "Breach Files"), breaches.joined(separator: ", "), isStop: true)
                }
            }
            .padding(ArmilSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .strokeBorder(ArmilColors.border, lineWidth: 1)
            )
        }

        let controls = detail?.controls ?? []
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            Text(appState.t("干预操作记录（\(controls.count)）", "Control Audit Log (\(controls.count))"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)

            if controls.isEmpty {
                Text(appState.t("暂无人工或自动干预记录。", "No control actions recorded yet."))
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
                    ForEach(controls) { entry in
                        controlLogRow(entry)
                    }
                }
            }
        }
    }

    private func basisLine(_ label: String, _ value: String, isStop: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)
            Text(value)
                .font(ArmilTypography.body)
                .foregroundStyle(isStop ? ArmilColors.stop : ArmilColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func controlLogRow(_ entry: DelegationControlLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                ArmilTag(CollaborationV3Formatter.actorDisplayName(entry.actor, language: appState.language), tone: entry.actor.hasPrefix("mobile:") ? .accent : .neutral)
                Text(entry.command.action.displayTitle(language: appState.language))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                Spacer()
                Text("v\(entry.command.revision)·r\(entry.command.runNo)·#\(entry.command.attemptNo)")
                    .font(ArmilTypography.code)
                    .monospacedDigit()
                    .foregroundStyle(ArmilColors.textSecondary)
            }
            if let reason = entry.command.reason, !reason.isEmpty {
                Text(reason)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
            }
            Text(entry.at)
                .font(ArmilTypography.code)
                .foregroundStyle(ArmilColors.textSecondary)
        }
        .padding(ArmilSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .strokeBorder(ArmilColors.border, lineWidth: 1)
        )
    }

    // MARK: - Tab 3: Child Session Transcript & Versioned Supplementary Input

    @ViewBuilder
    private func childChatTabContent(delegation: CollaborationDelegation) -> some View {
        let turns = detail?.childSession?.turns ?? []
        let supplements = delegation.task?.supplements ?? []

        if delegation.task?.isUserOwned == true && (delegation.status.lowercased() == "completed" || delegation.status.lowercased() == "needs_clarification") {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ArmilColors.accent)
                    .padding(.top, 2)
                Text(appState.t(
                    "已由你接管且本轮已结束。可继续在下方追问补充；满意后点击底部「回传结果」或「交还继续」。",
                    "Taken over & turn completed. Continue multi-turn follow-up below, or Return Result / Hand Back."
                ))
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

        if let instruction = delegation.instruction?.trimmingCharacters(in: .whitespacesAndNewlines), !instruction.isEmpty, turns.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(appState.t("委派指令", "Delegation Prompt"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textSecondary)
                Text(instruction)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(ArmilSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.surface)
            )
        }

        if turns.isEmpty {
            if let preview = delegation.livePreview, !preview.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(appState.t("实时进展", "Live Activity"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)
                    Text(preview)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textPrimary)
                }
                .padding(ArmilSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.surface)
                )
            } else {
                Text(appState.t("子会话尚无对话记录。", "No child session turns yet."))
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
            }
        } else {
            ForEach(turns) { turn in
                childTurnCard(turn)
            }
        }

        if !supplements.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(appState.t("已提交补充指令（\(supplements.count)）", "Sent Supplements (\(supplements.count))"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textSecondary)
                ForEach(supplements) { sup in
                    HStack(alignment: .top, spacing: 6) {
                        ArmilTag(appState.t("已送达", "Delivered"), tone: .accent)
                        Text(sup.text)
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(ArmilSpacing.xs)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                            .fill(ArmilColors.surface)
                    )
                }
            }
        }
    }

    private func childTurnCard(_ turn: SessionTurn) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            Text(appState.t("第 \(turn.round) 轮", "Round \(turn.round)"))
                .font(ArmilTypography.code)
                .monospacedDigit()
                .foregroundStyle(ArmilColors.textSecondary)

            ForEach(turn.events) { event in
                if event.kind == "user" {
                    Text(event.text)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .padding(ArmilSpacing.xs)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                .fill(ArmilColors.accentSoft)
                        )
                } else if event.kind == "tool" {
                    HStack(spacing: 6) {
                        Image(systemName: "terminal")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(ArmilColors.textSecondary)
                        Text(event.text)
                            .font(ArmilTypography.code)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .lineLimit(2)
                    }
                } else if event.kind == "error" {
                    Text(event.text)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.stop)
                } else if !event.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ArmilMarkdownView(event.text)
                }
            }
        }
        .padding(ArmilSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .strokeBorder(ArmilColors.border, lineWidth: 1)
        )
    }

    private func childSupplementComposer(session: CockpitSession, delegation: CollaborationDelegation) -> some View {
        let canSend = !isSendingSupplement && !supplementText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(spacing: 0) {
            Divider().overlay(ArmilColors.border)
            HStack(alignment: .bottom, spacing: ArmilSpacing.xs) {
                TextField(
                    delegation.task?.isUserOwned == true
                        ? appState.t("继续追问或向子任务补充要求…", "Follow up or guide this subtask…")
                        : appState.t("向运行中的子任务补充指令…", "Send supplementary instruction…"),
                    text: $supplementText,
                    axis: .vertical
                )
                .font(ArmilTypography.body)
                .lineLimit(1...4)
                .padding(.horizontal, ArmilSpacing.sm)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                )

                Button {
                    let body = supplementText
                    let msgId = pendingClientMessageId
                    Task {
                        isSendingSupplement = true
                        defer { isSendingSupplement = false }
                        let ok = await appState.sendDelegationSupplement(
                            session: session,
                            delegation: delegation,
                            body: body,
                            clientMessageId: msgId
                        )
                        if ok {
                            supplementText = ""
                            pendingClientMessageId = UUID().uuidString
                        }
                    }
                } label: {
                    if isSendingSupplement {
                        ProgressView()
                            .tint(ArmilColors.onAccent)
                            .frame(width: 44, height: 44)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(ArmilColors.onAccent)
                            .frame(width: 44, height: 44)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.accent)
                )
                .buttonStyle(.plain)
                .disabled(!canSend)
                .opacity(canSend ? 1.0 : 0.45)
            }
            .padding(.horizontal, ArmilSpacing.md)
            .padding(.vertical, ArmilSpacing.xs)
            .background(ArmilColors.canvas)
        }
    }

    // MARK: - Unified V3 Intervention Footer (`POST /api/v1/delegations/:id/control`)

    private func interventionFooter(session: CockpitSession, delegation: CollaborationDelegation) -> some View {
        let isBusy = appState.busyDelegationIds.contains(delegation.id)
        let isPendingStart = delegation.startApprovalStatus == "pending"

        return VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            Divider().overlay(ArmilColors.border)

            if showReassignPicker, let task = delegation.task {
                reassignPickerTray(session: session, delegation: delegation, task: task, isBusy: isBusy)
            }

            if showWaiveForm {
                waiveFormTray(session: session, delegation: delegation, isBusy: isBusy)
            }

            if showReturnConfirm {
                returnConfirmTray(session: session, delegation: delegation, isBusy: isBusy)
            }

            if showMoreActions {
                moreInterventionsTray(session: session, delegation: delegation, isBusy: isBusy)
            }

            // Primary action bar
            HStack(spacing: ArmilSpacing.xs) {
                if isPendingStart {
                    actionButton(
                        title: appState.t("拒绝", "Deny"),
                        style: .stopSoft,
                        disabled: isBusy
                    ) {
                        Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .deny) }
                    }
                    actionButton(
                        title: appState.t("改选", "Reassign"),
                        style: .neutral,
                        disabled: isBusy
                    ) {
                        openReassignPicker(stageId: session.stageId)
                    }
                    actionButton(
                        title: appState.t("批准本次", "Approve"),
                        style: .accent,
                        disabled: isBusy
                    ) {
                        Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .approve) }
                    }
                } else {
                    if CollaborationV3Policy.canTakeover(delegation: delegation) {
                        actionButton(
                            title: appState.t("接管", "Take Over"),
                            style: .accent,
                            disabled: isBusy
                        ) {
                            Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .takeover) }
                        }
                    } else if CollaborationV3Policy.canHandback(delegation: delegation) {
                        actionButton(
                            title: appState.t("交还继续", "Hand Back"),
                            style: .neutral,
                            disabled: isBusy
                        ) {
                            Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .handback) }
                        }
                    }

                    if CollaborationV3Policy.canReturnResult(delegation: delegation) {
                        actionButton(
                            title: appState.t("回传结果", "Return"),
                            style: .accent,
                            disabled: isBusy
                        ) {
                            withAnimation(.easeOut(duration: 0.14)) {
                                showReturnConfirm.toggle()
                                showReassignPicker = false
                                showWaiveForm = false
                            }
                        }
                    }

                    actionButton(
                        title: showMoreActions ? appState.t("收起干预", "Hide") : appState.t("干预", "Intervene"),
                        style: .neutral,
                        disabled: isBusy
                    ) {
                        withAnimation(.easeOut(duration: 0.14)) {
                            showMoreActions.toggle()
                            if !showMoreActions {
                                showReassignPicker = false
                                showWaiveForm = false
                                showReturnConfirm = false
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, ArmilSpacing.md)
            .padding(.bottom, ArmilSpacing.sm)
        }
        .background(ArmilColors.canvas)
    }

    private func moreInterventionsTray(session: CockpitSession, delegation: CollaborationDelegation, isBusy: Bool) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            HStack(spacing: ArmilSpacing.xs) {
                if delegation.task?.waived != true && delegation.deliveredToParent != true {
                    actionButton(
                        title: appState.t("本次改派", "Reassign"),
                        style: .neutral,
                        disabled: isBusy
                    ) {
                        openReassignPicker(stageId: session.stageId)
                    }
                }
                if CollaborationV3Policy.canStopRelay(delegation: delegation) {
                    actionButton(
                        title: appState.t("停止接力", "Stop Relay"),
                        style: .neutral,
                        disabled: isBusy
                    ) {
                        Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .stopRelay) }
                    }
                }
                if CollaborationV3Policy.canWaive(delegation: delegation) {
                    actionButton(
                        title: appState.t("撤销要求", "Waive"),
                        style: .stopSoft,
                        disabled: isBusy
                    ) {
                        withAnimation(.easeOut(duration: 0.14)) {
                            showWaiveForm.toggle()
                            showReassignPicker = false
                            showReturnConfirm = false
                        }
                    }
                }
            }

            if CollaborationV3Policy.canCancel(delegation: delegation) {
                TwoStepConfirmButton(
                    title: appState.t("终止子任务", "Cancel Subtask"),
                    confirmTitle: appState.t("再次点击确认终止", "Tap Again to Cancel"),
                    isDestructive: true,
                    isDisabled: isBusy,
                    isBusy: isBusy
                ) {
                    Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .cancel) }
                }
            }
        }
        .padding(.horizontal, ArmilSpacing.md)
    }

    private func openReassignPicker(stageId: String) {
        withAnimation(.easeOut(duration: 0.14)) {
            showReassignPicker.toggle()
            showWaiveForm = false
            showReturnConfirm = false
        }
        if showReassignPicker {
            Task {
                isLoadingRoutes = true
                defer { isLoadingRoutes = false }
                _ = await appState.refreshCollaborationRoutes(stageId: stageId)
            }
        }
    }

    private func reassignPickerTray(
        session: CockpitSession,
        delegation: CollaborationDelegation,
        task: CollaborationTask,
        isBusy: Bool
    ) -> some View {
        let allRoutes = appState.collaborationRoutesByStageId[session.stageId] ?? []
        let candidates = CollaborationV3Policy.filterReassignCandidates(
            routes: allRoutes,
            policy: session.collaboration?.policy,
            task: task
        )

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(appState.t("选择改派组合（≤ L\(task.minProtection)）", "Reassign Route (≤ L\(task.minProtection))"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                Spacer()
                Button(appState.t("收起", "Close")) {
                    showReassignPicker = false
                }
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textSecondary)
            }

            if isLoadingRoutes && candidates.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, ArmilSpacing.xs)
            } else if candidates.isEmpty {
                Text(appState.t("当前没有满足保护等级与策略授权的可用候选组合。", "No authorized routes match the protection tier and locks."))
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(candidates) { route in
                            let isCurrentRoute = task.route?.id == route.id
                            Button {
                                Task {
                                    let ok = await appState.controlDelegation(
                                        session: session,
                                        delegation: delegation,
                                        action: .reassign,
                                        routeId: route.id
                                    )
                                    if ok { showReassignPicker = false }
                                }
                            } label: {
                                HStack(spacing: ArmilSpacing.xs) {
                                    AgentBrandIconView(engine: route.engine, size: 14, color: ArmilColors.textPrimary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(route.name)
                                                .font(ArmilTypography.bodyMedium)
                                                .foregroundStyle(ArmilColors.textPrimary)
                                            ArmilTag(route.tierBadgeTitle(language: appState.language), tone: .neutral)
                                            if isCurrentRoute {
                                                ArmilTag(appState.t("当前", "Current"), tone: .accent)
                                            }
                                        }
                                        let modelText = route.model == "default"
                                            ? appState.t("引擎默认", "Engine Default")
                                            : route.model
                                        let detailLine = [modelText, route.effort, route.accountLabel, route.routeLabel]
                                            .compactMap { $0 }
                                            .filter { !$0.isEmpty }
                                            .joined(separator: " · ")
                                        Text("\(detailLine)\(appState.t("（上游未确认）", " (Unconfirmed)"))")
                                            .font(ArmilTypography.code)
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .lineLimit(2)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(ArmilSpacing.xs)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .fill(ArmilColors.surface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(isBusy)
                        }
                    }
                }
                .frame(maxHeight: 200)
            }
        }
        .padding(.horizontal, ArmilSpacing.md)
    }

    private func waiveFormTray(session: CockpitSession, delegation: CollaborationDelegation, isBusy: Bool) -> some View {
        let trimmed = waiveReason.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 6) {
            Text(appState.t("撤销本次协作要求（必须填写原因）", "Waive requirement (reason required)"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.stop)
            TextField(appState.t("输入撤销原因…", "Enter waive reason…"), text: $waiveReason)
                .font(ArmilTypography.body)
                .padding(ArmilSpacing.xs)
                .frame(minHeight: ArmilSpacing.minTouchTarget)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                        .fill(ArmilColors.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                )
            HStack(spacing: ArmilSpacing.xs) {
                actionButton(title: appState.t("取消", "Cancel"), style: .neutral, disabled: isBusy) {
                    showWaiveForm = false
                }
                actionButton(title: appState.t("确认撤销", "Confirm Waive"), style: .stop, disabled: isBusy || trimmed.isEmpty) {
                    let reason = trimmed
                    Task {
                        let ok = await appState.controlDelegation(
                            session: session,
                            delegation: delegation,
                            action: .waive,
                            reason: reason
                        )
                        if ok {
                            waiveReason = ""
                            showWaiveForm = false
                        }
                    }
                }
            }
        }
        .padding(.horizontal, ArmilSpacing.md)
    }

    private func returnConfirmTray(session: CockpitSession, delegation: CollaborationDelegation, isBusy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(appState.t("确认将以下结论回传给主 Agent", "Confirm returning conclusion to main agent"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textPrimary)
            if let conclusion = delegation.conclusion, !conclusion.isEmpty {
                Text(ArmilMarkdownParser.plainSummary(conclusion))
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .lineLimit(3)
                    .padding(ArmilSpacing.xs)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                            .fill(ArmilColors.surface)
                    )
            }
            HStack(spacing: ArmilSpacing.xs) {
                actionButton(title: appState.t("取消", "Cancel"), style: .neutral, disabled: isBusy) {
                    showReturnConfirm = false
                }
                actionButton(title: appState.t("确认回传", "Confirm Return"), style: .accent, disabled: isBusy) {
                    Task {
                        let ok = await appState.controlDelegation(
                            session: session,
                            delegation: delegation,
                            action: .returnResult
                        )
                        if ok { showReturnConfirm = false }
                    }
                }
            }
        }
        .padding(.horizontal, ArmilSpacing.md)
    }

    private enum ActionButtonStyle {
        case accent
        case neutral
        case stop
        case stopSoft
    }

    private func actionButton(title: String, style: ActionButtonStyle, disabled: Bool, action: @escaping () -> Void) -> some View {
        let fg: Color
        let bg: Color
        let border: Color
        switch style {
        case .accent:
            fg = ArmilColors.onAccent
            bg = ArmilColors.accent
            border = ArmilColors.accent
        case .neutral:
            fg = ArmilColors.textPrimary
            bg = ArmilColors.surface
            border = ArmilColors.border
        case .stop:
            fg = ArmilColors.onStop
            bg = ArmilColors.stop
            border = ArmilColors.stop
        case .stopSoft:
            fg = ArmilColors.stop
            bg = ArmilColors.stopSoft
            border = ArmilColors.stop.opacity(0.35)
        }

        return Button(action: action) {
            Text(title)
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(fg)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(minHeight: ArmilSpacing.minTouchTarget)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(bg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .strokeBorder(border, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1.0)
    }
}
#endif

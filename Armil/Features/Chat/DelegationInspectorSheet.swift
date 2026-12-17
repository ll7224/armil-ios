#if canImport(SwiftUI)
import SwiftUI

/// Collaboration 3.0 Subtask Inspector & Intervention Sheet (§4.1, §5.2, §7.2):
/// - Wraps `DelegationInspectorContent` in a standalone modal `NavigationStack` when opened from
///   Focus Queue or `ChatInlineActionDock`.
/// - `SubtasksOverviewSheet` pushes `DelegationInspectorContent` directly onto its own `NavigationStack`
///   for native edge-swipe back navigation without double-sheet dismissal races.
public struct DelegationInspectorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    public let workItemId: String
    public let delegationId: String

    public init(workItemId: String, delegationId: String) {
        self.workItemId = workItemId
        self.delegationId = delegationId
    }

    public var body: some View {
        NavigationStack {
            DelegationInspectorContent(
                workItemId: workItemId,
                delegationId: delegationId,
                showCloseButton: true,
                onClose: { dismiss() }
            )
            .environment(appState)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

/// Core Subtask Inspector screen (usable both pushed inside `SubtasksOverviewSheet` and standalone via `DelegationInspectorSheet`):
/// - Compact 2-line header (single status tag + quiet metadata strip); fault & hold banners scroll naturally with content.
/// - Native iOS segmented tab bar (`执行历史` / `决策与审计` / `子会话`).
/// - Structured key-value execution facts (requested vs engine-reported model, route tagged "上游未确认",
///   usage strictly "未知" when absent, never 0, and `403 client_not_allowed` never shown as credential expired).
/// - Clean bottom intervention bar + native `Menu` + dedicated sheets for Reassign, Return, and Waive (zero inline tray pile-ups).
public struct DelegationInspectorContent: View {
    public enum Tab: String, CaseIterable, Identifiable {
        case history
        case basis
        case chat

        public var id: String { rawValue }
    }

    @Environment(AppState.self) private var appState

    public let workItemId: String
    public let delegationId: String
    public let showCloseButton: Bool
    public let onClose: (() -> Void)?

    @State private var selectedTab: Tab = .history
    @State private var isLoadingDetail: Bool = false
    @State private var showComparison: Bool = false
    @State private var showReassignSheet: Bool = false
    @State private var showWaiveSheet: Bool = false
    @State private var showReturnSheet: Bool = false
    @State private var showCancelConfirm: Bool = false

    // Child supplementary input state (reuses `clientMessageId` across retries for idempotency)
    @State private var supplementText: String = ""
    @State private var pendingClientMessageId: String = UUID().uuidString
    @State private var isSendingSupplement: Bool = false

    public init(
        workItemId: String,
        delegationId: String,
        showCloseButton: Bool = false,
        onClose: (() -> Void)? = nil
    ) {
        self.workItemId = workItemId
        self.delegationId = delegationId
        self.showCloseButton = showCloseButton
        self.onClose = onClose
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
        ZStack {
            ArmilColors.canvas.ignoresSafeArea()

            if let session = parentSession, let delegation = currentDelegation {
                VStack(spacing: 0) {
                    if let notice = appState.transientStatusNotice {
                        ArmilAlertBanner(message: notice, actionTitle: appState.t("关闭", "Dismiss"), isStopTone: false) {
                            appState.transientStatusNotice = nil
                        }
                    }

                    // Compact 2-line header + Native iOS Segmented Control
                    inspectorHeader(delegation: delegation)

                    Picker("", selection: $selectedTab) {
                        Text(appState.t("执行历史", "History")).tag(Tab.history)
                        Text(appState.t("决策与审计", "Basis & Log")).tag(Tab.basis)
                        Text(appState.t("子会话", "Child Chat")).tag(Tab.chat)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, ArmilSpacing.md)
                    .padding(.bottom, ArmilSpacing.sm)

                    Rectangle()
                        .fill(ArmilColors.border)
                        .frame(height: 1)

                    ScrollView {
                        VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                            // Fault & Hold callouts live inside the scroll view so the fixed header stays lean
                            topScrollAlerts(delegation: delegation)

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
                    .refreshable {
                        await reloadAll()
                    }

                    let showV3Footer = delegation.isV3 && !isReadOnly
                    let showV2CancelFooter = !delegation.isV3 && delegation.isActive && !isReadOnly
                    let showSupplementBar = selectedTab == .chat
                        && CollaborationV3Policy.canSupplementChildInput(delegation: delegation)
                        && !isReadOnly

                    if showSupplementBar {
                        childSupplementComposer(
                            session: session,
                            delegation: delegation,
                            isBottomMost: !showV3Footer && !showV2CancelFooter
                        )
                    }

                    if showV3Footer {
                        interventionFooter(session: session, delegation: delegation)
                    } else if showV2CancelFooter {
                        legacyV2Footer(session: session, delegation: delegation)
                    }
                }
                .sheet(isPresented: $showReassignSheet) {
                    if let task = delegation.task {
                        DelegationReassignSheet(
                            session: session,
                            delegation: delegation,
                            task: task
                        )
                        .environment(appState)
                    }
                }
                .sheet(isPresented: $showWaiveSheet) {
                    DelegationWaiveSheet(session: session, delegation: delegation)
                        .environment(appState)
                }
                .sheet(isPresented: $showReturnSheet) {
                    DelegationReturnSheet(session: session, delegation: delegation)
                        .environment(appState)
                }
                .confirmationDialog(
                    appState.t("确认终止该协作子任务？", "Cancel this subtask?"),
                    isPresented: $showCancelConfirm,
                    titleVisibility: .visible
                ) {
                    Button(appState.t("终止子任务", "Cancel Subtask"), role: .destructive) {
                        Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .cancel) }
                    }
                    Button(appState.t("取消", "Dismiss"), role: .cancel) {}
                } message: {
                    Text(appState.t("终止后当前执行轮次将停止，并记录到干预审计日志。", "The active run will stop and be recorded in the audit log."))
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
                    .frame(minHeight: ArmilSpacing.minTouchTarget)
                }
            }
        }
        .navigationTitle(appState.t("子任务透视", "Subtask Inspector"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showCloseButton, let onClose {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("关闭", "Close")) { onClose() }
                        .font(ArmilTypography.bodyMedium)
                }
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

    private func reloadAll() async {
        isLoadingDetail = true
        defer { isLoadingDetail = false }
        _ = await appState.refreshDelegationDetail(delegationId: delegationId)
        if let stageId = parentSession?.stageId {
            _ = await appState.refreshCollaborationRoutes(stageId: stageId)
        }
    }

    // MARK: - Compact Header (Zero Horizontal Tag Collision)

    private func inspectorHeader(delegation: CollaborationDelegation) -> some View {
        let childAgent = delegation.agentId.flatMap { appState.agentDescriptor(for: $0) }
        let agentName = childAgent?.preferredDisplayName
            ?? delegation.task?.route?.name
            ?? delegation.agentId
            ?? delegation.engine
            ?? "Agent"
        let statusText = delegation.v3StatusTitle(language: appState.language)
        let statusTone: ArmilTag.Tone = {
            let lower = delegation.status.lowercased()
            if lower == "stop_unconfirmed" || lower == "failed" || delegation.faultKind != nil || !(delegation.readonlyBreachFiles?.isEmpty ?? true) {
                return .stop
            }
            if delegation.startApprovalStatus == "pending" || !(delegation.task?.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                return .stop
            }
            if delegation.task?.isUserOwned == true || delegation.isActive {
                return .accent
            }
            return .neutral
        }()
        let permMode = CollaborationV3Policy.resolvedPermissionMode(delegation: delegation)
        let modeText = permMode.shortLabel(language: appState.language)

        return VStack(alignment: .leading, spacing: 6) {
            // Line 1: Agent identity + single primary status badge
            HStack(spacing: ArmilSpacing.xs) {
                AgentBrandIconView(
                    agent: childAgent,
                    fallbackAgentId: delegation.engine ?? delegation.agentId ?? "",
                    size: 16,
                    color: ArmilColors.textPrimary
                )
                Text(agentName)
                    .font(ArmilTypography.bodyLgMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: ArmilSpacing.xs)
                ArmilTag(statusText, tone: statusTone)
                    .fixedSize(horizontal: true, vertical: false)
            }

            // Line 2: Subtask title
            Text(delegation.title)
                .font(ArmilTypography.bodyLg)
                .foregroundStyle(ArmilColors.textPrimary)
                .lineLimit(2)

            // Line 3: Quiet metadata strip (mode · tier · version) — no competing boxes
            HStack(spacing: 6) {
                Text(modeText)
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(permMode == .write ? ArmilColors.stop : ArmilColors.textSecondary)

                if let route = delegation.task?.route {
                    Text("·")
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                    Text(route.tierBadgeTitle(language: appState.language))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                }

                if let task = delegation.task {
                    Text("·")
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                    Text("v\(task.revision) · #\(task.attemptNo)")
                        .font(ArmilTypography.code)
                        .monospacedDigit()
                        .foregroundStyle(ArmilColors.textSecondary)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, ArmilSpacing.md)
        .padding(.top, ArmilSpacing.sm)
        .padding(.bottom, ArmilSpacing.sm)
    }

    @ViewBuilder
    private func topScrollAlerts(delegation: CollaborationDelegation) -> some View {
        if let fault = delegation.faultKind ?? delegation.task?.lastFault {
            VStack(alignment: .leading, spacing: 4) {
                ArmilTag(fault.displayTitle(language: appState.language), tone: .stop)
                if fault == .clientNotAllowed {
                    Text(appState.t("渠道拒绝当前客户端，并非账号凭据失效。", "Channel rejected this client — not an auth expiry."))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(ArmilSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.stopSoft)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .strokeBorder(ArmilColors.stop.opacity(0.3), lineWidth: 1)
            )
        }

        if let hold = delegation.task?.hold?.trimmingCharacters(in: .whitespacesAndNewlines), !hold.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "pause.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ArmilColors.stop)
                    .padding(.top, 2)
                Text(appState.t("挂起待确认：\(hold)", "On hold: \(hold)"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.stop)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(ArmilSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.stopSoft)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .strokeBorder(ArmilColors.stop.opacity(0.3), lineWidth: 1)
            )
        }
    }

    // MARK: - Tab 1: Execution History

    @ViewBuilder
    private func historyTabContent(session: CockpitSession, delegation: CollaborationDelegation) -> some View {
        let attempts = resolvedAttempts(current: delegation)
        let summary = detail?.chainSummary ?? session.collaboration?.activeChainSummary

        if let summary {
            CollaborationMetricsStrip(
                items: CollaborationV3Formatter.chainMetrics(
                    summary: summary,
                    activeRecoveries: delegation.task?.recoveries,
                    maxRecoveries: session.collaboration?.policy.effectiveMaxRecoveries,
                    language: appState.language
                )
            )
        }

        if attempts.count > 1, let first = attempts.first, let latest = attempts.last {
            firstVsCurrentCard(first: first, latest: latest)
        }

        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            HStack {
                Text(appState.t("执行记录", "Attempts"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textSecondary)
                Text("\(attempts.count)")
                    .font(ArmilTypography.code)
                    .monospacedDigit()
                    .foregroundStyle(ArmilColors.textSecondary)
                Spacer()
            }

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
                ArmilHaptics.selection()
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
                .frame(minHeight: ArmilSpacing.minTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showComparison {
                Rectangle().fill(ArmilColors.border).frame(height: 1)

                VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                    comparisonBlock(
                        title: appState.t("首次尝试", "First Attempt"),
                        item: first
                    )
                    Rectangle().fill(ArmilColors.border).frame(height: 1)
                    comparisonBlock(
                        title: appState.t("当前尝试", "Current Attempt"),
                        item: latest
                    )
                }
                .padding(.top, 4)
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

    private func comparisonBlock(title: String, item: CollaborationDelegation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.accent)
            CollaborationKeyValueList(rows: [
                CollaborationMetaRow(
                    label: appState.t("模型", "Model"),
                    value: CollaborationV3Formatter.modelSummary(for: item, language: appState.language),
                    isCode: true
                ),
                CollaborationMetaRow(
                    label: appState.t("路由渠道", "Channel"),
                    value: CollaborationV3Formatter.routeSummary(for: item, language: appState.language)
                ),
                CollaborationMetaRow(
                    label: appState.t("执行用量", "Usage"),
                    value: CollaborationV3Formatter.attemptUsageText(for: item, language: appState.language),
                    isCode: true
                )
            ])
        }
    }

    private func attemptCard(_ item: CollaborationDelegation, index: Int, isLatest: Bool) -> some View {
        let runLabel: String = {
            if let t = item.task {
                return appState.t("第 \(t.runNo) 轮 · 尝试 #\(t.attemptNo)", "Run \(t.runNo) · Attempt #\(t.attemptNo)")
            }
            return appState.t("尝试 #\(index + 1)", "Attempt #\(index + 1)")
        }()
        let tone: CollaborationBadgeTone = {
            let lower = item.status.lowercased()
            if item.faultKind != nil || lower == "failed" || lower == "stop_unconfirmed" {
                return .stop
            }
            return item.isActive ? .accent : .neutral
        }()

        var rows: [CollaborationMetaRow] = [
            CollaborationMetaRow(
                label: appState.t("模型", "Model"),
                value: CollaborationV3Formatter.modelSummary(for: item, language: appState.language),
                isCode: true
            ),
            CollaborationMetaRow(
                label: appState.t("路由渠道", "Channel"),
                value: CollaborationV3Formatter.routeSummary(for: item, language: appState.language)
            ),
            CollaborationMetaRow(
                label: appState.t("执行用量", "Usage"),
                value: CollaborationV3Formatter.attemptUsageText(for: item, language: appState.language),
                isCode: true
            )
        ]
        if let actionNote = item.task?.lastAction, !actionNote.isEmpty {
            rows.append(CollaborationMetaRow(label: appState.t("调度动作", "Action"), value: actionNote))
        }

        return VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            HStack(spacing: 6) {
                Text(runLabel)
                    .font(ArmilTypography.code)
                    .monospacedDigit()
                    .foregroundStyle(ArmilColors.textPrimary)
                if isLatest {
                    ArmilTag(appState.t("当前", "Current"), tone: .accent)
                }
                Spacer()
                CollaborationStatusLabel(
                    title: item.v3StatusTitle(language: appState.language),
                    tone: tone
                )
            }

            if let fault = item.faultKind ?? item.task?.lastFault {
                ArmilTag(fault.displayTitle(language: appState.language), tone: .stop)
            }

            CollaborationKeyValueList(rows: rows)

            if let err = item.error?.trimmingCharacters(in: .whitespacesAndNewlines), !err.isEmpty {
                Rectangle().fill(ArmilColors.border).frame(height: 1)
                Text(err)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.stop)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let conclusion = item.conclusion?.trimmingCharacters(in: .whitespacesAndNewlines), !conclusion.isEmpty {
                Rectangle().fill(ArmilColors.border).frame(height: 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(appState.t("结论摘要", "Conclusion"))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                    Text(ArmilMarkdownParser.plainSummary(conclusion))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(4)
                }
            }

            if let findings = item.task?.findings, !findings.isEmpty {
                Rectangle().fill(ArmilColors.border).frame(height: 1)
                VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                    Text(appState.t("主 Agent 处理记录（\(findings.count)）", "Findings (\(findings.count))"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)

                    ForEach(Array(findings.enumerated()), id: \.element.id) { fIdx, finding in
                        if fIdx > 0 {
                            Rectangle().fill(ArmilColors.border).frame(height: 1)
                        }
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
        let tone: CollaborationBadgeTone = finding.isSatisfied ? .accent : .neutral

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                CollaborationStatusLabel(title: badge, tone: tone)
                Text(finding.evidence)
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(2)
            }
            if !finding.reason.isEmpty {
                Text(finding.reason)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let verification = finding.verification, !verification.isEmpty {
                Text(appState.t("验证：\(verification)", "Verification: \(verification)"))
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Tab 2: Decision Basis & Control Audit Log

    @ViewBuilder
    private func basisTabContent(delegation: CollaborationDelegation) -> some View {
        let rows = buildBasisRows(delegation: delegation)

        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                Text(appState.t("决策依据", "Decision Basis"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textSecondary)

                CollaborationKeyValueList(rows: rows)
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
        }

        let controls = detail?.controls ?? []
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            HStack {
                Text(appState.t("干预审计日志", "Control Audit Log"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textSecondary)
                Text("\(controls.count)")
                    .font(ArmilTypography.code)
                    .monospacedDigit()
                    .foregroundStyle(ArmilColors.textSecondary)
                Spacer()
            }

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
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(controls.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 {
                            Rectangle()
                                .fill(ArmilColors.border)
                                .frame(height: 1)
                                .padding(.vertical, ArmilSpacing.xs)
                        }
                        controlLogRow(entry)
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
        }
    }

    private func buildBasisRows(delegation: CollaborationDelegation) -> [CollaborationMetaRow] {
        var rows: [CollaborationMetaRow] = []
        if let t = delegation.task {
            rows.append(CollaborationMetaRow(
                label: appState.t("发起来源", "Origin"),
                value: CollaborationV3Formatter.originDisplayName(t.origin, language: appState.language)
            ))
            rows.append(CollaborationMetaRow(
                label: appState.t("当前控制权", "Owner"),
                value: t.isUserOwned ? appState.t("由你接管", "User (Taken Over)") : appState.t("主 Agent / 自动协调", "Main Agent")
            ))
            rows.append(CollaborationMetaRow(
                label: appState.t("任务版本", "Version"),
                value: "v\(t.revision) · run \(t.runNo) · attempt #\(t.attemptNo)",
                isCode: true
            ))
            rows.append(CollaborationMetaRow(
                label: appState.t("自动接力", "Auto Relay"),
                value: t.relayStopped == true
                    ? appState.t("已停止接力", "Stopped")
                    : appState.t("启用（已恢复 \(t.recoveries) 次）", "Active (\(t.recoveries) recoveries)")
            ))
            rows.append(CollaborationMetaRow(
                label: appState.t("最低保护等级", "Min Protection"),
                value: "L\(t.minProtection)",
                isCode: true
            ))
            if let locks = t.locks, !locks.isEmpty {
                let lockParts = [
                    locks.agentId.map { "agent=\($0)" },
                    locks.model.map { "model=\($0)" },
                    locks.effort.map { "effort=\($0)" },
                    locks.routeLabel.map { "route=\($0)" }
                ].compactMap { $0 }.joined(separator: " · ")
                rows.append(CollaborationMetaRow(label: appState.t("锁定约束", "Locks"), value: lockParts, isCode: true))
            }
            if let intent = t.intent, !intent.isEmpty {
                rows.append(CollaborationMetaRow(label: appState.t("委派意图", "Intent"), value: intent))
            }
            if let expected = t.expected, !expected.isEmpty {
                rows.append(CollaborationMetaRow(label: appState.t("预期产出", "Expected"), value: expected))
            }
        }
        if let trigger = delegation.triggerReason, !trigger.isEmpty {
            rows.append(CollaborationMetaRow(label: appState.t("触发原因", "Trigger"), value: trigger))
        }
        if let verification = delegation.readonlyVerification {
            rows.append(CollaborationMetaRow(label: appState.t("只读核验", "Readonly Check"), value: verification, isCode: true))
        }
        if let breaches = delegation.readonlyBreachFiles, !breaches.isEmpty {
            rows.append(CollaborationMetaRow(
                label: appState.t("越界改动", "Breach Files"),
                value: breaches.joined(separator: ", "),
                isCode: true,
                isStop: true
            ))
        }
        return rows
    }

    private func controlLogRow(_ entry: DelegationControlLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                ArmilTag(
                    CollaborationV3Formatter.actorDisplayName(entry.actor, language: appState.language),
                    tone: entry.actor.hasPrefix("mobile:") ? .accent : .neutral
                )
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
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(entry.at)
                .font(ArmilTypography.code)
                .foregroundStyle(ArmilColors.textSecondary)
        }
    }

    // MARK: - Tab 3: Child Session Transcript & Versioned Supplementary Input

    @ViewBuilder
    private func childChatTabContent(delegation: CollaborationDelegation) -> some View {
        let turns = detail?.childSession?.turns ?? []
        let supplements = delegation.task?.supplements ?? []

        if delegation.task?.isUserOwned == true && (delegation.status.lowercased() == "completed" || delegation.status.lowercased() == "needs_clarification") {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ArmilColors.accent)
                    .padding(.top, 2)
                Text(appState.t(
                    "已由你接管且本轮已结束。可在下方继续追问；满意后点击底部「回传结果」或「交还继续」。",
                    "Taken over & turn completed. Follow up below, or tap Return / Hand Back."
                ))
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(ArmilSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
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
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, ArmilSpacing.lg)
            }
        } else {
            ForEach(turns) { turn in
                childTurnBlock(turn)
            }
        }

        if !supplements.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(appState.t("已提交补充指令（\(supplements.count)）", "Sent Supplements (\(supplements.count))"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textSecondary)

                ForEach(supplements) { sup in
                    HStack(alignment: .top, spacing: 8) {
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

    private func childTurnBlock(_ turn: SessionTurn) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            HStack(spacing: ArmilSpacing.xs) {
                Text(appState.t("第 \(turn.round) 轮", "Round \(turn.round)"))
                    .font(ArmilTypography.code)
                    .monospacedDigit()
                    .foregroundStyle(ArmilColors.textSecondary)
                Rectangle()
                    .fill(ArmilColors.border)
                    .frame(height: 1)
            }

            ForEach(turn.events) { event in
                if event.kind == "user" {
                    HStack {
                        Spacer(minLength: ArmilSpacing.lg)
                        Text(event.text)
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textPrimary)
                            .padding(.horizontal, ArmilSpacing.sm)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.accentSoft)
                            )
                    }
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
                    .padding(.vertical, 2)
                } else if event.kind == "error" {
                    Text(event.text)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.stop)
                        .padding(ArmilSpacing.xs)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                .fill(ArmilColors.stopSoft)
                        )
                } else if !event.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ArmilMarkdownView(event.text)
                }
            }
        }
    }

    private func childSupplementComposer(
        session: CockpitSession,
        delegation: CollaborationDelegation,
        isBottomMost: Bool
    ) -> some View {
        let canSend = !isSendingSupplement && !supplementText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(spacing: 0) {
            Rectangle().fill(ArmilColors.border).frame(height: 1)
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
                .frame(minHeight: ArmilSpacing.minTouchTarget)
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
                            .frame(width: ArmilSpacing.minTouchTarget, height: ArmilSpacing.minTouchTarget)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(ArmilColors.onAccent)
                            .frame(width: ArmilSpacing.minTouchTarget, height: ArmilSpacing.minTouchTarget)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.accent)
                )
                .buttonStyle(.armilPress)
                .disabled(!canSend)
                .opacity(canSend ? 1.0 : 0.45)
            }
            .padding(.horizontal, ArmilSpacing.md)
            .padding(.top, ArmilSpacing.xs)
            .padding(.bottom, isBottomMost ? ArmilSpacing.bottomSafeClearance : ArmilSpacing.xs)
            .background(ArmilColors.canvas)
        }
    }

    // MARK: - Clean Single-Row Intervention Footer (Native Menu + Dedicated Modal Sheets, Zero Inline Tray Pile-Up)

    private func interventionFooter(session: CockpitSession, delegation: CollaborationDelegation) -> some View {
        let isBusy = appState.busyDelegationIds.contains(delegation.id)
        let isPendingStart = delegation.startApprovalStatus == "pending"
        let permMode = CollaborationV3Policy.resolvedPermissionMode(delegation: delegation)
        let railIdentity = "\(delegation.id):\(delegation.task?.revision ?? 0):\(delegation.task?.runNo ?? 0):\(delegation.task?.attemptNo ?? 0)"
        let canReassign = delegation.task != nil && delegation.task?.waived != true && delegation.deliveredToParent != true
        let canStopRelay = CollaborationV3Policy.canStopRelay(delegation: delegation)
        let canWaive = CollaborationV3Policy.canWaive(delegation: delegation)
        let canCancel = CollaborationV3Policy.canCancel(delegation: delegation)
        let hasSecondaryMenu = canReassign || canStopRelay || canWaive || canCancel

        return VStack(spacing: 0) {
            Rectangle().fill(ArmilColors.border).frame(height: 1)

            Group {
                if isPendingStart {
                    switch permMode {
                    case .unknown:
                        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                            HStack(spacing: ArmilSpacing.xs) {
                                ProgressView()
                                    .controlSize(.small)
                                Text(appState.t("正在同步委派权限模式，确认前暂不可批准", "Syncing permission mode — approval locked until verified"))
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            HStack(spacing: ArmilSpacing.xs) {
                                actionButton(
                                    title: appState.t("拒绝", "Deny"),
                                    style: .stopSoft,
                                    disabled: isBusy
                                ) {
                                    ArmilHaptics.warning()
                                    Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .deny) }
                                }
                                actionButton(
                                    title: appState.t("同步详情", "Sync Details"),
                                    style: .neutral,
                                    disabled: isLoadingDetail
                                ) {
                                    ArmilHaptics.tap()
                                    Task { await reloadAll() }
                                }
                            }
                        }

                    case .write:
                        VStack(spacing: ArmilSpacing.xs) {
                            if canReassign {
                                actionButton(
                                    title: appState.t("改派路由组合", "Reassign Route"),
                                    style: .neutral,
                                    disabled: isBusy
                                ) {
                                    ArmilHaptics.tap()
                                    showReassignSheet = true
                                }
                            }
                            ConfirmRail(
                                leftLabel: appState.t("拒绝", "Deny"),
                                rightLabel: appState.t("批准可写", "Approve Write"),
                                leftIsDestructive: true,
                                isDisabled: isReadOnly,
                                isBusy: isBusy,
                                onRightConfirm: {
                                    Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .approve) }
                                },
                                onLeftConfirm: {
                                    Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .deny) }
                                }
                            )
                            .id("inspector-write-rail-\(railIdentity)")
                        }

                    case .readonly:
                        HStack(spacing: ArmilSpacing.xs) {
                            actionButton(
                                title: appState.t("拒绝", "Deny"),
                                style: .stopSoft,
                                disabled: isBusy
                            ) {
                                ArmilHaptics.warning()
                                Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .deny) }
                            }

                            if canReassign {
                                actionButton(
                                    title: appState.t("改派", "Reassign"),
                                    style: .neutral,
                                    disabled: isBusy
                                ) {
                                    ArmilHaptics.tap()
                                    showReassignSheet = true
                                }
                            }

                            actionButton(
                                title: appState.t("批准只读", "Approve"),
                                style: .accent,
                                disabled: isBusy
                            ) {
                                ArmilHaptics.success()
                                Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .approve) }
                            }
                        }
                    }
                } else {
                    HStack(spacing: ArmilSpacing.xs) {
                        if CollaborationV3Policy.canTakeover(delegation: delegation) {
                            actionButton(
                                title: appState.t("接管", "Take Over"),
                                style: .accent,
                                disabled: isBusy
                            ) {
                                ArmilHaptics.tap()
                                Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .takeover) }
                            }
                        } else if CollaborationV3Policy.canHandback(delegation: delegation) {
                            actionButton(
                                title: appState.t("交还继续", "Hand Back"),
                                style: .neutral,
                                disabled: isBusy
                            ) {
                                ArmilHaptics.tap()
                                Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .handback) }
                            }
                        }

                        if CollaborationV3Policy.canReturnResult(delegation: delegation) {
                            actionButton(
                                title: appState.t("回传结果", "Return Result"),
                                style: .accent,
                                disabled: isBusy
                            ) {
                                ArmilHaptics.tap()
                                showReturnSheet = true
                            }
                        }

                        if hasSecondaryMenu {
                            Menu {
                                if canReassign {
                                    Button {
                                        showReassignSheet = true
                                    } label: {
                                        Label(appState.t("本次改派组合", "Reassign Route"), systemImage: "arrow.triangle.branch")
                                    }
                                }
                                if canStopRelay {
                                    Button {
                                        Task { _ = await appState.controlDelegation(session: session, delegation: delegation, action: .stopRelay) }
                                    } label: {
                                        Label(appState.t("停止自动接力", "Stop Auto Relay"), systemImage: "pause.circle")
                                    }
                                }
                                if canWaive {
                                    Button(role: .destructive) {
                                        showWaiveSheet = true
                                    } label: {
                                        Label(appState.t("撤销本次协作要求", "Waive Requirement"), systemImage: "minus.circle")
                                    }
                                }
                                if canCancel {
                                    Button(role: .destructive) {
                                        showCancelConfirm = true
                                    } label: {
                                        Label(appState.t("终止子任务", "Cancel Subtask"), systemImage: "xmark.octagon")
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "ellipsis")
                                        .font(.system(size: 15, weight: .semibold))
                                    if !CollaborationV3Policy.canTakeover(delegation: delegation)
                                        && !CollaborationV3Policy.canHandback(delegation: delegation)
                                        && !CollaborationV3Policy.canReturnResult(delegation: delegation) {
                                        Text(appState.t("更多干预", "Intervene"))
                                            .font(ArmilTypography.bodyMedium)
                                    }
                                }
                                .foregroundStyle(ArmilColors.textPrimary)
                                .frame(
                                    maxWidth: (!CollaborationV3Policy.canTakeover(delegation: delegation)
                                               && !CollaborationV3Policy.canHandback(delegation: delegation)
                                               && !CollaborationV3Policy.canReturnResult(delegation: delegation)) ? .infinity : nil
                                )
                                .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
                                .padding(.horizontal, ArmilSpacing.sm)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.surface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                                )
                            }
                            .disabled(isBusy)
                            .accessibilityLabel(appState.t("更多干预操作", "More interventions"))
                        }
                    }
                }
            }
            .padding(.horizontal, ArmilSpacing.md)
            .padding(.top, ArmilSpacing.sm)
            .padding(.bottom, ArmilSpacing.bottomSafeClearance)
        }
        .background(ArmilColors.canvas)
    }

    private func legacyV2Footer(session: CockpitSession, delegation: CollaborationDelegation) -> some View {
        let isBusy = appState.busyDelegationIds.contains(delegation.id)
        return VStack(spacing: 0) {
            Rectangle().fill(ArmilColors.border).frame(height: 1)
            TwoStepConfirmButton(
                title: appState.t("取消子任务", "Cancel Subtask"),
                confirmTitle: appState.t("再次点击确认取消", "Tap Again to Confirm Cancel"),
                isDestructive: true,
                isDisabled: isReadOnly || isBusy
            ) {
                Task { await appState.cancelDelegation(session: session, delegationId: delegation.id) }
            }
            .padding(.horizontal, ArmilSpacing.md)
            .padding(.top, ArmilSpacing.sm)
            .padding(.bottom, ArmilSpacing.bottomSafeClearance)
        }
        .background(ArmilColors.canvas)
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
        .buttonStyle(.armilPress)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1.0)
    }
}

// MARK: - Dedicated Intervention Sub-Sheets (Replacing Inline Trays)

private struct DelegationReassignSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let session: CockpitSession
    let delegation: CollaborationDelegation
    let task: CollaborationTask

    @State private var isLoadingRoutes = false

    var body: some View {
        let allRoutes = appState.collaborationRoutesByStageId[session.stageId] ?? []
        let candidates = CollaborationV3Policy.filterReassignCandidates(
            routes: allRoutes,
            policy: session.collaboration?.policy,
            task: task
        )
        let isBusy = appState.busyDelegationIds.contains(delegation.id)

        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                        Text(appState.t(
                            "仅展示满足保护等级（≤ L\(task.minProtection)）与当前策略授权的可用路由组合。",
                            "Showing authorized routes meeting protection tier ≤ L\(task.minProtection) and locks."
                        ))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)

                        if isLoadingRoutes && candidates.isEmpty {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, ArmilSpacing.lg)
                        } else if candidates.isEmpty {
                            Text(appState.t("当前没有满足条件的可用候选组合。", "No authorized routes match the protection tier and locks."))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .padding(ArmilSpacing.md)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.surface)
                                )
                        } else {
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
                                        if ok { dismiss() }
                                    }
                                } label: {
                                    HStack(spacing: ArmilSpacing.sm) {
                                        AgentBrandIconView(engine: route.engine, size: 16, color: ArmilColors.textPrimary)
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text(route.name)
                                                    .font(ArmilTypography.bodyLgMedium)
                                                    .foregroundStyle(ArmilColors.textPrimary)
                                                    .lineLimit(1)
                                                Text(route.tierBadgeTitle(language: appState.language))
                                                    .font(ArmilTypography.code)
                                                    .foregroundStyle(ArmilColors.textSecondary)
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
                                            if !detailLine.isEmpty {
                                                Text(detailLine)
                                                    .font(ArmilTypography.code)
                                                    .foregroundStyle(ArmilColors.textSecondary)
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                            }
                                            Text(appState.t("渠道配置 · 上游未确认", "Configured route · Upstream unconfirmed"))
                                                .font(ArmilTypography.body)
                                                .foregroundStyle(ArmilColors.textSecondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(ArmilSpacing.sm)
                                    .frame(minHeight: ArmilSpacing.minTouchTarget)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                            .fill(isCurrentRoute ? ArmilColors.accentSoft : ArmilColors.surface)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                            .strokeBorder(isCurrentRoute ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.armilPress)
                                .disabled(isBusy)
                            }
                        }
                    }
                    .padding(.horizontal, ArmilSpacing.md)
                    .padding(.vertical, ArmilSpacing.md)
                }
            }
            .navigationTitle(appState.t("选择改派组合", "Reassign Route"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("取消", "Cancel")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
            }
            .task {
                isLoadingRoutes = true
                defer { isLoadingRoutes = false }
                _ = await appState.refreshCollaborationRoutes(stageId: session.stageId)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

private struct DelegationWaiveSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let session: CockpitSession
    let delegation: CollaborationDelegation

    @State private var reason: String = ""

    var body: some View {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let isBusy = appState.busyDelegationIds.contains(delegation.id)

        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                    Text(appState.t("撤销本次协作要求必须填写原因，操作将记入审计日志。", "A reason is required to waive this collaboration requirement and will be logged."))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)

                    TextField(appState.t("输入撤销原因…", "Enter waive reason…"), text: $reason, axis: .vertical)
                        .font(ArmilTypography.bodyLg)
                        .lineLimit(3...6)
                        .padding(ArmilSpacing.sm)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .strokeBorder(ArmilColors.border, lineWidth: 1)
                        )

                    Spacer()

                    Button {
                        let finalReason = trimmed
                        Task {
                            let ok = await appState.controlDelegation(
                                session: session,
                                delegation: delegation,
                                action: .waive,
                                reason: finalReason
                            )
                            if ok { dismiss() }
                        }
                    } label: {
                        Text(appState.t("确认撤销要求", "Confirm Waive"))
                            .font(ArmilTypography.bodyLgMedium)
                            .foregroundStyle(ArmilColors.onStop)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 50)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.stop)
                            )
                    }
                    .buttonStyle(.armilPress)
                    .disabled(isBusy || trimmed.isEmpty)
                    .opacity((isBusy || trimmed.isEmpty) ? 0.45 : 1.0)
                }
                .padding(.horizontal, ArmilSpacing.md)
                .padding(.top, ArmilSpacing.md)
                .padding(.bottom, ArmilSpacing.bottomSafeClearance)
            }
            .navigationTitle(appState.t("撤销协作要求", "Waive Requirement"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("取消", "Cancel")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
            }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

private struct DelegationReturnSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let session: CockpitSession
    let delegation: CollaborationDelegation

    var body: some View {
        let isBusy = appState.busyDelegationIds.contains(delegation.id)

        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                    Text(appState.t("确认将以下子任务结论回传给主 Agent，并释放接管状态：", "Confirm returning this conclusion to the main agent:"))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)

                    ScrollView {
                        if let conclusion = delegation.conclusion, !conclusion.isEmpty {
                            ArmilMarkdownView(conclusion, compact: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text(appState.t("暂无结论文本。", "No conclusion text."))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                        }
                    }
                    .padding(ArmilSpacing.sm)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                            .fill(ArmilColors.surface)
                    )

                    Button {
                        Task {
                            let ok = await appState.controlDelegation(
                                session: session,
                                delegation: delegation,
                                action: .returnResult
                            )
                            if ok { dismiss() }
                        }
                    } label: {
                        Text(appState.t("确认回传给主 Agent", "Confirm Return"))
                            .font(ArmilTypography.bodyLgMedium)
                            .foregroundStyle(ArmilColors.onAccent)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 50)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.accent)
                            )
                    }
                    .buttonStyle(.armilPress)
                    .disabled(isBusy)
                    .opacity(isBusy ? 0.5 : 1.0)
                }
                .padding(.horizontal, ArmilSpacing.md)
                .padding(.top, ArmilSpacing.md)
                .padding(.bottom, ArmilSpacing.bottomSafeClearance)
            }
            .navigationTitle(appState.t("回传结论", "Return Conclusion"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("取消", "Cancel")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
#endif

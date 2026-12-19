#if canImport(SwiftUI)
import SwiftUI

// MARK: - Shared Mapping, Resolution & Visual Primitives

public extension CollaborationBadgeTone {
    var tagTone: ArmilTag.Tone {
        switch self {
        case .neutral: return .neutral
        case .accent: return .accent
        case .stop: return .stop
        }
    }

    var dotColor: Color {
        switch self {
        case .neutral: return ArmilColors.textSecondary
        case .accent: return ArmilColors.accent
        case .stop: return ArmilColors.stop
        }
    }
}

@MainActor
private func resolveLiveDelegation(
    delegationId: String?,
    session: CockpitSession,
    appState: AppState
) -> CollaborationDelegation? {
    guard let delegationId, !delegationId.isEmpty else { return nil }
    let fromParent = session.collaboration?.delegations.first(where: { $0.id == delegationId })
    let fromDetail = appState.delegationDetailsById[delegationId]?.delegation
    let chosen: CollaborationDelegation?
    if let fromParent, let fromDetail {
        let pVer = (fromParent.task?.revision ?? 0, fromParent.task?.runNo ?? 0, fromParent.task?.attemptNo ?? 0)
        let dVer = (fromDetail.task?.revision ?? 0, fromDetail.task?.runNo ?? 0, fromDetail.task?.attemptNo ?? 0)
        if pVer > dVer {
            chosen = fromParent
        } else if dVer > pVer {
            chosen = fromDetail
        } else if fromParent.mode == nil && fromDetail.mode != nil {
            chosen = fromDetail
        } else {
            chosen = fromParent
        }
    } else {
        chosen = fromParent ?? fromDetail
    }
    guard let chosen else { return nil }
    return appState.sanitizedDelegation(chosen, workItemId: session.workItemId)
}

/// Overlapping monochrome avatar cluster for up to 3 sub-agents (`DESIGN.md` 90/10 monochrome discipline).
public struct SubAgentAvatarCluster: View {
    @Environment(AppState.self) private var appState
    public let avatars: [SubAgentAvatarSpec]

    public init(avatars: [SubAgentAvatarSpec]) {
        self.avatars = avatars
    }

    public var body: some View {
        HStack(spacing: -6) {
            ForEach(Array(avatars.prefix(3).enumerated()), id: \.element.id) { index, spec in
                let descriptor = spec.agentId.flatMap { appState.agentDescriptor(for: $0) }
                ZStack {
                    Circle()
                        .fill(ArmilColors.canvas)
                    Circle()
                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                    AgentBrandIconView(
                        agent: descriptor,
                        fallbackAgentId: spec.engine ?? spec.agentId ?? "",
                        size: 12,
                        color: ArmilColors.textPrimary
                    )
                }
                .frame(width: 24, height: 24)
                .zIndex(Double(3 - index))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Flat single-layer 3-column metrics bar for collaboration chain stats (quota / recoveries or runs / usage).
/// Replaces dense run-on monospace paragraphs while preserving `.monospacedDigit()` and V3 `未知` invariants.
public struct CollaborationMetricsStrip: View {
    public let items: [CollaborationChainMetricItem]

    public init(items: [CollaborationChainMetricItem]) {
        self.items = items
    }

    public var body: some View {
        HStack(spacing: ArmilSpacing.xs) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.label)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(1)
                    Text(item.value)
                        .font(ArmilTypography.code)
                        .monospacedDigit()
                        .foregroundStyle(item.isAlert ? ArmilColors.stop : ArmilColors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, ArmilSpacing.xs)
                .padding(.vertical, 10)
            }
        }
        .padding(.horizontal, 4)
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

/// Structured key-value metadata row used inside flat surfaces without nested card chrome or divider noise.
public struct CollaborationMetaRow: Identifiable, Equatable {
    public let id: String
    public let label: String
    public let value: String
    public let isCode: Bool
    public let isStop: Bool

    public init(id: String? = nil, label: String, value: String, isCode: Bool = false, isStop: Bool = false) {
        self.id = id ?? "\(label):\(value)"
        self.label = label
        self.value = value
        self.isCode = isCode
        self.isStop = isStop
    }
}

public struct CollaborationKeyValueList: View {
    public let rows: [CollaborationMetaRow]

    public init(rows: [CollaborationMetaRow]) {
        self.rows = rows
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.label)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                    Text(row.value)
                        .font(row.isCode ? ArmilTypography.code : ArmilTypography.body)
                        .monospacedDigit()
                        .foregroundStyle(row.isStop ? ArmilColors.stop : ArmilColors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Compact dot + label status indicator (quieter than stacked pill badges on narrow iPhone rows).
public struct CollaborationStatusLabel: View {
    public let title: String
    public let tone: CollaborationBadgeTone

    public init(title: String, tone: CollaborationBadgeTone) {
        self.title = title
        self.tone = tone
    }

    public var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tone.dotColor)
                .frame(width: 6, height: 6)
            Text(title)
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(tone == .neutral ? ArmilColors.textSecondary : tone.dotColor)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - 1. Single-Line Header Dock Bar for LiveChatView (Zero Inline Accordion Expansion)

public struct CollaborationDockBar: View {
    @Environment(AppState.self) private var appState
    public let session: CockpitSession
    public let collab: SessionCollaborationState
    public let onTap: () -> Void

    public init(session: CockpitSession, collab: SessionCollaborationState, onTap: @escaping () -> Void) {
        self.session = session
        self.collab = collab
        self.onTap = onTap
    }

    public var body: some View {
        let summary = CollaborationDockSummary.build(
            session: session,
            collab: collab,
            language: appState.language
        )

        Button {
            ArmilHaptics.tap()
            onTap()
        } label: {
            HStack(spacing: ArmilSpacing.xs) {
                if !summary.avatars.isEmpty {
                    SubAgentAvatarCluster(avatars: summary.avatars)
                } else {
                    Image(systemName: "person.2")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ArmilColors.accent)
                        .frame(width: 24, height: 24)
                }

                Text(summary.headline)
                    .font(ArmilTypography.bodyMedium)
                    .monospacedDigit()
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: ArmilSpacing.xs)

                if let badge = summary.primaryBadge {
                    ArmilTag(badge.title, tone: badge.tone.tagTone)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ArmilColors.textSecondary)
            }
            .padding(.horizontal, ArmilSpacing.md)
            .frame(minHeight: ArmilSpacing.minTouchTarget)
            .background(ArmilColors.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(summary.headline)
        .accessibilityHint(appState.t("打开协作子任务面板", "Open subtasks overview"))
    }
}

// MARK: - 2. Clean Sub-Agent List Row (Shared by SubtasksOverviewSheet)

public struct SubAgentListRow: View {
    @Environment(AppState.self) private var appState
    public let session: CockpitSession
    public let item: CollaborationDelegation
    public let showInlineStartActions: Bool
    public let isReadOnly: Bool
    public let onInspect: () -> Void
    public let onReassign: (() -> Void)?

    public init(
        session: CockpitSession,
        item: CollaborationDelegation,
        showInlineStartActions: Bool = true,
        isReadOnly: Bool,
        onInspect: @escaping () -> Void,
        onReassign: (() -> Void)? = nil
    ) {
        self.session = session
        self.item = item
        self.showInlineStartActions = showInlineStartActions
        self.isReadOnly = isReadOnly
        self.onInspect = onInspect
        self.onReassign = onReassign
    }

    private var statusTone: CollaborationBadgeTone {
        let lower = item.status.lowercased()
        if lower == "failed" || lower == "stop_unconfirmed" || item.faultKind != nil || !(item.readonlyBreachFiles?.isEmpty ?? true) {
            return .stop
        }
        if item.startApprovalStatus == "pending" || !(item.task?.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            return .stop
        }
        if item.isActive || item.task?.isUserOwned == true {
            return .accent
        }
        return .neutral
    }

    private var alertLine: String? {
        if let breach = item.readonlyBreachFiles, !breach.isEmpty, item.deliveredToParent != true {
            return appState.t("只读越界：修改了 \(breach.count) 个文件", "Readonly breach: \(breach.count) file(s) modified")
        }
        if let hold = item.task?.hold?.trimmingCharacters(in: .whitespacesAndNewlines), !hold.isEmpty {
            return hold
        }
        if let fault = item.faultKind ?? item.task?.lastFault {
            return fault.displayTitle(language: appState.language)
        }
        if let err = item.error?.trimmingCharacters(in: .whitespacesAndNewlines), !err.isEmpty {
            return err
        }
        return nil
    }

    public var body: some View {
        let liveItem = resolveLiveDelegation(delegationId: item.id, session: session, appState: appState) ?? item
        let childAgent = liveItem.agentId.flatMap { appState.agentDescriptor(for: $0) }
        let agentName = childAgent?.preferredDisplayName
            ?? liveItem.task?.route?.name
            ?? liveItem.agentId
            ?? liveItem.engine
            ?? "Agent"
        let permMode = CollaborationV3Policy.resolvedPermissionMode(delegation: liveItem)
        let isPendingStart = showInlineStartActions && liveItem.isV3 && liveItem.startApprovalStatus == "pending"
        let isActiveLegacyV2 = !liveItem.isV3 && liveItem.isActive
        let isBusy = appState.busyDelegationIds.contains(liveItem.id)
        let compactMeta = CollaborationV3Formatter.compactListMeta(for: liveItem, language: appState.language)

        VStack(alignment: .leading, spacing: 0) {
            Button {
                ArmilHaptics.tap()
                onInspect()
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    // Line 1: Agent identity + strict 3-state mode + single status indicator + chevron
                    HStack(spacing: 6) {
                        AgentBrandIconView(
                            agent: childAgent,
                            fallbackAgentId: liveItem.engine ?? liveItem.agentId ?? "",
                            size: 15,
                            color: ArmilColors.textPrimary
                        )
                        Text(agentName)
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.textPrimary)
                            .lineLimit(1)
                        Text("·")
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                        Text(permMode.shortLabel(language: appState.language))
                            .font(ArmilTypography.body)
                            .foregroundStyle(permMode == .write ? ArmilColors.stop : ArmilColors.textSecondary)
                            .fixedSize(horizontal: true, vertical: false)

                        Spacer(minLength: ArmilSpacing.xs)

                        CollaborationStatusLabel(
                            title: liveItem.v3StatusTitle(language: appState.language),
                            tone: statusTone
                        )

                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(ArmilColors.textSecondary)
                    }

                    // Line 2: Full-width task title
                    Text(liveItem.title)
                        .font(ArmilTypography.bodyLgMedium)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    // Line 3: Alert signal OR concise tentative-prefixed metadata line
                    if let alertLine {
                        Text(alertLine)
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.stop)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    } else if !compactMeta.isEmpty {
                        Text(compactMeta)
                            .font(ArmilTypography.code)
                            .monospacedDigit()
                            .foregroundStyle(ArmilColors.textSecondary)
                            .lineLimit(1)
                    } else if let summary = liveItem.summary, !summary.isEmpty, summary != liveItem.title {
                        Text(ArmilMarkdownParser.plainSummary(summary))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .lineLimit(1)
                    }
                }
                .padding(ArmilSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.armilCardPress)

            // Action strip for V3 pending start (strictly 3-state gated: unknown disables approve, write requires ConfirmRail)
            if isPendingStart && !isReadOnly {
                VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                    switch permMode {
                    case .unknown:
                        HStack(spacing: ArmilSpacing.xs) {
                            Text(appState.t("正在同步权限模式，确认后再批准", "Syncing permission mode before approval"))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                            Spacer()
                            Button {
                                ArmilHaptics.tap()
                                Task { _ = await appState.refreshDelegationDetail(delegationId: liveItem.id) }
                            } label: {
                                Text(appState.t("同步详情", "Sync"))
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.accent)
                                    .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
                            }
                            .buttonStyle(.plain)
                        }
                        .task(id: liveItem.id) {
                            _ = await appState.refreshDelegationDetail(delegationId: liveItem.id)
                        }

                    case .write:
                        ConfirmRail(
                            leftLabel: appState.t("拒绝", "Deny"),
                            rightLabel: appState.t("批准可写", "Approve Write"),
                            leftIsDestructive: true,
                            isDisabled: isReadOnly,
                            isBusy: isBusy,
                            onRightConfirm: {
                                Task { _ = await appState.controlDelegation(session: session, delegation: liveItem, action: .approve) }
                            },
                            onLeftConfirm: {
                                Task { _ = await appState.controlDelegation(session: session, delegation: liveItem, action: .deny) }
                            }
                        )
                        .id("row-write-\(liveItem.id)-\(liveItem.task?.revision ?? 0)")

                    case .readonly:
                        HStack(spacing: ArmilSpacing.xs) {
                            Button {
                                ArmilHaptics.warning()
                                Task { _ = await appState.controlDelegation(session: session, delegation: liveItem, action: .deny) }
                            } label: {
                                Text(appState.t("拒绝", "Deny"))
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.stop)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: ArmilSpacing.minTouchTarget)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .fill(ArmilColors.stopSoft)
                                    )
                            }
                            .buttonStyle(.armilPress)
                            .disabled(isBusy)

                            if let onReassign {
                                Button {
                                    ArmilHaptics.tap()
                                    onReassign()
                                } label: {
                                    Text(appState.t("改派", "Reassign"))
                                        .font(ArmilTypography.bodyMedium)
                                        .foregroundStyle(ArmilColors.textPrimary)
                                        .frame(maxWidth: .infinity)
                                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                                        .background(
                                            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                .fill(ArmilColors.canvas)
                                        )
                                }
                                .buttonStyle(.armilPress)
                                .disabled(isBusy)
                            }

                            Button {
                                ArmilHaptics.success()
                                Task { _ = await appState.controlDelegation(session: session, delegation: liveItem, action: .approve) }
                            } label: {
                                Text(appState.t("批准只读", "Approve"))
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.onAccent)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: ArmilSpacing.minTouchTarget)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .fill(ArmilColors.accent)
                                    )
                            }
                            .buttonStyle(.armilPress)
                            .disabled(isBusy)
                        }
                        .opacity(isBusy ? 0.5 : 1.0)
                    }
                }
                .padding(.horizontal, ArmilSpacing.sm)
                .padding(.bottom, ArmilSpacing.sm)
            } else if isActiveLegacyV2 && !isReadOnly {
                // Restored V2 active subtask cancellation path (`AppState.cancelDelegation`)
                TwoStepConfirmButton(
                    title: appState.t("取消子任务", "Cancel Subtask"),
                    confirmTitle: appState.t("再次点击确认取消", "Tap Again to Cancel"),
                    isDestructive: true,
                    isDisabled: isReadOnly,
                    isBusy: isBusy
                ) {
                    Task { await appState.cancelDelegation(session: session, delegationId: liveItem.id) }
                }
                .padding(.horizontal, ArmilSpacing.sm)
                .padding(.bottom, ArmilSpacing.sm)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .strokeBorder(statusTone == .stop ? ArmilColors.stop.opacity(0.35) : ArmilColors.border, lineWidth: 1)
        )
    }
}

// MARK: - 3. Dedicated Subtasks Overview Sheet (Replaces Inline Header Expansion & Controls Mega-Card)

public struct SubtasksOverviewSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    public let workItemId: String

    @State private var pushedDelegationId: String?
    @State private var detailRequestKey: ApprovalDetailRequestKey?
    @State private var activeQuestionKey: ChildQuestionSheetKey?
    @State private var isRefreshing: Bool = false

    public init(workItemId: String) {
        self.workItemId = workItemId
    }

    private var session: CockpitSession? {
        appState.session(by: workItemId)
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                if let session, let collab = session.collaboration {
                    let isReadOnly = session.status == .accepted || appState.isMutatingDisabled
                    let sections = DelegationListGrouping.group(
                        delegations: collab.delegations,
                        pendingApprovals: collab.pendingApprovals
                    )
                    let pendingStartDelegationIds = Set(
                        collab.pendingApprovals.filter(\.isStartApproval).compactMap(\.delegationId)
                    )

                    VStack(spacing: 0) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                                if let gap = collab.deliveryGap?.trimmingCharacters(in: .whitespacesAndNewlines), !gap.isEmpty {
                                    alertBlock(
                                        tag: appState.t("待补齐交付", "Delivery Gap"),
                                        message: gap
                                    )
                                }

                                if let blocked = collab.blockedReason, !blocked.isEmpty {
                                    let normalizedBlocked = blocked.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                                    VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                                        alertBlock(
                                            tag: CollaborationV3Formatter.blockedReasonTitle(blocked, language: appState.language),
                                            message: collab.blockedDetail ?? appState.t("协作链已暂停自动推进，请检查下方子任务。", "Collaboration chain paused; review subtasks below.")
                                        )
                                        if !isReadOnly,
                                           normalizedBlocked != "stop_unconfirmed",
                                           let dismissKind = CollaborationDismissKind(rawValue: normalizedBlocked) {
                                            let targetIds = collab.effectiveBlockedDelegationIds(for: normalizedBlocked)
                                            let resumeParent = CollaborationDismissRequest.shouldResumeParent(
                                                kind: dismissKind,
                                                parentStatus: session.status
                                            )
                                            let dismissLabel: String = {
                                                switch dismissKind {
                                                case .consecutiveFailures, .rateLimited:
                                                    return appState.t("放弃并继续", "Skip & Continue")
                                                case .limitReached:
                                                    return appState.t("不再委派", "Stop Delegating")
                                                case .loopDetected:
                                                    return appState.t("停止复检", "Stop Review")
                                                case .heldTasks:
                                                    return appState.t("放弃失败项", "Skip Failed")
                                                }
                                            }()
                                            HStack(spacing: ArmilSpacing.xs) {
                                                if dismissKind == .limitReached {
                                                    Button {
                                                        ArmilHaptics.tap()
                                                        Task { await appState.extendCollaborationLimit(session: session) }
                                                    } label: {
                                                        Text(appState.t("追加 6 次并继续", "Add 6 & Continue"))
                                                            .font(ArmilTypography.bodyMedium)
                                                            .foregroundStyle(ArmilColors.textPrimary)
                                                            .padding(.horizontal, ArmilSpacing.sm)
                                                            .frame(minHeight: 36)
                                                            .background(
                                                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                                    .fill(ArmilColors.canvas)
                                                            )
                                                            .overlay(
                                                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                                    .strokeBorder(ArmilColors.border, lineWidth: 1)
                                                            )
                                                    }
                                                    .buttonStyle(.armilPress)
                                                } else if dismissKind == .loopDetected {
                                                    Button {
                                                        ArmilHaptics.tap()
                                                        Task { await appState.setCollaborationPaused(session: session, paused: false) }
                                                    } label: {
                                                        Text(appState.t("解除循环熔断", "Release Breaker"))
                                                            .font(ArmilTypography.bodyMedium)
                                                            .foregroundStyle(ArmilColors.textPrimary)
                                                            .padding(.horizontal, ArmilSpacing.sm)
                                                            .frame(minHeight: 36)
                                                            .background(
                                                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                                    .fill(ArmilColors.canvas)
                                                            )
                                                            .overlay(
                                                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                                    .strokeBorder(ArmilColors.border, lineWidth: 1)
                                                            )
                                                    }
                                                    .buttonStyle(.armilPress)
                                                }
                                                Button {
                                                    ArmilHaptics.tap()
                                                    Task {
                                                        _ = await appState.dismissCollaboration(
                                                            session: session,
                                                            kind: dismissKind,
                                                            delegationIds: targetIds,
                                                            resumeParent: resumeParent
                                                        )
                                                    }
                                                } label: {
                                                    Text(dismissLabel)
                                                        .font(ArmilTypography.bodyMedium)
                                                        .foregroundStyle(ArmilColors.textPrimary)
                                                        .padding(.horizontal, ArmilSpacing.sm)
                                                        .frame(minHeight: 36)
                                                        .background(
                                                            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                                .fill(ArmilColors.canvas)
                                                        )
                                                        .overlay(
                                                            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                                .strokeBorder(ArmilColors.border, lineWidth: 1)
                                                        )
                                                }
                                                .buttonStyle(.armilPress)
                                                .disabled(appState.isSessionBusy(session.workItemId))
                                                Spacer(minLength: 0)
                                            }
                                        }
                                    }
                                }

                                if let summary = collab.activeChainSummary {
                                    CollaborationMetricsStrip(
                                        items: CollaborationV3Formatter.chainMetrics(
                                            summary: summary,
                                            maxRecoveries: collab.policy.isV3 ? collab.policy.effectiveMaxRecoveries : nil,
                                            language: appState.language
                                        )
                                    )
                                }

                                if !collab.pendingApprovals.isEmpty {
                                    VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                                        sectionHeader(
                                            title: appState.t("待审批与提问", "Pending Approvals & Questions"),
                                            count: collab.pendingApprovals.count,
                                            isStop: collab.pendingApprovals.contains(where: { $0.asPendingQuestion == nil })
                                        )

                                        ForEach(collab.pendingApprovals) { approval in
                                            pendingApprovalRow(
                                                session: session,
                                                approval: approval,
                                                isReadOnly: isReadOnly
                                            )
                                        }
                                    }
                                }

                                if sections.isEmpty && collab.pendingApprovals.isEmpty {
                                    VStack(spacing: ArmilSpacing.xs) {
                                        Image(systemName: "person.2")
                                            .font(.system(size: 24, weight: .regular))
                                            .foregroundStyle(ArmilColors.textSecondary)
                                        Text(appState.t("当前会话暂无协作子任务", "No subtasks in this session yet"))
                                            .font(ArmilTypography.bodyLg)
                                            .foregroundStyle(ArmilColors.textSecondary)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, ArmilSpacing.xl)
                                } else {
                                    ForEach(sections) { section in
                                        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                                            sectionHeader(
                                                title: section.kind.title(language: appState.language),
                                                count: section.items.count,
                                                isStop: section.kind == .needsAction
                                            )

                                            ForEach(section.items) { item in
                                                let coveredAbove = pendingStartDelegationIds.contains(item.id)
                                                SubAgentListRow(
                                                    session: session,
                                                    item: item,
                                                    showInlineStartActions: !coveredAbove,
                                                    isReadOnly: isReadOnly,
                                                    onInspect: {
                                                        pushedDelegationId = item.id
                                                    },
                                                    onReassign: item.isV3 ? {
                                                        pushedDelegationId = item.id
                                                    } : nil
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, ArmilSpacing.md)
                            .padding(.vertical, ArmilSpacing.md)
                        }
                        .refreshable {
                            await appState.refreshSingleSession(workItemId: workItemId, silent: true, forceFresh: true)
                        }

                        if !isReadOnly && (!collab.delegations.isEmpty || collab.paused || collab.limitReached) {
                            VStack(spacing: 0) {
                                Rectangle()
                                    .fill(ArmilColors.border)
                                    .frame(height: 1)

                                HStack(spacing: ArmilSpacing.xs) {
                                    Button {
                                        ArmilHaptics.tap()
                                        Task { await appState.setCollaborationPaused(session: session, paused: !collab.paused) }
                                    } label: {
                                        Text(collab.paused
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

                                    Button {
                                        ArmilHaptics.tap()
                                        Task { await appState.extendCollaborationLimit(session: session) }
                                    } label: {
                                        Text(collab.limitReached
                                             ? appState.t("追加额度", "Extend Limit")
                                             : appState.t("追加委派额度", "Extend Quota"))
                                            .font(ArmilTypography.bodyMedium)
                                            .foregroundStyle(collab.limitReached ? ArmilColors.onAccent : ArmilColors.accent)
                                            .frame(maxWidth: .infinity)
                                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                                            .background(
                                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                    .fill(collab.limitReached ? ArmilColors.accent : ArmilColors.accentSoft)
                                            )
                                    }
                                    .buttonStyle(.armilPress)
                                }
                                .padding(.horizontal, ArmilSpacing.md)
                                .padding(.top, ArmilSpacing.sm)
                                .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                            }
                            .background(ArmilColors.canvas)
                        }
                    }
                    .sheet(item: $detailRequestKey) { key in
                        ApprovalDetailSheet(requestKey: key)
                            .environment(appState)
                    }
                    .sheet(item: $activeQuestionKey) { qKey in
                        ChildQuestionSheet(key: qKey)
                            .environment(appState)
                    }
                    .navigationDestination(item: $pushedDelegationId) { delId in
                        DelegationInspectorContent(
                            workItemId: workItemId,
                            delegationId: delId,
                            showCloseButton: false
                        )
                        .environment(appState)
                    }
                } else {
                    Text(appState.t("暂无协作信息", "No collaboration data available"))
                        .font(ArmilTypography.bodyLg)
                        .foregroundStyle(ArmilColors.textSecondary)
                }
            }
            .navigationTitle(appState.t("协作子任务", "Subtasks"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("完成", "Done")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task {
                            isRefreshing = true
                            defer { isRefreshing = false }
                            _ = await appState.refreshSingleSession(workItemId: workItemId, silent: true, forceFresh: true)
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .disabled(isRefreshing)
                    .accessibilityLabel(appState.t("刷新", "Refresh"))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func sectionHeader(title: String, count: Int, isStop: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(isStop ? ArmilColors.stop : ArmilColors.textSecondary)
            Text("\(count)")
                .font(ArmilTypography.code)
                .monospacedDigit()
                .foregroundStyle(isStop ? ArmilColors.stop : ArmilColors.textSecondary)
            Spacer()
        }
    }

    private func alertBlock(tag: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ArmilTag(tag, tone: .stop)
            Text(message)
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textPrimary)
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

    private func pendingApprovalRow(
        session: CockpitSession,
        approval: DelegationPendingApproval,
        isReadOnly: Bool
    ) -> some View {
        let matchedDelegation = resolveLiveDelegation(delegationId: approval.delegationId, session: session, appState: appState)
        let childAgent = approval.agentId.flatMap { appState.agentDescriptor(for: $0) }
        let agentName = childAgent?.preferredDisplayName ?? approval.agentId ?? approval.engine ?? "Sub-agent"
        let permMode = CollaborationV3Policy.resolvedPermissionMode(approval: approval, delegation: matchedDelegation)
        let isQuestion = approval.asPendingQuestion != nil
        let headline = approval.delegationTitle ?? matchedDelegation?.title ?? approval.toolName
        let detailPreview = approval.command ?? approval.summary
        let isBusy = appState.isSessionBusy(session.workItemId)
            || (approval.delegationId.map { appState.busyDelegationIds.contains($0) } ?? false)

        return VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            HStack(spacing: 6) {
                ArmilTag(
                    isQuestion
                        ? appState.t("子任务提问", "Subtask Question")
                        : (approval.isStartApproval
                            ? appState.t("委派待确认", "Confirm Start")
                            : appState.t("协作审批", "Tool Approval")),
                    tone: isQuestion ? .neutral : .stop
                )

                AgentBrandIconView(
                    agent: childAgent,
                    fallbackAgentId: approval.engine ?? approval.agentId ?? "",
                    size: 13,
                    color: ArmilColors.textSecondary
                )
                Text(agentName)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .lineLimit(1)

                if approval.isStartApproval && !isQuestion {
                    ArmilTag(
                        permMode.shortLabel(language: appState.language),
                        tone: permMode == .write ? .stop : .neutral
                    )
                }

                Spacer(minLength: 4)

                // Child questions NEVER open ApprovalDetailSheet; they open ChildQuestionSheet directly
                if !isQuestion {
                    Button {
                        ArmilHaptics.tap()
                        detailRequestKey = .child(workItemId: session.workItemId, approval: approval)
                    } label: {
                        Text(appState.t("详情 ›", "Details ›"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.accent)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(headline)
                .font(ArmilTypography.bodyLgMedium)
                .foregroundStyle(ArmilColors.textPrimary)
                .lineLimit(2)

            if let detailPreview, !detailPreview.isEmpty, detailPreview != headline {
                Text(detailPreview)
                    .font(approval.command != nil ? ArmilTypography.code : ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .lineLimit(2)
            }

            if !approval.safetyHits.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(approval.safetyHits.prefix(2).enumerated()), id: \.offset) { _, hit in
                        ArmilTag(hit.label.isEmpty ? hit.code : hit.label, tone: .stop)
                    }
                }
            }

            if !isReadOnly {
                if isQuestion {
                    Button {
                        ArmilHaptics.tap()
                        activeQuestionKey = ChildQuestionSheetKey(workItemId: session.workItemId, approval: approval)
                    } label: {
                        Text(appState.t("立即作答", "Answer Question"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.onAccent)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(ArmilColors.accent)
                            )
                    }
                    .buttonStyle(.armilPress)
                } else if approval.isStartApproval {
                    switch permMode {
                    case .unknown:
                        HStack(spacing: ArmilSpacing.xs) {
                            Text(appState.t("权限模式待同步，请先确认", "Sync permission mode first"))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                            Spacer()
                            Button {
                                ArmilHaptics.tap()
                                Task {
                                    if let delId = approval.delegationId {
                                        _ = await appState.refreshDelegationDetail(delegationId: delId)
                                    } else {
                                        _ = await appState.refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
                                    }
                                }
                            } label: {
                                Text(appState.t("同步详情", "Sync"))
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.accent)
                                    .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
                            }
                            .buttonStyle(.plain)
                        }
                        .task(id: approval.delegationId ?? approval.id) {
                            if let delId = approval.delegationId {
                                _ = await appState.refreshDelegationDetail(delegationId: delId)
                            }
                        }

                    case .write:
                        // High-risk write start: NEVER one-tap; open full ApprovalDetailSheet or slide ConfirmRail
                        ConfirmRail(
                            leftLabel: appState.t("拒绝", "Deny"),
                            rightLabel: appState.t("批准可写", "Approve Write"),
                            leftIsDestructive: true,
                            isDisabled: isReadOnly,
                            isBusy: isBusy,
                            onRightConfirm: {
                                Task { await appState.approveDelegationTool(session: session, approval: approval) }
                            },
                            onLeftConfirm: {
                                Task { await appState.denyDelegationTool(session: session, approval: approval, reason: nil) }
                            }
                        )
                        .id("overview-write-\(approval.childStageId)-\(approval.attempt)-\(approval.approvalId)")

                    case .readonly:
                        HStack(spacing: ArmilSpacing.xs) {
                            Button {
                                ArmilHaptics.warning()
                                Task { await appState.denyDelegationTool(session: session, approval: approval, reason: nil) }
                            } label: {
                                Text(appState.t("拒绝", "Deny"))
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.stop)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: ArmilSpacing.minTouchTarget)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .fill(ArmilColors.stopSoft)
                                    )
                            }
                            .buttonStyle(.armilPress)
                            .disabled(isBusy)

                            Button {
                                ArmilHaptics.success()
                                Task { await appState.approveDelegationTool(session: session, approval: approval) }
                            } label: {
                                Text(appState.t("批准只读", "Approve"))
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.onAccent)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: ArmilSpacing.minTouchTarget)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .fill(ArmilColors.accent)
                                    )
                            }
                            .buttonStyle(.armilPress)
                            .disabled(isBusy)
                        }
                        .opacity(isBusy ? 0.5 : 1.0)
                    }
                } else {
                    // Child tool execution approval: NEVER allow one-tap on a truncated command — open full detail + ConfirmRail
                    Button {
                        ArmilHaptics.tap()
                        detailRequestKey = .child(workItemId: session.workItemId, approval: approval)
                    } label: {
                        Text(appState.t("查看完整命令并审批 ›", "Review Command & Approve ›"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.stop)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(ArmilColors.stopSoft)
                            )
                    }
                    .buttonStyle(.armilPress)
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
                .strokeBorder(isQuestion ? ArmilColors.border : ArmilColors.stop.opacity(0.35), lineWidth: 1)
        )
    }
}

// MARK: - 3b. Dedicated Child Question Sheet (Answer directly from SubtasksOverviewSheet without multi-sheet dismiss)

public struct ChildQuestionSheetKey: Identifiable, Equatable, Sendable {
    public let workItemId: String
    public let childStageId: String
    public let attempt: Int
    public let approvalId: String

    public var id: String {
        "child-q-sheet:\(workItemId):\(childStageId):\(attempt):\(approvalId)"
    }

    public init(workItemId: String, approval: DelegationPendingApproval) {
        self.workItemId = workItemId
        self.childStageId = approval.childStageId
        self.attempt = approval.attempt
        self.approvalId = approval.approvalId
    }
}

public struct ChildQuestionSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    public let key: ChildQuestionSheetKey

    public init(key: ChildQuestionSheetKey) {
        self.key = key
    }

    private var liveSession: CockpitSession? {
        appState.session(by: key.workItemId)
    }

    private var liveApproval: DelegationPendingApproval? {
        liveSession?.collaboration?.pendingApprovals.first(where: {
            $0.childStageId == key.childStageId
                && $0.attempt == key.attempt
                && $0.approvalId == key.approvalId
        })
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                if let session = liveSession, let approval = liveApproval, let question = approval.asPendingQuestion {
                    QuestionCard(
                        session: session,
                        question: question,
                        isDisabled: session.status == .accepted || appState.isMutatingDisabled,
                        compactInline: false,
                        onSubmit: { answers in
                            Task {
                                await appState.submitDelegationQuestionAnswers(
                                    session: session,
                                    approval: approval,
                                    answers: answers
                                )
                            }
                        },
                        onSkip: {
                            Task {
                                await appState.skipDelegationQuestion(session: session, approval: approval)
                            }
                        }
                    )
                    .id(key.id)
                    .padding(.horizontal, ArmilSpacing.md)
                    .padding(.top, ArmilSpacing.md)
                    .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                } else {
                    VStack(spacing: ArmilSpacing.sm) {
                        Text(appState.t("该子任务提问已处理或已失效。", "This subtask question is no longer pending."))
                            .font(ArmilTypography.bodyLg)
                            .foregroundStyle(ArmilColors.textSecondary)
                        Button(appState.t("关闭", "Close")) { dismiss() }
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.accent)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                    }
                    .padding(ArmilSpacing.lg)
                }
            }
            .navigationTitle(appState.t("子任务提问", "Subtask Question"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("关闭", "Close")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
            }
            .onChange(of: liveApproval == nil) { _, gone in
                if gone { dismiss() }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 4. Single-Slot Bounded Bottom Action Dock for LiveChatView (Zero Stacking, Isolated State, 375pt Safe)

public enum ApprovalDetailRequestKey: Identifiable, Equatable, Sendable {
    case main(workItemId: String, stageId: String, attempt: Int, requestId: String)
    case child(workItemId: String, childStageId: String, attempt: Int, approvalId: String, delegationId: String?)

    public static func main(workItemId: String, session: CockpitSession, approval: PendingApproval) -> ApprovalDetailRequestKey {
        .main(workItemId: workItemId, stageId: session.stageId, attempt: session.attempts, requestId: approval.requestId)
    }

    public static func child(workItemId: String, approval: DelegationPendingApproval) -> ApprovalDetailRequestKey {
        .child(
            workItemId: workItemId,
            childStageId: approval.childStageId,
            attempt: approval.attempt,
            approvalId: approval.approvalId,
            delegationId: approval.delegationId
        )
    }

    public var id: String {
        switch self {
        case .main(let wi, let st, let att, let req):
            return "detail-main:\(wi):\(st):\(att):\(req)"
        case .child(let wi, let cst, let att, let ap, let did):
            return "detail-child:\(wi):\(cst):\(att):\(ap):\(did ?? "")"
        }
    }

    public var workItemId: String {
        switch self {
        case .main(let wi, _, _, _), .child(let wi, _, _, _, _):
            return wi
        }
    }
}

// MARK: - 3b. Composer Single-Slot Collaboration Attention View (`P0 > P1 > P2`)

/// Crisp 1.5pt hairline close glyph (`×`) aligned with Armil's Reicon geometry.
private struct ArmilHairlineCloseGlyph: View {
    let size: CGFloat

    init(size: CGFloat = 14) {
        self.size = size
    }

    var body: some View {
        Canvas { ctx, canvasSize in
            let inset: CGFloat = 2.5
            var path = Path()
            path.move(to: CGPoint(x: inset, y: inset))
            path.addLine(to: CGPoint(x: canvasSize.width - inset, y: canvasSize.height - inset))
            path.move(to: CGPoint(x: canvasSize.width - inset, y: inset))
            path.addLine(to: CGPoint(x: inset, y: canvasSize.height - inset))
            ctx.stroke(
                path,
                with: .foreground,
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Borderless transparent icon button with a soft neutral press surface (`ArmilColors.surfaceHover`)
/// and thumb-friendly ≥36×36pt hit area.
private struct ArmilGhostCloseButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: 36, minHeight: 36)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                    .fill(configuration.isPressed ? ArmilColors.surfaceHover : Color.clear)
            )
            .contentShape(Rectangle())
    }
}

/// Unified single-slot presenter above `ComposerBar`.
/// Enforces `P0 > P1 > P2` mutual exclusion and collapses cleanly to true zero height when `.none`.
public struct ComposerAttentionSlotView: View {
    @Environment(AppState.self) private var appState

    public let session: CockpitSession
    public let slot: ComposerAttentionSlot
    public let onInspectDelegation: (String) -> Void
    public let onOpenSubtasksOverview: () -> Void

    public init(
        session: CockpitSession,
        slot: ComposerAttentionSlot,
        onInspectDelegation: @escaping (String) -> Void,
        onOpenSubtasksOverview: @escaping () -> Void
    ) {
        self.session = session
        self.slot = slot
        self.onInspectDelegation = onInspectDelegation
        self.onOpenSubtasksOverview = onOpenSubtasksOverview
    }

    public var body: some View {
        switch slot {
        case .none:
            EmptyView()
        case .p0Actions(let items):
            ChatInlineActionDock(
                session: session,
                items: items,
                onInspectDelegation: onInspectDelegation,
                onOpenSubtasksOverview: onOpenSubtasksOverview
            )
        case .p0StopUnconfirmed(let model), .p1Notice(let model):
            CollaborationStatusBannerView(
                session: session,
                model: model,
                onInspectDelegation: onInspectDelegation,
                onOpenSubtasksOverview: onOpenSubtasksOverview
            )
        case .p2DeliveryGap(let model):
            CollaborationDeliveryGapBarView(
                session: session,
                model: model,
                onOpenSubtasksOverview: onOpenSubtasksOverview
            )
        }
    }
}

/// Quiet, flat single-layer neutral bar for P1 abnormal collaboration terminations and P0 `stop_unconfirmed`.
/// - Light `#F5F5F7` / Dark `#1C1C1E` surface + `1pt` neutral border (`#E5E5E7` / `#2C2C2E`), radius `12pt`.
/// - Only `stop_unconfirmed` / `loop_detected` use a subtle low-saturation hint border; never bright blue fills or red slabs.
/// - Compact two-row layout on narrow iPhone (`< 600pt`), expanding cleanly to a single row on iPad / wide screens (`>= 600pt`).
public struct CollaborationStatusBannerView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public let session: CockpitSession
    public let model: CollaborationStatusBannerModel
    public let onInspectDelegation: (String) -> Void
    public let onOpenSubtasksOverview: () -> Void

    @State private var measuredWidth: CGFloat = 0

    public init(
        session: CockpitSession,
        model: CollaborationStatusBannerModel,
        onInspectDelegation: @escaping (String) -> Void,
        onOpenSubtasksOverview: @escaping () -> Void
    ) {
        self.session = session
        self.model = model
        self.onInspectDelegation = onInspectDelegation
        self.onOpenSubtasksOverview = onOpenSubtasksOverview
    }

    private var isWideLayout: Bool {
        measuredWidth >= 600
    }

    private var isBusy: Bool {
        appState.isSessionBusy(session.workItemId)
            || model.targetDelegationIds.contains(where: { appState.busyDelegationIds.contains($0) })
    }

    private var isDisabled: Bool {
        appState.isMutatingDisabled || session.status == .accepted || isBusy
    }

    private var borderColor: Color {
        model.usesSoftAlertBorder ? ArmilColors.stop.opacity(0.28) : ArmilColors.border
    }

    public var body: some View {
        Group {
            if isWideLayout {
                wideSingleRowContent
            } else {
                compactTwoRowContent
            }
        }
        .padding(ArmilSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { measuredWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, newWidth in
                        if abs(newWidth - measuredWidth) > 1 {
                            measuredWidth = newWidth
                        }
                    }
            }
        )
        .padding(.horizontal, ArmilSpacing.sm)
        .padding(.bottom, ArmilSpacing.xs)
    }

    private var compactTwoRowContent: some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            // Row 1: Minimal icon + summary (1-2 lines, tail ellipsis) + right-aligned monospaced quota pill
            HStack(alignment: .top, spacing: ArmilSpacing.xs) {
                Image(systemName: model.iconName)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(ArmilColors.textSecondary)
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)

                Text(model.summary)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let quota = model.quotaText, !quota.isEmpty {
                    quotaPill(quota)
                }
            }

            // Row 2: At most 2 compact neutral action pills (8pt spacing, no wrap) + Spacer + right-aligned ×
            HStack(spacing: ArmilSpacing.xs) {
                ForEach(Array(model.actions.prefix(2))) { action in
                    neutralActionButton(action)
                }

                Spacer(minLength: ArmilSpacing.xs)

                if model.canCollapseLocally {
                    collapseCloseButton
                }
            }
        }
    }

    private var wideSingleRowContent: some View {
        HStack(spacing: ArmilSpacing.sm) {
            HStack(spacing: ArmilSpacing.xs) {
                Image(systemName: model.iconName)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(ArmilColors.textSecondary)
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)

                Text(model.summary)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let quota = model.quotaText, !quota.isEmpty {
                    quotaPill(quota)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: ArmilSpacing.xs) {
                ForEach(Array(model.actions.prefix(2))) { action in
                    neutralActionButton(action)
                }

                if model.canCollapseLocally {
                    collapseCloseButton
                }
            }
        }
    }

    private func quotaPill(_ text: String) -> some View {
        Text(text)
            .font(ArmilTypography.code)
            .monospacedDigit()
            .foregroundStyle(ArmilColors.textSecondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                    .fill(ArmilColors.canvas)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                    .strokeBorder(ArmilColors.border, lineWidth: 1)
            )
    }

    private func neutralActionButton(_ action: CollaborationBannerAction) -> some View {
        let isNavigationOnly: Bool = {
            if case .inspectDelegation = action.kind { return true }
            return false
        }()
        return Button {
            ArmilHaptics.tap()
            performAction(action)
        } label: {
            Text(action.title)
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                        .fill(ArmilColors.canvas)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                )
        }
        .buttonStyle(.armilPress)
        .disabled(!isNavigationOnly && isDisabled)
        .opacity((!isNavigationOnly && isDisabled) ? 0.5 : 1.0)
    }

    private var collapseCloseButton: some View {
        Button {
            ArmilHaptics.selection()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                appState.dismissCollaborationNoticeLocally(
                    workItemId: session.workItemId,
                    fingerprint: model.fingerprint
                )
            }
        } label: {
            ArmilHairlineCloseGlyph(size: 16)
                .foregroundStyle(ArmilColors.textSecondary)
        }
        .buttonStyle(ArmilGhostCloseButtonStyle())
        .padding(.trailing, -8)
        .accessibilityLabel(appState.t("暂先收起至顶部协作入口", "Collapse to top collaboration bar"))
    }

    private func performAction(_ action: CollaborationBannerAction) {
        switch action.kind {
        case .inspectDelegation(let delegationId):
            if let delegationId, !delegationId.isEmpty {
                onInspectDelegation(delegationId)
            } else {
                onOpenSubtasksOverview()
            }

        case .retryStop(let delegationId):
            if let delegationId, !delegationId.isEmpty {
                Task {
                    await appState.cancelDelegation(session: session, delegationId: delegationId)
                }
            } else {
                onOpenSubtasksOverview()
            }

        case .dismiss(let kind, let delegationIds, let resumeParent):
            Task {
                _ = await appState.dismissCollaboration(
                    session: session,
                    kind: kind,
                    delegationIds: delegationIds,
                    resumeParent: resumeParent,
                    onFallbackOpenOverview: onOpenSubtasksOverview
                )
            }

        case .extendLimit:
            Task {
                await appState.extendCollaborationLimit(session: session)
            }

        case .releaseLoopBreaker, .resumeAutoFlow:
            Task {
                await appState.setCollaborationPaused(session: session, paused: false)
            }
        }
    }
}

/// P2 ultra-light static `deliveryGap` strip: borderless, transparent, single-line.
/// Shown ONLY when no P0/P1 exists AND main session is idle (`status != .running`).
public struct CollaborationDeliveryGapBarView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public let session: CockpitSession
    public let model: CollaborationDeliveryGapBannerModel
    public let onOpenSubtasksOverview: () -> Void

    public init(
        session: CockpitSession,
        model: CollaborationDeliveryGapBannerModel,
        onOpenSubtasksOverview: @escaping () -> Void
    ) {
        self.session = session
        self.model = model
        self.onOpenSubtasksOverview = onOpenSubtasksOverview
    }

    private var isDisabled: Bool {
        appState.isMutatingDisabled || session.status == .accepted || appState.isSessionBusy(session.workItemId)
    }

    public var body: some View {
        HStack(spacing: ArmilSpacing.xs) {
            Text(model.summary)
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                ArmilHaptics.tap()
                onOpenSubtasksOverview()
            } label: {
                Text(appState.t("查看协作", "View"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.accent)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !model.unwaivedFailedDelegationIds.isEmpty {
                Button {
                    ArmilHaptics.tap()
                    Task {
                        _ = await appState.dismissCollaboration(
                            session: session,
                            kind: model.dismissKind,
                            delegationIds: model.unwaivedFailedDelegationIds,
                            resumeParent: false,
                            onFallbackOpenOverview: onOpenSubtasksOverview
                        )
                    }
                } label: {
                    Text(appState.t("放弃失败项", "Skip Failed"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .opacity(isDisabled ? 0.5 : 1.0)
            }

            Button {
                ArmilHaptics.selection()
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    appState.dismissCollaborationNoticeLocally(
                        workItemId: session.workItemId,
                        fingerprint: model.fingerprint
                    )
                }
            } label: {
                ArmilHairlineCloseGlyph(size: 16)
                    .foregroundStyle(ArmilColors.textSecondary)
            }
            .buttonStyle(ArmilGhostCloseButtonStyle())
            .padding(.trailing, -8)
            .accessibilityLabel(appState.t("暂先收起至顶部协作入口", "Collapse to top collaboration bar"))
        }
        .padding(.horizontal, ArmilSpacing.sm)
        .padding(.bottom, ArmilSpacing.xs)
    }
}

public struct ChatInlineActionDock: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public let session: CockpitSession
    public let items: [ChatInlineActionItem]
    public let onInspectDelegation: (String) -> Void
    public let onOpenSubtasksOverview: () -> Void

    // Stable ID selection prevents index drift when items are inserted/removed in background SSE updates
    @State private var selectedItemId: String?
    @State private var isCollapsed: Bool = false
    @State private var detailRequestKey: ApprovalDetailRequestKey?
    @State private var showInlineDenyComposer: Bool = false
    @State private var denyReason: String = ""

    public init(
        session: CockpitSession,
        items: [ChatInlineActionItem],
        onInspectDelegation: @escaping (String) -> Void,
        onOpenSubtasksOverview: @escaping () -> Void
    ) {
        self.session = session
        self.items = items
        self.onInspectDelegation = onInspectDelegation
        self.onOpenSubtasksOverview = onOpenSubtasksOverview
    }

    private var activeIndex: Int {
        guard !items.isEmpty else { return 0 }
        if let selectedItemId,
           let idx = items.firstIndex(where: { $0.stableIdentity(for: session) == selectedItemId }) {
            return idx
        }
        return 0
    }

    public var body: some View {
        if items.isEmpty {
            EmptyView()
        } else {
            let currentIdx = activeIndex
            let currentItem = items[currentIdx]
            let currentIdentity = currentItem.stableIdentity(for: session)
            let isReadOnly = session.status == .accepted || appState.isMutatingDisabled

            VStack(spacing: 0) {
                if isCollapsed {
                    collapsedStrip(item: currentItem, index: currentIdx)
                } else {
                    expandedDockCard(item: currentItem, identity: currentIdentity, index: currentIdx, isReadOnly: isReadOnly)
                }
            }
            .padding(.horizontal, ArmilSpacing.sm)
            .padding(.bottom, ArmilSpacing.xs)
            .onChange(of: currentIdentity) { _, _ in
                // Strictly clear inline deny draft whenever the active request changes (flipping pages or live resolution)
                showInlineDenyComposer = false
                denyReason = ""
            }
            .onChange(of: items.map { $0.stableIdentity(for: session) }) { _, newIds in
                if let current = selectedItemId, !newIds.contains(current) {
                    selectedItemId = newIds.first
                }
                if let openKey = detailRequestKey, !isDetailKeyStillPending(openKey) {
                    detailRequestKey = nil
                }
            }
            .sheet(item: $detailRequestKey) { key in
                ApprovalDetailSheet(requestKey: key)
                    .environment(appState)
            }
        }
    }

    private func isDetailKeyStillPending(_ key: ApprovalDetailRequestKey) -> Bool {
        switch key {
        case .main(_, let st, let att, let req):
            return session.stageId == st && session.attempts == att && session.pendingApproval?.requestId == req
        case .child(_, let cst, let att, let ap, _):
            return session.collaboration?.pendingApprovals.contains(where: {
                $0.childStageId == cst && $0.attempt == att && $0.approvalId == ap
            }) == true
        }
    }

    private func selectRelative(_ delta: Int, from currentIdx: Int) {
        guard items.count > 1 else { return }
        let nextIdx = (currentIdx + delta + items.count) % items.count
        selectedItemId = items[nextIdx].stableIdentity(for: session)
    }

    // MARK: Collapsed 48pt Bar

    private func collapsedStrip(item: ChatInlineActionItem, index: Int) -> some View {
        let meta = dockHeaderMeta(for: item)
        return Button {
            ArmilHaptics.selection()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                isCollapsed = false
            }
        } label: {
            HStack(spacing: ArmilSpacing.xs) {
                Circle()
                    .fill(meta.tone.dotColor)
                    .frame(width: 8, height: 8)
                Text(meta.tag)
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(meta.tone == .neutral ? ArmilColors.textPrimary : meta.tone.dotColor)
                    .fixedSize(horizontal: true, vertical: false)
                Text(meta.compactTitle)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if items.count > 1 {
                    Text("\(index + 1)/\(items.count)")
                        .font(ArmilTypography.code)
                        .monospacedDigit()
                        .foregroundStyle(ArmilColors.textSecondary)
                }
                Text(appState.t("展开", "Show"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.accent)
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ArmilColors.accent)
            }
            .padding(.horizontal, ArmilSpacing.sm)
            .frame(minHeight: 48)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .strokeBorder(meta.tone == .stop ? ArmilColors.stop.opacity(0.4) : ArmilColors.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: Expanded Compact Dock Card

    @ViewBuilder
    private func expandedDockCard(item: ChatInlineActionItem, identity: String, index: Int, isReadOnly: Bool) -> some View {
        switch item {
        case .mainApproval(let approval):
            compactMainApprovalCard(approval: approval, identity: identity, index: index, isReadOnly: isReadOnly)

        case .childApproval(let childApproval):
            compactChildApprovalCard(approval: childApproval, identity: identity, index: index, isReadOnly: isReadOnly)

        case .childQuestion(let childApproval, let question):
            let descriptor = childApproval.agentId.flatMap { appState.agentDescriptor(for: $0) }
            let agentName = descriptor?.preferredDisplayName ?? childApproval.agentId ?? childApproval.engine
            compactQuestionDock(
                headerTag: appState.t("子任务提问", "Subtask Question"),
                agent: descriptor,
                fallbackAgentId: childApproval.engine ?? childApproval.agentId,
                agentName: agentName,
                question: question,
                identity: identity,
                index: index,
                isReadOnly: isReadOnly,
                onSubmit: { answers in
                    Task {
                        await appState.submitDelegationQuestionAnswers(
                            session: session,
                            approval: childApproval,
                            answers: answers
                        )
                    }
                },
                onSkip: {
                    Task {
                        await appState.skipDelegationQuestion(session: session, approval: childApproval)
                    }
                }
            )

        case .mainQuestion(let question):
            compactQuestionDock(
                headerTag: appState.t("待回答", "Question"),
                agent: nil,
                fallbackAgentId: nil,
                agentName: nil,
                question: question,
                identity: identity,
                index: index,
                isReadOnly: isReadOnly,
                onSubmit: { answers in
                    Task {
                        await appState.submitQuestionAnswers(
                            session: session,
                            requestId: question.requestId,
                            answers: answers
                        )
                    }
                },
                onSkip: {
                    Task { await appState.skipQuestion(session: session, requestId: question.requestId) }
                }
            )

        case .v3Attention(let attention):
            compactV3AttentionCard(attention: attention, identity: identity, index: index, isReadOnly: isReadOnly)
        }
    }

    /// Strictly 3-zone top bar designed for 375pt iPhone + English + Dynamic Type:
    /// Left = single status tag, Right = compact pager (when >1) + icon detail (44×44) + collapse (44×44).
    /// Sub-agent identity sits cleanly in the card body with full horizontal width!
    private func dockTopBar(
        tag: String,
        tone: CollaborationBadgeTone,
        index: Int,
        onDetail: (() -> Void)? = nil
    ) -> some View {
        HStack(spacing: 4) {
            ArmilTag(tag, tone: tone.tagTone)
                .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 4)

            if items.count > 1 {
                HStack(spacing: 0) {
                    Button {
                        ArmilHaptics.selection()
                        selectRelative(-1, from: index)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ArmilColors.textSecondary)
                            .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(appState.t("上一条待办", "Previous pending item"))

                    Text("\(index + 1)/\(items.count)")
                        .font(ArmilTypography.code)
                        .monospacedDigit()
                        .foregroundStyle(ArmilColors.textSecondary)
                        .fixedSize(horizontal: true, vertical: false)

                    Button {
                        ArmilHaptics.selection()
                        selectRelative(1, from: index)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ArmilColors.textSecondary)
                            .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(appState.t("下一条待办", "Next pending item"))
                }
            }

            if let onDetail {
                Button {
                    ArmilHaptics.tap()
                    onDetail()
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ArmilColors.accent)
                        .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(appState.t("查看审批详情", "View approval details"))
            }

            Button {
                ArmilHaptics.selection()
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    isCollapsed = true
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ArmilColors.textSecondary)
                    .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(appState.t("收起审批条", "Collapse approval bar"))
        }
    }

    private func compactMainApprovalCard(approval: PendingApproval, identity: String, index: Int, isReadOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            dockTopBar(
                tag: appState.t("待审批", "Approval"),
                tone: .stop,
                index: index,
                onDetail: { detailRequestKey = .main(workItemId: session.workItemId, session: session, approval: approval) }
            )

            // Strictly height-bounded body: natural height when short, scrolls smoothly beyond 112pt
            let mainPreview = VStack(alignment: .leading, spacing: 6) {
                Text(approval.toolName)
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textSecondary)

                if let hit = approval.safetyHits.first {
                    HStack(spacing: 6) {
                        ArmilTag(hit.label.isEmpty ? hit.code : hit.label, tone: .stop)
                        if !hit.reason.isEmpty {
                            Text(hit.reason)
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.stop)
                                .lineLimit(1)
                        }
                    }
                }

                if let cmd = approval.command, !cmd.isEmpty {
                    Text(cmd)
                        .font(ArmilTypography.code)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, ArmilSpacing.xs)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                .fill(ArmilColors.canvas)
                        )
                } else if let summary = approval.summary, !summary.isEmpty {
                    Text(summary)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ViewThatFits(in: .vertical) {
                mainPreview
                ScrollView { mainPreview }
            }
            .frame(maxHeight: 112)

            if showInlineDenyComposer {
                inlineDenyReasonBar(isDisabled: isReadOnly) { reason in
                    Task { await appState.denyTool(session: session, requestId: approval.requestId, reason: reason) }
                }
            } else {
                ConfirmRail(
                    leftLabel: appState.t("拒绝", "Deny"),
                    rightLabel: appState.t("批准", "Approve"),
                    leftIsDestructive: true,
                    isDisabled: isReadOnly,
                    isBusy: appState.isSessionBusy(session.workItemId),
                    onRightConfirm: {
                        Task { await appState.approveTool(session: session, requestId: approval.requestId) }
                    },
                    onLeftConfirm: {
                        showInlineDenyComposer = true
                    }
                )
                .id("rail-\(identity)")
            }
        }
        .padding(ArmilSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                .strokeBorder(ArmilColors.stop.opacity(0.35), lineWidth: 1)
        )
    }

    private func compactChildApprovalCard(approval: DelegationPendingApproval, identity: String, index: Int, isReadOnly: Bool) -> some View {
        let matchedDelegation = resolveLiveDelegation(delegationId: approval.delegationId, session: session, appState: appState)
        let childAgent = approval.agentId.flatMap { appState.agentDescriptor(for: $0) }
        let agentName = childAgent?.preferredDisplayName ?? approval.agentId ?? approval.engine ?? "Sub-agent"
        let permMode = CollaborationV3Policy.resolvedPermissionMode(approval: approval, delegation: matchedDelegation)
        let isBusy = appState.isSessionBusy(session.workItemId)
            || (approval.delegationId.map { appState.busyDelegationIds.contains($0) } ?? false)

        return VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            dockTopBar(
                tag: approval.isStartApproval
                    ? appState.t("委派待确认", "Confirm Start")
                    : appState.t("协作审批", "Subtask Approval"),
                tone: .stop,
                index: index,
                onDetail: { detailRequestKey = .child(workItemId: session.workItemId, approval: approval) }
            )

            // Strictly height-bounded body with full-width sub-agent identity row
            let childPreview = VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    AgentBrandIconView(
                        agent: childAgent,
                        fallbackAgentId: approval.engine ?? approval.agentId ?? "",
                        size: 13,
                        color: ArmilColors.textPrimary
                    )
                    Text(agentName)
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(1)

                    if approval.isStartApproval {
                        Text("·")
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                        Text(permMode.descriptiveLabel(language: appState.language))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(permMode == .write ? ArmilColors.stop : ArmilColors.textSecondary)
                            .lineLimit(1)
                    } else {
                        Text("· \(approval.toolName)")
                            .font(ArmilTypography.code)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }

                if approval.isStartApproval {
                    let title = approval.delegationTitle ?? matchedDelegation?.title ?? approval.toolName
                    Text(title)
                        .font(ArmilTypography.bodyLgMedium)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(2)

                    if let d = matchedDelegation {
                        let compact = CollaborationV3Formatter.compactListMeta(for: d, language: appState.language)
                        if !compact.isEmpty {
                            Text(compact)
                                .font(ArmilTypography.code)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                        }
                    } else if let summary = approval.summary, !summary.isEmpty, summary != title {
                        Text(summary)
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .lineLimit(2)
                    }
                } else {
                    if let cmd = approval.command, !cmd.isEmpty {
                        Text(cmd)
                            .font(ArmilTypography.code)
                            .foregroundStyle(ArmilColors.textPrimary)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, ArmilSpacing.xs)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(ArmilColors.canvas)
                            )
                    } else if let summary = approval.summary, !summary.isEmpty {
                        Text(summary)
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textPrimary)
                            .lineLimit(3)
                    }
                }

                if let hit = approval.safetyHits.first {
                    HStack(spacing: 6) {
                        ArmilTag(hit.label.isEmpty ? hit.code : hit.label, tone: .stop)
                        if !hit.reason.isEmpty {
                            Text(hit.reason)
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.stop)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ViewThatFits(in: .vertical) {
                childPreview
                ScrollView { childPreview }
            }
            .frame(maxHeight: 112)

            if showInlineDenyComposer {
                inlineDenyReasonBar(isDisabled: isReadOnly || isBusy) { reason in
                    Task { await appState.denyDelegationTool(session: session, approval: approval, reason: reason) }
                }
            } else if approval.isStartApproval {
                switch permMode {
                case .unknown:
                    HStack(spacing: ArmilSpacing.xs) {
                        ProgressView()
                            .controlSize(.small)
                        Text(appState.t("正在同步委派权限模式…", "Syncing delegation permission mode…"))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .lineLimit(1)
                        Spacer()
                        Button {
                            ArmilHaptics.tap()
                            Task {
                                if let delId = approval.delegationId {
                                    _ = await appState.refreshDelegationDetail(delegationId: delId)
                                } else {
                                    _ = await appState.refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
                                }
                            }
                        } label: {
                            Text(appState.t("同步", "Sync"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.accent)
                                .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
                        }
                        .buttonStyle(.plain)
                    }
                    .task(id: approval.delegationId ?? identity) {
                        if let delId = approval.delegationId {
                            _ = await appState.refreshDelegationDetail(delegationId: delId)
                        }
                    }

                case .readonly:
                    // Confirmed readonly start: fast crisp 44pt buttons
                    HStack(spacing: ArmilSpacing.xs) {
                        Button {
                            ArmilHaptics.warning()
                            Task { await appState.denyDelegationTool(session: session, approval: approval, reason: nil) }
                        } label: {
                            Text(appState.t("拒绝", "Deny"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.stop)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.stopSoft)
                                )
                        }
                        .buttonStyle(.armilPress)
                        .disabled(isReadOnly || isBusy)

                        if let delId = approval.delegationId, matchedDelegation?.isV3 == true {
                            Button {
                                ArmilHaptics.tap()
                                onInspectDelegation(delId)
                            } label: {
                                Text(appState.t("改派", "Reassign"))
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: ArmilSpacing.minTouchTarget)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                            .fill(ArmilColors.canvas)
                                    )
                            }
                            .buttonStyle(.armilPress)
                            .disabled(isReadOnly || isBusy)
                        }

                        Button {
                            ArmilHaptics.success()
                            Task { await appState.approveDelegationTool(session: session, approval: approval) }
                        } label: {
                            Text(appState.t("批准只读", "Approve"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.onAccent)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.accent)
                                )
                        }
                        .buttonStyle(.armilPress)
                        .disabled(isReadOnly || isBusy)
                    }
                    .opacity((isReadOnly || isBusy) ? 0.5 : 1.0)

                case .write:
                    ConfirmRail(
                        leftLabel: appState.t("拒绝", "Deny"),
                        rightLabel: appState.t("批准可写", "Approve Write"),
                        leftIsDestructive: true,
                        isDisabled: isReadOnly,
                        isBusy: isBusy,
                        onRightConfirm: {
                            Task { await appState.approveDelegationTool(session: session, approval: approval) }
                        },
                        onLeftConfirm: {
                            showInlineDenyComposer = true
                        }
                    )
                    .id("rail-\(identity)")
                }
            } else {
                // Child tool approval: always protected by ConfirmRail
                ConfirmRail(
                    leftLabel: appState.t("拒绝", "Deny"),
                    rightLabel: appState.t("批准", "Approve"),
                    leftIsDestructive: true,
                    isDisabled: isReadOnly,
                    isBusy: isBusy,
                    onRightConfirm: {
                        Task { await appState.approveDelegationTool(session: session, approval: approval) }
                    },
                    onLeftConfirm: {
                        showInlineDenyComposer = true
                    }
                )
                .id("rail-\(identity)")
            }
        }
        .padding(ArmilSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                .strokeBorder(ArmilColors.stop.opacity(0.35), lineWidth: 1)
        )
    }

    private func compactV3AttentionCard(attention: CollaborationV3Attention, identity: String, index: Int, isReadOnly: Bool) -> some View {
        let matchedDelegation = resolveLiveDelegation(delegationId: attention.delegationId, session: session, appState: appState)
        let childAgent = matchedDelegation?.agentId.flatMap { appState.agentDescriptor(for: $0) }
        let agentName = childAgent?.preferredDisplayName ?? matchedDelegation?.agentId ?? matchedDelegation?.engine
        let permMode = CollaborationV3Policy.resolvedPermissionMode(delegation: matchedDelegation)
        let tone: CollaborationBadgeTone = attention.isUrgentStop || {
            if case .delegationStart = attention { return true }
            if case .heldTask = attention { return true }
            return false
        }() ? .stop : .accent

        return VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            dockTopBar(
                tag: attention.badgeTitle(language: appState.language),
                tone: tone,
                index: index,
                onDetail: attention.delegationId.map { delId in { onInspectDelegation(delId) } }
            )

            let attentionPreview = VStack(alignment: .leading, spacing: 6) {
                if let agentName, !agentName.isEmpty {
                    HStack(spacing: 6) {
                        AgentBrandIconView(
                            agent: childAgent,
                            fallbackAgentId: matchedDelegation?.engine ?? matchedDelegation?.agentId ?? "",
                            size: 13,
                            color: ArmilColors.textPrimary
                        )
                        Text(agentName)
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.textPrimary)
                            .lineLimit(1)
                        if case .delegationStart = attention {
                            Text("·")
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                            Text(permMode.descriptiveLabel(language: appState.language))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(permMode == .write ? ArmilColors.stop : ArmilColors.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                }

                Text(attention.headline(language: appState.language))
                    .font(ArmilTypography.bodyLgMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(2)

                if let detail = attention.detailText(language: appState.language), !detail.isEmpty {
                    Text(detail)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ViewThatFits(in: .vertical) {
                attentionPreview
                ScrollView { attentionPreview }
            }
            .frame(maxHeight: 112)

            if case .delegationStart = attention, let d = matchedDelegation, d.isV3, !isReadOnly {
                let isBusy = appState.busyDelegationIds.contains(d.id)
                switch permMode {
                case .unknown:
                    HStack(spacing: ArmilSpacing.xs) {
                        ProgressView()
                            .controlSize(.small)
                        Text(appState.t("正在同步委派权限模式…", "Syncing delegation permission mode…"))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .lineLimit(1)
                        Spacer()
                        Button {
                            ArmilHaptics.tap()
                            Task { _ = await appState.refreshDelegationDetail(delegationId: d.id) }
                        } label: {
                            Text(appState.t("同步", "Sync"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.accent)
                                .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
                        }
                        .buttonStyle(.plain)
                    }
                    .task(id: d.id) {
                        _ = await appState.refreshDelegationDetail(delegationId: d.id)
                    }

                case .write:
                    ConfirmRail(
                        leftLabel: appState.t("拒绝", "Deny"),
                        rightLabel: appState.t("批准可写", "Approve Write"),
                        leftIsDestructive: true,
                        isDisabled: isReadOnly,
                        isBusy: isBusy,
                        onRightConfirm: {
                            Task { _ = await appState.controlDelegation(session: session, delegation: d, action: .approve) }
                        },
                        onLeftConfirm: {
                            Task { _ = await appState.controlDelegation(session: session, delegation: d, action: .deny) }
                        }
                    )
                    .id("rail-\(identity)")

                case .readonly:
                    HStack(spacing: ArmilSpacing.xs) {
                        Button {
                            ArmilHaptics.warning()
                            Task { _ = await appState.controlDelegation(session: session, delegation: d, action: .deny) }
                        } label: {
                            Text(appState.t("拒绝", "Deny"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.stop)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.stopSoft)
                                )
                        }
                        .buttonStyle(.armilPress)
                        .disabled(isBusy)

                        Button {
                            ArmilHaptics.tap()
                            onInspectDelegation(d.id)
                        } label: {
                            Text(appState.t("改派", "Reassign"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.textPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.canvas)
                                )
                        }
                        .buttonStyle(.armilPress)
                        .disabled(isBusy)

                        Button {
                            ArmilHaptics.success()
                            Task { _ = await appState.controlDelegation(session: session, delegation: d, action: .approve) }
                        } label: {
                            Text(appState.t("批准只读", "Approve"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.onAccent)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.accent)
                                )
                        }
                        .buttonStyle(.armilPress)
                        .disabled(isBusy)
                    }
                    .opacity(isBusy ? 0.5 : 1.0)
                }
            } else {
                Button {
                    ArmilHaptics.tap()
                    if let delId = attention.delegationId {
                        onInspectDelegation(delId)
                    } else {
                        onOpenSubtasksOverview()
                    }
                } label: {
                    Text(attention.delegationId != nil
                         ? appState.t("打开子任务透视与干预", "Inspect & Intervene")
                         : appState.t("查看协作子任务", "View Subtasks"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(tone == .stop ? ArmilColors.onStop : ArmilColors.onAccent)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(tone == .stop ? ArmilColors.stop : ArmilColors.accent)
                        )
                }
                .buttonStyle(.armilPress)
            }
        }
        .padding(ArmilSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                .strokeBorder(tone == .stop ? ArmilColors.stop.opacity(0.35) : ArmilColors.border, lineWidth: 1)
        )
    }

    private func compactQuestionDock(
        headerTag: String,
        agent: AgentDescriptor?,
        fallbackAgentId: String?,
        agentName: String?,
        question: PendingQuestion,
        identity: String,
        index: Int,
        isReadOnly: Bool,
        onSubmit: @escaping ([String: String]) -> Void,
        onSkip: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            dockTopBar(tag: headerTag, tone: .neutral, index: index)

            if let agentName, !agentName.isEmpty {
                HStack(spacing: 6) {
                    AgentBrandIconView(
                        agent: agent,
                        fallbackAgentId: fallbackAgentId,
                        size: 13,
                        color: ArmilColors.textSecondary
                    )
                    Text(agentName)
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }

            QuestionCard(
                session: session,
                question: question,
                isDisabled: isReadOnly,
                compactInline: true,
                embedInDock: true,
                onSubmit: onSubmit,
                onSkip: onSkip
            )
            .id("question-\(identity)")
        }
        .padding(ArmilSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                .strokeBorder(ArmilColors.border, lineWidth: 1)
        )
    }

    private func inlineDenyReasonBar(isDisabled: Bool, onConfirmDeny: @escaping (String?) -> Void) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            TextField(
                appState.t("拒绝原因（可选，会话会继续运行）…", "Rejection reason (optional)…"),
                text: $denyReason,
                axis: .vertical
            )
            .font(ArmilTypography.body)
            .lineLimit(1...3)
            .padding(.horizontal, ArmilSpacing.sm)
            .padding(.vertical, 10)
            .frame(minHeight: ArmilSpacing.minTouchTarget)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.canvas)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .strokeBorder(ArmilColors.border, lineWidth: 1)
            )

            HStack(spacing: ArmilSpacing.xs) {
                Button {
                    showInlineDenyComposer = false
                    denyReason = ""
                } label: {
                    Text(appState.t("取消", "Cancel"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.canvas)
                        )
                }
                .buttonStyle(.armilPress)

                Button {
                    let reason = denyReason
                    showInlineDenyComposer = false
                    denyReason = ""
                    onConfirmDeny(reason)
                } label: {
                    Text(appState.t("确认拒绝", "Confirm Deny"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.onStop)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.stop)
                        )
                }
                .buttonStyle(.armilPress)
                .disabled(isDisabled)
            }
        }
    }

    private func dockHeaderMeta(for item: ChatInlineActionItem) -> (tag: String, tone: CollaborationBadgeTone, compactTitle: String) {
        switch item {
        case .mainApproval(let a):
            return (appState.t("待审批", "Approval"), .stop, a.command ?? a.summary ?? a.toolName)
        case .childApproval(let ca):
            let tag = ca.isStartApproval
                ? appState.t("委派待确认", "Confirm Start")
                : appState.t("协作审批", "Subtask Approval")
            return (tag, .stop, ca.delegationTitle ?? ca.command ?? ca.toolName)
        case .childQuestion(let ca, let q):
            return (appState.t("子任务提问", "Subtask Question"), .neutral, q.questions.first?.prompt ?? ca.delegationTitle ?? ca.toolName)
        case .mainQuestion(let q):
            return (appState.t("待回答", "Question"), .neutral, q.questions.first?.prompt ?? q.title ?? "")
        case .v3Attention(let att):
            let tone: CollaborationBadgeTone = att.isUrgentStop ? .stop : .accent
            return (att.badgeTitle(language: appState.language), tone, att.headline(language: appState.language))
        }
    }
}

// MARK: - 5. Live-Resolved Approval Detail Sheet (Never Holds Stale Request or Unconditionally Dismisses)

public struct ApprovalDetailSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    public let requestKey: ApprovalDetailRequestKey

    @State private var pushedDelegationId: String?
    @State private var showDenyComposer = false
    @State private var denyReason = ""

    public init(requestKey: ApprovalDetailRequestKey) {
        self.requestKey = requestKey
    }

    private var liveSession: CockpitSession? {
        appState.session(by: requestKey.workItemId)
    }

    private var liveMainApproval: PendingApproval? {
        guard case .main(_, let st, let att, let req) = requestKey,
              let s = liveSession,
              s.stageId == st,
              s.attempts == att,
              let ap = s.pendingApproval,
              ap.requestId == req else { return nil }
        return ap
    }

    private var liveChildApproval: DelegationPendingApproval? {
        guard case .child(_, let cst, let att, let apId, _) = requestKey,
              let s = liveSession else { return nil }
        return s.collaboration?.pendingApprovals.first(where: {
            $0.childStageId == cst && $0.attempt == att && $0.approvalId == apId
        })
    }

    private var isStillPending: Bool {
        liveMainApproval != nil || liveChildApproval != nil
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                if let session = liveSession, isStillPending {
                    let isReadOnly = session.status == .accepted || appState.isMutatingDisabled

                    if let childApproval = liveChildApproval, let childQuestion = childApproval.asPendingQuestion {
                        // Defense in depth: child questions NEVER render ConfirmRail tool approval controls
                        QuestionCard(
                            session: session,
                            question: childQuestion,
                            isDisabled: isReadOnly,
                            compactInline: false,
                            onSubmit: { answers in
                                Task {
                                    await appState.submitDelegationQuestionAnswers(
                                        session: session,
                                        approval: childApproval,
                                        answers: answers
                                    )
                                }
                            },
                            onSkip: {
                                Task {
                                    await appState.skipDelegationQuestion(session: session, approval: childApproval)
                                }
                            }
                        )
                        .id(requestKey.id)
                        .padding(.horizontal, ArmilSpacing.md)
                        .padding(.top, ArmilSpacing.md)
                        .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                    } else {
                        let matchedDel = liveChildApproval.flatMap {
                            resolveLiveDelegation(delegationId: $0.delegationId, session: session, appState: appState)
                        }
                        let startPermMode: DelegationPermissionMode? = {
                            guard let ca = liveChildApproval, ca.isStartApproval else { return nil }
                            return CollaborationV3Policy.resolvedPermissionMode(approval: ca, delegation: matchedDel)
                        }()
                        let isApproveLockedByUnknownMode = startPermMode == .unknown

                        VStack(spacing: 0) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                                    if let mainApproval = liveMainApproval {
                                        mainApprovalDetails(mainApproval)
                                    } else if let childApproval = liveChildApproval {
                                        childApprovalDetails(session: session, approval: childApproval, delegation: matchedDel)
                                    }
                                }
                                .padding(.horizontal, ArmilSpacing.md)
                                .padding(.vertical, ArmilSpacing.md)
                            }

                            if !isReadOnly {
                                VStack(spacing: ArmilSpacing.xs) {
                                    Rectangle().fill(ArmilColors.border).frame(height: 1)

                                    if isApproveLockedByUnknownMode {
                                        HStack(spacing: ArmilSpacing.xs) {
                                            ProgressView().controlSize(.small)
                                            Text(appState.t("正在同步委派权限模式，确认前暂不可批准", "Syncing permission mode — approval locked until verified"))
                                                .font(ArmilTypography.body)
                                                .foregroundStyle(ArmilColors.textSecondary)
                                            Spacer()
                                            Button {
                                                Task {
                                                    if let delId = liveChildApproval?.delegationId {
                                                        _ = await appState.refreshDelegationDetail(delegationId: delId)
                                                    } else {
                                                        _ = await appState.refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
                                                    }
                                                }
                                            } label: {
                                                Text(appState.t("同步", "Sync"))
                                                    .font(ArmilTypography.bodyMedium)
                                                    .foregroundStyle(ArmilColors.accent)
                                                    .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .task(id: liveChildApproval?.delegationId ?? requestKey.id) {
                                            if let delId = liveChildApproval?.delegationId {
                                                _ = await appState.refreshDelegationDetail(delegationId: delId)
                                            }
                                        }
                                    } else if showDenyComposer {
                                        denyComposerView(session: session)
                                    } else {
                                        ConfirmRail(
                                            leftLabel: appState.t("拒绝", "Deny"),
                                            rightLabel: approveRailLabel(startMode: startPermMode),
                                            leftIsDestructive: true,
                                            isDisabled: isReadOnly,
                                            isBusy: appState.isSessionBusy(session.workItemId)
                                                || (liveChildApproval?.delegationId.map { appState.busyDelegationIds.contains($0) } ?? false),
                                            onRightConfirm: {
                                                Task { await performApprove(session: session) }
                                            },
                                            onLeftConfirm: {
                                                showDenyComposer = true
                                            }
                                        )
                                        .id("detail-rail-\(requestKey.id)")
                                    }
                                }
                                .padding(.horizontal, ArmilSpacing.md)
                                .padding(.top, ArmilSpacing.xs)
                                .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                                .background(ArmilColors.canvas)
                            }
                        }
                    }
                } else {
                    VStack(spacing: ArmilSpacing.sm) {
                        Text(appState.t("该审批请求已处理或已失效。", "This approval request is no longer pending."))
                            .font(ArmilTypography.bodyLg)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .multilineTextAlignment(.center)
                        Button(appState.t("关闭", "Close")) { dismiss() }
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.accent)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                    }
                    .padding(ArmilSpacing.lg)
                }
            }
            .navigationTitle(sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("关闭", "Close")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
            }
            .navigationDestination(item: $pushedDelegationId) { delId in
                DelegationInspectorContent(
                    workItemId: requestKey.workItemId,
                    delegationId: delId,
                    showCloseButton: false
                )
                .environment(appState)
            }
            .onChange(of: isStillPending) { _, stillPending in
                // Auto-dismiss ONLY when the live request actually resolves (never dismiss on network failure)
                if !stillPending && pushedDelegationId == nil {
                    dismiss()
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var sheetTitle: String {
        if let ca = liveChildApproval {
            if ca.asPendingQuestion != nil {
                return appState.t("子任务提问", "Subtask Question")
            }
            return ca.isStartApproval
                ? appState.t("委派启动确认", "Confirm Delegation")
                : appState.t("协作审批详情", "Subtask Approval")
        }
        return appState.t("审批详情", "Approval Details")
    }

    private func approveRailLabel(startMode: DelegationPermissionMode?) -> String {
        guard let startMode else {
            return appState.t("批准", "Approve")
        }
        switch startMode {
        case .write: return appState.t("批准可写", "Approve Write")
        case .readonly: return appState.t("批准只读", "Approve")
        case .unknown: return appState.t("同步中", "Syncing")
        }
    }

    @ViewBuilder
    private func mainApprovalDetails(_ approval: PendingApproval) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
            HStack(spacing: ArmilSpacing.xs) {
                ArmilTag(appState.t("待审批", "Approval"), tone: .stop)
                Text(approval.toolName)
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textPrimary)
                Spacer()
            }

            if let summary = approval.summary, !summary.isEmpty {
                Text(summary)
                    .font(ArmilTypography.bodyLg)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            safetyHitsSection(approval.safetyHits)

            if let command = approval.command, !command.isEmpty {
                commandBlock(command)
            }
        }
    }

    @ViewBuilder
    private func childApprovalDetails(
        session: CockpitSession,
        approval: DelegationPendingApproval,
        delegation: CollaborationDelegation?
    ) -> some View {
        let childAgent = approval.agentId.flatMap { appState.agentDescriptor(for: $0) }
        let agentName = childAgent?.preferredDisplayName ?? approval.agentId ?? approval.engine ?? "Sub-agent"
        let permMode = CollaborationV3Policy.resolvedPermissionMode(approval: approval, delegation: delegation)

        VStack(alignment: .leading, spacing: ArmilSpacing.md) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: ArmilSpacing.xs) {
                    ArmilTag(
                        approval.isStartApproval
                            ? appState.t("委派待确认", "Confirm Start")
                            : appState.t("协作审批", "Subtask Approval"),
                        tone: .stop
                    )
                    if approval.isStartApproval || permMode != .unknown {
                        ArmilTag(
                            permMode.shortLabel(language: appState.language),
                            tone: permMode == .write ? .stop : .neutral
                        )
                    }
                    Spacer()
                }

                Text(approval.delegationTitle ?? delegation?.title ?? approval.toolName)
                    .font(ArmilTypography.title)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    AgentBrandIconView(
                        agent: childAgent,
                        fallbackAgentId: approval.engine ?? approval.agentId ?? "",
                        size: 14,
                        color: ArmilColors.textSecondary
                    )
                    Text(agentName)
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)
                    if !approval.isStartApproval {
                        Text("· \(approval.toolName)")
                            .font(ArmilTypography.code)
                            .foregroundStyle(ArmilColors.textSecondary)
                    }
                }
            }

            let metaRows = buildChildMetaRows(approval: approval, delegation: delegation)
            if !metaRows.isEmpty {
                CollaborationKeyValueList(rows: metaRows)
                    .padding(ArmilSpacing.sm)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                            .fill(ArmilColors.surface)
                    )
            }

            safetyHitsSection(approval.safetyHits)

            if let command = approval.command, !command.isEmpty {
                commandBlock(command)
            }

            if let delId = approval.delegationId {
                Button {
                    ArmilHaptics.tap()
                    pushedDelegationId = delId
                } label: {
                    HStack {
                        Text(appState.t("打开子任务透视（查看历史 / 改派）", "Open Subtask Inspector (History / Reassign)"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.accent)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ArmilColors.accent)
                    }
                    .padding(.horizontal, ArmilSpacing.sm)
                    .frame(minHeight: ArmilSpacing.minTouchTarget)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                            .fill(ArmilColors.accentSoft)
                    )
                }
                .buttonStyle(.armilPress)
            }
        }
    }

    private func buildChildMetaRows(
        approval: DelegationPendingApproval,
        delegation: CollaborationDelegation?
    ) -> [CollaborationMetaRow] {
        var rows: [CollaborationMetaRow] = []
        if let summary = approval.summary, !summary.isEmpty {
            rows.append(CollaborationMetaRow(
                label: approval.isStartApproval ? appState.t("委派说明", "Summary") : appState.t("操作说明", "Summary"),
                value: summary
            ))
        }
        if let d = delegation {
            if let trigger = d.triggerReason, !trigger.isEmpty, trigger != approval.summary {
                rows.append(CollaborationMetaRow(label: appState.t("触发原因", "Trigger"), value: trigger))
            }
            rows.append(CollaborationMetaRow(
                label: appState.t("目标模型", "Model"),
                value: CollaborationV3Formatter.modelSummary(for: d, language: appState.language),
                isCode: true
            ))
            rows.append(CollaborationMetaRow(
                label: appState.t("路由渠道", "Channel"),
                value: CollaborationV3Formatter.routeSummary(for: d, language: appState.language)
            ))
            if let intent = d.task?.intent, !intent.isEmpty {
                rows.append(CollaborationMetaRow(label: appState.t("委派意图", "Intent"), value: intent))
            }
        }
        return rows
    }

    @ViewBuilder
    private func safetyHitsSection(_ hits: [SafetyRedlineHit]) -> some View {
        if !hits.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(hits.enumerated()), id: \.offset) { _, hit in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            ArmilTag(hit.label.isEmpty ? hit.code : hit.label, tone: .stop)
                            if let matched = hit.matchedTarget, !matched.isEmpty {
                                Text(matched)
                                    .font(ArmilTypography.code)
                                    .foregroundStyle(ArmilColors.stop)
                                    .lineLimit(1)
                            }
                        }
                        if !hit.reason.isEmpty {
                            Text(hit.reason)
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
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
                    .strokeBorder(ArmilColors.stop.opacity(0.35), lineWidth: 1)
            )
        }
    }

    private func commandBlock(_ command: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(appState.t("命令 / 参数", "Command / Input"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)
            Text(command)
                .font(ArmilTypography.code)
                .foregroundStyle(ArmilColors.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(ArmilSpacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.surface)
                )
        }
    }

    private func denyComposerView(session: CockpitSession) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            TextField(
                appState.t("拒绝原因（可选）…", "Rejection reason (optional)…"),
                text: $denyReason,
                axis: .vertical
            )
            .font(ArmilTypography.body)
            .lineLimit(2...4)
            .padding(ArmilSpacing.sm)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .strokeBorder(ArmilColors.border, lineWidth: 1)
            )

            HStack(spacing: ArmilSpacing.xs) {
                Button {
                    showDenyComposer = false
                    denyReason = ""
                } label: {
                    Text(appState.t("取消", "Cancel"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.surface)
                        )
                }
                .buttonStyle(.armilPress)

                Button {
                    let reason = denyReason
                    showDenyComposer = false
                    denyReason = ""
                    Task { await performDeny(session: session, reason: reason) }
                } label: {
                    Text(appState.t("确认拒绝", "Confirm Deny"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.onStop)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.stop)
                        )
                }
                .buttonStyle(.armilPress)
            }
        }
    }

    private func performApprove(session: CockpitSession) async {
        if let approval = liveMainApproval {
            await appState.approveTool(session: session, requestId: approval.requestId)
        } else if let childApproval = liveChildApproval {
            await appState.approveDelegationTool(session: session, approval: childApproval)
        }
    }

    private func performDeny(session: CockpitSession, reason: String?) async {
        if let approval = liveMainApproval {
            await appState.denyTool(session: session, requestId: approval.requestId, reason: reason)
        } else if let childApproval = liveChildApproval {
            await appState.denyDelegationTool(session: session, approval: childApproval, reason: reason)
        }
    }
}

// MARK: - 6. Purpose-Built Focus Stack Card for Collaboration Approvals & V3 Attentions

public enum CollaborationFocusCardMode {
    case delegationApproval(DelegationPendingApproval)
    case v3Attention(CollaborationV3Attention)
}

/// Dedicated Focus Stack card for autonomous collaboration approvals and V3 attention states.
/// Mirrors `ReviewCard`'s flat borderless canvas-inset layout:
/// - Subtask/action carries the 18pt heading; parent session sits cleanly as 1-line secondary context below.
/// - Strict 3-state permission mode (`readonly` / `write` / `unknown`): never approves unverified mode.
/// - Scrollable structured key-value brief; clean bottom decision zone (ConfirmRail or clean primary CTA).
public struct CollaborationApprovalFocusCard: View {
    @Environment(AppState.self) private var appState

    public let session: CockpitSession
    public let mode: CollaborationFocusCardMode
    public let isDisabled: Bool
    public let isBusy: Bool
    public let onOpenChat: () -> Void
    public let onInspectDelegation: (String) -> Void

    @State private var showDenyComposer = false
    @State private var denyReason = ""

    public init(
        session: CockpitSession,
        mode: CollaborationFocusCardMode,
        isDisabled: Bool,
        isBusy: Bool = false,
        onOpenChat: @escaping () -> Void,
        onInspectDelegation: @escaping (String) -> Void
    ) {
        self.session = session
        self.mode = mode
        self.isDisabled = isDisabled
        self.isBusy = isBusy
        self.onOpenChat = onOpenChat
        self.onInspectDelegation = onInspectDelegation
    }

    private var matchedDelegation: CollaborationDelegation? {
        resolveLiveDelegation(delegationId: resolvedDelegationId, session: session, appState: appState)
    }

    private var resolvedPermissionMode: DelegationPermissionMode {
        switch mode {
        case .delegationApproval(let ca):
            return CollaborationV3Policy.resolvedPermissionMode(approval: ca, delegation: matchedDelegation)
        case .v3Attention:
            return CollaborationV3Policy.resolvedPermissionMode(delegation: matchedDelegation)
        }
    }

    private var isUrgentStopBorder: Bool {
        switch mode {
        case .delegationApproval:
            return true
        case .v3Attention(let att):
            return att.isUrgentStop
        }
    }

    public var body: some View {
        let timeLabel = ArmilDateFormatting.shortLabel(from: session.updatedAt, language: appState.language)

        VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
            // Zone 1: Top Meta Row
            HStack(spacing: ArmilSpacing.xs) {
                topStatusTag
                ArmilTag(session.callsign, tone: .neutral)
                Spacer(minLength: 4)
                if let timeLabel {
                    Text(timeLabel)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(1)
                }
            }

            // Zone 2: Primary Heading + Parent Context Subtitle + Sub-Agent Identity Strip
            VStack(alignment: .leading, spacing: 6) {
                Text(primaryHeadline)
                    .font(ArmilTypography.title)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(2)

                let parentBreadcrumb = [
                    session.projectName.isEmpty ? nil : session.projectName,
                    session.title.isEmpty ? nil : session.title
                ]
                .compactMap { $0 }
                .joined(separator: " · ")

                if !parentBreadcrumb.isEmpty {
                    Text(parentBreadcrumb)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(1)
                }

                subAgentIdentityRow
            }

            // Zone 3: Scrollable Flat Borderless Canvas Pane (Structured Brief + 44pt Shortcuts)
            VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                ScrollView {
                    VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                        decisionBriefContent
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)

                HStack(spacing: ArmilSpacing.xs) {
                    Button {
                        ArmilHaptics.tap()
                        onOpenChat()
                    } label: {
                        Text(appState.t("主对话", "Parent Chat"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    if let delId = resolvedDelegationId {
                        Button {
                            ArmilHaptics.tap()
                            onInspectDelegation(delId)
                        } label: {
                            HStack(spacing: 4) {
                                Text(isStartConfirmation
                                     ? appState.t("透视 / 改派", "Inspect / Reassign")
                                     : appState.t("查看子任务透视", "Inspect Subtask"))
                                    .font(ArmilTypography.bodyMedium)
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(ArmilColors.accent)
                            .padding(.horizontal, ArmilSpacing.sm)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(ArmilColors.accentSoft)
                            )
                        }
                        .buttonStyle(.armilPress)
                    }
                }
            }
            .padding(ArmilSpacing.sm)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.canvas)
            )

            // Zone 4: Pinned Bottom Decision Zone
            bottomDecisionZone
        }
        .padding(ArmilSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.focusSheet, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.focusSheet, style: .continuous)
                .strokeBorder(isUrgentStopBorder ? ArmilColors.stop.opacity(0.4) : ArmilColors.border, lineWidth: 1)
        )
    }

    private var resolvedDelegationId: String? {
        switch mode {
        case .delegationApproval(let ca): return ca.delegationId
        case .v3Attention(let att): return att.delegationId
        }
    }

    private var isStartConfirmation: Bool {
        switch mode {
        case .delegationApproval(let ca): return ca.isStartApproval
        case .v3Attention(let att):
            if case .delegationStart = att { return true }
            return false
        }
    }

    @ViewBuilder
    private var topStatusTag: some View {
        switch mode {
        case .delegationApproval(let ca):
            ArmilTag(
                ca.isStartApproval
                    ? appState.t("委派待确认", "Confirm Delegation")
                    : appState.t("协作审批", "Subtask Approval"),
                tone: .stop
            )
        case .v3Attention(let att):
            ArmilTag(
                att.badgeTitle(language: appState.language),
                tone: att.isUrgentStop ? .stop : .accent
            )
        }
    }

    private var primaryHeadline: String {
        switch mode {
        case .delegationApproval(let ca):
            if let title = ca.delegationTitle, !title.isEmpty { return title }
            if let dTitle = matchedDelegation?.title, !dTitle.isEmpty { return dTitle }
            return ca.toolName
        case .v3Attention(let att):
            if let dTitle = matchedDelegation?.title, !dTitle.isEmpty { return dTitle }
            return att.headline(language: appState.language)
        }
    }

    @ViewBuilder
    private var subAgentIdentityRow: some View {
        let rawAgentId: String? = {
            switch mode {
            case .delegationApproval(let ca): return ca.agentId ?? matchedDelegation?.agentId
            case .v3Attention: return matchedDelegation?.agentId
            }
        }()
        let rawEngine: String? = {
            switch mode {
            case .delegationApproval(let ca): return ca.engine ?? matchedDelegation?.engine
            case .v3Attention: return matchedDelegation?.engine
            }
        }()
        let descriptor = rawAgentId.flatMap { appState.agentDescriptor(for: $0) }
        let agentName = descriptor?.preferredDisplayName
            ?? matchedDelegation?.task?.route?.name
            ?? rawAgentId
            ?? rawEngine
        let permMode = resolvedPermissionMode

        if let agentName, !agentName.isEmpty {
            HStack(spacing: 6) {
                AgentBrandIconView(
                    agent: descriptor,
                    fallbackAgentId: rawEngine ?? rawAgentId ?? "",
                    size: 14,
                    color: ArmilColors.textPrimary
                )
                Text(agentName)
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(1)

                Text("·")
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)

                Text(permMode.shortLabel(language: appState.language))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(permMode == .write ? ArmilColors.stop : ArmilColors.textSecondary)
                    .fixedSize(horizontal: true, vertical: false)

                if let tier = matchedDelegation?.task?.route?.tierBadgeTitle(language: appState.language)
                    ?? descriptor?.resolvedSafetyTier?.badgeTitle(language: appState.language) {
                    Text("· \(tier)")
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private var decisionBriefContent: some View {
        switch mode {
        case .delegationApproval(let ca):
            if !ca.isStartApproval {
                HStack(spacing: 6) {
                    Text(appState.t("请求工具", "Tool"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)
                    Text(ca.toolName)
                        .font(ArmilTypography.code)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(ArmilColors.surface)
                        )
                }
            }

            if !ca.safetyHits.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(ca.safetyHits.enumerated()), id: \.offset) { _, hit in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                ArmilTag(hit.label.isEmpty ? hit.code : hit.label, tone: .stop)
                                if let target = hit.matchedTarget, !target.isEmpty {
                                    Text(target)
                                        .font(ArmilTypography.code)
                                        .foregroundStyle(ArmilColors.stop)
                                        .lineLimit(1)
                                }
                            }
                            if !hit.reason.isEmpty {
                                Text(hit.reason)
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(ArmilSpacing.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                        .fill(ArmilColors.stopSoft)
                )
            }

            if let cmd = ca.command, !cmd.isEmpty {
                Text(cmd)
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(ArmilSpacing.sm)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                            .fill(ArmilColors.surface)
                    )
            }

            let rows = approvalMetaRows(for: ca)
            if !rows.isEmpty {
                CollaborationKeyValueList(rows: rows)
            }

        case .v3Attention(let att):
            VStack(alignment: .leading, spacing: 6) {
                Text(att.headline(language: appState.language))
                    .font(ArmilTypography.bodyLgMedium)
                    .foregroundStyle(att.isUrgentStop ? ArmilColors.stop : ArmilColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if let detail = att.detailText(language: appState.language), !detail.isEmpty {
                    Text(detail)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let d = matchedDelegation {
                let rows = attentionMetaRows(for: d)
                if !rows.isEmpty {
                    CollaborationKeyValueList(rows: rows)
                        .padding(.top, 4)
                }
            }

            if let gap = session.collaboration?.deliveryGap?.trimmingCharacters(in: .whitespacesAndNewlines), !gap.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    ArmilTag(appState.t("待补齐", "Gap"), tone: .stop)
                    Text(gap)
                        .font(ArmilTypography.body)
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
    }

    private func approvalMetaRows(for ca: DelegationPendingApproval) -> [CollaborationMetaRow] {
        var rows: [CollaborationMetaRow] = []
        if let summary = ca.summary, !summary.isEmpty {
            rows.append(CollaborationMetaRow(
                label: ca.isStartApproval ? appState.t("委派说明", "Summary") : appState.t("说明", "Details"),
                value: summary
            ))
        }
        if let d = matchedDelegation {
            if let trigger = d.triggerReason, !trigger.isEmpty, trigger != ca.summary {
                rows.append(CollaborationMetaRow(label: appState.t("触发原因", "Trigger"), value: trigger))
            }
            rows.append(CollaborationMetaRow(
                label: appState.t("目标模型", "Model"),
                value: CollaborationV3Formatter.modelSummary(for: d, language: appState.language),
                isCode: true
            ))
            rows.append(CollaborationMetaRow(
                label: appState.t("路由渠道", "Channel"),
                value: CollaborationV3Formatter.routeSummary(for: d, language: appState.language)
            ))
        }
        return rows
    }

    private func attentionMetaRows(for d: CollaborationDelegation) -> [CollaborationMetaRow] {
        var rows: [CollaborationMetaRow] = []
        if let fault = d.faultKind ?? d.task?.lastFault {
            rows.append(CollaborationMetaRow(
                label: appState.t("故障分类", "Fault"),
                value: fault.displayTitle(language: appState.language),
                isStop: true
            ))
        }
        rows.append(CollaborationMetaRow(
            label: appState.t("模型", "Model"),
            value: CollaborationV3Formatter.modelSummary(for: d, language: appState.language),
            isCode: true
        ))
        rows.append(CollaborationMetaRow(
            label: appState.t("路由渠道", "Channel"),
            value: CollaborationV3Formatter.routeSummary(for: d, language: appState.language)
        ))
        rows.append(CollaborationMetaRow(
            label: appState.t("执行用量", "Usage"),
            value: CollaborationV3Formatter.attemptUsageText(for: d, language: appState.language),
            isCode: true
        ))
        return rows
    }

    @ViewBuilder
    private var bottomDecisionZone: some View {
        switch mode {
        case .delegationApproval(let ca):
            let permMode = resolvedPermissionMode
            if ca.isStartApproval && permMode == .unknown {
                syncPermissionFooter(delegationId: ca.delegationId)
            } else if showDenyComposer {
                focusDenyComposer { reason in
                    Task { await appState.denyDelegationTool(session: session, approval: ca, reason: reason) }
                }
            } else {
                ConfirmRail(
                    leftLabel: appState.t("拒绝", "Deny"),
                    rightLabel: ca.isStartApproval
                        ? (permMode == .write ? appState.t("批准可写", "Approve Write") : appState.t("批准只读", "Approve"))
                        : appState.t("批准", "Approve"),
                    leftIsDestructive: true,
                    isDisabled: isDisabled,
                    isBusy: isBusy,
                    onRightConfirm: {
                        Task { await appState.approveDelegationTool(session: session, approval: ca) }
                    },
                    onLeftConfirm: {
                        showDenyComposer = true
                    }
                )
                .id("focus-ca-\(ca.childStageId)-\(ca.attempt)-\(ca.approvalId)")
            }

        case .v3Attention(let att):
            if case .delegationStart = att, let d = matchedDelegation, d.isV3 {
                let permMode = resolvedPermissionMode
                if permMode == .unknown {
                    syncPermissionFooter(delegationId: d.id)
                } else {
                    ConfirmRail(
                        leftLabel: appState.t("拒绝", "Deny"),
                        rightLabel: permMode == .write ? appState.t("批准可写", "Approve Write") : appState.t("批准只读", "Approve"),
                        leftIsDestructive: true,
                        isDisabled: isDisabled,
                        isBusy: appState.busyDelegationIds.contains(d.id),
                        onRightConfirm: {
                            Task { _ = await appState.controlDelegation(session: session, delegation: d, action: .approve) }
                        },
                        onLeftConfirm: {
                            Task { _ = await appState.controlDelegation(session: session, delegation: d, action: .deny) }
                        }
                    )
                    .id("focus-v3start-\(d.id)-\(d.task?.revision ?? 0)")
                }
            } else {
                HStack(spacing: ArmilSpacing.xs) {
                    if let delId = att.delegationId {
                        Button {
                            ArmilHaptics.tap()
                            onInspectDelegation(delId)
                        } label: {
                            Text(appState.t("透视与干预", "Inspect & Intervene"))
                                .font(ArmilTypography.bodyLgMedium)
                                .foregroundStyle(att.isUrgentStop ? ArmilColors.onStop : ArmilColors.onAccent)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 50)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(att.isUrgentStop ? ArmilColors.stop : ArmilColors.accent)
                                )
                        }
                        .buttonStyle(.armilPress)
                    } else {
                        Button {
                            ArmilHaptics.tap()
                            onOpenChat()
                        } label: {
                            Text(appState.t("进入对话处理", "Open Chat"))
                                .font(ArmilTypography.bodyLgMedium)
                                .foregroundStyle(att.isUrgentStop ? ArmilColors.onStop : ArmilColors.onAccent)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 50)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(att.isUrgentStop ? ArmilColors.stop : ArmilColors.accent)
                                )
                        }
                        .buttonStyle(.armilPress)
                    }
                }
            }
        }
    }

    private func syncPermissionFooter(delegationId: String?) -> some View {
        HStack(spacing: ArmilSpacing.xs) {
            ProgressView().controlSize(.small)
            Text(appState.t("正在同步委派权限模式…", "Syncing permission mode…"))
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textSecondary)
                .lineLimit(1)
            Spacer()
            Button {
                ArmilHaptics.tap()
                Task {
                    if let delegationId {
                        _ = await appState.refreshDelegationDetail(delegationId: delegationId)
                    } else {
                        _ = await appState.refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
                    }
                }
            } label: {
                Text(appState.t("同步详情", "Sync"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.accent)
                    .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, ArmilSpacing.sm)
        .frame(minHeight: 56)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                .fill(ArmilColors.canvas)
        )
        .task(id: delegationId ?? session.workItemId) {
            if let delegationId {
                _ = await appState.refreshDelegationDetail(delegationId: delegationId)
            }
        }
    }

    private func focusDenyComposer(onConfirmDeny: @escaping (String?) -> Void) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            Text(appState.t("拒绝原因（可选 — 拒绝后会话会继续运行）", "Rejection reason (optional — session stays running)"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)

            TextField(appState.t("说明希望 Agent 改做什么…", "Explain what to do instead…"), text: $denyReason, axis: .vertical)
                .font(ArmilTypography.body)
                .lineLimit(2...4)
                .padding(ArmilSpacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.canvas)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                )

            HStack(spacing: ArmilSpacing.sm) {
                Button {
                    showDenyComposer = false
                    denyReason = ""
                } label: {
                    Text(appState.t("取消", "Cancel"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.canvas)
                        )
                }
                .buttonStyle(.armilPress)

                Button {
                    let reason = denyReason
                    showDenyComposer = false
                    denyReason = ""
                    onConfirmDeny(reason)
                } label: {
                    Text(appState.t("确认拒绝", "Confirm Deny"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.onStop)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.stop)
                        )
                }
                .buttonStyle(.armilPress)
                .disabled(isDisabled)
            }
        }
    }
}
#endif

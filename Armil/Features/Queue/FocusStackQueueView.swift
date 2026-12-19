#if canImport(SwiftUI)
import SwiftUI

/// Focus Stack Action Queue (`docs/SPEC.md` M-IOS-02 + Dual Focus / Expanded List Modes):
/// - Aligned with Mac 🔵 blue-dot items: Tool Approvals, Waiting Questions/Replies, and Ready for Review.
/// - Focus Mode: height-optimized single card (~72% viewport) with latest conclusion preview, subtle Z-depth
///   stack plates reflecting `N - 1`, and bottom-anchored cycling bar above the 36pt safe area.
/// - Expanded Mode: scannable multi-card list showing 3–4 items per screen with status filter strip;
///   tapping the card body enters Live Chat directly, while quick action buttons jump to Diff or Focus confirm.
public struct FocusStackQueueView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var modeToggleNamespace

    @State private var dragOffsetX: CGFloat = 0
    @State private var inspectedDelegation: InspectedDelegationTarget?

    public init() {}

    public var body: some View {
        @Bindable var state = appState

        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                VStack(spacing: 0) {
                    bannerStack
                    topBar

                    let queue = appState.actionableQueue
                    if let mismatch = appState.activeHostIdentityMismatch {
                        hostIdentityMismatchRecoveryView(mismatch)
                    } else if let revokedMessage = appState.activeHostRevokedMessage {
                        localRevokedRecoveryView(message: revokedMessage)
                    } else if queue.isEmpty {
                        emptyQueueView
                    } else if appState.queueDisplayMode == .focus {
                        focusModeContent(queue: queue)
                    } else {
                        expandedModeContent(queue: queue)
                    }
                }
            }
            .navigationDestination(item: $state.selectedChatWorkItemId) { workItemId in
                LiveChatView(workItemId: workItemId)
                    .id("\(appState.hostSwitchGeneration)-\(workItemId)")
                    .environment(appState)
            }
            .navigationDestination(item: $state.selectedDiffWorkItemId) { workItemId in
                VerticalDiffView(workItemId: workItemId)
                    .environment(appState)
            }
            .sheet(isPresented: $state.showSessionsDrawer) {
                SessionsDrawerView()
                    .environment(appState)
            }
            .sheet(isPresented: $state.showNewTaskSheet) {
                NewTaskSheet()
                    .environment(appState)
            }
            .sheet(isPresented: $state.showHostStatusSheet) {
                HostStatusView()
                    .environment(appState)
            }
            .sheet(isPresented: $state.showHostSwitcherSheet) {
                HostSwitcherSheet()
                    .environment(appState)
            }
            .sheet(isPresented: $state.showAddHostQRScanner) {
                QRScannerView(rePairTargetHost: appState.rePairTargetHost)
                    .environment(appState)
            }
            .sheet(isPresented: $state.showAddHostManualPair) {
                ManualPairView(rePairTargetHost: appState.rePairTargetHost, isModalSheet: true)
                    .environment(appState)
            }
            .sheet(item: $state.pendingPairingConflict) { conflict in
                PairingConflictSheet(conflict: conflict)
                    .environment(appState)
            }
            .sheet(item: $inspectedDelegation) { target in
                DelegationInspectorSheet(workItemId: target.workItemId, delegationId: target.delegationId)
                    .environment(appState)
            }
        }
    }

    // MARK: - Mode A: Focus Stack (Height-Optimized)

    private func focusModeContent(queue: [CockpitSession]) -> some View {
        let safeIndex = min(max(0, appState.activeQueueIndex), queue.count - 1)
        let currentSession = queue[safeIndex]
        let remainingCount = max(0, queue.count - 1)

        let focusKind = SessionPolicy.focusCardKind(for: currentSession)
        let focusCardIdentity = focusKind?.identityKey(for: currentSession) ?? currentSession.workItemId

        return GeometryReader { geo in
            let bottomControlsHeight: CGFloat = queue.count > 1 ? 84 : 24
            let stackPlatesAllowance: CGFloat = remainingCount >= 2 ? 20 : (remainingCount == 1 ? 12 : 0)
            let targetCardHeight = max(320, geo.size.height - bottomControlsHeight - stackPlatesAllowance - ArmilSpacing.bottomSafeClearance)

            VStack(spacing: 0) {
                let dragProgress = min(1.0, abs(dragOffsetX) / 110.0)
                ZStack(alignment: .bottom) {
                    if remainingCount >= 2 {
                        stackPlate(
                            inset: 20 - dragProgress * 4,
                            offsetY: 16 - dragProgress * 3
                        )
                    }
                    if remainingCount >= 1 {
                        stackPlate(
                            inset: 10 - dragProgress * 4,
                            offsetY: 8 - dragProgress * 3
                        )
                    }

                    cardView(for: currentSession)
                        .id(focusCardIdentity)
                        .frame(height: targetCardHeight)
                        .offset(x: dragOffsetX)
                        .rotationEffect(
                            reduceMotion ? .zero : .degrees(Double(dragOffsetX) / 38.0),
                            anchor: .bottom
                        )
                        .gesture(
                            DragGesture(minimumDistance: 24)
                                .onChanged { value in
                                    guard queue.count > 1 else { return }
                                    if abs(value.translation.width) > abs(value.translation.height) * 1.4 {
                                        dragOffsetX = value.translation.width * 0.48
                                    }
                                }
                                .onEnded { value in
                                    guard queue.count > 1 else {
                                        dragOffsetX = 0
                                        return
                                    }
                                    let threshold: CGFloat = 68
                                    if value.translation.width < -threshold {
                                        ArmilHaptics.selection()
                                        cycleQueue(delta: 1, count: queue.count)
                                    } else if value.translation.width > threshold {
                                        ArmilHaptics.selection()
                                        cycleQueue(delta: -1, count: queue.count)
                                    }
                                    if reduceMotion {
                                        dragOffsetX = 0
                                    } else {
                                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                            dragOffsetX = 0
                                        }
                                    }
                                }
                        )
                }
                .padding(.horizontal, ArmilSpacing.md)
                .padding(.top, ArmilSpacing.xs)
                .padding(.bottom, stackPlatesAllowance)

                Spacer(minLength: ArmilSpacing.xs)

                if queue.count > 1 {
                    HStack(spacing: ArmilSpacing.sm) {
                        Button {
                            ArmilHaptics.selection()
                            cycleQueue(delta: -1, count: queue.count)
                        } label: {
                            Reicon("chevron.left", color: ArmilColors.textPrimary)
                                .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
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
                        .accessibilityLabel("Previous queue item")

                        Spacer()

                        VStack(spacing: 4) {
                            Text(appState.t(
                                "第 \(safeIndex + 1) / \(queue.count) 条 · 剩余 \(remainingCount)",
                                "\(safeIndex + 1) of \(queue.count) · \(remainingCount) more"
                            ))
                                .font(ArmilTypography.code)
                                .monospacedDigit()
                                .foregroundStyle(ArmilColors.textSecondary)

                            if queue.count <= 8 {
                                HStack(spacing: 5) {
                                    ForEach(0..<queue.count, id: \.self) { idx in
                                        Capsule()
                                            .fill(idx == safeIndex ? ArmilColors.accent : ArmilColors.border)
                                            .frame(width: idx == safeIndex ? 16 : 5, height: 5)
                                            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8), value: safeIndex)
                                    }
                                }
                            }
                        }

                        Spacer()

                        Button {
                            ArmilHaptics.selection()
                            cycleQueue(delta: 1, count: queue.count)
                        } label: {
                            Reicon("chevron.right", color: ArmilColors.textPrimary)
                                .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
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
                        .accessibilityLabel("Next queue item")
                    }
                    .padding(.horizontal, ArmilSpacing.md)
                    .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                } else {
                    Spacer().frame(height: ArmilSpacing.bottomSafeClearance)
                }
            }
        }
        .task(id: currentSession.workItemId) {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            appState.prefetchSessionIfNeeded(workItemId: currentSession.workItemId)
        }
    }

    // MARK: - Mode B: Expanded Multi-Card List

    private func expandedModeContent(queue: [CockpitSession]) -> some View {
        let filtered: [CockpitSession] = {
            switch appState.queueFilter {
            case .all:
                return queue
            case let target:
                return queue.filter { SessionPolicy.filterKind(for: $0) == target }
            }
        }()

        return VStack(spacing: 0) {
            // Horizontal Filter Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ArmilSpacing.xs) {
                    ForEach(QueueFilterKind.allCases, id: \.self) { kind in
                        let count = kind == .all
                            ? queue.count
                            : queue.filter { SessionPolicy.filterKind(for: $0) == kind }.count
                        let isSelected = appState.queueFilter == kind

                        Button {
                            ArmilHaptics.selection()
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                appState.queueFilter = kind
                            }
                        } label: {
                            Text("\(kind.label) \(count)")
                                .font(ArmilTypography.bodyMedium)
                                .monospacedDigit()
                                .foregroundStyle(filterForeground(kind: kind, isSelected: isSelected))
                                .padding(.horizontal, ArmilSpacing.sm)
                                .frame(minHeight: 34)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .fill(isSelected ? ArmilColors.textPrimary : ArmilColors.surface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .strokeBorder(isSelected ? ArmilColors.textPrimary : ArmilColors.border, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, ArmilSpacing.md)
                .padding(.vertical, ArmilSpacing.xs)
            }

            ScrollView {
                LazyVStack(spacing: ArmilSpacing.sm) {
                    if filtered.isEmpty {
                        Text(appState.t("当前分类暂无待办", "No items in this category"))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, ArmilSpacing.xl)
                    } else {
                        ForEach(filtered) { session in
                            expandedQueueCard(session: session, fullQueue: queue)
                        }
                    }
                }
                .padding(.horizontal, ArmilSpacing.md)
                .padding(.top, ArmilSpacing.xs)
                .padding(.bottom, ArmilSpacing.bottomSafeClearance)
            }
            .refreshable {
                await appState.refreshCockpitSnapshot()
            }
        }
        .task(id: filtered.first?.workItemId) {
            guard let topId = filtered.first?.workItemId else { return }
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            appState.prefetchSessionIfNeeded(workItemId: topId)
        }
    }

    private func filterForeground(kind: QueueFilterKind, isSelected: Bool) -> Color {
        if isSelected { return ArmilColors.textInverse }
        switch kind {
        case .approval: return ArmilColors.stop
        case .review: return ArmilColors.accent
        case .all, .question: return ArmilColors.textSecondary
        }
    }

    private func expandedQueueCard(session: CockpitSession, fullQueue: [CockpitSession]) -> some View {
        let kind = SessionPolicy.focusCardKind(for: session)
        let timeLabel = ArmilDateFormatting.shortLabel(from: session.updatedAt, language: appState.language)

        return VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            // Card body taps directly into Live Chat (per user preference)
            Button {
                ArmilHaptics.tap()
                appState.openChat(workItemId: session.workItemId)
            } label: {
                VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                    HStack(spacing: ArmilSpacing.xs) {
                        queueKindTag(kind)
                        ArmilTag(session.callsign, tone: .neutral)
                        let projectMeta = [
                            session.projectName.isEmpty ? nil : session.projectName,
                            session.workspaceMode == .worktree ? "Worktree" : nil,
                        ].compactMap { $0 }.joined(separator: " · ")
                        if !projectMeta.isEmpty {
                            Text(projectMeta)
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if let timeLabel {
                            Text(timeLabel)
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                        }
                    }

                    Text(session.title)
                        .font(ArmilTypography.bodyLgMedium)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    switch kind {
                    case .approval(let approval):
                        if let cmd = approval.command, !cmd.isEmpty {
                            Text(cmd)
                                .font(ArmilTypography.code)
                                .foregroundStyle(ArmilColors.textPrimary)
                                .lineLimit(1)
                                .padding(.horizontal, ArmilSpacing.xs)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .fill(ArmilColors.canvas)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                                )
                        }
                    case .syncingApproval:
                        Text(appState.t("正在同步审批详情…", "Syncing approval details…"))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .lineLimit(1)
                    case .delegationApproval(let childApproval):
                        let matchedDel: CollaborationDelegation? = childApproval.delegationId.flatMap { did in
                            session.collaboration?.delegations.first(where: { $0.id == did })
                                ?? appState.delegationDetailsById[did]?.delegation
                        }
                        let childAgent = childApproval.agentId.flatMap { appState.agentDescriptor(for: $0) }
                        let agentName = childAgent?.preferredDisplayName ?? childApproval.agentId ?? childApproval.engine ?? "Sub-agent"
                        let permMode = CollaborationV3Policy.resolvedPermissionMode(approval: childApproval, delegation: matchedDel)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                AgentBrandIconView(
                                    agent: childAgent,
                                    fallbackAgentId: childApproval.engine ?? childApproval.agentId ?? "",
                                    size: 13,
                                    color: ArmilColors.textSecondary
                                )
                                Text(agentName)
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                    .lineLimit(1)
                                if childApproval.asPendingQuestion != nil {
                                    Text("·")
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                    Text(appState.t("子任务提问", "Question"))
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                } else if childApproval.isStartApproval {
                                    Text("·")
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                    Text(permMode.shortLabel(language: appState.language))
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(permMode == .write ? ArmilColors.stop : ArmilColors.textSecondary)
                                } else {
                                    Text("· \(childApproval.toolName)")
                                        .font(ArmilTypography.code)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                        .lineLimit(1)
                                }
                            }

                            if let childQuestion = childApproval.asPendingQuestion, let prompt = childQuestion.questions.first?.prompt {
                                Text(prompt)
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textSecondary)
                                    .lineLimit(2)
                            } else if !childApproval.isStartApproval, let cmd = childApproval.command, !cmd.isEmpty {
                                Text(cmd)
                                    .font(ArmilTypography.code)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                    .lineLimit(1)
                                    .padding(.horizontal, ArmilSpacing.xs)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .fill(ArmilColors.canvas)
                                    )
                            } else if let preview = childApproval.delegationTitle ?? childApproval.summary, !preview.isEmpty {
                                Text(preview)
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                    case .delegationAttention(let attention):
                        let matchedDel = attention.delegationId.flatMap { did in
                            session.collaboration?.delegations.first(where: { $0.id == did })
                        }
                        let childAgent = matchedDel?.agentId.flatMap { appState.agentDescriptor(for: $0) }
                        VStack(alignment: .leading, spacing: 3) {
                            if let agentName = childAgent?.preferredDisplayName ?? matchedDel?.agentId ?? matchedDel?.engine {
                                HStack(spacing: 5) {
                                    AgentBrandIconView(
                                        agent: childAgent,
                                        fallbackAgentId: matchedDel?.engine ?? matchedDel?.agentId ?? "",
                                        size: 13,
                                        color: ArmilColors.textSecondary
                                    )
                                    Text(agentName)
                                        .font(ArmilTypography.bodyMedium)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                            Text(attention.headline(language: appState.language))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(attention.isUrgentStop ? ArmilColors.stop : ArmilColors.textPrimary)
                                .lineLimit(2)
                            if let detail = attention.detailText(language: appState.language), !detail.isEmpty {
                                Text(detail)
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                    case .question(let q):
                        if let prompt = q.questions.first?.prompt {
                            Text(prompt)
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                        }
                    case .waitingReply, .review, .none:
                        if let preview = session.latestAssistantPreview {
                            Text(ArmilMarkdownParser.plainSummary(preview))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.armilCardPress)

            // Compact Bottom Action Bar
            HStack(spacing: ArmilSpacing.sm) {
                switch kind {
                case .approval(let approval):
                    Text(approval.toolName)
                        .font(ArmilTypography.code)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        jumpToFocus(session: session, in: fullQueue)
                    } label: {
                        Text(appState.t("去审批 ›", "Approve ›"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.stop)
                            .padding(.horizontal, ArmilSpacing.sm)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(ArmilColors.stopSoft)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .strokeBorder(ArmilColors.stop.opacity(0.45), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.armilPress)

                case .delegationApproval(let childApproval):
                    let count = session.collaboration?.pendingApprovals.count ?? 1
                    let isChildQuestion = childApproval.asPendingQuestion != nil
                    Text(count > 1
                         ? appState.t("共 \(count) 项待处理", "\(count) pending")
                         : (isChildQuestion
                            ? appState.t("等待作答", "Awaiting answer")
                            : (childApproval.isStartApproval ? appState.t("待启动确认", "Start approval") : childApproval.toolName)))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        jumpToFocus(session: session, in: fullQueue)
                    } label: {
                        Text(isChildQuestion
                             ? appState.t("去回答 ›", "Answer ›")
                             : (childApproval.isStartApproval
                                ? appState.t("去确认 ›", "Confirm ›")
                                : appState.t("去审批 ›", "Approve ›")))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(isChildQuestion ? ArmilColors.accent : ArmilColors.stop)
                            .padding(.horizontal, ArmilSpacing.sm)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(isChildQuestion ? ArmilColors.accentSoft : ArmilColors.stopSoft)
                            )
                            .overlay {
                                if !isChildQuestion {
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .strokeBorder(ArmilColors.stop.opacity(0.45), lineWidth: 1)
                                }
                            }
                    }
                    .buttonStyle(.armilPress)

                case .syncingApproval:
                    Text(appState.t("正在同步审批详情…", "Syncing approval details…"))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        Task { _ = await appState.refreshSingleSession(workItemId: session.workItemId, silent: false, forceFresh: true) }
                    } label: {
                        Text(appState.t("刷新详情", "Refresh"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.accent)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                case .delegationAttention(let attention):
                    Spacer()
                    if let delegationId = attention.delegationId {
                        Button {
                            inspectedDelegation = InspectedDelegationTarget(workItemId: session.workItemId, delegationId: delegationId)
                        } label: {
                            Text(appState.t("透视与干预 ›", "Inspect ›"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(attention.isUrgentStop ? ArmilColors.stop : ArmilColors.accent)
                                .padding(.horizontal, ArmilSpacing.sm)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .fill(attention.isUrgentStop ? ArmilColors.stopSoft : ArmilColors.accentSoft)
                                )
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            appState.openChat(workItemId: session.workItemId)
                        } label: {
                            Text(appState.t("进入处理 ›", "Open Chat ›"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(attention.isUrgentStop ? ArmilColors.stop : ArmilColors.accent)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                case .question:
                    Spacer()
                    Button {
                        jumpToFocus(session: session, in: fullQueue)
                    } label: {
                        Text(appState.t("去回答 ›", "Answer ›"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.accent)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                case .waitingReply:
                    Spacer()
                    Button {
                        appState.openChat(workItemId: session.workItemId)
                    } label: {
                        Text(appState.t("去回复 ›", "Reply ›"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.accent)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                case .review:
                    let diff = session.diffSummary ?? DiffSummary()
                    Text(appState.t(
                        "\(diff.filesChanged) 个文件 · +\(diff.insertions) -\(diff.deletions)",
                        "\(diff.filesChanged) files · +\(diff.insertions) -\(diff.deletions)"
                    ))
                        .font(ArmilTypography.code)
                        .monospacedDigit()
                        .foregroundStyle(ArmilColors.textSecondary)
                    Spacer()
                    Button {
                        appState.selectedDiffWorkItemId = session.workItemId
                    } label: {
                        Text(appState.t("改动", "Diff"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        jumpToFocus(session: session, in: fullQueue)
                    } label: {
                        Text(appState.t("去验收 ›", "Review ›"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.accent)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                case nil:
                    EmptyView()
                }
            }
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

    @ViewBuilder
    private func queueKindTag(_ kind: FocusQueueCardKind?) -> some View {
        switch kind {
        case .approval:
            ArmilTag(appState.t("待审批", "Approval"), tone: .stop)
        case .syncingApproval:
            ArmilTag(appState.t("同步中", "Syncing"), tone: .neutral)
        case .delegationApproval(let childApproval):
            if childApproval.asPendingQuestion != nil {
                ArmilTag(appState.t("子任务提问", "Subtask Question"), tone: .neutral)
            } else {
                ArmilTag(
                    childApproval.isStartApproval
                        ? appState.t("委派待确认", "Confirm Start")
                        : appState.t("协作审批", "Subtask Approval"),
                    tone: .stop
                )
            }
        case .delegationAttention(let attention):
            ArmilTag(attention.badgeTitle(language: appState.language), tone: attention.isUrgentStop ? .stop : .accent)
        case .question, .waitingReply:
            ArmilTag(appState.t("待回答", "Question"), tone: .neutral)
        case .review:
            ArmilTag(appState.t("待验收", "Review"), tone: .accent)
        case nil:
            EmptyView()
        }
    }

    private func jumpToFocus(session: CockpitSession, in queue: [CockpitSession]) {
        if let idx = queue.firstIndex(where: { $0.workItemId == session.workItemId }) {
            appState.activeQueueIndex = idx
        }
        appState.queueDisplayMode = .focus
    }

    // MARK: - Top Bar & Shared Subviews

    @ViewBuilder
    private var bannerStack: some View {
        VStack(spacing: 0) {
            if let offlineMsg = appState.offlineBannerMessage {
                ArmilAlertBanner(
                    message: offlineMsg,
                    actionTitle: appState.t("重试", "Retry"),
                    isStopTone: true
                ) {
                    Task { await appState.manualReconnect() }
                }
            }

            if let conflictMsg = appState.conflictBannerMessage {
                ArmilAlertBanner(
                    message: conflictMsg,
                    actionTitle: appState.t("同步", "Sync"),
                    isStopTone: true
                ) {
                    appState.dismissConflictBannerAndSync()
                }
            }

            if appState.signingExpiry.shouldShowBanner {
                let days = appState.signingExpiry.daysRemaining
                ArmilAlertBanner(
                    message: days == 0
                        ? appState.t("免费个人签名已过期，请通过 Mac 上的 Xcode 重签。", "Free personal signing expired. Re-sign via Xcode on your Mac.")
                        : appState.t("免费个人签名将于 \(days) 天后过期，请用 Xcode 重签。", "Free personal signing expires in \(days)d. Re-sign via Xcode."),
                    actionTitle: appState.t("主机", "Host"),
                    isStopTone: false
                ) {
                    appState.showHostStatusSheet = true
                }
            }

            if let notice = appState.transientStatusNotice {
                ArmilAlertBanner(
                    message: notice,
                    actionTitle: appState.t("关闭", "Dismiss"),
                    isStopTone: false
                ) {
                    appState.transientStatusNotice = nil
                }
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: ArmilSpacing.xs) {
            Button {
                appState.showSessionsDrawer = true
            } label: {
                Reicon("sidebar.left", color: ArmilColors.textPrimary)
                    .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("项目与会话")

            // Host Switcher Capsule (monochrome Keystone mark + host name + subtle chevron, `MH-IOS-02`)
            Button {
                ArmilHaptics.selection()
                appState.showHostSwitcherSheet = true
            } label: {
                HStack(spacing: 6) {
                    KeystoneMarkView(level: .level2, size: 18)

                    Text(appState.activeHostDisplayName)
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if !appState.actionableQueue.isEmpty && appState.activeHostRevokedMessage == nil {
                        Text("\(appState.actionableQueue.count)")
                            .font(ArmilTypography.code)
                            .monospacedDigit()
                            .foregroundStyle(ArmilColors.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(ArmilColors.accentSoft)
                            )
                    }

                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ArmilColors.textSecondary)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 36)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .strokeBorder(
                            appState.activeHostRevokedMessage != nil ? ArmilColors.stop : ArmilColors.border,
                            lineWidth: 1
                        )
                )
                .frame(minHeight: ArmilSpacing.minTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(appState.t("切换已绑定 Mac", "Switch bound Mac"))

            Spacer(minLength: 4)

            // Focus / Expanded Queue Mode Switcher Pill
            HStack(spacing: 2) {
                modeToggleButton(
                    mode: .focus,
                    icon: "rectangle.stack",
                    accessibilityLabel: "聚焦卡片模式"
                )
                modeToggleButton(
                    mode: .expanded,
                    icon: "list.bullet",
                    accessibilityLabel: "展开多条模式"
                )
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .strokeBorder(ArmilColors.border, lineWidth: 1)
            )

            Button {
                appState.showNewTaskSheet = true
            } label: {
                Reicon("plus", color: ArmilColors.textPrimary)
                    .frame(minWidth: 40, minHeight: ArmilSpacing.minTouchTarget)
            }
            .buttonStyle(.plain)
            .disabled(appState.isMutatingDisabled || appState.activeHostRevokedMessage != nil)
            .opacity((appState.isMutatingDisabled || appState.activeHostRevokedMessage != nil) ? 0.45 : 1.0)
            .accessibilityLabel("New Task")

            Button {
                appState.showHostStatusSheet = true
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill((appState.isOffline || appState.activeHostRevokedMessage != nil) ? ArmilColors.stop : ArmilColors.accent)
                        .frame(width: 8, height: 8)
                    Reicon("desktopcomputer", color: ArmilColors.textPrimary)
                }
                .frame(minWidth: 40, minHeight: ArmilSpacing.minTouchTarget)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Host Status")
        }
        .padding(.horizontal, ArmilSpacing.sm)
        .padding(.vertical, ArmilSpacing.xs)
    }

    private func localRevokedRecoveryView(message: String) -> some View {
        VStack(spacing: ArmilSpacing.md) {
            Spacer()

            VStack(spacing: ArmilSpacing.sm) {
                ArmilTag(appState.t("当前主机授权已失效", "Host Authorization Revoked"), tone: .stop)

                Text(appState.activeHostDisplayName)
                    .font(ArmilTypography.title)
                    .foregroundStyle(ArmilColors.textPrimary)

                if let endpoint = appState.activeHost?.compactEndpointDisplay {
                    Text(endpoint)
                        .font(ArmilTypography.code)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Text(message)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(ArmilSpacing.md)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                    .fill(ArmilColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                    .strokeBorder(ArmilColors.border, lineWidth: 1)
            )

            VStack(spacing: ArmilSpacing.xs) {
                Button {
                    appState.rePairTargetHost = appState.activeHost
                    appState.showAddHostQRScanner = true
                } label: {
                    HStack(spacing: ArmilSpacing.xs) {
                        Reicon("qrcode.viewfinder", color: ArmilColors.onAccent)
                        Text(appState.t("重新扫码配对", "Re-pair via QR Code"))
                            .font(ArmilTypography.bodyLgMedium)
                    }
                    .foregroundStyle(ArmilColors.onAccent)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 48)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                            .fill(ArmilColors.accent)
                    )
                }
                .buttonStyle(.plain)

                Button {
                    appState.rePairTargetHost = appState.activeHost
                    appState.showAddHostManualPair = true
                } label: {
                    Text(appState.t("手动输入配对码", "Enter Pairing Code Manually"))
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
                .buttonStyle(.plain)

                if appState.savedHosts.count > 1 {
                    Button {
                        appState.showHostSwitcherSheet = true
                    } label: {
                        Text(appState.t("切换至其他已绑定 Mac", "Switch to Another Bound Mac"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.accent)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.accentSoft)
                            )
                    }
                    .buttonStyle(.plain)
                }

                if let activeId = appState.activeHost?.id {
                    Button {
                        Task { _ = await appState.unbindHost(id: activeId, forceLocalOnFailure: true) }
                    } label: {
                        Text(appState.t("移除此主机", "Remove This Host"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.stop)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()
        }
        .padding(.horizontal, ArmilSpacing.lg)
        .padding(.bottom, ArmilSpacing.bottomSafeClearance)
    }

    private func hostIdentityMismatchRecoveryView(_ mismatch: HostIdentityMismatchState) -> some View {
        VStack(spacing: ArmilSpacing.md) {
            Spacer()

            VStack(spacing: ArmilSpacing.sm) {
                ArmilTag(appState.t("主机身份不匹配", "Host Identity Mismatch"), tone: .stop)

                Text(mismatch.host.displayName)
                    .font(ArmilTypography.title)
                    .foregroundStyle(ArmilColors.textPrimary)

                Text(appState.t(
                    "地址 \(mismatch.host.compactEndpointDisplay) 返回了不同的主机标识，已拒绝沿用旧缓存以防串台。请确认是否重置缓存并连接新主机。",
                    "\(mismatch.host.compactEndpointDisplay) returned a different host identity. Cached data was withheld to prevent cross-host mixing."
                ))
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textSecondary)
                .multilineTextAlignment(.center)
            }
            .padding(ArmilSpacing.md)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                    .fill(ArmilColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                    .strokeBorder(ArmilColors.stop, lineWidth: 1)
            )

            VStack(spacing: ArmilSpacing.xs) {
                Button {
                    Task { await appState.confirmReplaceMismatchedActiveHost() }
                } label: {
                    Text(appState.t("清空旧缓存并确认连接", "Clear Old Cache & Confirm"))
                        .font(ArmilTypography.bodyLgMedium)
                        .foregroundStyle(ArmilColors.onStop)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 48)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.stop)
                        )
                }
                .buttonStyle(.plain)

                if appState.savedHosts.count > 1 {
                    Button {
                        appState.showHostSwitcherSheet = true
                    } label: {
                        Text(appState.t("切换至其他已绑定 Mac", "Switch to Another Bound Mac"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.accent)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.accentSoft)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()
        }
        .padding(.horizontal, ArmilSpacing.lg)
        .padding(.bottom, ArmilSpacing.bottomSafeClearance)
    }

    private func modeToggleButton(mode: QueueDisplayMode, icon: String, accessibilityLabel: String) -> some View {
        let isSelected = appState.queueDisplayMode == mode
        return Button {
            guard appState.queueDisplayMode != mode else { return }
            ArmilHaptics.selection()
            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                appState.queueDisplayMode = mode
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textSecondary)
                .frame(width: 34, height: 30)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                            .fill(ArmilColors.accentSoft)
                            .overlay(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .strokeBorder(ArmilColors.accent.opacity(0.35), lineWidth: 1)
                            )
                            .matchedGeometryEffect(id: "queue-mode-indicator", in: modeToggleNamespace)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    private var emptyQueueView: some View {
        VStack(spacing: ArmilSpacing.md) {
            Spacer()
            KeystoneMarkView(level: .level2, size: 48)

            Text(appState.t("待办已清空", "All Clear"))
                .font(ArmilTypography.title)
                .foregroundStyle(ArmilColors.textPrimary)

            Text(appState.t(
                "\(appState.activeUnarchivedSessions.count) 条活跃会话 · \(appState.archivedSessions.count) 条已归档",
                "\(appState.activeUnarchivedSessions.count) active · \(appState.archivedSessions.count) archived"
            ))
                .font(ArmilTypography.body)
                .monospacedDigit()
                .foregroundStyle(ArmilColors.textSecondary)

            HStack(spacing: ArmilSpacing.sm) {
                Button {
                    appState.showSessionsDrawer = true
                } label: {
                    Text(appState.t("项目与会话", "Projects & Sessions"))
                        .font(ArmilTypography.bodyLgMedium)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .padding(.horizontal, ArmilSpacing.md)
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
                .buttonStyle(.plain)

                Button {
                    appState.showNewTaskSheet = true
                } label: {
                    Text(appState.t("新建任务", "New Task"))
                        .font(ArmilTypography.bodyLgMedium)
                        .foregroundStyle(ArmilColors.onAccent)
                        .padding(.horizontal, ArmilSpacing.md)
                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.accent)
                        )
                }
                .buttonStyle(.plain)
                .disabled(appState.isMutatingDisabled)
                .opacity(appState.isMutatingDisabled ? 0.45 : 1.0)
            }
            Spacer()
        }
        .padding(.horizontal, ArmilSpacing.lg)
        .padding(.bottom, ArmilSpacing.bottomSafeClearance)
    }

    private func stackPlate(inset: CGFloat, offsetY: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: ArmilRadius.focusSheet, style: .continuous)
            .fill(ArmilColors.surface)
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.focusSheet, style: .continuous)
                    .strokeBorder(ArmilColors.border, lineWidth: 1)
            )
            .frame(height: 44)
            .padding(.horizontal, inset)
            .offset(y: offsetY)
    }

    @ViewBuilder
    private func cardView(for session: CockpitSession) -> some View {
        switch SessionPolicy.focusCardKind(for: session) {
        case .approval(let approval):
            ApprovalCard(
                session: session,
                approval: approval,
                isDisabled: appState.isMutatingDisabled,
                isBusy: appState.isSessionBusy(session.workItemId),
                onApprove: {
                    Task { await appState.approveTool(session: session, requestId: approval.requestId) }
                },
                onDeny: { reason in
                    Task { await appState.denyTool(session: session, requestId: approval.requestId, reason: reason) }
                },
                onOpenChat: {
                    appState.openChat(workItemId: session.workItemId)
                }
            )
        case .syncingApproval:
            VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                HStack(spacing: ArmilSpacing.xs) {
                    ArmilTag(appState.t("审批同步中", "Syncing Approval"), tone: .neutral)
                    ArmilTag(session.callsign, tone: .neutral)
                    Spacer()
                }
                Text(session.title)
                    .font(ArmilTypography.title)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(2)
                HStack(spacing: ArmilSpacing.xs) {
                    ProgressView()
                        .controlSize(.small)
                    Text(appState.t("正在从 Mac Core 获取完整审批请求，请稍候…", "Fetching pending approval details from Mac Core…"))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                }
                .padding(ArmilSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.canvas)
                )
                Spacer(minLength: 0)
                HStack(spacing: ArmilSpacing.xs) {
                    Button {
                        Task { _ = await appState.refreshSingleSession(workItemId: session.workItemId, silent: false, forceFresh: true) }
                    } label: {
                        Text(appState.t("刷新详情", "Refresh"))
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

                    Button {
                        appState.openChat(workItemId: session.workItemId)
                    } label: {
                        Text(appState.t("进入对话", "Open Chat"))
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
                }
            }
            .padding(ArmilSpacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                    .fill(ArmilColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                    .strokeBorder(ArmilColors.border, lineWidth: 1)
            )
            .task(id: session.workItemId) {
                _ = await appState.refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
            }
        case .delegationApproval(let childApproval):
            if let childQuestion = childApproval.asPendingQuestion {
                QuestionCard(
                    session: session,
                    question: childQuestion,
                    isDisabled: appState.isMutatingDisabled,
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
                            await appState.skipDelegationQuestion(
                                session: session,
                                approval: childApproval
                            )
                        }
                    },
                    onOpenChat: {
                        appState.openChat(workItemId: session.workItemId)
                    }
                )
            } else {
                CollaborationApprovalFocusCard(
                    session: session,
                    mode: .delegationApproval(childApproval),
                    isDisabled: appState.isMutatingDisabled,
                    isBusy: appState.isSessionBusy(session.workItemId),
                    onOpenChat: {
                        appState.openChat(workItemId: session.workItemId)
                    },
                    onInspectDelegation: { delId in
                        inspectedDelegation = InspectedDelegationTarget(workItemId: session.workItemId, delegationId: delId)
                    }
                )
            }
        case .delegationAttention(let attention):
            CollaborationApprovalFocusCard(
                session: session,
                mode: .v3Attention(attention),
                isDisabled: appState.isMutatingDisabled,
                isBusy: appState.isSessionBusy(session.workItemId),
                onOpenChat: {
                    appState.openChat(workItemId: session.workItemId)
                },
                onInspectDelegation: { delId in
                    inspectedDelegation = InspectedDelegationTarget(workItemId: session.workItemId, delegationId: delId)
                }
            )
        case .question(let question):
            QuestionCard(
                session: session,
                question: question,
                isDisabled: appState.isMutatingDisabled,
                compactInline: false,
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
                },
                onOpenChat: {
                    appState.openChat(workItemId: session.workItemId)
                }
            )
        case .waitingReply:
            WaitingReplyCard(session: session) {
                appState.openChat(workItemId: session.workItemId)
            }
        case .review:
            ReviewCard(
                session: session,
                isDisabled: appState.isMutatingDisabled,
                isBusy: appState.isSessionBusy(session.workItemId),
                onOpenChat: {
                    appState.openChat(workItemId: session.workItemId)
                },
                onOpenDiff: {
                    appState.selectedDiffWorkItemId = session.workItemId
                },
                onAccept: {
                    Task { _ = await appState.acceptSession(session) }
                },
                onFollowUp: {
                    appState.openChat(workItemId: session.workItemId)
                }
            )
        case nil:
            EmptyView()
        }
    }

    private func cycleQueue(delta: Int, count: Int) {
        guard count > 0 else { return }
        appState.activeQueueIndex = (appState.activeQueueIndex + delta + count) % count
    }
}

/// Sessions Sidebar Drawer — shows ONLY active unarchived project sessions (matching Mac sidebar),
/// with a dedicated pinned bottom entry into the Archive module (`ArchiveSessionsView`).
public struct SessionsDrawerView: View {
    private enum ActiveStatusFilter: String, CaseIterable {
        case all
        case actionable
        case running
    }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var showArchive = false
    @State private var searchText: String = ""
    @State private var statusFilter: ActiveStatusFilter = .all
    @State private var selectedProjectId: String? = nil

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                VStack(spacing: 0) {
                    // Host Switcher Capsule inside Sessions list (`MH-IOS-02`)
                    HStack {
                        Button {
                            ArmilHaptics.selection()
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                appState.showHostSwitcherSheet = true
                            }
                        } label: {
                            HStack(spacing: 6) {
                                KeystoneMarkView(level: .level2, size: 16)
                                Text(appState.activeHostDisplayName)
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(ArmilColors.textSecondary)
                            }
                            .padding(.horizontal, 10)
                            .frame(minHeight: 34)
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
                        Spacer()
                    }
                    .padding(.horizontal, ArmilSpacing.md)
                    .padding(.top, ArmilSpacing.xs)
                    .padding(.bottom, ArmilSpacing.xs)

                    // Search Bar (title, callsign, project, model, agent)
                    HStack(spacing: ArmilSpacing.xs) {
                        Reicon("magnifyingglass", color: ArmilColors.textSecondary)
                        TextField(
                            appState.t("搜索活跃会话、代号、项目或模型…", "Search active sessions, callsign, project…"),
                            text: $searchText
                        )
                        .font(ArmilTypography.body)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)

                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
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
                    .padding(.horizontal, ArmilSpacing.md)
                    .padding(.top, ArmilSpacing.sm)

                    // Status + Project Filter Pills
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: ArmilSpacing.xs) {
                            drawerFilterPill(
                                title: "\(appState.t("全部", "All")) \(appState.activeUnarchivedSessions.count)",
                                isSelected: statusFilter == .all && selectedProjectId == nil
                            ) {
                                statusFilter = .all
                                selectedProjectId = nil
                            }

                            let actionableCount = appState.actionableQueue.count
                            if actionableCount > 0 {
                                drawerFilterPill(
                                    title: "\(appState.t("待处理", "Actionable")) \(actionableCount)",
                                    isSelected: statusFilter == .actionable
                                ) {
                                    statusFilter = (statusFilter == .actionable) ? .all : .actionable
                                }
                            }

                            let runningCount = appState.activeUnarchivedSessions.filter { $0.status == .running }.count
                            if runningCount > 0 {
                                drawerFilterPill(
                                    title: "\(appState.t("运行中", "Running")) \(runningCount)",
                                    isSelected: statusFilter == .running
                                ) {
                                    statusFilter = (statusFilter == .running) ? .all : .running
                                }
                            }

                            let projectGroups = activeProjectGroups
                            if projectGroups.count > 1 {
                                ForEach(projectGroups, id: \.id) { group in
                                    drawerFilterPill(
                                        title: "\(group.title) \(group.count)",
                                        isSelected: selectedProjectId == group.id
                                    ) {
                                        selectedProjectId = (selectedProjectId == group.id) ? nil : group.id
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, ArmilSpacing.md)
                        .padding(.vertical, ArmilSpacing.xs)
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                            let sections = groupedActiveSections
                            if sections.isEmpty {
                                Text(
                                    searchText.isEmpty && statusFilter == .all && selectedProjectId == nil
                                        ? appState.t("暂无未归档活跃会话", "No active unarchived sessions")
                                        : appState.t("未找到匹配的活跃会话", "No matching active sessions")
                                )
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.top, ArmilSpacing.xl)
                            } else {
                                ForEach(sections, id: \.id) { section in
                                    VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                                        HStack(spacing: ArmilSpacing.xs) {
                                            Reicon("folder", color: ArmilColors.textSecondary)
                                            Text(section.title)
                                                .font(ArmilTypography.bodyMedium)
                                                .foregroundStyle(ArmilColors.textPrimary)
                                            Spacer()
                                            Text("\(section.sessions.count)")
                                                .font(ArmilTypography.code)
                                                .monospacedDigit()
                                                .foregroundStyle(ArmilColors.textSecondary)
                                        }
                                        .padding(.horizontal, 4)

                                        ForEach(section.sessions) { session in
                                            sessionRow(session)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, ArmilSpacing.md)
                        .padding(.top, ArmilSpacing.sm)
                        .padding(.bottom, ArmilSpacing.md)
                    }

                    // Pinned Bottom Dedicated Archive Entry
                    VStack(spacing: 0) {
                        Rectangle()
                            .fill(ArmilColors.border)
                            .frame(height: 1)

                        Button {
                            showArchive = true
                        } label: {
                            HStack(spacing: ArmilSpacing.sm) {
                                Reicon("archivebox", color: ArmilColors.textPrimary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(appState.t("已归档对话", "Archived Sessions"))
                                        .font(ArmilTypography.bodyLgMedium)
                                        .foregroundStyle(ArmilColors.textPrimary)
                                    Text(appState.t("按项目浏览历史与只读回执", "Browse history & read-only receipts"))
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                }
                                Spacer()
                                Text("\(appState.archivedSessions.count)")
                                    .font(ArmilTypography.code)
                                    .monospacedDigit()
                                    .foregroundStyle(ArmilColors.textSecondary)
                                    .padding(.horizontal, ArmilSpacing.xs)
                                    .padding(.vertical, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .fill(ArmilColors.surfaceHover)
                                    )
                                Reicon("chevron.right", color: ArmilColors.textSecondary)
                            }
                            .padding(ArmilSpacing.sm)
                            .frame(minHeight: 56)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.surface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .strokeBorder(ArmilColors.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, ArmilSpacing.md)
                        .padding(.top, ArmilSpacing.sm)
                        .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                    }
                    .background(ArmilColors.canvas)
                }
            }
            .navigationTitle(appState.t("项目与会话", "Projects & Sessions"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("关闭", "Close")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(appState.t("新建任务", "New Task")) {
                        dismiss()
                        appState.showNewTaskSheet = true
                    }
                    .font(ArmilTypography.bodyMedium)
                    .disabled(appState.isMutatingDisabled)
                }
            }
            .navigationDestination(isPresented: $showArchive) {
                ArchiveSessionsView { picked in
                    dismiss()
                    appState.openChat(workItemId: picked.workItemId)
                }
                .environment(appState)
            }
        }
    }

    private struct ProjectSection: Identifiable {
        let id: String
        let title: String
        let sessions: [CockpitSession]
    }

    private struct ProjectFilterCount: Identifiable {
        let id: String
        let title: String
        let count: Int
    }

    private var activeProjectGroups: [ProjectFilterCount] {
        var counts: [String: Int] = [:]
        var names: [String: String] = [:]
        for project in appState.snapshot.projects {
            names[project.id] = project.name
        }
        for session in appState.activeUnarchivedSessions {
            let key = session.projectId.isEmpty ? "_other" : session.projectId
            counts[key, default: 0] += 1
            if names[key] == nil {
                names[key] = session.projectName.isEmpty ? appState.t("其他", "Other") : session.projectName
            }
        }
        var result: [ProjectFilterCount] = []
        var visited: Set<String> = []
        for project in appState.snapshot.projects {
            if let count = counts[project.id], count > 0 {
                result.append(ProjectFilterCount(id: project.id, title: project.name, count: count))
                visited.insert(project.id)
            }
        }
        for (key, count) in counts where !visited.contains(key) && count > 0 {
            result.append(ProjectFilterCount(id: key, title: names[key] ?? appState.t("其他", "Other"), count: count))
        }
        return result
    }

    private var filteredActiveSessions: [CockpitSession] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return appState.activeUnarchivedSessions.filter { session in
            switch statusFilter {
            case .all:
                break
            case .actionable:
                if SessionPolicy.focusCardKind(for: session) == nil { return false }
            case .running:
                if session.status != .running { return false }
            }
            if let projectId = selectedProjectId {
                let key = session.projectId.isEmpty ? "_other" : session.projectId
                if key != projectId { return false }
            }
            if query.isEmpty { return true }
            return session.title.lowercased().contains(query)
                || session.callsign.lowercased().contains(query)
                || session.projectName.lowercased().contains(query)
                || session.model.lowercased().contains(query)
                || session.agentId.lowercased().contains(query)
        }
    }

    private var groupedActiveSections: [ProjectSection] {
        var byProject: [String: [CockpitSession]] = [:]
        for session in filteredActiveSessions {
            let key = session.projectId.isEmpty ? "_other" : session.projectId
            byProject[key, default: []].append(session)
        }

        var result: [ProjectSection] = []
        var visited: Set<String> = []

        for project in appState.snapshot.projects {
            visited.insert(project.id)
            if let list = byProject[project.id], !list.isEmpty {
                result.append(ProjectSection(id: project.id, title: project.name, sessions: list))
            }
        }

        for (key, list) in byProject where !visited.contains(key) && !list.isEmpty {
            let title = list.first?.projectName.isEmpty == false ? list[0].projectName : appState.t("其他", "Other")
            result.append(ProjectSection(id: key, title: title, sessions: list))
        }

        return result
    }

    private func drawerFilterPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(ArmilTypography.bodyMedium)
                .monospacedDigit()
                .foregroundStyle(isSelected ? ArmilColors.textInverse : ArmilColors.textSecondary)
                .padding(.horizontal, ArmilSpacing.sm)
                .frame(minHeight: 34)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                        .fill(isSelected ? ArmilColors.textPrimary : ArmilColors.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                        .strokeBorder(isSelected ? ArmilColors.textPrimary : ArmilColors.border, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func sessionRow(_ session: CockpitSession) -> some View {
        Button {
            dismiss()
            appState.openChat(workItemId: session.workItemId)
        } label: {
            HStack(spacing: ArmilSpacing.sm) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: ArmilSpacing.xs) {
                        ArmilTag(session.callsign, tone: .neutral)
                        statusTag(for: session)
                        if session.workspaceMode == .worktree {
                            ArmilTag("Worktree", tone: .neutral)
                        }
                        if appState.hasDraft(for: session.workItemId) {
                            ArmilTag(appState.t("草稿", "Draft"), tone: .accent)
                        }
                    }
                    Text(session.title)
                        .font(ArmilTypography.bodyLgMedium)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(1)
                    let agentDesc = appState.agentDescriptor(for: session.agentId)
                    let displayAgent = agentDesc?.preferredDisplayName ?? session.agentId
                    let meta = [displayAgent, session.model].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !meta.isEmpty {
                        HStack(spacing: 5) {
                            AgentBrandIconView(
                                agent: agentDesc,
                                fallbackAgentId: session.agentId,
                                size: 12,
                                color: ArmilColors.textSecondary
                            )
                            Text(meta)
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer()
                Reicon("chevron.right", color: ArmilColors.textSecondary)
            }
            .padding(ArmilSpacing.sm)
            .frame(minHeight: ArmilSpacing.minTouchTarget)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.surface)
            )
        }
        .buttonStyle(.plain)
    }

    private func statusTag(for session: CockpitSession) -> ArmilTag {
        if session.pendingApproval != nil || session.status == .waitingApproval {
            return ArmilTag(appState.t("待审批", "Approval"), tone: .stop)
        }
        if let pending = session.collaboration?.pendingApprovals, !pending.isEmpty {
            if pending.allSatisfy({ $0.asPendingQuestion != nil }) {
                return ArmilTag(appState.t("子任务提问", "Subtask Question"), tone: .neutral)
            }
            return ArmilTag(appState.t("协作审批", "Subtask Approval"), tone: .stop)
        }
        if session.pendingQuestion != nil || session.status == .waitingQuestion {
            return ArmilTag(appState.t("待回答", "Question"), tone: .neutral)
        }
        switch session.status {
        case .running: return ArmilTag(appState.t("运行中", "Running"), tone: .accent)
        case .readyReview: return ArmilTag(appState.t("待验收", "Review"), tone: .accent)
        case .interrupted: return ArmilTag(appState.t("已打断", "Interrupted"), tone: .neutral)
        case .accepted: return ArmilTag(appState.t("已归档", "Archived"), tone: .neutral)
        default: return ArmilTag(appState.t("空闲", "Idle"), tone: .neutral)
        }
    }
}
#endif

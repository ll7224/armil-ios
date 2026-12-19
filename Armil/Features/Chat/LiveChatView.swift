#if canImport(SwiftUI)
import SwiftUI

/// Live Chat Cockpit (`docs/SPEC.md` M-IOS-03):
/// - Foldable turn creases (older turns collapsed; latest turn expanded).
/// - Top header exposes tappable Model/Effort/Agent pill, Diff shortcut, Controls sheet, and
///   permanently separated **Interrupt** button (only when running, gated by 2-step confirmation).
/// - Active structured question renders inline above composer; sending regular chat text never dismisses it.
/// - Accepted sessions lock composer into a clean read-only receipt bar.
public struct LiveChatView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public let workItemId: String

    @State private var composerText: String = ""
    @State private var uploadedAttachments: [AttachmentUploadResponse] = []
    @State private var paginationState = LiveChatPaginationState()
    @State private var viewAuthGeneration: UInt64 = 0
    @State private var viewHostId: UUID?
    @State private var viewHostSwitchGeneration: UInt64 = 0
    @State private var hasRequestedInitialLoad: Bool = false
    @State private var isLoadingEarlier: Bool = false
    @State private var isSendingMessage: Bool = false
    @State private var showSubtasksOverview: Bool = false
    @State private var showModelAgentSheet: Bool = false
    @State private var showControlsSheet: Bool = false
    @State private var inspectedDelegation: InspectedDelegationTarget?
    @State private var showJumpToLatest: Bool = false
    @State private var isPulseActive: Bool = false
    @State private var draftSaveTask: Task<Void, Never>?

    public init(workItemId: String) {
        self.workItemId = workItemId
    }

    public var body: some View {
        ZStack {
            ArmilColors.canvas.ignoresSafeArea()

            if let session = appState.session(by: workItemId) {
                let composerSlot = ComposerCollaborationSlotPolicy.resolve(
                    session: session,
                    dismissedFingerprints: appState.dismissedCollaborationFingerprints(for: session.workItemId),
                    language: appState.language
                )
                VStack(spacing: 0) {
                    if let offlineMsg = appState.offlineBannerMessage {
                        ArmilAlertBanner(message: offlineMsg, actionTitle: appState.t("重试", "Retry"), isStopTone: true) {
                            Task {
                                await appState.manualReconnect()
                                if appState.slashCatalog.commandsByAgent.isEmpty {
                                    await appState.refreshSlashCatalog()
                                }
                            }
                        }
                    }

                    if let conflictMsg = appState.conflictBannerMessage {
                        ArmilAlertBanner(message: conflictMsg, actionTitle: appState.t("同步", "Sync"), isStopTone: true) {
                            appState.dismissConflictBannerAndSync()
                        }
                    }

                    if let notice = appState.transientStatusNotice {
                        ArmilAlertBanner(message: notice, actionTitle: appState.t("关闭", "Dismiss"), isStopTone: false) {
                            appState.transientStatusNotice = nil
                        }
                    }

                    // Header Strip: Model/Agent Pill + Independent Running Interrupt + Diff + Controls
                    chatHeaderStrip(session: session)

                    // Turn History Stream (opens anchored at bottom with windowed rendering for instant first paint)
                    let allTurns = mergedTurns(for: session)
                    let hiddenCachedCount = max(0, allTurns.count - paginationState.visibleTurnLimit)
                    let displayedTurns = hiddenCachedCount > 0 ? Array(allTurns.suffix(paginationState.visibleTurnLimit)) : allTurns
                    let baseHasEarlier = paginationState.hasMoreEarlierOverride ?? session.hasMoreHistory
                    let canLoadEarlier = SessionTurnMerger.nextBeforeRoundForGapOrEarlier(
                        turns: allTurns,
                        hasMoreHistory: baseHasEarlier
                    ) != nil
                    let isLoadingSession = appState.isSessionLoading(workItemId)
                        || (!hasRequestedInitialLoad && !appState.hasHydratedSession(workItemId) && !appState.isOffline)
                    let scrollToken = "\(allTurns.last?.round ?? 0)-\(allTurns.last?.events.count ?? 0)-\(allTurns.last?.events.last?.text.count ?? 0)-\(session.status.rawValue)-\(isSendingMessage)"

                    // Compact non-blocking syncing strip when cached turns are already visible
                    if !allTurns.isEmpty && isLoadingSession {
                        HStack(spacing: ArmilSpacing.xs) {
                            ProgressView()
                                .controlSize(.small)
                            Text(appState.t("正在同步最新对话…", "Syncing latest turns…"))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                            Spacer()
                        }
                        .padding(.horizontal, ArmilSpacing.md)
                        .padding(.vertical, 6)
                        .background(ArmilColors.surface)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(ArmilColors.border).frame(height: 1)
                        }
                    }

                    // Keep loading/empty states strictly separate from the live turns ScrollView
                    // so transitioning from skeleton -> turns mounts a fresh bottom-anchored VStack
                    // without triggering SwiftUI's LazyVStack + defaultScrollAnchor blank-viewport bug.
                    if allTurns.isEmpty {
                        ScrollView {
                            VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                                if isLoadingSession {
                                    ChatLoadingSkeletonView(session: session)
                                } else if appState.isOffline {
                                    VStack(spacing: ArmilSpacing.sm) {
                                        Text(appState.t("当前处于离线状态，本地暂无该会话的缓存对话。", "Offline — no cached conversation for this session yet."))
                                            .font(ArmilTypography.body)
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .multilineTextAlignment(.center)
                                        Button(appState.t("重试加载", "Retry")) {
                                            Task { await appState.refreshSingleSession(workItemId: workItemId) }
                                        }
                                        .font(ArmilTypography.bodyMedium)
                                        .foregroundStyle(ArmilColors.accent)
                                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, ArmilSpacing.lg)
                                } else {
                                    VStack(spacing: ArmilSpacing.sm) {
                                        if canLoadEarlier {
                                            Button {
                                                Task { await loadEarlier(session: session) }
                                            } label: {
                                                HStack(spacing: ArmilSpacing.xs) {
                                                    if isLoadingEarlier {
                                                        ProgressView()
                                                    }
                                                    Text(appState.t("加载更早轮次", "Load Earlier Turns"))
                                                        .font(ArmilTypography.bodyMedium)
                                                        .foregroundStyle(ArmilColors.accent)
                                                }
                                                .frame(maxWidth: .infinity)
                                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                                .background(
                                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                        .fill(ArmilColors.surface)
                                                )
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(isLoadingEarlier || appState.isOffline)
                                        }
                                        Text(appState.t("暂无对话记录，在下方输入即可开始。", "No turns yet. Type below to start."))
                                            .font(ArmilTypography.body)
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .frame(maxWidth: .infinity, alignment: .center)
                                            .padding(.vertical, ArmilSpacing.lg)
                                    }
                                }

                                if isSendingMessage || session.status == .running {
                                    runningStatusRow
                                }
                            }
                            .padding(.horizontal, ArmilSpacing.md)
                            .padding(.vertical, ArmilSpacing.sm)
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .refreshable {
                            await appState.refreshSingleSession(workItemId: workItemId)
                        }
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                // Windowed eager VStack (capped to `visibleTurnLimit`, initially 8 turns):
                                // measures exact height on layout pass #1 and guarantees immediate rendering
                                // without requiring any user scroll gesture to materialize rows.
                                VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                                    if hiddenCachedCount > 0 {
                                        Button {
                                            paginationState.visibleTurnLimit += 10
                                        } label: {
                                            HStack(spacing: ArmilSpacing.xs) {
                                                Image(systemName: "clock.arrow.circlepath")
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(ArmilColors.accent)
                                                Text(appState.t(
                                                    "展开更早的 \(hiddenCachedCount) 轮（已缓存）",
                                                    "Show \(hiddenCachedCount) earlier cached turns"
                                                ))
                                                    .font(ArmilTypography.bodyMedium)
                                                    .foregroundStyle(ArmilColors.accent)
                                            }
                                            .frame(maxWidth: .infinity)
                                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                                            .background(
                                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                    .fill(ArmilColors.surface)
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    } else if canLoadEarlier {
                                        Button {
                                            Task { await loadEarlier(session: session) }
                                        } label: {
                                            HStack(spacing: ArmilSpacing.xs) {
                                                if isLoadingEarlier {
                                                    ProgressView()
                                                }
                                                Text(appState.t("加载更早轮次", "Load Earlier Turns"))
                                                    .font(ArmilTypography.bodyMedium)
                                                    .foregroundStyle(ArmilColors.accent)
                                            }
                                            .frame(maxWidth: .infinity)
                                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                                            .background(
                                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                    .fill(ArmilColors.surface)
                                            )
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(isLoadingEarlier || appState.isOffline)
                                    }

                                    let resolvedActorLabels = appState.effectiveActorLabels(for: session)
                                    let currentHostBucketKey = appState.activeHostBucketKey ?? "default"
                                    ForEach(Array(displayedTurns.enumerated()), id: \.element.id) { index, turn in
                                        FoldableTurnRow(
                                            turn: turn,
                                            isLatest: index == displayedTurns.count - 1,
                                            isRunning: session.status == .running,
                                            actorLabels: resolvedActorLabels,
                                            hostBucketKey: currentHostBucketKey,
                                            onLoadAttachment: { attachmentId in
                                                await appState.loadAttachment(attachmentId: attachmentId)
                                            },
                                            onQuoteReply: session.status == .accepted ? nil : { quotedText in
                                                let quote = ChatDraftStore.formatMessageQuote(text: quotedText)
                                                composerText = ChatDraftStore.mergedDraft(existing: composerText, prefill: quote)
                                            }
                                        )
                                        .equatable()
                                    }

                                    if isSendingMessage || session.status == .running {
                                        runningStatusRow
                                    }

                                    Color.clear
                                        .frame(height: 1)
                                        .id("chat-bottom-anchor")
                                }
                                .padding(.horizontal, ArmilSpacing.md)
                                .padding(.vertical, ArmilSpacing.sm)
                            }
                            .defaultScrollAnchor(.bottom)
                            .scrollDismissesKeyboard(.interactively)
                            .modifier(BottomScrollOffsetObserver(showJumpToLatest: $showJumpToLatest))
                            .refreshable {
                                await appState.refreshSingleSession(workItemId: workItemId)
                            }
                            .overlay(alignment: .bottomTrailing) {
                                if showJumpToLatest {
                                    Button {
                                        ArmilHaptics.tap()
                                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                                            proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: "arrow.down")
                                                .font(.system(size: 12, weight: .semibold))
                                            Text(appState.t("最新", "Latest"))
                                                .font(ArmilTypography.bodyMedium)
                                        }
                                        .foregroundStyle(ArmilColors.textPrimary)
                                        .padding(.horizontal, ArmilSpacing.sm)
                                        .frame(minHeight: 36)
                                        .background(
                                            Capsule()
                                                .fill(ArmilColors.canvas)
                                        )
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(ArmilColors.border, lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.armilPress)
                                    .padding(.trailing, ArmilSpacing.md)
                                    .padding(.bottom, ArmilSpacing.sm)
                                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                                }
                            }
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showJumpToLatest)
                            .onAppear {
                                DispatchQueue.main.async {
                                    proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                                }
                            }
                            .onChange(of: scrollToken) { _, _ in
                                if !showJumpToLatest || isSendingMessage {
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                        proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                                    }
                                }
                            }
                        }
                    }

                    // Unified Single-Slot Attention Dock above composer (strictly P0 > P1 > P2; true zero-height when `.none`)
                    if composerSlot != .none {
                        ComposerAttentionSlotView(
                            session: session,
                            slot: composerSlot,
                            onInspectDelegation: { delId in
                                inspectedDelegation = InspectedDelegationTarget(workItemId: session.workItemId, delegationId: delId)
                            },
                            onOpenSubtasksOverview: {
                                showSubtasksOverview = true
                            }
                        )
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                    }

                    // Permanently Separated Composer Bar
                    let resolvedSlash = appState.slashCommands(for: session)
                    let capturedUploadHostId = viewHostId ?? appState.activeHostId
                    let capturedUploadSwitchGen = viewHostSwitchGeneration
                    let capturedUploadAuthGen = viewAuthGeneration
                    ComposerBar(
                        isAccepted: session.status == .accepted,
                        isDisabled: appState.isMutatingDisabled,
                        isSending: isSendingMessage,
                        slashCommands: resolvedSlash.commands,
                        isLoadingSlashCommands: appState.isLoadingSlashCatalog,
                        isUsingFallbackSlashCommands: resolvedSlash.isFallback,
                        slashCatalogError: appState.slashCatalogError,
                        quickReplies: appState.quickReplyItems,
                        hostBucketKey: appState.activeHostBucketKey ?? "default",
                        isUploadContextValid: {
                            appState.activeHostId == capturedUploadHostId
                                && appState.hostSwitchGeneration == capturedUploadSwitchGen
                                && appState.sessionAuthGeneration == capturedUploadAuthGen
                        },
                        text: $composerText,
                        uploadedAttachments: $uploadedAttachments,
                        onOpenSlashPicker: {
                            if resolvedSlash.isFallback {
                                Task { await appState.refreshSlashCatalog() }
                            }
                        },
                        onRetrySlashCatalog: {
                            Task { await appState.refreshSlashCatalog() }
                        },
                        onUploadFile: { fileName, data, mimeType in
                            await appState.uploadAttachment(
                                fileName: fileName,
                                data: data,
                                mimeType: mimeType,
                                expectedHostId: capturedUploadHostId,
                                expectedSwitchGeneration: capturedUploadSwitchGen,
                                expectedAuthGeneration: capturedUploadAuthGen
                            )
                        },
                        onAddQuickReply: { title, prompt in
                            appState.addQuickReply(title: title, prompt: prompt)
                        },
                        onRemoveQuickReply: { id in
                            appState.removeQuickReply(id: id)
                        },
                        onSendMessage: { body, attachmentIds in
                            guard !isSendingMessage else { return }
                            let capturedGen = viewAuthGeneration
                            isSendingMessage = true
                            Task {
                                defer { isSendingMessage = false }
                                let ok = await appState.sendChatMessage(
                                    session: session,
                                    body: body,
                                    attachments: attachmentIds
                                )
                                if ok && appState.sessionAuthGeneration == capturedGen {
                                    composerText = ""
                                    uploadedAttachments = []
                                    appState.setStagedAttachments([], for: workItemId)
                                    appState.clearDraft(for: workItemId, authGen: capturedGen)
                                }
                            }
                        },
                        onInvokeSlash: { name, args in
                            guard !isSendingMessage else { return }
                            let capturedGen = viewAuthGeneration
                            isSendingMessage = true
                            Task {
                                defer { isSendingMessage = false }
                                let ok = await appState.invokeSlashCommand(
                                    session: session,
                                    name: name,
                                    args: args
                                )
                                if ok && appState.sessionAuthGeneration == capturedGen {
                                    composerText = ""
                                    appState.clearDraft(for: workItemId, authGen: capturedGen)
                                }
                            }
                        }
                    )
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: composerSlot)
                .sheet(isPresented: $showModelAgentSheet) {
                    ModelAgentSheet(workItemId: workItemId)
                        .environment(appState)
                }
                .sheet(isPresented: $showControlsSheet) {
                    ControlsSheet(workItemId: workItemId)
                        .environment(appState)
                }
                .sheet(isPresented: $showSubtasksOverview) {
                    SubtasksOverviewSheet(workItemId: workItemId)
                        .environment(appState)
                }
                .sheet(item: $inspectedDelegation) { target in
                    DelegationInspectorSheet(workItemId: target.workItemId, delegationId: target.delegationId)
                        .environment(appState)
                }
            } else {
                ScrollView {
                    ChatLoadingSkeletonView(session: nil)
                        .padding(.horizontal, ArmilSpacing.md)
                        .padding(.top, ArmilSpacing.md)
                }
            }
        }
        .navigationTitle(appState.session(by: workItemId)?.callsign ?? appState.t("对话", "Chat"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            viewAuthGeneration = appState.sessionAuthGeneration
            viewHostId = appState.activeHostId
            viewHostSwitchGeneration = appState.hostSwitchGeneration
            uploadedAttachments = appState.stagedAttachments(for: workItemId)
            let restoredDraft = appState.draftText(for: workItemId)
            if !appState.chatDraftPrefill.isEmpty {
                composerText = ChatDraftStore.mergedDraft(existing: restoredDraft, prefill: appState.chatDraftPrefill)
                appState.saveDraft(composerText, for: workItemId, authGen: viewAuthGeneration)
                appState.chatDraftPrefill = ""
            } else if composerText.isEmpty && !restoredDraft.isEmpty {
                composerText = restoredDraft
            }
            appState.startSessionStream(workItemId: workItemId)
            if let initial = appState.session(by: workItemId) {
                paginationState.reconcile(executionKey: "\(initial.stageId):\(initial.attempts)")
            }
            Task {
                await appState.refreshSingleSession(workItemId: workItemId)
                if let latest = appState.session(by: workItemId),
                   mergedTurns(for: latest).isEmpty,
                   latest.hasMoreHistory,
                   !appState.isOffline {
                    await loadEarlier(session: latest)
                }
                hasRequestedInitialLoad = true
                if appState.slashCatalog.commandsByAgent.isEmpty {
                    await appState.refreshSlashCatalog()
                }
            }
        }
        .onChange(of: composerText) { _, newValue in
            let capturedGen = viewAuthGeneration
            draftSaveTask?.cancel()
            draftSaveTask = Task {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                appState.saveDraft(newValue, for: workItemId, authGen: capturedGen)
            }
        }
        .onChange(of: appState.chatDraftPrefill) { _, newPrefill in
            guard !newPrefill.isEmpty else { return }
            composerText = ChatDraftStore.mergedDraft(existing: composerText, prefill: newPrefill)
            appState.saveDraft(composerText, for: workItemId, authGen: viewAuthGeneration)
            appState.chatDraftPrefill = ""
        }
        .onChange(of: {
            guard let s = appState.session(by: workItemId) else { return "" }
            return "\(s.stageId):\(s.attempts)"
        }()) { _, newKey in
            paginationState.reconcile(executionKey: newKey)
        }
        .onChange(of: uploadedAttachments) { _, newAttachments in
            guard appState.sessionAuthGeneration == viewAuthGeneration else { return }
            appState.setStagedAttachments(newAttachments, for: workItemId)
        }
        .onDisappear {
            draftSaveTask?.cancel()
            appState.saveDraft(composerText, for: workItemId, authGen: viewAuthGeneration)
            if appState.sessionAuthGeneration == viewAuthGeneration {
                appState.setStagedAttachments(uploadedAttachments, for: workItemId)
            }
            appState.stopSessionStream()
        }
    }

    private var runningStatusRow: some View {
        HStack(spacing: ArmilSpacing.xs) {
            Circle()
                .fill(ArmilColors.accent)
                .frame(width: 7, height: 7)
                .opacity(reduceMotion ? 1.0 : (isPulseActive ? 0.35 : 1.0))
                .animation(
                    reduceMotion ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true),
                    value: isPulseActive
                )
            Text(isSendingMessage
                 ? appState.t("正在发送消息到 Mac…", "Sending message to Mac…")
                 : appState.t("Agent 正在思考与执行…", "Agent is thinking & running…"))
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textSecondary)
            Spacer()
        }
        .padding(.vertical, 6)
        .onAppear {
            if !reduceMotion {
                isPulseActive = true
            }
        }
        .onDisappear {
            isPulseActive = false
        }
    }

    private func chatHeaderStrip(session: CockpitSession) -> some View {
        VStack(spacing: ArmilSpacing.xs) {
            HStack(spacing: ArmilSpacing.xs) {
                // Tappable Model / Effort / Agent pill (M-IOS-04 + IOS-MA-02 brand icon)
                let currentAgent = appState.agentDescriptor(for: session.agentId)
                let compactModelName = ModelCatalogFormatter.compactDisplayName(
                    modelId: session.model,
                    agentModels: currentAgent?.models ?? []
                )
                Button {
                    ArmilHaptics.tap()
                    showModelAgentSheet = true
                } label: {
                    HStack(spacing: 6) {
                        AgentBrandIconView(
                            agent: currentAgent,
                            fallbackAgentId: session.agentId,
                            size: 14,
                            color: ArmilColors.textPrimary
                        )
                        Text(compactModelName.isEmpty ? (currentAgent?.preferredDisplayName ?? session.agentId) : compactModelName)
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.textPrimary)
                            .lineLimit(1)
                        if let effort = session.effort, !effort.isEmpty {
                            Text("· \(effort)")
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                        }
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(ArmilColors.textSecondary)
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
                .buttonStyle(.armilPress)

                Spacer()

                // Independent Top-Header Interrupt Button (ONLY while running, 2-step confirm)
                if session.status == .running {
                    TwoStepConfirmButton(
                        title: appState.t("打断", "Interrupt"),
                        confirmTitle: appState.t("再次点击停止", "Tap to Stop"),
                        isDestructive: true,
                        isDisabled: appState.isMutatingDisabled,
                        compact: true
                    ) {
                        Task { await appState.interruptSession(session) }
                    }
                }

                // Diff entry
                Button {
                    ArmilHaptics.tap()
                    appState.selectedDiffWorkItemId = session.workItemId
                } label: {
                    Reicon("doc.text.magnifyingglass", color: ArmilColors.textPrimary)
                        .frame(width: ArmilSpacing.minTouchTarget, height: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.surface)
                        )
                }
                .buttonStyle(.armilPress)
                .accessibilityLabel("Diff")

                // Session Controls Sheet entry
                Button {
                    ArmilHaptics.tap()
                    showControlsSheet = true
                } label: {
                    Reicon("slider.horizontal.3", color: ArmilColors.textPrimary)
                        .frame(width: ArmilSpacing.minTouchTarget, height: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.surface)
                        )
                }
                .buttonStyle(.armilPress)
                .accessibilityLabel("Session Controls")
            }
            .padding(.horizontal, ArmilSpacing.md)
            .padding(.vertical, ArmilSpacing.xs)

            if let pending = session.pendingSwitch {
                let targetName = appState.agentDescriptor(for: pending.agentId)?.preferredDisplayName ?? pending.agentId
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: ArmilSpacing.xs) {
                        Text(pending.blocked == nil
                             ? appState.t("已排队交接 → \(targetName)", "Handoff queued → \(targetName)")
                             : appState.t("交接暂被阻塞 → \(targetName)", "Handoff blocked → \(targetName)"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(pending.blocked == nil ? ArmilColors.accent : ArmilColors.stop)
                            .lineLimit(1)
                        Spacer()
                        Button(appState.t("取消交接", "Cancel Handoff")) {
                            Task { await appState.cancelAgentHandoff(session: session) }
                        }
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.stop)
                    }

                    if let blocked = pending.blocked, !blocked.isEmpty {
                        Text(blocked)
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.stop)
                            .lineLimit(2)
                    } else if let note = pending.note, !note.isEmpty {
                        Text(note)
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, ArmilSpacing.md)
                .padding(.vertical, 8)
                .background(pending.blocked == nil ? ArmilColors.accentSoft : ArmilColors.stopSoft)
            }

            if let notice = session.collaboration?.pendingRestartNotice?.trimmingCharacters(in: .whitespacesAndNewlines),
               !notice.isEmpty,
               session.collaboration?.envReady == false {
                HStack(spacing: ArmilSpacing.xs) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ArmilColors.accent)
                    Text(notice)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, ArmilSpacing.md)
                .padding(.vertical, 6)
                .background(ArmilColors.surface)
            }

            if let fault = session.fault {
                HStack(alignment: .top, spacing: ArmilSpacing.xs) {
                    ArmilTag(fault.kind.displayTitle(language: appState.language), tone: .stop)
                    Text(fault.summary.isEmpty ? (fault.detail ?? "") : fault.summary)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, ArmilSpacing.md)
                .padding(.vertical, 6)
                .background(ArmilColors.stopSoft)
            }

            if let collab = session.collaboration,
               (!collab.delegations.isEmpty || collab.limitReached || collab.paused || !collab.pendingApprovals.isEmpty || collab.blockedReason != nil || collab.hasDeliveryGap) {
                Rectangle()
                    .fill(ArmilColors.border)
                    .frame(height: 1)
                CollaborationDockBar(session: session, collab: collab) {
                    showSubtasksOverview = true
                }
            }

            Rectangle()
                .fill(ArmilColors.border)
                .frame(height: 1)
        }
    }

    private func mergedTurns(for session: CockpitSession) -> [SessionTurn] {
        paginationState.mergedTurns(for: session)
    }

    private func loadEarlier(session: CockpitSession) async {
        let startKey = "\(session.stageId):\(session.attempts)"
        paginationState.reconcile(executionKey: startKey)
        isLoadingEarlier = true
        defer { isLoadingEarlier = false }
        let currentTurns = mergedTurns(for: session)
        let baseHasEarlier = paginationState.hasMoreEarlierOverride ?? session.hasMoreHistory
        let beforeRound = SessionTurnMerger.nextBeforeRoundForGapOrEarlier(
            turns: currentTurns,
            hasMoreHistory: baseHasEarlier
        ) ?? (currentTurns.map(\.round).min() ?? 1)
        if let response = await appState.loadEarlierTurns(session: session, beforeRound: beforeRound) {
            // Reject late pagination responses if stage or attempt switched while the request was in flight.
            let liveKey: String = {
                guard let live = appState.session(by: workItemId) else { return "" }
                return "\(live.stageId):\(live.attempts)"
            }()
            guard liveKey == startKey else { return }
            paginationState.extraEarlierTurns.append(contentsOf: response.turns)
            paginationState.visibleTurnLimit += response.turns.count
            let nextTurns = mergedTurns(for: appState.session(by: workItemId) ?? session)
            let stillHasGap = SessionTurnMerger.nextBeforeRoundForGapOrEarlier(
                turns: nextTurns,
                hasMoreHistory: false
            ) != nil
            paginationState.hasMoreEarlierOverride = stillHasGap || (response.hasMore && !response.turns.isEmpty)
        }
    }
}

/// Zero-overhead native scroll-offset observer (iOS 18+ `onScrollGeometryChange`, graceful no-op on iOS 17)
/// powering the floating "Latest" jump pill without GeometryReader layout thrashing.
private struct BottomScrollOffsetObserver: ViewModifier {
    @Binding var showJumpToLatest: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geo in
                let distanceFromBottom = geo.contentSize.height - (geo.contentOffset.y + geo.containerSize.height)
                return geo.contentSize.height > geo.containerSize.height + 120 && distanceFromBottom > 240
            } action: { _, shouldShow in
                if showJumpToLatest != shouldShow {
                    showJumpToLatest = shouldShow
                }
            }
        } else {
            content
        }
    }
}
#endif

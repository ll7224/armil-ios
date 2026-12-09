#if canImport(SwiftUI)
import SwiftUI

/// Vertical Unified Diff viewer (`docs/SPEC.md` M-IOS-05):
/// - Single-column mobile-readable hunks (`Geist Mono 14pt`, subtle accent/neutral diff markers).
/// - File switcher sheet (`GET /api/v1/stages/:stageId/diffs?attempt=N`).
/// - Strict `canAccept` guard (mirrors Core; displays exact block reason instead of rail when blocked).
/// - Accept / Follow-up `ConfirmRail`: right slide accepts (`POST /accept?attempt=N`),
///   left slide jumps back to Chat pre-filling `Regarding <file>: `.
/// - Worktree vs. Local guard via `WorktreeApplyConfirm`.
public struct VerticalDiffView: View {
    @Environment(AppState.self) private var appState
    public let workItemId: String

    @State private var diffsResponse: StageDiffsResponse?
    @State private var selectedRound: Int? = nil // nil = cumulative
    @State private var selectedFilePath: String?
    @State private var isLoading: Bool = true
    @State private var showFilePicker: Bool = false
    @State private var isApplyingWorktree: Bool = false
    @State private var worktreeReceipt: WorktreeApplyReceipt?
    @AppStorage("armil.diff.wrapLines") private var wrapLines: Bool = false
    @State private var changesOnly: Bool = false
    @State private var selectedQuoteLine: DiffLine?

    public init(workItemId: String) {
        self.workItemId = workItemId
    }

    public var body: some View {
        ZStack {
            ArmilColors.canvas.ignoresSafeArea()

            if let session = appState.session(by: workItemId) {
                let rounds = diffsResponse?.rounds ?? []
                let files: [DiffFileEntry] = {
                    if let round = selectedRound, let matched = rounds.first(where: { $0.round == round }) {
                        return matched.files
                    }
                    return diffsResponse?.files ?? []
                }()
                let currentFile = files.first(where: { $0.path == selectedFilePath }) ?? files.first

                VStack(spacing: 0) {
                    if let offlineMsg = appState.offlineBannerMessage {
                        ArmilAlertBanner(message: offlineMsg, actionTitle: appState.t("重试", "Retry"), isStopTone: true) {
                            Task {
                                await appState.manualReconnect()
                                await loadDiffs()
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

                    // Optional Cumulative vs Per-Round Scope Switcher (`SPEC M-IOS-05`)
                    if !rounds.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: ArmilSpacing.xs) {
                                scopePill(
                                    title: appState.t("累计改动", "Cumulative"),
                                    isSelected: selectedRound == nil
                                ) {
                                    selectedRound = nil
                                    selectedFilePath = diffsResponse?.files.first?.path
                                }

                                ForEach(rounds) { entry in
                                    scopePill(
                                        title: entry.label ?? appState.t("第 \(entry.round) 轮", "Round \(entry.round)"),
                                        isSelected: selectedRound == entry.round
                                    ) {
                                        selectedRound = entry.round
                                        selectedFilePath = entry.files.first?.path
                                    }
                                }
                            }
                            .padding(.horizontal, ArmilSpacing.md)
                            .padding(.vertical, ArmilSpacing.xs)
                        }
                        .background(ArmilColors.canvas)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(ArmilColors.border).frame(height: 1)
                        }
                    }

                    // File Switcher Bar + Reading Options Strip (Wrap / Changes-Only)
                    if !files.isEmpty, let currentFile {
                        Button {
                            showFilePicker = true
                        } label: {
                            HStack(spacing: ArmilSpacing.xs) {
                                Text(currentFile.path)
                                    .font(ArmilTypography.code)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Text("+\(currentFile.insertions) -\(currentFile.deletions)")
                                    .font(ArmilTypography.code)
                                    .monospacedDigit()
                                    .foregroundStyle(ArmilColors.textSecondary)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(ArmilColors.textSecondary)
                            }
                            .padding(.horizontal, ArmilSpacing.md)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(ArmilColors.surface)
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(ArmilColors.border).frame(height: 1)
                            }
                        }
                        .buttonStyle(.plain)

                        // Display Controls Strip
                        HStack(spacing: ArmilSpacing.xs) {
                            scopePill(
                                title: wrapLines
                                    ? appState.t("已开启折行", "Wrap: On")
                                    : appState.t("自动折行", "Wrap Lines"),
                                isSelected: wrapLines
                            ) {
                                ArmilHaptics.selection()
                                wrapLines.toggle()
                            }

                            scopePill(
                                title: appState.t("仅看改动", "Changes Only"),
                                isSelected: changesOnly
                            ) {
                                ArmilHaptics.selection()
                                changesOnly.toggle()
                            }

                            Spacer()

                            if session.status != .accepted {
                                Text(appState.t("点行引用", "Tap line to quote"))
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, ArmilSpacing.md)
                        .padding(.vertical, 6)
                        .background(ArmilColors.canvas)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(ArmilColors.border).frame(height: 1)
                        }
                    }

                    // Unified Diff Hunks
                    if isLoading {
                        Spacer()
                        ProgressView(appState.t("正在加载改动…", "Loading diff…"))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                        Spacer()
                    } else if let currentFile {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: ArmilSpacing.md) {
                                if currentFile.hunks.isEmpty {
                                    Text(appState.t("该文件为二进制或无可展示的文本行改动。", "Binary file or no textual hunks to display."))
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                        .padding(ArmilSpacing.md)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(
                                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                .fill(ArmilColors.surface)
                                        )
                                } else {
                                    ForEach(currentFile.hunks) { hunk in
                                        hunkView(
                                            hunk,
                                            session: session,
                                            filePath: currentFile.path
                                        )
                                    }
                                }

                                // Worktree Apply to Local (strictly hidden on Local sessions)
                                WorktreeApplyConfirm(
                                    session: session,
                                    isDisabled: appState.isMutatingDisabled,
                                    isApplying: isApplyingWorktree,
                                    receipt: worktreeReceipt
                                ) {
                                    isApplyingWorktree = true
                                    Task {
                                        defer { isApplyingWorktree = false }
                                        worktreeReceipt = await appState.applyWorktree(session)
                                    }
                                }
                            }
                            .padding(ArmilSpacing.md)
                        }
                    } else {
                        Spacer()
                        Text(appState.t("当前会话暂无文件改动。", "No file changes in this session."))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                        Spacer()
                    }

                    // Selected Line Quote Bar (when user tapped a diff line)
                    if let quotedLine = selectedQuoteLine, let currentFile, session.status != .accepted {
                        let lineNum = quotedLine.newLineNumber ?? quotedLine.oldLineNumber
                        let baseName = (currentFile.path as NSString).lastPathComponent
                        let locLabel = lineNum.map { "\(baseName):\($0)" } ?? baseName

                        HStack(spacing: ArmilSpacing.xs) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(appState.t("已选中 \(locLabel)", "Selected \(locLabel)"))
                                    .font(ArmilTypography.code)
                                    .foregroundStyle(ArmilColors.accent)
                                    .lineLimit(1)
                                Text(quotedLine.content.trimmingCharacters(in: .whitespaces))
                                    .font(ArmilTypography.code)
                                    .foregroundStyle(ArmilColors.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button {
                                selectedQuoteLine = nil
                                appState.openFollowUpInChat(
                                    workItemId: session.workItemId,
                                    filePath: currentFile.path,
                                    lineNumber: lineNum,
                                    snippet: quotedLine.content
                                )
                            } label: {
                                Text(appState.t("引用追问", "Quote in Chat"))
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.onAccent)
                                    .padding(.horizontal, ArmilSpacing.sm)
                                    .frame(minHeight: 36)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .fill(ArmilColors.accent)
                                    )
                            }
                            .buttonStyle(.plain)

                            Button {
                                selectedQuoteLine = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(ArmilColors.textSecondary)
                                    .frame(width: 32, height: 32)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, ArmilSpacing.md)
                        .padding(.vertical, 8)
                        .background(ArmilColors.accentSoft)
                        .overlay(alignment: .top) {
                            Rectangle().fill(ArmilColors.accent.opacity(0.25)).frame(height: 1)
                        }
                    }

                    // Bottom Accept / Follow-up Rail or Exact Block Reason
                    footerAcceptArea(session: session, activeFilePath: currentFile?.path)
                }
                .sheet(isPresented: $showFilePicker) {
                    FilePickerSheet(
                        files: files,
                        selectedPath: currentFile?.path
                    ) { picked in
                        selectedFilePath = picked.path
                        selectedQuoteLine = nil
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(appState.t("改动", "Diff"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadDiffs()
        }
    }

    private func hunkView(_ hunk: DiffHunk, session: CockpitSession, filePath: String) -> some View {
        let visibleLines = changesOnly ? hunk.lines.filter { $0.kind != .context } : hunk.lines
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: ArmilSpacing.xs) {
                Text(hunk.header)
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .lineLimit(1)
                Spacer()
                if session.status != .accepted {
                    Button {
                        let firstChanged = hunk.lines.first(where: { $0.kind != .context }) ?? hunk.lines.first
                        let lineNum = firstChanged?.newLineNumber ?? firstChanged?.oldLineNumber
                        appState.openFollowUpInChat(
                            workItemId: session.workItemId,
                            filePath: filePath,
                            lineNumber: lineNum,
                            snippet: firstChanged?.content ?? hunk.header
                        )
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrowshape.turn.up.left")
                                .font(.system(size: 11, weight: .semibold))
                            Text(appState.t("引用", "Quote"))
                                .font(ArmilTypography.body)
                        }
                        .foregroundStyle(ArmilColors.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, ArmilSpacing.sm)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ArmilColors.surface)

            if visibleLines.isEmpty {
                Text(appState.t("该区块无增删改动行", "No added or removed lines in this hunk"))
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .padding(ArmilSpacing.sm)
            } else if wrapLines {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(visibleLines) { line in
                        diffLineRow(line, allowSelect: session.status != .accepted)
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(visibleLines) { line in
                            diffLineRow(line, allowSelect: session.status != .accepted)
                        }
                    }
                    .frame(minWidth: 320, alignment: .leading)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .strokeBorder(ArmilColors.border, lineWidth: 1)
        )
    }

    private func diffLineRow(_ line: DiffLine, allowSelect: Bool) -> some View {
        let isSelected = selectedQuoteLine?.id == line.id
        let marker: String
        let markerColor: Color
        let rowBg: Color

        switch line.kind {
        case .addition:
            marker = "+"
            markerColor = ArmilColors.accent
            rowBg = ArmilColors.accentSoft
        case .deletion:
            marker = "-"
            markerColor = ArmilColors.stop
            rowBg = ArmilColors.stopSoft.opacity(0.65)
        case .context:
            marker = " "
            markerColor = ArmilColors.textSecondary
            rowBg = ArmilColors.canvas
        }

        let lineNum = line.newLineNumber ?? line.oldLineNumber
        return HStack(alignment: .top, spacing: ArmilSpacing.xs) {
            Text(lineNum.map(String.init) ?? "")
                .font(ArmilTypography.code)
                .monospacedDigit()
                .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textSecondary)
                .frame(width: 34, alignment: .trailing)

            Text(marker)
                .font(ArmilTypography.code)
                .foregroundStyle(markerColor)

            if wrapLines {
                Text(line.content)
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(line.content)
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: ArmilSpacing.md)
            }
        }
        .padding(.horizontal, ArmilSpacing.xs)
        .padding(.vertical, 3)
        .background(isSelected ? ArmilColors.accentSoft : rowBg)
        .contentShape(Rectangle())
        .onTapGesture {
            guard allowSelect else { return }
            ArmilHaptics.selection()
            if selectedQuoteLine?.id == line.id {
                selectedQuoteLine = nil
            } else {
                selectedQuoteLine = line
            }
        }
    }

    private func footerAcceptArea(session: CockpitSession, activeFilePath: String?) -> some View {
        let gate = SessionPolicy.canAccept(session: session)
        return VStack(spacing: ArmilSpacing.xs) {
            Rectangle().fill(ArmilColors.border).frame(height: 1)

            Group {
                switch gate {
                case .allowed:
                    ConfirmRail(
                        leftLabel: appState.t("继续追问", "Follow up"),
                        rightLabel: appState.t("接受", "Accept"),
                        leftIsDestructive: false,
                        isDisabled: appState.isMutatingDisabled,
                        isBusy: appState.isSessionBusy(session.workItemId),
                        onRightConfirm: {
                            Task { _ = await appState.acceptSession(session) }
                        },
                        onLeftConfirm: {
                            if let path = activeFilePath {
                                appState.openFollowUpInChat(workItemId: session.workItemId, filePath: path)
                            } else {
                                appState.openChat(workItemId: session.workItemId)
                            }
                        }
                    )
                case .blocked(let reason):
                    HStack(spacing: ArmilSpacing.sm) {
                        Text(reason)
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                        Spacer()
                        if session.status != .accepted {
                            Button(appState.t("继续追问", "Follow up")) {
                                if let path = activeFilePath {
                                    appState.openFollowUpInChat(workItemId: session.workItemId, filePath: path)
                                } else {
                                    appState.openChat(workItemId: session.workItemId)
                                }
                            }
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.accent)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                        }
                    }
                    .padding(.horizontal, ArmilSpacing.sm)
                    .padding(.vertical, ArmilSpacing.xs)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                            .fill(ArmilColors.surface)
                    )
                }
            }
            .padding(.horizontal, ArmilSpacing.md)
            .padding(.top, ArmilSpacing.xs)
            .padding(.bottom, ArmilSpacing.bottomSafeClearance)
        }
        .background(ArmilColors.canvas)
    }

    private func scopePill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(ArmilTypography.bodyMedium)
                .monospacedDigit()
                .foregroundStyle(isSelected ? ArmilColors.onAccent : ArmilColors.textSecondary)
                .padding(.horizontal, ArmilSpacing.sm)
                .frame(minHeight: 34)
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

    private func loadDiffs() async {
        guard let session = appState.session(by: workItemId) else {
            isLoading = false
            return
        }
        isLoading = true
        defer { isLoading = false }
        if let response = await appState.fetchDiffs(session: session) {
            diffsResponse = response
            if selectedFilePath == nil {
                selectedFilePath = response.files.first?.path
            }
        }
    }
}
#endif

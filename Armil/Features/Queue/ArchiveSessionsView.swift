#if canImport(SwiftUI)
import SwiftUI

/// Dedicated Archive Module (`已归档对话`):
/// - Houses all accepted/archived and historical interrupted sessions kept out of the active sidebar & Queue.
/// - Supports search (title, callsign, project) and horizontal project filtering.
/// - Tapping any archived session opens its read-only conversation receipt (`LiveChatView`).
public struct ArchiveSessionsView: View {
    @Environment(AppState.self) private var appState
    public let onSelectSession: (CockpitSession) -> Void

    @State private var searchText: String = ""
    @State private var selectedProjectId: String? = nil

    public init(onSelectSession: @escaping (CockpitSession) -> Void) {
        self.onSelectSession = onSelectSession
    }

    public var body: some View {
        let allArchived = appState.archivedSessions
        let filtered = filteredSessions(from: allArchived)

        ZStack {
            ArmilColors.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                // Search Bar
                HStack(spacing: ArmilSpacing.xs) {
                    Reicon("magnifyingglass", color: ArmilColors.textSecondary)
                    TextField(appState.t("搜索归档标题、代号或项目…", "Search archived title, callsign, or project…"), text: $searchText)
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

                // Horizontal Project Filter Pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ArmilSpacing.xs) {
                        filterPill(
                            title: "\(appState.t("全部", "All")) \(allArchived.count)",
                            isSelected: selectedProjectId == nil
                        ) {
                            selectedProjectId = nil
                        }

                        ForEach(projectFilterGroups(from: allArchived), id: \.id) { group in
                            filterPill(
                                title: "\(group.name) \(group.count)",
                                isSelected: selectedProjectId == group.id
                            ) {
                                selectedProjectId = group.id
                            }
                        }
                    }
                    .padding(.horizontal, ArmilSpacing.md)
                    .padding(.vertical, ArmilSpacing.sm)
                }

                // Archived List
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                        if filtered.isEmpty {
                            Text(searchText.isEmpty
                                 ? appState.t("暂无归档对话", "No archived sessions")
                                 : appState.t("未找到匹配的归档对话", "No matching archived sessions"))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, ArmilSpacing.xl)
                        } else {
                            Text(appState.t("最近归档 · 只读历史回执", "Recent Archive · Read-Only Receipts"))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .padding(.horizontal, 4)
                                .padding(.bottom, 2)

                            ForEach(filtered) { session in
                                archivedRow(session)
                            }
                        }
                    }
                    .padding(.horizontal, ArmilSpacing.md)
                    .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                }
            }
        }
        .navigationTitle(appState.t("已归档 (\(allArchived.count))", "Archived (\(allArchived.count))"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private struct ProjectFilterGroup: Identifiable {
        let id: String
        let name: String
        let count: Int
    }

    private func projectFilterGroups(from sessions: [CockpitSession]) -> [ProjectFilterGroup] {
        var counts: [String: Int] = [:]
        var names: [String: String] = [:]
        for project in appState.snapshot.projects {
            names[project.id] = project.name
        }
        for s in sessions {
            let key = s.projectId.isEmpty ? "_other" : s.projectId
            counts[key, default: 0] += 1
            if names[key] == nil {
                names[key] = s.projectName.isEmpty ? appState.t("其他", "Other") : s.projectName
            }
        }

        var result: [ProjectFilterGroup] = []
        var seen: Set<String> = []
        for project in appState.snapshot.projects {
            if let count = counts[project.id], count > 0 {
                result.append(ProjectFilterGroup(id: project.id, name: project.name, count: count))
                seen.insert(project.id)
            }
        }
        for (key, count) in counts where !seen.contains(key) && count > 0 {
            result.append(ProjectFilterGroup(id: key, name: names[key] ?? appState.t("其他", "Other"), count: count))
        }
        return result
    }

    private func filteredSessions(from sessions: [CockpitSession]) -> [CockpitSession] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return sessions.filter { session in
            if let projectId = selectedProjectId {
                let key = session.projectId.isEmpty ? "_other" : session.projectId
                if key != projectId { return false }
            }
            if trimmed.isEmpty { return true }
            return session.title.lowercased().contains(trimmed)
                || session.callsign.lowercased().contains(trimmed)
                || session.projectName.lowercased().contains(trimmed)
                || session.model.lowercased().contains(trimmed)
        }
    }

    private func filterPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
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

    private func archivedRow(_ session: CockpitSession) -> some View {
        Button {
            onSelectSession(session)
        } label: {
            HStack(spacing: ArmilSpacing.sm) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: ArmilSpacing.xs) {
                        ArmilTag(session.callsign, tone: .neutral)
                        ArmilTag(
                            session.status == .interrupted
                                ? appState.t("已打断", "Interrupted")
                                : appState.t("已归档", "Archived"),
                            tone: .neutral
                        )
                        if !session.projectName.isEmpty {
                            Text(session.projectName)
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if let timeLabel = ArmilDateFormatting.shortLabel(from: session.updatedAt, language: appState.language) {
                            Text(timeLabel)
                                .font(ArmilTypography.code)
                                .monospacedDigit()
                                .foregroundStyle(ArmilColors.textSecondary)
                        }
                    }

                    Text(session.title)
                        .font(ArmilTypography.bodyLgMedium)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    let agentDesc = appState.agentDescriptor(for: session.agentId)
                    let parts = [
                        agentDesc?.preferredDisplayName ?? session.agentId,
                        session.model,
                        session.turns.isEmpty ? nil : appState.t("\(session.turns.count) 轮对话", "\(session.turns.count) turns"),
                        session.status == .accepted ? appState.t("只读", "Read-only") : nil,
                    ].compactMap { $0 }.filter { !$0.isEmpty }
                    if !parts.isEmpty {
                        HStack(spacing: 5) {
                            AgentBrandIconView(
                                agent: agentDesc,
                                fallbackAgentId: session.agentId,
                                size: 12,
                                color: ArmilColors.textSecondary
                            )
                            Text(parts.joined(separator: " · "))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }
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
}
#endif

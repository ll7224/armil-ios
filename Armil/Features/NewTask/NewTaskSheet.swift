#if canImport(SwiftUI)
import SwiftUI

/// New Task Dispatch Sheet (`docs/SPEC.md` M-IOS-06):
/// - Select local project + Agent + full model list for that Agent + Workspace (`Local` default vs. `Worktree`,
///   auto-locking non-Git projects to `Local`) + `auto` default permission mode + optional Goal toggle
///   -> `POST /api/v1/work-items` (`template: "session"`).
public struct NewTaskSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var selectedProjectId: String = ""
    @State private var selectedAgentId: String = ""
    @State private var selectedModelId: String = ""
    @State private var selectedEffort: String? = nil
    @State private var requestedWorkspaceMode: WorkspaceMode = .local
    @State private var permissionMode: PermissionMode = .auto
    @State private var enableGoal: Bool = false
    @State private var goalObjective: String = ""
    @State private var taskPrompt: String = ""
    @State private var isSubmitting: Bool = false

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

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
                    VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                        // 1. Project Picker
                        sectionLabel(appState.t("项目", "Project"))
                        if appState.snapshot.projects.isEmpty {
                            Text(appState.t("Mac Core 尚未配置本地项目。", "No local projects registered on Mac Core."))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                        } else {
                            VStack(spacing: ArmilSpacing.xs) {
                                ForEach(appState.snapshot.projects) { project in
                                    let isSelected = project.id == selectedProjectId
                                    Button {
                                        selectedProjectId = project.id
                                        if !project.isGitRepo {
                                            requestedWorkspaceMode = .local
                                        }
                                        let eligible = SessionPolicy.eligibleAgents(
                                            from: appState.snapshot.agents,
                                            forProjectId: project.id
                                        )
                                        if !eligible.contains(where: { $0.id == selectedAgentId }),
                                           let first = eligible.first {
                                            selectAgent(first)
                                        }
                                    } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(project.name)
                                                    .font(ArmilTypography.bodyLgMedium)
                                                    .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textPrimary)
                                                if !project.isGitRepo {
                                                    Text(appState.t("非 Git 仓库 · 仅支持本地模式", "Non-Git · Local only"))
                                                        .font(ArmilTypography.body)
                                                        .foregroundStyle(ArmilColors.textSecondary)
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
                                                .fill(isSelected ? ArmilColors.accentSoft : ArmilColors.surface)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                .strokeBorder(isSelected ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        // 2. Agent Picker
                        sectionLabel(appState.t("引擎（Agent）", "Agent"))
                        HStack(spacing: ArmilSpacing.xs) {
                            ForEach(availableAgents) { agent in
                                let isSelected = agent.id == selectedAgentId
                                Button {
                                    selectAgent(agent)
                                } label: {
                                    Text(agent.name)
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
                            }
                        }

                        // 3. Compact Model Selector + Quick Switch Strip -> Drill-Down Picker
                        if let agent = currentAgent {
                            ModelCompactSelectorSection(
                                sectionTitle: appState.t("模型", "Model"),
                                agentName: agent.name,
                                agentId: agent.id,
                                models: agent.models,
                                selectedModelId: selectedModelId,
                                pinnedModelIds: appState.pinnedModelIds(for: agent.id),
                                recentModelIds: appState.recentModelIds(for: agent.id),
                                isDisabled: appState.isMutatingDisabled,
                                onSelectModel: { model in
                                    selectedModelId = model.id
                                    selectedEffort = SessionPolicy.adaptEffortForModel(
                                        currentEffort: selectedEffort,
                                        targetModel: model
                                    )
                                    appState.recordRecentModel(model.id, for: agent.id)
                                },
                                onTogglePin: { modelId in
                                    appState.togglePinnedModel(modelId, for: agent.id)
                                }
                            )

                            if let activeModel = agent.models.first(where: { $0.id == selectedModelId }),
                               !activeModel.supportedEfforts.isEmpty {
                                VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                                    sectionLabel(appState.t("推理强度", "Effort"))
                                    HStack(spacing: ArmilSpacing.xs) {
                                        ForEach(activeModel.supportedEfforts, id: \.self) { effort in
                                            let isSelected = selectedEffort == effort
                                            Button {
                                                selectedEffort = effort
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
                                        }
                                    }
                                }
                            }
                        }

                        // 4. Workspace Mode (Local default vs Worktree; auto-locked for non-Git)
                        sectionLabel(appState.t("工作区模式", "Workspace"))
                        let selectedProject = appState.snapshot.projects.first(where: { $0.id == selectedProjectId })
                        let effectiveMode = SessionPolicy.effectiveWorkspaceMode(
                            requested: requestedWorkspaceMode,
                            project: selectedProject
                        )
                        HStack(spacing: ArmilSpacing.xs) {
                            ForEach(WorkspaceMode.allCases, id: \.self) { mode in
                                let isLockedOut = mode == .worktree && (selectedProject?.isGitRepo == false)
                                let isSelected = effectiveMode == mode
                                Button {
                                    guard !isLockedOut else { return }
                                    requestedWorkspaceMode = mode
                                } label: {
                                    Text(mode.displayTitle)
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
                                .disabled(isLockedOut)
                                .opacity(isLockedOut ? 0.4 : 1.0)
                            }
                        }

                        // 5. Permission Mode (`auto` default)
                        sectionLabel(appState.t("权限模式", "Permission Mode"))
                        HStack(spacing: ArmilSpacing.xs) {
                            ForEach(PermissionMode.allCases, id: \.self) { mode in
                                let isSelected = permissionMode == mode
                                Button {
                                    permissionMode = mode
                                } label: {
                                    Text(mode.shortTitle)
                                        .font(ArmilTypography.bodyMedium)
                                        .foregroundStyle(
                                            isSelected
                                                ? (mode == .bypassPermissions ? ArmilColors.onStop : ArmilColors.onAccent)
                                                : (mode == .bypassPermissions ? ArmilColors.stop : ArmilColors.textPrimary)
                                        )
                                        .frame(maxWidth: .infinity)
                                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                                        .background(
                                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                .fill(
                                                    isSelected
                                                        ? (mode == .bypassPermissions ? ArmilColors.stop : ArmilColors.accent)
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
                            }
                        }

                        // 6. Optional Goal Toggle
                        Toggle(isOn: $enableGoal) {
                            Text(appState.t("开启目标模式（Goal）", "Enable Goal Mode"))
                                .font(ArmilTypography.bodyLgMedium)
                                .foregroundStyle(ArmilColors.textPrimary)
                        }
                        .tint(ArmilColors.accent)
                        .padding(ArmilSpacing.sm)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.surface)
                        )

                        if enableGoal {
                            TextField(appState.t("目标终点（开启 Goal 时必填）…", "Goal objective (required when Goal Mode is on)…"), text: $goalObjective, axis: .vertical)
                                .font(ArmilTypography.body)
                                .lineLimit(2...4)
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

                        // 7. Task Prompt Body
                        sectionLabel(appState.t("任务描述", "Prompt"))
                        TextField(appState.t("描述希望 Agent 实现或排查的内容…", "Describe what the agent should build or investigate…"), text: $taskPrompt, axis: .vertical)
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
                    }
                    .padding(.horizontal, ArmilSpacing.md)
                    .padding(.top, ArmilSpacing.md)
                    .padding(.bottom, ArmilSpacing.lg)
                    }
                    .scrollDismissesKeyboard(.interactively)

                    // Pinned Bottom Primary Action Footer (always reachable without scrolling)
                    VStack(spacing: 0) {
                        Rectangle()
                            .fill(ArmilColors.border)
                            .frame(height: 1)

                        Button {
                            submitTask()
                        } label: {
                            HStack(spacing: ArmilSpacing.xs) {
                                if isSubmitting {
                                    ProgressView().tint(ArmilColors.onAccent)
                                }
                                Text(isSubmitting
                                     ? appState.t("正在创建会话…", "Starting Session…")
                                     : appState.t("创建会话", "Start Session"))
                                    .font(ArmilTypography.bodyLgMedium)
                            }
                            .foregroundStyle(ArmilColors.onAccent)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 52)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.accent)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!canSubmit)
                        .opacity(canSubmit ? 1.0 : 0.45)
                        .padding(.horizontal, ArmilSpacing.md)
                        .padding(.top, ArmilSpacing.sm)
                        .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                    }
                    .background(ArmilColors.canvas)
                }
            }
            .navigationTitle(appState.t("新建任务", "New Task"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("取消", "Cancel")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
            }
            .onAppear {
                bootstrapDefaults()
            }
        }
    }

    private var availableAgents: [AgentDescriptor] {
        if !appState.snapshot.agents.isEmpty {
            return SessionPolicy.eligibleAgents(
                from: appState.snapshot.agents,
                forProjectId: selectedProjectId
            )
        }
        return EngineKind.allCases.map {
            AgentDescriptor(id: $0.rawValue, name: $0.displayName)
        }
    }

    private var currentAgent: AgentDescriptor? {
        availableAgents.first(where: { $0.id == selectedAgentId })
    }

    private var canSubmit: Bool {
        guard !isSubmitting, !appState.isMutatingDisabled else { return false }
        guard !selectedProjectId.isEmpty, !selectedAgentId.isEmpty else { return false }
        guard !taskPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if enableGoal && goalObjective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        return true
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(ArmilTypography.bodyMedium)
            .foregroundStyle(ArmilColors.textSecondary)
    }

    private func bootstrapDefaults() {
        if selectedProjectId.isEmpty, let firstProject = appState.snapshot.projects.first {
            selectedProjectId = firstProject.id
        }
        if selectedAgentId.isEmpty, let firstAgent = availableAgents.first {
            selectAgent(firstAgent)
        }
    }

    private func selectAgent(_ agent: AgentDescriptor) {
        selectedAgentId = agent.id
        if let firstModel = agent.models.first {
            selectedModelId = firstModel.id
            selectedEffort = firstModel.defaultEffort ?? firstModel.supportedEfforts.first
        } else {
            selectedModelId = ""
            selectedEffort = nil
        }
    }

    private func submitTask() {
        let project = appState.snapshot.projects.first(where: { $0.id == selectedProjectId })
        let effectiveWorkspace = SessionPolicy.effectiveWorkspaceMode(
            requested: requestedWorkspaceMode,
            project: project
        )
        let goalPayload: GoalModeCreatePayload? = enableGoal
            ? GoalModeCreatePayload(
                enabled: true,
                objective: goalObjective.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            : nil

        let request = CreateWorkItemRequest(
            projectId: selectedProjectId,
            workspaceMode: effectiveWorkspace,
            developAgentId: selectedAgentId,
            model: selectedModelId,
            effort: selectedEffort,
            permissionMode: permissionMode,
            goalMode: goalPayload,
            body: taskPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        isSubmitting = true
        Task {
            defer { isSubmitting = false }
            if await appState.createNewTask(request) != nil {
                dismiss()
            }
        }
    }
}
#endif

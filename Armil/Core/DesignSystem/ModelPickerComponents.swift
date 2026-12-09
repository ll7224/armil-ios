#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Compact, progressive-disclosure Model selector section shared by `NewTaskSheet` & `ModelAgentSheet`:
/// - Displays 1 clean active model card (parsed name + context badge + provider subtitle + count + chevron)
///   that pushes natively to `ModelPickerView` inside the existing `NavigationStack`.
/// - Displays 1 compact horizontal quick-switch strip (CLI Default + Pinned + Recent + top routes)
///   so common switches take a single tap without ever dumping 15+ tall rows inline.
public struct ModelCompactSelectorSection: View {
    @Environment(\.armilLanguage) private var lang

    public let sectionTitle: String
    public let agentName: String
    public let agentId: String
    public let models: [ModelDescriptor]
    public let selectedModelId: String
    public let pinnedModelIds: [String]
    public let recentModelIds: [String]
    public let isDisabled: Bool
    public let onSelectModel: (ModelDescriptor) -> Void
    public let onTogglePin: (String) -> Void

    public init(
        sectionTitle: String,
        agentName: String,
        agentId: String,
        models: [ModelDescriptor],
        selectedModelId: String,
        pinnedModelIds: [String],
        recentModelIds: [String],
        isDisabled: Bool = false,
        onSelectModel: @escaping (ModelDescriptor) -> Void,
        onTogglePin: @escaping (String) -> Void
    ) {
        self.sectionTitle = sectionTitle
        self.agentName = agentName
        self.agentId = agentId
        self.models = models
        self.selectedModelId = selectedModelId
        self.pinnedModelIds = pinnedModelIds
        self.recentModelIds = recentModelIds
        self.isDisabled = isDisabled
        self.onSelectModel = onSelectModel
        self.onTogglePin = onTogglePin
    }

    public var body: some View {
        let selectedDescriptor = models.first(where: { $0.id == selectedModelId }) ?? models.first
        let parsedSelected = selectedDescriptor.map(ModelCatalogFormatter.parse)
        let quickItems = ModelCatalogFormatter.quickPickItems(
            from: models,
            selectedModelId: selectedModelId,
            pinnedIds: pinnedModelIds,
            recentIds: recentModelIds,
            limit: 5
        )
        let pinnedSet = Set(pinnedModelIds)

        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(sectionTitle)
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textSecondary)
                Spacer()
                if models.count > 1 {
                    Text(lang.t("共 \(models.count) 个可选", "\(models.count) available"))
                        .font(ArmilTypography.code)
                        .monospacedDigit()
                        .foregroundStyle(ArmilColors.textSecondary)
                }
            }

            if models.isEmpty {
                let fallbackLabel = selectedModelId.isEmpty
                    ? lang.t("跟随 CLI 默认", "Follow CLI Default")
                    : ModelCatalogFormatter.compactDisplayName(modelId: selectedModelId, agentModels: [])
                Text(fallbackLabel)
                    .font(ArmilTypography.bodyLgMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .padding(ArmilSpacing.sm)
                    .frame(maxWidth: .infinity, minHeight: ArmilSpacing.minTouchTarget, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                            .fill(ArmilColors.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                            .strokeBorder(ArmilColors.border, lineWidth: 1)
                    )
            } else {
                // 1. Primary Selected Model Row -> native push into full searchable/grouped ModelPickerView
                NavigationLink {
                    ModelPickerView(
                        agentName: agentName,
                        models: models,
                        selectedModelId: selectedModelId,
                        pinnedModelIds: pinnedModelIds,
                        recentModelIds: recentModelIds,
                        isDisabled: isDisabled,
                        onSelectModel: onSelectModel,
                        onTogglePin: onTogglePin
                    )
                } label: {
                    HStack(spacing: ArmilSpacing.sm) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(parsedSelected?.displayName ?? selectedModelId)
                                    .font(ArmilTypography.bodyLgMedium)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                    .lineLimit(1)

                                if let ctx = parsedSelected?.contextBadge {
                                    contextBadgePill(ctx)
                                }
                            }

                            if let subtitle = activeSubtitle(for: parsedSelected) {
                                Text(subtitle)
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }

                        Spacer(minLength: ArmilSpacing.xs)

                        HStack(spacing: 6) {
                            if models.count > 1 {
                                Text(lang.t("更换", "Change"))
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.accent)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(ArmilColors.textSecondary)
                        }
                    }
                    .padding(.horizontal, ArmilSpacing.sm)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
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
                .disabled(isDisabled)

                // 2. One-Tap Quick-Switch Strip (Default + Active + Pinned + Recent)
                if quickItems.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: ArmilSpacing.xs) {
                            ForEach(quickItems) { item in
                                let isSelected = item.id == selectedModelId
                                let isPinned = pinnedSet.contains(item.id)
                                Button {
                                    guard !isSelected else { return }
                                    triggerSelectionHaptic()
                                    onSelectModel(item.model)
                                } label: {
                                    HStack(spacing: 5) {
                                        if isPinned && !item.isDefault {
                                            Image(systemName: "star.fill")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textSecondary)
                                        }
                                        Text(shortQuickChipLabel(for: item))
                                            .font(ArmilTypography.bodyMedium)
                                            .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textPrimary)
                                            .lineLimit(1)
                                        if let ctx = item.contextBadge, !item.isDefault {
                                            Text(ctx)
                                                .font(ArmilTypography.code)
                                                .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textSecondary)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 36)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .fill(isSelected ? ArmilColors.accentSoft : ArmilColors.surface)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .strokeBorder(isSelected ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(isDisabled)
                            }

                            if models.count > quickItems.count {
                                NavigationLink {
                                    ModelPickerView(
                                        agentName: agentName,
                                        models: models,
                                        selectedModelId: selectedModelId,
                                        pinnedModelIds: pinnedModelIds,
                                        recentModelIds: recentModelIds,
                                        isDisabled: isDisabled,
                                        onSelectModel: onSelectModel,
                                        onTogglePin: onTogglePin
                                    )
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(lang.t("全部 \(models.count)", "All \(models.count)"))
                                            .font(ArmilTypography.bodyMedium)
                                            .monospacedDigit()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .foregroundStyle(ArmilColors.textSecondary)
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
                                .buttonStyle(.plain)
                                .disabled(isDisabled)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func activeSubtitle(for parsed: ParsedModelDisplay?) -> String? {
        guard let parsed else { return nil }
        var parts: [String] = []
        if parsed.isDefault {
            if let detail = parsed.defaultDetail, !detail.isEmpty {
                parts.append(lang.t("当前 \(detail)", "Current: \(detail)"))
            } else {
                parts.append(lang.t("使用本机 CLI 默认配置", "Uses local CLI default"))
            }
        } else if let provider = parsed.providerLabel, !provider.isEmpty {
            parts.append(provider)
        }
        if !parsed.model.supportedEfforts.isEmpty {
            let count = parsed.model.supportedEfforts.count
            parts.append(lang.t("\(count) 档推理强度", "\(count) effort levels"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func shortQuickChipLabel(for item: ParsedModelDisplay) -> String {
        if item.isDefault {
            return lang.t("CLI 默认", "CLI Default")
        }
        return item.displayName
    }

    private func contextBadgePill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(ArmilColors.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(ArmilColors.surfaceHover)
            )
    }

    private func triggerSelectionHaptic() {
        #if canImport(UIKit)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }
}

/// Dedicated full-height, searchable, provider-grouped Model Picker pushed inside a sheet's `NavigationStack`.
/// - Cleans ugly URLs & raw parenthetical IDs into crisp Swiss-editorial rows.
/// - Supports instant search (name / route / context / raw ID), provider filter pills, and star pinning.
public struct ModelPickerView: View {
    @Environment(\.armilLanguage) private var lang
    @Environment(\.dismiss) private var dismiss

    public let agentName: String
    public let models: [ModelDescriptor]
    public let selectedModelId: String
    public let pinnedModelIds: [String]
    public let recentModelIds: [String]
    public let isDisabled: Bool
    public let onSelectModel: (ModelDescriptor) -> Void
    public let onTogglePin: (String) -> Void

    @State private var searchText: String = ""
    @State private var selectedGroupKey: String? = nil

    public init(
        agentName: String,
        models: [ModelDescriptor],
        selectedModelId: String,
        pinnedModelIds: [String],
        recentModelIds: [String],
        isDisabled: Bool = false,
        onSelectModel: @escaping (ModelDescriptor) -> Void,
        onTogglePin: @escaping (String) -> Void
    ) {
        self.agentName = agentName
        self.models = models
        self.selectedModelId = selectedModelId
        self.pinnedModelIds = pinnedModelIds
        self.recentModelIds = recentModelIds
        self.isDisabled = isDisabled
        self.onSelectModel = onSelectModel
        self.onTogglePin = onTogglePin
    }

    public var body: some View {
        let allGroups = ModelCatalogFormatter.grouped(models, language: lang)
        let providerFilterGroups = allGroups.filter { $0.id != "__default" }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pinnedSet = Set(pinnedModelIds)
        let allParsed = models.map(ModelCatalogFormatter.parse)

        let pinnedItems: [ParsedModelDisplay] = {
            guard query.isEmpty, selectedGroupKey == nil else { return [] }
            let byId = Dictionary(uniqueKeysWithValues: allParsed.map { ($0.id, $0) })
            return pinnedModelIds.compactMap { byId[$0] }.filter { !$0.isDefault }
        }()

        let visibleGroups: [ModelDisplayGroup] = allGroups.compactMap { group in
            if query.isEmpty, let filter = selectedGroupKey, group.id != filter {
                return nil
            }
            let items = query.isEmpty
                ? group.items
                : group.items.filter { $0.searchableText.contains(query) }
            guard !items.isEmpty else { return nil }
            return ModelDisplayGroup(id: group.id, title: group.title, items: items)
        }

        ZStack {
            ArmilColors.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                // 1. Search Bar
                HStack(spacing: ArmilSpacing.xs) {
                    Reicon("magnifyingglass", color: ArmilColors.textSecondary)
                    TextField(
                        lang.t("搜索模型名、渠道或 ID…", "Search model, provider, or ID…"),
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

                // 2. Horizontal Provider / Route Filter Pills (when >= 2 routes exist)
                if query.isEmpty && providerFilterGroups.count >= 2 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: ArmilSpacing.xs) {
                            filterPill(
                                title: "\(lang.t("全部", "All")) \(models.count)",
                                isSelected: selectedGroupKey == nil
                            ) {
                                selectedGroupKey = nil
                            }

                            ForEach(providerFilterGroups) { group in
                                filterPill(
                                    title: "\(group.title) \(group.items.count)",
                                    isSelected: selectedGroupKey == group.id
                                ) {
                                    selectedGroupKey = (selectedGroupKey == group.id) ? nil : group.id
                                }
                            }
                        }
                        .padding(.horizontal, ArmilSpacing.md)
                        .padding(.vertical, ArmilSpacing.xs)
                    }
                } else {
                    Spacer().frame(height: ArmilSpacing.xs)
                }

                // 3. Grouped Flat Model List
                ScrollView {
                    VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                        if !pinnedItems.isEmpty {
                            modelSection(
                                title: lang.t("常用收藏", "Pinned"),
                                count: pinnedItems.count,
                                items: pinnedItems,
                                showProviderInRow: true,
                                pinnedSet: pinnedSet
                            )
                        }

                        if visibleGroups.isEmpty {
                            VStack(spacing: ArmilSpacing.sm) {
                                Text(lang.t("未找到匹配「\(searchText)」的模型", "No models matching \"\(searchText)\""))
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textSecondary)
                                Button(lang.t("清空搜索", "Clear Search")) {
                                    searchText = ""
                                    selectedGroupKey = nil
                                }
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.accent)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, ArmilSpacing.xl)
                        } else {
                            ForEach(visibleGroups) { group in
                                modelSection(
                                    title: group.title,
                                    count: group.items.count,
                                    items: group.items,
                                    showProviderInRow: !query.isEmpty,
                                    pinnedSet: pinnedSet
                                )
                            }
                        }
                    }
                    .padding(.horizontal, ArmilSpacing.md)
                    .padding(.top, ArmilSpacing.xs)
                    .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .navigationTitle(lang.t("选择模型 · \(agentName)", "Models · \(agentName)"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func modelSection(
        title: String,
        count: Int,
        items: [ParsedModelDisplay],
        showProviderInRow: Bool,
        pinnedSet: Set<String>
    ) -> some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text("\(count)")
                    .font(ArmilTypography.code)
                    .monospacedDigit()
                    .foregroundStyle(ArmilColors.textSecondary)
            }
            .padding(.horizontal, 4)

            // Single flat grouped surface with clean 1pt internal dividers (no nested cards!)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                    if idx > 0 {
                        Rectangle()
                            .fill(ArmilColors.border)
                            .frame(height: 1)
                            .padding(.leading, ArmilSpacing.sm)
                    }
                    modelRow(
                        item: item,
                        showProviderInRow: showProviderInRow,
                        isSelected: item.id == selectedModelId,
                        isPinned: pinnedSet.contains(item.id)
                    )
                }
            }
            .background(ArmilColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .strokeBorder(ArmilColors.border, lineWidth: 1)
            )
        }
    }

    private func modelRow(
        item: ParsedModelDisplay,
        showProviderInRow: Bool,
        isSelected: Bool,
        isPinned: Bool
    ) -> some View {
        HStack(spacing: ArmilSpacing.xs) {
            Button {
                #if canImport(UIKit)
                UISelectionFeedbackGenerator().selectionChanged()
                #endif
                onSelectModel(item.model)
                dismiss()
            } label: {
                HStack(spacing: ArmilSpacing.xs) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.displayName)
                                .font(ArmilTypography.bodyLgMedium)
                                .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textPrimary)
                                .lineLimit(1)

                            if let ctx = item.contextBadge {
                                Text(ctx)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textSecondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(isSelected ? ArmilColors.accent.opacity(0.14) : ArmilColors.surfaceHover)
                                    )
                            }
                        }

                        if let subtitle = rowSubtitle(item: item, showProvider: showProviderInRow) {
                            Text(subtitle)
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 4)

                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(ArmilColors.accent)
                            .frame(width: 24)
                    }
                }
                .padding(.leading, ArmilSpacing.sm)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isDisabled)

            if !item.isDefault {
                Button {
                    #if canImport(UIKit)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                    onTogglePin(item.id)
                } label: {
                    Image(systemName: isPinned ? "star.fill" : "star")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isPinned ? ArmilColors.accent : ArmilColors.textSecondary.opacity(0.55))
                        .frame(width: ArmilSpacing.minTouchTarget, height: ArmilSpacing.minTouchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPinned ? lang.t("取消收藏", "Unpin model") : lang.t("收藏模型", "Pin model"))
            } else {
                Spacer().frame(width: ArmilSpacing.sm)
            }
        }
        .background(isSelected ? ArmilColors.accentSoft : Color.clear)
    }

    private func rowSubtitle(item: ParsedModelDisplay, showProvider: Bool) -> String? {
        var parts: [String] = []
        if item.isDefault {
            if let detail = item.defaultDetail, !detail.isEmpty {
                parts.append(lang.t("当前 \(detail)", "Current: \(detail)"))
            }
        } else if showProvider, let provider = item.providerLabel, !provider.isEmpty {
            parts.append(provider)
        }
        if !item.model.supportedEfforts.isEmpty {
            parts.append(item.model.supportedEfforts.joined(separator: " / "))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
}
#endif

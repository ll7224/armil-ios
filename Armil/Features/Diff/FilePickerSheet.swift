#if canImport(SwiftUI)
import SwiftUI

/// File switcher sheet for `VerticalDiffView` (`docs/SPEC.md` M-IOS-05).
public struct FilePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.armilLanguage) private var lang

    public let files: [DiffFileEntry]
    public let selectedPath: String?
    public let onSelect: (DiffFileEntry) -> Void

    public init(
        files: [DiffFileEntry],
        selectedPath: String?,
        onSelect: @escaping (DiffFileEntry) -> Void
    ) {
        self.files = files
        self.selectedPath = selectedPath
        self.onSelect = onSelect
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: ArmilSpacing.xs) {
                        ForEach(files) { file in
                            let isSelected = file.path == selectedPath
                            Button {
                                onSelect(file)
                                dismiss()
                            } label: {
                                HStack(spacing: ArmilSpacing.sm) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(file.path)
                                            .font(ArmilTypography.code)
                                            .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textPrimary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)

                                        HStack(spacing: ArmilSpacing.xs) {
                                            Text(file.status)
                                                .font(ArmilTypography.body)
                                                .foregroundStyle(ArmilColors.textSecondary)
                                            Text("+\(file.insertions)  -\(file.deletions)")
                                                .font(ArmilTypography.code)
                                                .monospacedDigit()
                                                .foregroundStyle(ArmilColors.textSecondary)
                                        }
                                    }
                                    Spacer()
                                    if isSelected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 14, weight: .semibold))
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
                    .padding(.horizontal, ArmilSpacing.md)
                    .padding(.top, ArmilSpacing.sm)
                    .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                }
            }
            .navigationTitle(lang.t("改动文件（\(files.count)）", "Changed Files (\(files.count))"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang.t("关闭", "Close")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
            }
        }
    }
}
#endif

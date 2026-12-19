#if canImport(SwiftUI)
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// Bottom Chat Composer Bar (`docs/SPEC.md` M-IOS-03 & `DESIGN.md` §3):
/// - Permanently separated from Interrupt: Send NEVER shares its slot with Interrupt.
/// - Supports photo/screenshot picker (`PhotosPicker`), file importer (`POST /api/v1/attachments`),
///   `/` slash command drawer, customizable quick-reply drawer, and native voice-to-text.
/// - Accepted sessions lock the composer into a clean read-only receipt bar.
/// - Reserves `36pt` bottom clearance above the Home Indicator.
public struct ComposerBar: View {
    @Environment(\.armilLanguage) private var lang
    public let isAccepted: Bool
    public let isDisabled: Bool
    public let isSending: Bool
    public let slashCommands: [SlashCommandDescriptor]
    public let isLoadingSlashCommands: Bool
    public let isUsingFallbackSlashCommands: Bool
    public let slashCatalogError: String?
    public let quickReplies: [QuickReplyItem]
    public let hostBucketKey: String
    public let isUploadContextValid: () -> Bool
    @Binding public var text: String
    @Binding public var uploadedAttachments: [AttachmentUploadResponse]
    public let onOpenSlashPicker: () -> Void
    public let onRetrySlashCatalog: () -> Void
    public let onUploadFile: (String, Data, String?) async -> AttachmentUploadResponse?
    public let onAddQuickReply: (String, String) -> Void
    public let onRemoveQuickReply: (String) -> Void
    public let onSendMessage: (String, [String]) -> Void
    public let onInvokeSlash: (String, String?) -> Void

    @State private var showSlashPicker = false
    @State private var showQuickReplies = false
    @State private var showQuickReplyManager = false
    @State private var showFileImporter = false
    @State private var showPhotoPicker = false
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    #if canImport(UIKit)
    @State private var localThumbnails: [String: UIImage] = [:]
    #endif
    @State private var isUploading = false
    @State private var uploadError: String?
    @State private var uploadTask: Task<Void, Never>?
    @FocusState private var isComposerFocused: Bool
    #if os(iOS)
    @State private var speechController = SpeechInputController()
    #endif

    public init(
        isAccepted: Bool,
        isDisabled: Bool,
        isSending: Bool = false,
        slashCommands: [SlashCommandDescriptor],
        isLoadingSlashCommands: Bool = false,
        isUsingFallbackSlashCommands: Bool = false,
        slashCatalogError: String? = nil,
        quickReplies: [QuickReplyItem] = [],
        hostBucketKey: String = "default",
        isUploadContextValid: @escaping () -> Bool = { true },
        text: Binding<String>,
        uploadedAttachments: Binding<[AttachmentUploadResponse]>,
        onOpenSlashPicker: @escaping () -> Void = {},
        onRetrySlashCatalog: @escaping () -> Void = {},
        onUploadFile: @escaping (String, Data, String?) async -> AttachmentUploadResponse?,
        onAddQuickReply: @escaping (String, String) -> Void = { _, _ in },
        onRemoveQuickReply: @escaping (String) -> Void = { _ in },
        onSendMessage: @escaping (String, [String]) -> Void,
        onInvokeSlash: @escaping (String, String?) -> Void
    ) {
        self.isAccepted = isAccepted
        self.isDisabled = isDisabled
        self.isSending = isSending
        self.slashCommands = slashCommands
        self.isLoadingSlashCommands = isLoadingSlashCommands
        self.isUsingFallbackSlashCommands = isUsingFallbackSlashCommands
        self.slashCatalogError = slashCatalogError
        self.quickReplies = quickReplies
        self.hostBucketKey = hostBucketKey
        self.isUploadContextValid = isUploadContextValid
        self._text = text
        self._uploadedAttachments = uploadedAttachments
        self.onOpenSlashPicker = onOpenSlashPicker
        self.onRetrySlashCatalog = onRetrySlashCatalog
        self.onUploadFile = onUploadFile
        self.onAddQuickReply = onAddQuickReply
        self.onRemoveQuickReply = onRemoveQuickReply
        self.onSendMessage = onSendMessage
        self.onInvokeSlash = onInvokeSlash
    }

    public var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(ArmilColors.border)
                .frame(height: 1)

            if isAccepted {
                acceptedReadOnlyBar
            } else {
                activeComposer
            }
        }
        .background(ArmilColors.canvas)
        .onChange(of: uploadedAttachments.isEmpty) { _, isEmpty in
            #if canImport(UIKit)
            if isEmpty && !localThumbnails.isEmpty {
                localThumbnails.removeAll()
            }
            #endif
        }
        .onChange(of: hostBucketKey) { _, _ in
            uploadTask?.cancel()
            uploadTask = nil
            #if canImport(UIKit)
            localThumbnails.removeAll()
            #endif
        }
        .onDisappear {
            uploadTask?.cancel()
            uploadTask = nil
            #if os(iOS)
            if speechController.isRecording {
                speechController.cancel()
            }
            #endif
        }
        .sheet(isPresented: $showQuickReplyManager) {
            QuickReplyManagerSheet(
                items: quickReplies,
                onAdd: onAddQuickReply,
                onRemove: onRemoveQuickReply
            )
        }
    }

    private var acceptedReadOnlyBar: some View {
        HStack(spacing: ArmilSpacing.xs) {
            Reicon("checkmark.seal", color: ArmilColors.textSecondary)
            Text(lang.t("会话已验收 · 只读历史回执", "Session accepted · Read-only receipt"))
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)
            Spacer()
        }
        .padding(.horizontal, ArmilSpacing.md)
        .padding(.top, ArmilSpacing.sm)
        .padding(.bottom, ArmilSpacing.bottomSafeClearance)
    }

    private var isSlashDrawerVisible: Bool {
        showSlashPicker || (text.hasPrefix("/") && !text.contains(" "))
    }

    private var activeComposer: some View {
        VStack(spacing: ArmilSpacing.xs) {
            // 1. Live Voice Recording / Speech Error Banner
            #if os(iOS)
            if speechController.isRecording || speechController.errorMessage != nil {
                voiceTranscriptionBanner
            }
            #endif

            // 2. Upload error feedback
            if let uploadError {
                HStack(spacing: ArmilSpacing.xs) {
                    Text(uploadError)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.stop)
                        .lineLimit(2)
                    Spacer()
                    Button(lang.t("关闭", "Dismiss")) {
                        self.uploadError = nil
                    }
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.stop)
                }
                .padding(.horizontal, ArmilSpacing.sm)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.stopSoft)
                )
                .padding(.horizontal, ArmilSpacing.sm)
                .padding(.top, ArmilSpacing.xs)
            }

            // 3. Vertical Slash Command Drawer
            if isSlashDrawerVisible {
                slashPickerDrawer
            }

            // 4. Collapsible Quick-Reply Drawer
            if showQuickReplies && !isSlashDrawerVisible {
                quickReplyDrawer
            }

            // 5. Attached Files & Image Thumbnails Strip
            if !uploadedAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ArmilSpacing.xs) {
                        ForEach(uploadedAttachments, id: \.id) { file in
                            attachmentChip(file)
                        }
                    }
                    .padding(.horizontal, ArmilSpacing.sm)
                    .padding(.top, 4)
                }
            }

            // 6. Clean Mobile Utility Strip (Photo/File, Slash, Quick Replies, Voice)
            composerUtilityStrip

            // 7. Full-Width Multi-Line Input + Permanently Dedicated Send Button
            HStack(alignment: .bottom, spacing: ArmilSpacing.xs) {
                TextField(
                    lang.t("继续对话，或输入 / 命令…", "Message agent, or type / for commands…"),
                    text: $text,
                    axis: .vertical
                )
                .font(ArmilTypography.bodyLg)
                .lineLimit(1...5)
                .focused($isComposerFocused)
                .padding(.horizontal, ArmilSpacing.sm)
                .padding(.vertical, 10)
                .frame(minHeight: ArmilSpacing.minTouchTarget)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .strokeBorder(
                            isComposerFocused ? ArmilColors.accent.opacity(0.55) : ArmilColors.border,
                            lineWidth: 1
                        )
                        .animation(.easeOut(duration: 0.14), value: isComposerFocused)
                )
                .disabled(isDisabled || isSending)

                // Dedicated Send button (NEVER shares its slot with Interrupt)
                Button {
                    ArmilHaptics.tap()
                    submitComposer()
                } label: {
                    Group {
                        if isSending {
                            ProgressView()
                                .tint(ArmilColors.onAccent)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(canSend ? ArmilColors.onAccent : ArmilColors.textSecondary)
                        }
                    }
                    .frame(width: ArmilSpacing.minTouchTarget, height: ArmilSpacing.minTouchTarget)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                            .fill(canSend || isSending ? ArmilColors.accent : ArmilColors.surfaceHover)
                    )
                    .animation(.easeOut(duration: 0.14), value: canSend)
                }
                .buttonStyle(.armilPress)
                .disabled(!canSend)
                .accessibilityLabel(lang.t("发送", "Send"))
            }
            .padding(.horizontal, ArmilSpacing.sm)
            .padding(.bottom, ArmilSpacing.bottomSafeClearance)
        }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $selectedPhotoItems,
            maxSelectionCount: 4,
            matching: .images
        )
        .onChange(of: selectedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let picked = newItems
            selectedPhotoItems = []
            uploadTask?.cancel()
            uploadTask = Task { await handlePickedPhotos(picked) }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.data, .text, .image, .pdf],
            allowsMultipleSelection: true
        ) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            uploadTask?.cancel()
            uploadTask = Task { await handlePickedFiles(Array(urls.prefix(4))) }
        }
    }

    // MARK: - Utility Strip

    private var composerUtilityStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: ArmilSpacing.xs) {
                // Attach Menu: Photo/Screenshot or File
                Menu {
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label(
                            lang.t("相册 / 截图", "Photos & Screenshots"),
                            systemImage: "photo.on.rectangle.angled"
                        )
                    }

                    Button {
                        showFileImporter = true
                    } label: {
                        Label(
                            lang.t("选择文件", "Choose Files"),
                            systemImage: "doc"
                        )
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isUploading {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "paperclip")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        Text(lang.t("附件", "Attach"))
                            .font(ArmilTypography.bodyMedium)
                    }
                    .foregroundStyle(ArmilColors.textPrimary)
                    .padding(.horizontal, ArmilSpacing.sm)
                    .frame(minHeight: 36)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                            .fill(ArmilColors.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                            .strokeBorder(ArmilColors.border, lineWidth: 1)
                    )
                }
                .disabled(isDisabled || isUploading || isSending)

                // Slash Commands Toggle
                utilityPill(
                    icon: nil,
                    prefixGlyph: "/",
                    title: lang.t("命令", "Slash"),
                    isActive: isSlashDrawerVisible,
                    isStopTone: false
                ) {
                    let next = !isSlashDrawerVisible
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showSlashPicker = next
                        if next { showQuickReplies = false }
                        if !next && text == "/" {
                            text = ""
                        }
                    }
                    if next {
                        onOpenSlashPicker()
                    }
                }
                .disabled(isDisabled || isSending)

                // Quick Replies Toggle
                utilityPill(
                    icon: "bolt",
                    prefixGlyph: nil,
                    title: lang.t("快捷回复", "Quick"),
                    isActive: showQuickReplies,
                    isStopTone: false
                ) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showQuickReplies.toggle()
                        if showQuickReplies {
                            showSlashPicker = false
                        }
                    }
                }
                .disabled(isDisabled || isSending)

                // Native Voice-to-Text Toggle
                #if os(iOS)
                utilityPill(
                    icon: speechController.isRecording ? "waveform" : "mic",
                    prefixGlyph: nil,
                    title: speechController.isRecording
                        ? lang.t("停止录音", "Stop")
                        : lang.t("语音", "Voice"),
                    isActive: speechController.isRecording,
                    isStopTone: speechController.isRecording
                ) {
                    Task {
                        if let spoken = await speechController.toggle(language: lang), !spoken.isEmpty {
                            appendSpokenText(spoken)
                        }
                    }
                }
                .disabled(isDisabled || isSending)
                #endif
            }
            .padding(.horizontal, ArmilSpacing.sm)
            .padding(.top, 6)
        }
    }

    private func utilityPill(
        icon: String?,
        prefixGlyph: String?,
        title: String,
        isActive: Bool,
        isStopTone: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let fg: Color = isStopTone
            ? ArmilColors.stop
            : (isActive ? ArmilColors.accent : ArmilColors.textSecondary)
        let bg: Color = isStopTone
            ? ArmilColors.stopSoft
            : (isActive ? ArmilColors.accentSoft : ArmilColors.surface)
        let border: Color = isStopTone
            ? ArmilColors.stop.opacity(0.35)
            : (isActive ? ArmilColors.accent.opacity(0.3) : ArmilColors.border)

        return Button {
            ArmilHaptics.selection()
            action()
        } label: {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                } else if let prefixGlyph {
                    Text(prefixGlyph)
                        .font(ArmilTypography.code)
                }
                Text(title)
                    .font(ArmilTypography.bodyMedium)
            }
            .foregroundStyle(fg)
            .padding(.horizontal, ArmilSpacing.sm)
            .frame(minHeight: 36)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                    .fill(bg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            )
        }
        .buttonStyle(.armilPress)
    }

    // MARK: - Voice Transcription Banner

    #if os(iOS)
    private var voiceTranscriptionBanner: some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            HStack(spacing: ArmilSpacing.xs) {
                if speechController.isRecording {
                    Circle()
                        .fill(ArmilColors.stop)
                        .frame(width: 8, height: 8)
                    Text(lang.t("正在听写（说完点填入检查再发送）", "Listening (tap Insert to review before sending)"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.stop)
                } else {
                    Text(lang.t("语音输入不可用", "Voice Input Unavailable"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.stop)
                }
                Spacer()
                Button(lang.t("取消", "Cancel")) {
                    speechController.cancel()
                }
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.textSecondary)

                if speechController.isRecording {
                    Button(lang.t("填入", "Insert")) {
                        let spoken = speechController.stopAndFinalize()
                        if !spoken.isEmpty {
                            appendSpokenText(spoken)
                        }
                    }
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.accent)
                }
            }

            if let err = speechController.errorMessage {
                Text(err)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.stop)
            } else {
                Text(
                    speechController.transcript.isEmpty
                        ? lang.t("请开始说话…", "Speak now…")
                        : speechController.transcript
                )
                .font(ArmilTypography.bodyLg)
                .foregroundStyle(speechController.transcript.isEmpty ? ArmilColors.textSecondary : ArmilColors.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(ArmilSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .strokeBorder(ArmilColors.stop.opacity(0.35), lineWidth: 1)
        )
        .padding(.horizontal, ArmilSpacing.sm)
        .padding(.top, ArmilSpacing.xs)
    }
    #endif

    // MARK: - Attachment Chip

    private func attachmentChip(_ file: AttachmentUploadResponse) -> some View {
        HStack(spacing: 6) {
            #if canImport(UIKit)
            if let uiImage = localThumbnails[file.id] {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: file.isImage ? "photo" : "doc")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ArmilColors.textSecondary)
            }
            #else
            Image(systemName: file.isImage ? "photo" : "doc")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(ArmilColors.textSecondary)
            #endif

            Text(file.name)
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: 140, alignment: .leading)

            Button {
                ArmilHaptics.tap()
                uploadedAttachments.removeAll(where: { $0.id == file.id })
                #if canImport(UIKit)
                localThumbnails.removeValue(forKey: file.id)
                #endif
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ArmilColors.textSecondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                .strokeBorder(ArmilColors.border, lineWidth: 1)
        )
    }

    // MARK: - Quick Reply Drawer

    private var quickReplyDrawer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: ArmilSpacing.xs) {
                Text(lang.t("快捷回复（点击填入）", "Quick Replies (Tap to Insert)"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                Spacer()
                Button(lang.t("自定义", "Manage")) {
                    showQuickReplyManager = true
                }
                .font(ArmilTypography.bodyMedium)
                .foregroundStyle(ArmilColors.accent)
                .buttonStyle(.plain)

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showQuickReplies = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ArmilColors.textSecondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, ArmilSpacing.sm)
            .padding(.vertical, 8)
            .background(ArmilColors.surfaceHover)

            Rectangle()
                .fill(ArmilColors.border)
                .frame(height: 1)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ArmilSpacing.xs) {
                    ForEach(quickReplies) { item in
                        Button {
                            text = ChatDraftStore.mergedDraft(existing: text, prefill: item.prompt)
                            showQuickReplies = false
                            isComposerFocused = true
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                    .lineLimit(1)
                                Text(item.prompt)
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textSecondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, ArmilSpacing.sm)
                            .padding(.vertical, 8)
                            .frame(maxWidth: 220, alignment: .leading)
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
                    }
                }
                .padding(ArmilSpacing.sm)
            }
        }
        .background(ArmilColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .strokeBorder(ArmilColors.border, lineWidth: 1)
        )
        .padding(.horizontal, ArmilSpacing.sm)
        .padding(.top, ArmilSpacing.xs)
    }

    // MARK: - Slash Picker Drawer

    private var canSend: Bool {
        !isDisabled && !isSending && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !uploadedAttachments.isEmpty)
    }

    private var currentSlashQuery: String {
        guard text.hasPrefix("/") else { return "" }
        return String(text.dropFirst())
            .lowercased()
            .split(separator: " ")
            .first
            .map(String.init) ?? ""
    }

    private var filteredSlashCommands: [SlashCommandDescriptor] {
        let query = currentSlashQuery
        if query.isEmpty { return slashCommands }
        return slashCommands.filter {
            $0.name.lowercased().contains(query) || $0.description.lowercased().contains(query)
        }
    }

    private var slashPickerDrawer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: ArmilSpacing.xs) {
                Text(isUsingFallbackSlashCommands
                     ? lang.t("常用斜杠命令", "Common Slash Commands")
                     : lang.t("斜杠命令", "Slash Commands"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textPrimary)

                if !filteredSlashCommands.isEmpty {
                    Text("\(filteredSlashCommands.count)")
                        .font(ArmilTypography.code)
                        .monospacedDigit()
                        .foregroundStyle(ArmilColors.textSecondary)
                }

                Spacer()

                if isLoadingSlashCommands {
                    ProgressView()
                        .controlSize(.small)
                } else if isUsingFallbackSlashCommands || slashCatalogError != nil {
                    Button(lang.t("同步", "Sync")) {
                        onRetrySlashCatalog()
                    }
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.accent)
                    .buttonStyle(.plain)
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showSlashPicker = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ArmilColors.textSecondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close slash picker")
            }
            .padding(.horizontal, ArmilSpacing.sm)
            .padding(.vertical, 8)
            .background(ArmilColors.surfaceHover)

            Rectangle()
                .fill(ArmilColors.border)
                .frame(height: 1)

            if isLoadingSlashCommands && filteredSlashCommands.isEmpty {
                HStack(spacing: ArmilSpacing.xs) {
                    ProgressView()
                        .controlSize(.small)
                    Text(lang.t("正在从 Mac 加载命令列表…", "Loading commands from Mac…"))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                }
                .padding(ArmilSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if filteredSlashCommands.isEmpty {
                Text(currentSlashQuery.isEmpty
                     ? lang.t("暂无可用命令，可直接手动输入 /命令 发送。", "No commands available. Type /command manually to send.")
                     : lang.t("未匹配到 /\(currentSlashQuery)，点击发送将直接提交给 Mac。", "No match for /\(currentSlashQuery). Tap Send to invoke it directly."))
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .padding(ArmilSpacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(filteredSlashCommands.enumerated()), id: \.element.id) { idx, cmd in
                            if idx > 0 {
                                Rectangle()
                                    .fill(ArmilColors.border)
                                    .frame(height: 1)
                            }
                            Button {
                                text = "/\(cmd.name) "
                                showSlashPicker = false
                                isComposerFocused = true
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: ArmilSpacing.xs) {
                                    Text("/\(cmd.name)")
                                        .font(ArmilTypography.code)
                                        .foregroundStyle(ArmilColors.accent)
                                        .lineLimit(1)

                                    if let hint = cmd.argsHint, !hint.isEmpty {
                                        Text(hint)
                                            .font(ArmilTypography.code)
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .lineLimit(1)
                                    }

                                    if !cmd.description.isEmpty {
                                        Text(cmd.description)
                                            .font(ArmilTypography.body)
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .lineLimit(1)
                                    }

                                    Spacer(minLength: 4)
                                }
                                .padding(.horizontal, ArmilSpacing.sm)
                                .frame(maxWidth: .infinity, minHeight: ArmilSpacing.minTouchTarget, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 210)
            }
        }
        .background(ArmilColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .strokeBorder(ArmilColors.border, lineWidth: 1)
        )
        .padding(.horizontal, ArmilSpacing.sm)
        .padding(.top, ArmilSpacing.xs)
    }

    // MARK: - Actions & Uploads

    private func appendSpokenText(_ spoken: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            text = spoken
        } else {
            let needsSpace = !(text.hasSuffix(" ") || text.hasSuffix("\n"))
            text += (needsSpace ? " " : "") + spoken
        }
        isComposerFocused = true
    }

    private func handlePickedPhotos(_ items: [PhotosPickerItem]) async {
        guard isUploadContextValid() else { return }
        uploadError = nil
        isUploading = true
        defer { isUploading = false }

        let capturedBucket = hostBucketKey
        let formatter = DateFormatter()
        formatter.dateFormat = "HHmmss"
        let stamp = formatter.string(from: Date())

        for (idx, item) in items.enumerated() {
            guard !Task.isCancelled, isUploadContextValid() else { return }
            guard let rawData = try? await item.loadTransferable(type: Data.self), !rawData.isEmpty else {
                if !Task.isCancelled && isUploadContextValid() {
                    uploadError = lang.t("无法读取所选照片。", "Unable to read the selected photo.")
                }
                continue
            }

            guard !Task.isCancelled, isUploadContextValid() else { return }
            let prepared = await Task.detached(priority: .userInitiated) {
                Self.prepareImageForUpload(rawData: rawData, stamp: stamp, index: idx)
            }.value
            guard !Task.isCancelled, isUploadContextValid() else { return }
            if let uploaded = await onUploadFile(prepared.fileName, prepared.data, prepared.mimeType) {
                guard !Task.isCancelled, isUploadContextValid() else { return }
                uploadedAttachments.append(uploaded)
                #if canImport(UIKit)
                if let thumb = await ArmilThumbnailCache.shared.decodeThumbnail(
                    data: prepared.data,
                    cacheKey: "\(capturedBucket)|chip-\(uploaded.id)",
                    maxPixelDimension: 84
                ) {
                    guard !Task.isCancelled, isUploadContextValid() else { return }
                    localThumbnails[uploaded.id] = thumb
                }
                #endif
            }
        }
    }

    private func handlePickedFiles(_ urls: [URL]) async {
        guard isUploadContextValid() else { return }
        uploadError = nil
        isUploading = true
        defer { isUploading = false }

        let capturedBucket = hostBucketKey
        for url in urls {
            guard !Task.isCancelled, isUploadContextValid() else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                if !Task.isCancelled && isUploadContextValid() {
                    uploadError = lang.t("无法读取文件：\(url.lastPathComponent)", "Unable to read file: \(url.lastPathComponent)")
                }
                continue
            }
            guard !Task.isCancelled, isUploadContextValid() else { return }
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
            if let uploaded = await onUploadFile(url.lastPathComponent, data, mime) {
                guard !Task.isCancelled, isUploadContextValid() else { return }
                uploadedAttachments.append(uploaded)
                #if canImport(UIKit)
                if uploaded.isImage || (mime?.hasPrefix("image/") == true),
                   let thumb = await ArmilThumbnailCache.shared.decodeThumbnail(
                       data: data,
                       cacheKey: "\(capturedBucket)|chip-\(uploaded.id)",
                       maxPixelDimension: 84
                   ) {
                    guard !Task.isCancelled, isUploadContextValid() else { return }
                    localThumbnails[uploaded.id] = thumb
                }
                #endif
            }
        }
    }

    /// Downscales huge camera/Retina screenshots off the main thread so mobile uploads stay fast and reliable.
    nonisolated private static func prepareImageForUpload(rawData: Data, stamp: String, index: Int) -> (fileName: String, data: Data, mimeType: String) {
        let suffix = index == 0 ? "" : "-\(index + 1)"
        #if canImport(UIKit)
        if let image = UIImage(data: rawData) {
            let maxDimension: CGFloat = 1920
            let size = image.size
            let scale = min(1.0, maxDimension / max(size.width, size.height, 1))
            let needsResize = scale < 1.0 || rawData.count > 2_000_000
            if needsResize {
                let targetSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
                let renderer = UIGraphicsImageRenderer(size: targetSize)
                let resized = renderer.image { _ in
                    image.draw(in: CGRect(origin: .zero, size: targetSize))
                }
                if let jpeg = resized.jpegData(compressionQuality: 0.84) {
                    return ("photo-\(stamp)\(suffix).jpg", jpeg, "image/jpeg")
                }
            }
            // Keep clean JPEG/PNG representation so Mac Core & all agents can inspect HEIC screenshots cleanly
            let isPNG = rawData.starts(with: [0x89, 0x50, 0x4E, 0x47])
            if isPNG {
                return ("screenshot-\(stamp)\(suffix).png", rawData, "image/png")
            }
            if let jpeg = image.jpegData(compressionQuality: 0.88) {
                return ("photo-\(stamp)\(suffix).jpg", jpeg, "image/jpeg")
            }
        }
        #endif
        return ("photo-\(stamp)\(suffix).jpg", rawData, "image/jpeg")
    }

    private func submitComposer() {
        #if os(iOS)
        if speechController.isRecording {
            let spoken = speechController.stopAndFinalize()
            if !spoken.isEmpty {
                appendSpokenText(spoken)
            }
        }
        #endif

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !uploadedAttachments.isEmpty else { return }

        if trimmed.hasPrefix("/") && uploadedAttachments.isEmpty {
            let withoutSlash = String(trimmed.dropFirst())
            let parts = withoutSlash.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            if let name = parts.first.map(String.init), !name.isEmpty {
                let args = parts.count > 1 ? String(parts[1]) : nil
                showSlashPicker = false
                showQuickReplies = false
                onInvokeSlash(name, args)
                return
            }
        }

        let ids = uploadedAttachments.map(\.id)
        showSlashPicker = false
        showQuickReplies = false
        onSendMessage(trimmed, ids)
    }
}

// MARK: - Custom Quick Reply Manager Sheet

private struct QuickReplyManagerSheet: View {
    @Environment(\.armilLanguage) private var lang
    @Environment(\.dismiss) private var dismiss

    let items: [QuickReplyItem]
    let onAdd: (String, String) -> Void
    let onRemove: (String) -> Void

    @State private var newTitle = ""
    @State private var newPrompt = ""

    var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                        // Add new custom quick reply
                        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                            Text(lang.t("新增快捷回复", "Add Quick Reply"))
                                .font(ArmilTypography.bodyLgMedium)
                                .foregroundStyle(ArmilColors.textPrimary)

                            TextField(lang.t("短标题（可选，如：先跑单测）", "Short label (optional)"), text: $newTitle)
                                .font(ArmilTypography.body)
                                .padding(.horizontal, ArmilSpacing.sm)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.canvas)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                                )

                            TextField(
                                lang.t("完整发送内容…", "Full message text…"),
                                text: $newPrompt,
                                axis: .vertical
                            )
                            .font(ArmilTypography.body)
                            .lineLimit(2...5)
                            .padding(ArmilSpacing.sm)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.canvas)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .strokeBorder(ArmilColors.border, lineWidth: 1)
                            )

                            Button {
                                let trimmed = newPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty else { return }
                                onAdd(newTitle, trimmed)
                                newTitle = ""
                                newPrompt = ""
                            } label: {
                                Text(lang.t("保存模板", "Save Template"))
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
                            .disabled(newPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .opacity(newPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1.0)
                        }
                        .padding(ArmilSpacing.sm)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.surface)
                        )

                        // Custom items
                        let custom = items.filter { !$0.isBuiltIn }
                        if !custom.isEmpty {
                            VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                                Text(lang.t("我的自定义模板", "My Custom Templates"))
                                    .font(ArmilTypography.bodyLgMedium)
                                    .foregroundStyle(ArmilColors.textPrimary)

                                ForEach(custom) { item in
                                    HStack(alignment: .top, spacing: ArmilSpacing.sm) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                                .font(ArmilTypography.bodyMedium)
                                                .foregroundStyle(ArmilColors.textPrimary)
                                            Text(item.prompt)
                                                .font(ArmilTypography.body)
                                                .foregroundStyle(ArmilColors.textSecondary)
                                        }
                                        Spacer()
                                        Button {
                                            onRemove(item.id)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 14, weight: .medium))
                                                .foregroundStyle(ArmilColors.stop)
                                                .frame(width: ArmilSpacing.minTouchTarget, height: ArmilSpacing.minTouchTarget)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(ArmilSpacing.sm)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                            .fill(ArmilColors.surface)
                                    )
                                }
                            }
                        }

                        // Built-in presets
                        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                            Text(lang.t("内置模板", "Built-In Presets"))
                                .font(ArmilTypography.bodyLgMedium)
                                .foregroundStyle(ArmilColors.textPrimary)

                            ForEach(items.filter(\.isBuiltIn)) { item in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(ArmilTypography.bodyMedium)
                                        .foregroundStyle(ArmilColors.textPrimary)
                                    Text(item.prompt)
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                }
                                .padding(ArmilSpacing.sm)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.surface)
                                )
                            }
                        }
                    }
                    .padding(.horizontal, ArmilSpacing.md)
                    .padding(.top, ArmilSpacing.md)
                    .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                }
            }
            .navigationTitle(lang.t("管理快捷回复", "Manage Quick Replies"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang.t("完成", "Done")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
            }
        }
    }
}
#endif

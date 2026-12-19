#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public enum AttachmentLinkExtractor {
    private static let attachmentPathRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"/api/v1/attachments/([A-Za-z0-9._-]+)"#
    )

    /// Merges explicit `TurnAttachmentRef` entries with any `/api/v1/attachments/<id>` references embedded in text.
    public static func resolvedAttachments(
        for event: TurnEventItem
    ) -> [TurnAttachmentRef] {
        var result = event.attachments
        guard event.text.contains("/api/v1/attachments/"), let regex = attachmentPathRegex else {
            return result
        }
        var seen = Set(result.map(\.id))
        let nsText = event.text as NSString
        let matches = regex.matches(in: event.text, range: NSRange(location: 0, length: nsText.length))
        for match in matches where match.numberOfRanges > 1 {
            let id = nsText.substring(with: match.range(at: 1))
            if seen.insert(id).inserted {
                result.append(TurnAttachmentRef(id: id, name: id))
            }
        }
        return result
    }
}

/// Renders inline attachment thumbnails (images) and file badges inside chat turns.
/// Loads binary payloads lazily via `GET /api/v1/attachments/:id` with Bearer auth.
public struct InlineAttachmentStripView: View {
    @Environment(\.armilLanguage) private var lang
    public let attachments: [TurnAttachmentRef]
    public let alignTrailing: Bool
    public let hostBucketKey: String
    public let onLoadAttachment: (String) async -> DownloadedAttachment?

    @State private var selectedPreview: AttachmentPreviewSelection?

    public init(
        attachments: [TurnAttachmentRef],
        alignTrailing: Bool = false,
        hostBucketKey: String = "default",
        onLoadAttachment: @escaping (String) async -> DownloadedAttachment?
    ) {
        self.attachments = attachments
        self.alignTrailing = alignTrailing
        self.hostBucketKey = hostBucketKey
        self.onLoadAttachment = onLoadAttachment
    }

    public var body: some View {
        if !attachments.isEmpty {
            HStack(spacing: 0) {
                if alignTrailing {
                    Spacer(minLength: ArmilSpacing.lg)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ArmilSpacing.xs) {
                        ForEach(attachments) { ref in
                            AttachmentTileView(
                                ref: ref,
                                hostBucketKey: hostBucketKey,
                                onLoadAttachment: onLoadAttachment
                            ) { downloaded in
                                selectedPreview = AttachmentPreviewSelection(ref: ref, downloaded: downloaded)
                            }
                        }
                    }
                }

                if !alignTrailing {
                    Spacer(minLength: 0)
                }
            }
            .sheet(item: $selectedPreview) { selection in
                AttachmentLightboxSheet(
                    ref: selection.ref,
                    hostBucketKey: hostBucketKey,
                    initialDownload: selection.downloaded,
                    onLoadAttachment: onLoadAttachment
                )
            }
        }
    }
}

private struct AttachmentPreviewSelection: Identifiable {
    let ref: TurnAttachmentRef
    let downloaded: DownloadedAttachment?
    var id: String { ref.id }
}

private struct AttachmentTileView: View {
    @Environment(\.armilLanguage) private var lang
    let ref: TurnAttachmentRef
    let hostBucketKey: String
    let onLoadAttachment: (String) async -> DownloadedAttachment?
    let onTap: (DownloadedAttachment?) -> Void

    @State private var downloaded: DownloadedAttachment?
    #if canImport(UIKit)
    @State private var thumbnailImage: UIImage?
    #endif
    @State private var isLoading = false
    @State private var loadFailed = false

    private var tileCacheKey: String { "\(hostBucketKey)|tile-\(ref.id)" }

    var body: some View {
        Button {
            ArmilHaptics.tap()
            onTap(downloaded)
        } label: {
            if isLikelyImage {
                imageTile
            } else {
                fileTile
            }
        }
        .buttonStyle(.armilPress)
        .task(id: tileCacheKey) {
            #if canImport(UIKit)
            if let cached = ArmilThumbnailCache.shared.cachedThumbnail(forKey: tileCacheKey) {
                thumbnailImage = cached
            }
            #endif
            if ref.isImage || downloaded == nil {
                guard ref.isImage else { return }
                await loadPayloadIfNeeded()
            }
        }
    }

    private var isLikelyImage: Bool {
        if ref.isImage { return true }
        if let mime = downloaded?.contentType?.lowercased(), mime.hasPrefix("image/") {
            return true
        }
        #if canImport(UIKit)
        if thumbnailImage != nil { return true }
        #endif
        return false
    }

    private var imageTile: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                ArmilColors.surface
                #if canImport(UIKit)
                if let image = thumbnailImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 148, height: 104)
                        .clipped()
                } else if isLoading {
                    ProgressView()
                } else if loadFailed {
                    VStack(spacing: 4) {
                        Image(systemName: "photo")
                            .foregroundStyle(ArmilColors.textSecondary)
                        Text(lang.t("点击重试", "Tap to retry"))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                    }
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(ArmilColors.textSecondary)
                }
                #else
                Image(systemName: "photo")
                    .foregroundStyle(ArmilColors.textSecondary)
                #endif
            }
            .frame(width: 148, height: 104)
            .clipped()

            HStack(spacing: 4) {
                Text(ref.name)
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(ArmilColors.surface)
        }
        .frame(width: 148)
        .clipShape(RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .strokeBorder(ArmilColors.border, lineWidth: 1)
        )
    }

    private var fileTile: some View {
        HStack(spacing: ArmilSpacing.xs) {
            Reicon("doc", color: ArmilColors.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(ref.name)
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let size = ref.sizeBytes, size > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                        .font(ArmilTypography.code)
                        .monospacedDigit()
                        .foregroundStyle(ArmilColors.textSecondary)
                } else {
                    Text(lang.t("点击预览", "Tap to preview"))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                }
            }
        }
        .padding(.horizontal, ArmilSpacing.sm)
        .padding(.vertical, 8)
        .frame(minHeight: ArmilSpacing.minTouchTarget)
        .frame(maxWidth: 220, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .strokeBorder(ArmilColors.border, lineWidth: 1)
        )
    }

    private func loadPayloadIfNeeded() async {
        guard downloaded == nil, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        if let result = await onLoadAttachment(ref.id) {
            downloaded = result
            loadFailed = false
            #if canImport(UIKit)
            thumbnailImage = await ArmilThumbnailCache.shared.decodeThumbnail(
                data: result.data,
                cacheKey: tileCacheKey,
                maxPixelDimension: 444
            )
            #endif
        } else {
            loadFailed = true
        }
    }
}

/// Full-screen monochrome attachment viewer with pinch/double-tap zoom, copy, and share.
private struct AttachmentLightboxSheet: View {
    @Environment(\.armilLanguage) private var lang
    @Environment(\.dismiss) private var dismiss

    let ref: TurnAttachmentRef
    let hostBucketKey: String
    let initialDownload: DownloadedAttachment?
    let onLoadAttachment: (String) async -> DownloadedAttachment?

    private var fullCacheKey: String { "\(hostBucketKey)|full-\(ref.id)" }

    @State private var downloaded: DownloadedAttachment?
    #if canImport(UIKit)
    @State private var decodedImage: UIImage?
    #endif
    @State private var isLoading = false
    @State private var copied = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var shareFileURL: URL?

    var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                if isLoading && downloaded == nil {
                    ProgressView(lang.t("正在加载附件…", "Loading attachment…"))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                } else if let payload = downloaded {
                    contentView(for: payload)
                } else {
                    VStack(spacing: ArmilSpacing.sm) {
                        Text(lang.t("无法加载该附件。", "Unable to load attachment."))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                        Button(lang.t("重试", "Retry")) {
                            Task { await load() }
                        }
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.accent)
                    }
                }
            }
            .navigationTitle(ref.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang.t("关闭", "Close")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if let payload = downloaded {
                        Button {
                            copyPayload(payload)
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        }
                        .accessibilityLabel(lang.t("复制", "Copy"))

                        if let shareFileURL {
                            ShareLink(item: shareFileURL) {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                    }
                }
            }
            .task {
                if let initialDownload {
                    downloaded = initialDownload
                    prepareShareURL(initialDownload)
                    #if canImport(UIKit)
                    decodedImage = await ArmilThumbnailCache.shared.decodeThumbnail(
                        data: initialDownload.data,
                        cacheKey: fullCacheKey,
                        maxPixelDimension: 2048
                    )
                    #endif
                } else {
                    await load()
                }
            }
        }
    }

    @ViewBuilder
    private func contentView(for payload: DownloadedAttachment) -> some View {
        #if canImport(UIKit)
        if let image = decodedImage {
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(
                            width: geo.size.width * zoomScale,
                            height: geo.size.height * zoomScale
                        )
                        .gesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    zoomScale = min(max(1.0, value), 4.0)
                                }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                zoomScale = zoomScale > 1.2 ? 1.0 : 2.5
                            }
                        }
                }
            }
        } else if let text = String(data: payload.data, encoding: .utf8) {
            ScrollView {
                Text(text)
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(ArmilSpacing.md)
            }
        } else {
            binaryPlaceholder(byteCount: payload.data.count)
        }
        #else
        if let text = String(data: payload.data, encoding: .utf8) {
            ScrollView {
                Text(text)
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(ArmilSpacing.md)
            }
        } else {
            binaryPlaceholder(byteCount: payload.data.count)
        }
        #endif
    }

    private func binaryPlaceholder(byteCount: Int) -> some View {
        VStack(spacing: ArmilSpacing.sm) {
            Reicon("doc", color: ArmilColors.textSecondary)
            Text(ref.name)
                .font(ArmilTypography.bodyLgMedium)
                .foregroundStyle(ArmilColors.textPrimary)
            Text(ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file))
                .font(ArmilTypography.code)
                .foregroundStyle(ArmilColors.textSecondary)
        }
        .padding(ArmilSpacing.lg)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        if let result = await onLoadAttachment(ref.id) {
            downloaded = result
            prepareShareURL(result)
            #if canImport(UIKit)
            decodedImage = await ArmilThumbnailCache.shared.decodeThumbnail(
                data: result.data,
                cacheKey: fullCacheKey,
                maxPixelDimension: 2048
            )
            #endif
        }
    }

    private func prepareShareURL(_ payload: DownloadedAttachment) {
        let safeName = (payload.suggestedFileName ?? ref.name)
            .replacingOccurrences(of: "/", with: "_")
        let safeHost = AppState.safeHostFileComponent(hostBucketKey)
        let hostPreviewDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("armil-preview-\(safeHost)", isDirectory: true)
        try? FileManager.default.createDirectory(at: hostPreviewDir, withIntermediateDirectories: true)
        let url = hostPreviewDir.appendingPathComponent("armil-\(ref.id)-\(safeName)")
        if (try? payload.data.write(to: url, options: .atomic)) != nil {
            shareFileURL = url
        }
    }

    private func copyPayload(_ payload: DownloadedAttachment) {
        #if canImport(UIKit)
        if let image = UIImage(data: payload.data) {
            UIPasteboard.general.image = image
        } else if let text = String(data: payload.data, encoding: .utf8) {
            UIPasteboard.general.string = text
        }
        #endif
        copied = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copied = false
        }
    }
}
#endif

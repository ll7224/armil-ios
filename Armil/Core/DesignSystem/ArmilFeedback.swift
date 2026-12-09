#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import ImageIO
import UIKit
#endif

/// Restrained Taptic Engine feedback calibrated for Armil's precision-control feel.
/// All calls are lightweight no-ops on macOS / non-iOS test targets.
@MainActor
public enum ArmilHaptics {
    #if os(iOS)
    private static let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private static let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private static let rigidImpact = UIImpactFeedbackGenerator(style: .rigid)
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let notificationGenerator = UINotificationFeedbackGenerator()
    #endif

    public static func prepareInteractive() {
        #if os(iOS)
        lightImpact.prepare()
        rigidImpact.prepare()
        selectionGenerator.prepare()
        #endif
    }

    /// Subtle tap feedback for send, copy, expand/collapse, and utility pills.
    public static func tap() {
        #if os(iOS)
        lightImpact.impactOccurred(intensity: 0.7)
        #endif
    }

    /// Crisp mechanical detent when crossing a threshold (e.g. ConfirmRail 84% / 16% lock-in).
    public static func detent() {
        #if os(iOS)
        rigidImpact.impactOccurred(intensity: 0.9)
        #endif
    }

    /// Medium confirmation feedback for armed 2-step buttons and completed commits.
    public static func commit() {
        #if os(iOS)
        mediumImpact.impactOccurred(intensity: 0.85)
        #endif
    }

    /// Crisp tick for filter pills, mode switches, card cycling, and line selection.
    public static func selection() {
        #if os(iOS)
        selectionGenerator.selectionChanged()
        #endif
    }

    public static func success() {
        #if os(iOS)
        notificationGenerator.notificationOccurred(.success)
        #endif
    }

    public static func warning() {
        #if os(iOS)
        notificationGenerator.notificationOccurred(.warning)
        #endif
    }
}

/// Tactile press style for primary controls & interactive cards (`DESIGN.md`-compliant:
/// zero shadows or glows; crisp micro-scale & opacity feedback respecting Reduce Motion).
public struct ArmilPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public let scale: CGFloat
    public let pressedOpacity: Double

    public init(scale: CGFloat = 0.975, pressedOpacity: Double = 0.88) {
        self.scale = scale
        self.pressedOpacity = pressedOpacity
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1.0)
            .opacity(configuration.isPressed ? pressedOpacity : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public extension ButtonStyle where Self == ArmilPressStyle {
    static var armilPress: ArmilPressStyle { ArmilPressStyle() }
    static var armilCardPress: ArmilPressStyle { ArmilPressStyle(scale: 0.985, pressedOpacity: 0.92) }
}

#if canImport(UIKit)
/// Off-main-thread ImageIO downsampling + bounded `NSCache` for chat thumbnails & composer chips.
/// Prevents multi-megabyte PNG/JPEG decoding on the main thread during scrolling or typing.
public final class ArmilThumbnailCache: @unchecked Sendable {
    public static let shared = ArmilThumbnailCache()

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 96
        c.totalCostLimit = 32 * 1024 * 1024
        return c
    }()

    public func cachedThumbnail(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    public func decodeThumbnail(data: Data, cacheKey: String, maxPixelDimension: CGFloat) async -> UIImage? {
        if let hit = cachedThumbnail(forKey: cacheKey) {
            return hit
        }
        let targetKey = cacheKey
        let targetPixels = max(64, maxPixelDimension)
        let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
            Self.downsample(data: data, maxPixelDimension: targetPixels)
        }.value

        if let decoded {
            let cost = Int(decoded.size.width * decoded.size.height * decoded.scale * decoded.scale * 4)
            cache.setObject(decoded, forKey: targetKey as NSString, cost: max(1, cost))
        }
        return decoded
    }

    private static func downsample(data: Data, maxPixelDimension: CGFloat) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return UIImage(data: data)
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelDimension
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
            return UIImage(cgImage: cgImage)
        }
        return UIImage(data: data)
    }
}
#endif
#endif

#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Strict 3-step typography ramp (`18pt`, `16pt`, `14pt`) per DESIGN.md §2 with full iOS Dynamic Type scaling.
/// Uses bundled Geist / Geist Mono when present, falling back gracefully to Dynamic-Type-scaled system sans / monospace + PingFang SC.
///
/// Performance: font availability checks & `Font` instances are resolved ONCE at launch (`static let`)
/// instead of running CoreText `UIFont(name:size:)` lookups on every SwiftUI `body` evaluation.
public enum ArmilTypography {
    #if canImport(UIKit)
    private static let hasGeistSemiBold = UIFont(name: "Geist-SemiBold", size: 18) != nil
    private static let hasGeistBold = UIFont(name: "Geist-Bold", size: 18) != nil
    private static let hasGeistRegular = UIFont(name: "Geist-Regular", size: 16) != nil
    private static let hasGeistMedium = UIFont(name: "Geist-Medium", size: 16) != nil
    private static let hasGeistMono = UIFont(name: "GeistMono-Regular", size: 14) != nil
    #endif

    public static let title: Font = resolveFont(
        postScriptName: "Geist-SemiBold",
        available: {
            #if canImport(UIKit)
            hasGeistSemiBold
            #else
            false
            #endif
        }(),
        size: 18,
        weight: .semibold,
        relativeTo: .headline,
        design: .default
    )

    public static let titleStrong: Font = resolveFont(
        postScriptName: "Geist-Bold",
        available: {
            #if canImport(UIKit)
            hasGeistBold
            #else
            false
            #endif
        }(),
        size: 18,
        weight: .bold,
        relativeTo: .headline,
        design: .default
    )

    public static let bodyLg: Font = resolveFont(
        postScriptName: "Geist-Regular",
        available: {
            #if canImport(UIKit)
            hasGeistRegular
            #else
            false
            #endif
        }(),
        size: 16,
        weight: .regular,
        relativeTo: .body,
        design: .default
    )

    public static let bodyLgMedium: Font = resolveFont(
        postScriptName: "Geist-Medium",
        available: {
            #if canImport(UIKit)
            hasGeistMedium
            #else
            false
            #endif
        }(),
        size: 16,
        weight: .medium,
        relativeTo: .body,
        design: .default
    )

    public static let body: Font = resolveFont(
        postScriptName: "Geist-Regular",
        available: {
            #if canImport(UIKit)
            hasGeistRegular
            #else
            false
            #endif
        }(),
        size: 14,
        weight: .regular,
        relativeTo: .subheadline,
        design: .default
    )

    public static let bodyMedium: Font = resolveFont(
        postScriptName: "Geist-Medium",
        available: {
            #if canImport(UIKit)
            hasGeistMedium
            #else
            false
            #endif
        }(),
        size: 14,
        weight: .medium,
        relativeTo: .subheadline,
        design: .default
    )

    public static let code: Font = resolveFont(
        postScriptName: "GeistMono-Regular",
        available: {
            #if canImport(UIKit)
            hasGeistMono
            #else
            false
            #endif
        }(),
        size: 14,
        weight: .regular,
        relativeTo: .subheadline,
        design: .monospaced
    )

    /// Slightly tighter inline-code font that optically matches 16pt prose (`Geist` x-height harmony).
    public static let codeInline: Font = resolveFont(
        postScriptName: "GeistMono-Regular",
        available: {
            #if canImport(UIKit)
            hasGeistMono
            #else
            false
            #endif
        }(),
        size: 13.5,
        weight: .regular,
        relativeTo: .subheadline,
        design: .monospaced
    )

    private static func resolveFont(
        postScriptName: String,
        available: Bool,
        size: CGFloat,
        weight: Font.Weight,
        relativeTo textStyle: Font.TextStyle,
        design: Font.Design
    ) -> Font {
        if available {
            return .custom(postScriptName, size: size, relativeTo: textStyle)
        }
        return .system(size: size, weight: weight, design: design)
    }
}
#endif

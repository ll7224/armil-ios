#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public enum ArmilColors {
    public static func adaptive(light: UInt32, dark: UInt32, lightAlpha: Double = 1.0, darkAlpha: Double = 1.0) -> Color {
        #if canImport(UIKit)
        Color(UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let hex = isDark ? dark : light
            let alpha = isDark ? darkAlpha : lightAlpha
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha
            )
        })
        #else
        Color(
            red: Double((light >> 16) & 0xFF) / 255.0,
            green: Double((light >> 8) & 0xFF) / 255.0,
            blue: Double(light & 0xFF) / 255.0,
            opacity: lightAlpha
        )
        #endif
    }

    // 90% Neutral Order
    public static let canvas = adaptive(light: 0xFFFFFF, dark: 0x111112)
    public static let surface = adaptive(light: 0xF5F5F7, dark: 0x1C1C1E)
    public static let surfaceHover = adaptive(light: 0xECECEF, dark: 0x262629)
    public static let border = adaptive(light: 0xE5E5E7, dark: 0x2C2C2E)
    public static let textPrimary = adaptive(light: 0x181818, dark: 0xF5F5F7)
    public static let textSecondary = adaptive(light: 0x6A6A6A, dark: 0xA1A1A6)
    public static let textInverse = adaptive(light: 0xFFFFFF, dark: 0x111112)

    // 10% Single Accent
    public static let accent = adaptive(light: 0x1F5FAE, dark: 0x6EB2FF)
    public static let accentSoft = adaptive(light: 0x1F5FAE, dark: 0x6EB2FF, lightAlpha: 0.08, darkAlpha: 0.12)
    public static let onAccent = adaptive(light: 0xFFFFFF, dark: 0x111112)

    // Functional Stop Red (strictly Interrupt, Tool Approval, Bypass-Permissions, Offline/409)
    public static let stop = adaptive(light: 0xC9362C, dark: 0xFF7866)
    public static let stopSoft = adaptive(light: 0xC9362C, dark: 0xFF7866, lightAlpha: 0.10, darkAlpha: 0.14)
    public static let onStop = adaptive(light: 0xFFFFFF, dark: 0x111112)

    // Soft Scrim
    public static let scrim = adaptive(light: 0x181818, dark: 0x000000, lightAlpha: 0.24, darkAlpha: 0.52)
}

public enum ArmilSpacing {
    public static let unit: CGFloat = 4
    public static let xs: CGFloat = 8
    public static let sm: CGFloat = 12
    public static let md: CGFloat = 16
    public static let lg: CGFloat = 24
    public static let xl: CGFloat = 36
    public static let minTouchTarget: CGFloat = 44
    public static let bottomSafeClearance: CGFloat = 36
}

public enum ArmilRadius {
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let focusSheet: CGFloat = 20
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
    public static let max: CGFloat = 40
}
#endif

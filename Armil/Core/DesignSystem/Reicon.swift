#if canImport(SwiftUI)
import SwiftUI

/// Reicon geometric UI icon wrapper (`18pt` glyph, `1.5pt` optical stroke weight, centered inside `24 × 24pt` box).
public struct Reicon: View {
    public let systemName: String
    public let color: Color

    public init(_ systemName: String, color: Color = ArmilColors.textPrimary) {
        self.systemName = systemName
        self.color = color
    }

    public var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 18, weight: .regular))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(color)
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
    }
}
#endif

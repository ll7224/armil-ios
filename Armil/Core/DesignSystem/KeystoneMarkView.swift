#if canImport(SwiftUI)
import SwiftUI

/// Four-Level Keystone Joint brand mark (`assets/icons/` & DESIGN.md §4-§5).
public enum KeystoneLevel: Sendable {
    /// Level II Plan · Core (`≤ 32pt` in-app glyphs)
    case level2
    /// Level III Isometric · Keystone (3-layer `back / key / front` for Cold Launch Tenon-Drop)
    case level3
    /// Level IV Six-Bar · Unlock (`72 × 72pt` First-Run Pairing hero & About)
    case level4
}

public struct KeystoneMarkView: View {
    @Environment(\.colorScheme) private var colorScheme
    public let level: KeystoneLevel
    public let size: CGFloat
    /// Vertical translation of the center `key` bar in points (used for Tenon-Drop: `-112pt -> 0pt`).
    public let keyOffsetY: CGFloat

    public init(level: KeystoneLevel = .level3, size: CGFloat = 96, keyOffsetY: CGFloat = 0) {
        self.level = level
        self.size = size
        self.keyOffsetY = keyOffsetY
    }

    public var body: some View {
        let isDark = colorScheme == .dark
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(isDark ? Color(red: 0.11, green: 0.11, blue: 0.118) : Color(red: 0.961, green: 0.961, blue: 0.969))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .strokeBorder(
                            isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06),
                            lineWidth: 1
                        )
                )

            switch level {
            case .level2:
                level2Canvas(isDark: isDark)
            case .level3:
                level3Canvas(isDark: isDark)
            case .level4:
                level4Canvas(isDark: isDark)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    // MARK: - Level II Plan · Core

    private func level2Canvas(isDark: Bool) -> some View {
        Canvas { ctx, canvasSize in
            let scale = min(canvasSize.width, canvasSize.height) / 1024.0
            let barColor = isDark ? Color(red: 0.961, green: 0.961, blue: 0.969) : Color(red: 0.094, green: 0.094, blue: 0.094)
            let keyColor = isDark ? Color(red: 0.431, green: 0.698, blue: 1.0) : Color(red: 0.122, green: 0.373, blue: 0.682)

            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
                Path(CGRect(x: x * scale, y: y * scale, width: w * scale, height: h * scale))
            }

            ctx.fill(rect(448, 224, 128, 200), with: .color(barColor))
            ctx.fill(rect(448, 600, 128, 200), with: .color(barColor))
            ctx.fill(rect(224, 448, 200, 128), with: .color(barColor))
            ctx.fill(rect(600, 448, 200, 128), with: .color(barColor))
            ctx.fill(rect(448, 448, 128, 128), with: .color(keyColor))
        }
    }

    // MARK: - Level III Isometric · Keystone (3-Layer `back / key / front`)

    private func level3Canvas(isDark: Bool) -> some View {
        let surfaceStroke = isDark ? Color(red: 0.11, green: 0.11, blue: 0.118) : Color(red: 0.961, green: 0.961, blue: 0.969)
        let leftFace = isDark ? Color(red: 0.78, green: 0.78, blue: 0.80) : Color(red: 0.173, green: 0.173, blue: 0.180)
        let rightFace = isDark ? Color(red: 0.557, green: 0.557, blue: 0.576) : Color(red: 0.086, green: 0.086, blue: 0.090)
        let topFace = isDark ? Color(red: 0.961, green: 0.961, blue: 0.969) : Color(red: 0.353, green: 0.353, blue: 0.373)

        let keyLeft = isDark ? Color(red: 0.431, green: 0.698, blue: 1.0) : Color(red: 0.122, green: 0.373, blue: 0.682)
        let keyRight = isDark ? Color(red: 0.235, green: 0.525, blue: 0.855) : Color(red: 0.086, green: 0.247, blue: 0.451)
        let keyTop = isDark ? Color(red: 0.710, green: 0.847, blue: 1.0) : Color(red: 0.353, green: 0.561, blue: 0.839)

        return ZStack {
            // Layer 1: Back
            Canvas { ctx, canvasSize in
                let s = min(canvasSize.width, canvasSize.height) / 1024.0
                fillPoly(ctx, [(269.5, 484), (318, 512), (415, 456), (269.5, 372)], scale: s, fill: leftFace)
                fillPoly(ctx, [(366.5, 316), (269.5, 372), (415, 456), (415, 344)], scale: s, fill: topFace)
                fillPoly(ctx, [(706, 512), (754.5, 484), (754.5, 372), (609, 456)], scale: s, fill: rightFace)
                fillPoly(ctx, [(657.5, 316), (609, 344), (609, 456), (754.5, 372)], scale: s, fill: topFace)
            }

            // Layer 2: Animated Center Key Bar (Tenon-Drop)
            Canvas { ctx, canvasSize in
                let s = min(canvasSize.width, canvasSize.height) / 1024.0
                let strokeW = max(1, 10 * s)
                fillPoly(ctx, [(415, 736), (512, 792), (512, 344), (415, 288)], scale: s, fill: keyLeft, stroke: surfaceStroke, strokeWidth: strokeW)
                fillPoly(ctx, [(609, 736), (609, 288), (512, 344), (512, 792)], scale: s, fill: keyRight, stroke: surfaceStroke, strokeWidth: strokeW)
                fillPoly(ctx, [(512, 232), (415, 288), (512, 344), (609, 288)], scale: s, fill: keyTop, stroke: surfaceStroke, strokeWidth: strokeW)
            }
            .offset(y: keyOffsetY)

            // Layer 3: Front Interlock
            Canvas { ctx, canvasSize in
                let s = min(canvasSize.width, canvasSize.height) / 1024.0
                let strokeW = max(1, 10 * s)
                fillPoly(ctx, [(657.5, 708), (657.5, 596), (512, 512), (512, 624)], scale: s, fill: leftFace, stroke: surfaceStroke, strokeWidth: strokeW)
                fillPoly(ctx, [(754.5, 652), (754.5, 540), (657.5, 596), (657.5, 708)], scale: s, fill: rightFace, stroke: surfaceStroke, strokeWidth: strokeW)
                fillPoly(ctx, [(609, 456), (512, 512), (657.5, 596), (754.5, 540)], scale: s, fill: topFace, stroke: surfaceStroke, strokeWidth: strokeW)
                fillPoly(ctx, [(269.5, 652), (366.5, 708), (366.5, 596), (269.5, 540)], scale: s, fill: leftFace, stroke: surfaceStroke, strokeWidth: strokeW)
                fillPoly(ctx, [(512, 624), (512, 512), (366.5, 596), (366.5, 708)], scale: s, fill: rightFace, stroke: surfaceStroke, strokeWidth: strokeW)
                fillPoly(ctx, [(269.5, 540), (366.5, 596), (512, 512), (415, 456)], scale: s, fill: topFace, stroke: surfaceStroke, strokeWidth: strokeW)
            }
        }
    }

    // MARK: - Level IV Six-Bar · Unlock

    private func level4Canvas(isDark: Bool) -> some View {
        let surfaceStroke = isDark ? Color(red: 0.11, green: 0.11, blue: 0.118) : Color(red: 0.961, green: 0.961, blue: 0.969)
        let leftFace = isDark ? Color(red: 0.78, green: 0.78, blue: 0.80) : Color(red: 0.173, green: 0.173, blue: 0.180)
        let rightFace = isDark ? Color(red: 0.557, green: 0.557, blue: 0.576) : Color(red: 0.086, green: 0.086, blue: 0.090)
        let topFace = isDark ? Color(red: 0.961, green: 0.961, blue: 0.969) : Color(red: 0.353, green: 0.353, blue: 0.373)

        let keyLeft = isDark ? Color(red: 0.431, green: 0.698, blue: 1.0) : Color(red: 0.122, green: 0.373, blue: 0.682)
        let keyRight = isDark ? Color(red: 0.235, green: 0.525, blue: 0.855) : Color(red: 0.086, green: 0.247, blue: 0.451)
        let keyTop = isDark ? Color(red: 0.710, green: 0.847, blue: 1.0) : Color(red: 0.353, green: 0.561, blue: 0.839)

        return Canvas { ctx, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 1024.0
            let sw = max(1, 10 * s)

            // Upper & lower six-bar isometric interlocks
            fillPoly(ctx, [(606.5, 784.7), (606.5, 675.6), (464.8, 593.8), (464.8, 702.9)], scale: s, fill: leftFace, stroke: surfaceStroke, strokeWidth: sw)
            fillPoly(ctx, [(606.5, 675.6), (606.5, 784.7), (701, 730.2), (701, 621.1)], scale: s, fill: rightFace, stroke: surfaceStroke, strokeWidth: sw)
            fillPoly(ctx, [(795.4, 675.6), (795.4, 566.5), (701, 621.1), (701, 730.2)], scale: s, fill: rightFace, stroke: surfaceStroke, strokeWidth: sw)
            fillPoly(ctx, [(701, 621.1), (795.4, 566.5), (653.7, 484.7), (653.7, 539.3), (606.5, 566.5)], scale: s, fill: topFace, stroke: surfaceStroke, strokeWidth: sw)
            fillPoly(ctx, [(275.8, 539.3), (275.8, 648.4), (370.3, 702.9), (370.3, 593.8)], scale: s, fill: leftFace, stroke: surfaceStroke, strokeWidth: sw)
            fillPoly(ctx, [(275.8, 757.5), (370.3, 812), (370.3, 702.9), (275.8, 648.4)], scale: s, fill: leftFace, stroke: surfaceStroke, strokeWidth: sw)
            fillPoly(ctx, [(370.3, 702.9), (370.3, 812), (512, 730.2), (464.8, 702.9), (464.8, 648.4)], scale: s, fill: rightFace, stroke: surfaceStroke, strokeWidth: sw)
            fillPoly(ctx, [(275.8, 539.3), (370.3, 593.8), (512, 512), (417.5, 457.5)], scale: s, fill: topFace, stroke: surfaceStroke, strokeWidth: sw)
            fillPoly(ctx, [(464.8, 375.6), (370.3, 321.1), (370.3, 484.7), (417.5, 457.5), (464.8, 484.7)], scale: s, fill: leftFace, stroke: surfaceStroke, strokeWidth: sw)
            fillPoly(ctx, [(653.7, 321.1), (653.7, 430.2), (748.2, 375.6)], scale: s, fill: topFace, stroke: surfaceStroke, strokeWidth: sw)

            // Center blue keystone unlock bar
            fillPoly(ctx, [(464.8, 484.7), (512, 512), (512, 566.5), (559.2, 593.8), (559.2, 321.1), (464.8, 266.5)], scale: s, fill: keyLeft, stroke: surfaceStroke, strokeWidth: sw)
            fillPoly(ctx, [(653.7, 266.5), (559.2, 321.1), (559.2, 593.8), (653.7, 539.3)], scale: s, fill: keyRight, stroke: surfaceStroke, strokeWidth: sw)
            fillPoly(ctx, [(559.2, 212), (464.8, 266.5), (559.2, 321.1), (653.7, 266.5)], scale: s, fill: keyTop, stroke: surfaceStroke, strokeWidth: sw)
        }
    }

    private func fillPoly(
        _ ctx: GraphicsContext,
        _ points: [(CGFloat, CGFloat)],
        scale: CGFloat,
        fill: Color,
        stroke: Color? = nil,
        strokeWidth: CGFloat = 0
    ) {
        guard let first = points.first else { return }
        var path = Path()
        path.move(to: CGPoint(x: first.0 * scale, y: first.1 * scale))
        for pt in points.dropFirst() {
            path.addLine(to: CGPoint(x: pt.0 * scale, y: pt.1 * scale))
        }
        path.closeSubpath()

        if let stroke, strokeWidth > 0 {
            ctx.stroke(path, with: .color(stroke), style: StrokeStyle(lineWidth: strokeWidth, lineJoin: .round))
        }
        ctx.fill(path, with: .color(fill))
    }
}
#endif

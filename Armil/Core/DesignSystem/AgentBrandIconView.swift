#if canImport(SwiftUI)
import SwiftUI

/// Monochrome 24×24 geometric brand icon view for Armil's 33+ supported CLI Agents and custom ACP/Pi-RPC engines.
/// Strictly monochrome (`DESIGN.md` 90/10 rule — zero rainbow color noise), mirroring `desktop/src/ui/brand-icons.ts`.
public struct AgentBrandIconView: View {
    public let iconKey: String
    public let size: CGFloat
    public let color: Color

    public init(iconKey: String, size: CGFloat = 16, color: Color = ArmilColors.textPrimary) {
        self.iconKey = AgentBrandIconRegistry.resolveKey(iconKey: iconKey)
        self.size = size
        self.color = color
    }

    public init(agent: AgentDescriptor?, fallbackAgentId: String? = nil, size: CGFloat = 16, color: Color = ArmilColors.textPrimary) {
        self.iconKey = AgentBrandIconRegistry.resolveKey(for: agent, fallbackAgentId: fallbackAgentId)
        self.size = size
        self.color = color
    }

    public init(engine: String?, size: CGFloat = 16, color: Color = ArmilColors.textPrimary) {
        self.iconKey = AgentBrandIconRegistry.resolveKey(engine: engine)
        self.size = size
        self.color = color
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let scale = min(canvasSize.width, canvasSize.height) / 24.0
            let dx = (canvasSize.width - 24.0 * scale) / 2.0
            let dy = (canvasSize.height - 24.0 * scale) / 2.0
            context.translateBy(x: dx, y: dy)
            context.scaleBy(x: scale, y: scale)
            drawGlyph(key: iconKey, into: &context, color: color)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func drawGlyph(key: String, into ctx: inout GraphicsContext, color: Color) {
        let stroke = StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)
        let fineStroke = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
        let fill = GraphicsContext.Shading.color(color)

        switch key {
        case "claude":
            // 12-ray sunburst + central core
            let rays = Path { p in
                let center = CGPoint(x: 12, y: 12)
                for i in 0..<12 {
                    let angle = (Double(i) * 30.0 - 90.0) * .pi / 180.0
                    let outerR: CGFloat = (i % 2 == 0) ? 8.6 : 7.6
                    let tip = CGPoint(
                        x: center.x + cos(angle) * outerR,
                        y: center.y + sin(angle) * outerR
                    )
                    p.move(to: center)
                    p.addLine(to: tip)
                }
            }
            ctx.stroke(rays, with: fill, style: StrokeStyle(lineWidth: 1.65, lineCap: .round))
            ctx.fill(Path(ellipseIn: CGRect(x: 9.8, y: 9.8, width: 4.4, height: 4.4)), with: fill)

        case "codex":
            // 6-petal rosette with prompt chevron cutout
            let petals = Path { p in
                p.addEllipse(in: CGRect(x: 5.8, y: 5.8, width: 12.4, height: 12.4))
                for i in 0..<6 {
                    let angle = (Double(i) * 60.0 - 90.0) * .pi / 180.0
                    let cx = 12.0 + cos(angle) * 5.2
                    let cy = 12.0 + sin(angle) * 5.2
                    p.addEllipse(in: CGRect(x: cx - 3.9, y: cy - 3.9, width: 7.8, height: 7.8))
                }
            }
            ctx.fill(petals, with: fill)
            ctx.drawLayer { layer in
                layer.blendMode = .destinationOut
                let prompt = Path { p in
                    p.move(to: CGPoint(x: 8.4, y: 9.5))
                    p.addLine(to: CGPoint(x: 10.8, y: 12))
                    p.addLine(to: CGPoint(x: 8.4, y: 14.5))
                    p.move(to: CGPoint(x: 12.6, y: 14.7))
                    p.addLine(to: CGPoint(x: 15.9, y: 14.7))
                }
                layer.stroke(prompt, with: .color(.white), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }

        case "agy":
            // Antigravity delta arch
            let arch = Path { p in
                p.move(to: CGPoint(x: 4.0, y: 20.0))
                p.addCurve(to: CGPoint(x: 12.0, y: 3.6), control1: CGPoint(x: 6.1, y: 11.6), control2: CGPoint(x: 9.0, y: 3.6))
                p.addCurve(to: CGPoint(x: 20.0, y: 20.0), control1: CGPoint(x: 15.0, y: 3.6), control2: CGPoint(x: 17.9, y: 11.6))
                p.addCurve(to: CGPoint(x: 12.0, y: 14.6), control1: CGPoint(x: 17.3, y: 16.4), control2: CGPoint(x: 14.7, y: 14.6))
                p.addCurve(to: CGPoint(x: 4.0, y: 20.0), control1: CGPoint(x: 9.3, y: 14.6), control2: CGPoint(x: 6.7, y: 16.4))
                p.closeSubpath()
            }
            ctx.fill(arch, with: fill)

        case "dsh":
            // Doubao Shell wave + seed dot
            let shell = Path { p in
                p.move(to: CGPoint(x: 4.5, y: 14.5))
                p.addCurve(to: CGPoint(x: 15.0, y: 6.0), control1: CGPoint(x: 6.7, y: 9.5), control2: CGPoint(x: 9.9, y: 6.5))
                p.addCurve(to: CGPoint(x: 16.5, y: 13.5), control1: CGPoint(x: 13.8, y: 9.2), control2: CGPoint(x: 14.0, y: 11.8))
                p.addCurve(to: CGPoint(x: 4.5, y: 14.5), control1: CGPoint(x: 13.7, y: 16.7), control2: CGPoint(x: 9.1, y: 17.9))
                p.closeSubpath()
            }
            ctx.stroke(shell, with: fill, style: stroke)
            ctx.fill(Path(ellipseIn: CGRect(x: 11.1, y: 9.6, width: 2.8, height: 2.8)), with: fill)

        case "codebuddy":
            ctx.stroke(Path(ellipseIn: CGRect(x: 4.5, y: 7.5, width: 9, height: 9)), with: fill, style: stroke)
            ctx.stroke(Path(ellipseIn: CGRect(x: 10.5, y: 7.5, width: 9, height: 9)), with: fill, style: stroke)

        case "mcode":
            let path = Path { p in
                p.move(to: CGPoint(x: 4.5, y: 17))
                p.addLine(to: CGPoint(x: 4.5, y: 7))
                p.addLine(to: CGPoint(x: 9, y: 13))
                p.addLine(to: CGPoint(x: 12, y: 9))
                p.addLine(to: CGPoint(x: 15, y: 13))
                p.addLine(to: CGPoint(x: 19.5, y: 7))
                p.addLine(to: CGPoint(x: 19.5, y: 17))
            }
            ctx.stroke(path, with: fill, style: stroke)

        case "zcode":
            let path = Path { p in
                p.move(to: CGPoint(x: 6, y: 6.5))
                p.addLine(to: CGPoint(x: 18, y: 6.5))
                p.addLine(to: CGPoint(x: 6, y: 17.5))
                p.addLine(to: CGPoint(x: 18, y: 17.5))
            }
            ctx.stroke(path, with: fill, style: stroke)

        case "qoder":
            ctx.stroke(Path(ellipseIn: CGRect(x: 5.5, y: 5.5, width: 12, height: 12)), with: fill, style: stroke)
            let tail = Path { p in
                p.move(to: CGPoint(x: 15.2, y: 15.2))
                p.addLine(to: CGPoint(x: 19.0, y: 19.0))
            }
            ctx.stroke(tail, with: fill, style: stroke)

        case "qwen":
            let diamond = Path { p in
                p.move(to: CGPoint(x: 12, y: 4))
                p.addLine(to: CGPoint(x: 19.5, y: 12))
                p.addLine(to: CGPoint(x: 12, y: 20))
                p.addLine(to: CGPoint(x: 4.5, y: 12))
                p.closeSubpath()
            }
            ctx.stroke(diamond, with: fill, style: stroke)
            ctx.fill(Path(ellipseIn: CGRect(x: 10, y: 10, width: 4, height: 4)), with: fill)

        case "kimi":
            let crescent = Path { p in
                p.addArc(center: CGPoint(x: 12.2, y: 12), radius: 7.0, startAngle: .degrees(38), endAngle: .degrees(-60), clockwise: false)
                p.addQuadCurve(to: CGPoint(x: 17.7, y: 16.3), control: CGPoint(x: 10.5, y: 12.8))
            }
            ctx.stroke(crescent, with: fill, style: stroke)

        case "mimo":
            ctx.stroke(Path(roundedRect: CGRect(x: 4.5, y: 6.5, width: 15, height: 11), cornerRadius: 3), with: fill, style: stroke)
            let m = Path { p in
                p.move(to: CGPoint(x: 8.5, y: 14.5))
                p.addLine(to: CGPoint(x: 8.5, y: 9.5))
                p.addLine(to: CGPoint(x: 12, y: 12.7))
                p.addLine(to: CGPoint(x: 15.5, y: 9.5))
                p.addLine(to: CGPoint(x: 15.5, y: 14.5))
            }
            ctx.stroke(m, with: fill, style: fineStroke)

        case "iflow":
            let waves = Path { p in
                p.move(to: CGPoint(x: 5, y: 8.5))
                p.addCurve(to: CGPoint(x: 12, y: 8.5), control1: CGPoint(x: 7.5, y: 6), control2: CGPoint(x: 10.5, y: 6))
                p.addCurve(to: CGPoint(x: 19, y: 8.5), control1: CGPoint(x: 13.5, y: 11), control2: CGPoint(x: 16.5, y: 11))
                p.move(to: CGPoint(x: 5, y: 15.5))
                p.addCurve(to: CGPoint(x: 12, y: 15.5), control1: CGPoint(x: 7.5, y: 13), control2: CGPoint(x: 10.5, y: 13))
                p.addCurve(to: CGPoint(x: 19, y: 15.5), control1: CGPoint(x: 13.5, y: 18), control2: CGPoint(x: 16.5, y: 18))
            }
            ctx.stroke(waves, with: fill, style: stroke)

        case "trae":
            let t = Path { p in
                p.move(to: CGPoint(x: 5.5, y: 6.5))
                p.addLine(to: CGPoint(x: 18.5, y: 6.5))
                p.move(to: CGPoint(x: 12, y: 6.5))
                p.addLine(to: CGPoint(x: 12, y: 18))
                p.move(to: CGPoint(x: 8.5, y: 18))
                p.addLine(to: CGPoint(x: 15.5, y: 18))
            }
            ctx.stroke(t, with: fill, style: stroke)

        case "gemini":
            let star = Path { p in
                p.move(to: CGPoint(x: 12, y: 3.5))
                p.addCurve(to: CGPoint(x: 20.5, y: 12), control1: CGPoint(x: 12.8, y: 8.1), control2: CGPoint(x: 15.9, y: 11.2))
                p.addCurve(to: CGPoint(x: 12, y: 20.5), control1: CGPoint(x: 15.9, y: 12.8), control2: CGPoint(x: 12.8, y: 15.9))
                p.addCurve(to: CGPoint(x: 3.5, y: 12), control1: CGPoint(x: 11.2, y: 15.9), control2: CGPoint(x: 8.1, y: 12.8))
                p.addCurve(to: CGPoint(x: 12, y: 3.5), control1: CGPoint(x: 8.1, y: 11.2), control2: CGPoint(x: 11.2, y: 8.1))
                p.closeSubpath()
            }
            ctx.stroke(star, with: fill, style: stroke)

        case "cursor":
            let ptr = Path { p in
                p.move(to: CGPoint(x: 5.5, y: 4.5))
                p.addLine(to: CGPoint(x: 19, y: 10.2))
                p.addLine(to: CGPoint(x: 12.8, y: 12.4))
                p.addLine(to: CGPoint(x: 10.6, y: 18.6))
                p.closeSubpath()
            }
            ctx.stroke(ptr, with: fill, style: stroke)

        case "copilot":
            ctx.stroke(Path(roundedRect: CGRect(x: 4, y: 7, width: 16, height: 10), cornerRadius: 5), with: fill, style: stroke)
            ctx.fill(Path(ellipseIn: CGRect(x: 8.1, y: 10.6, width: 2.8, height: 2.8)), with: fill)
            ctx.fill(Path(ellipseIn: CGRect(x: 13.1, y: 10.6, width: 2.8, height: 2.8)), with: fill)

        case "grok":
            let arc = Path { p in
                p.addArc(center: CGPoint(x: 12, y: 12), radius: 6.5, startAngle: .degrees(-42), endAngle: .degrees(20), clockwise: true)
                p.move(to: CGPoint(x: 12, y: 12))
                p.addLine(to: CGPoint(x: 18.5, y: 5.5))
            }
            ctx.stroke(arc, with: fill, style: stroke)

        case "kiro":
            let k = Path { p in
                p.move(to: CGPoint(x: 7, y: 5))
                p.addLine(to: CGPoint(x: 7, y: 19))
                p.move(to: CGPoint(x: 16.5, y: 5.5))
                p.addLine(to: CGPoint(x: 9.5, y: 12))
                p.addLine(to: CGPoint(x: 16.5, y: 18.5))
            }
            ctx.stroke(k, with: fill, style: stroke)

        case "devin":
            let d = Path { p in
                p.move(to: CGPoint(x: 6.5, y: 5.5))
                p.addLine(to: CGPoint(x: 11, y: 5.5))
                p.addArc(center: CGPoint(x: 11, y: 12), radius: 6.5, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
                p.addLine(to: CGPoint(x: 6.5, y: 18.5))
                p.closeSubpath()
            }
            ctx.stroke(d, with: fill, style: stroke)

        case "droid":
            ctx.stroke(Path(roundedRect: CGRect(x: 5.5, y: 7, width: 13, height: 11), cornerRadius: 3.2), with: fill, style: stroke)
            let antennae = Path { p in
                p.move(to: CGPoint(x: 9, y: 4.5))
                p.addLine(to: CGPoint(x: 10.5, y: 7))
                p.move(to: CGPoint(x: 15, y: 4.5))
                p.addLine(to: CGPoint(x: 13.5, y: 7))
            }
            ctx.stroke(antennae, with: fill, style: fineStroke)
            ctx.fill(Path(ellipseIn: CGRect(x: 8.6, y: 11.3, width: 2.4, height: 2.4)), with: fill)
            ctx.fill(Path(ellipseIn: CGRect(x: 13.0, y: 11.3, width: 2.4, height: 2.4)), with: fill)

        case "auggie":
            let a = Path { p in
                p.move(to: CGPoint(x: 12, y: 4.5))
                p.addLine(to: CGPoint(x: 18.8, y: 18.5))
                p.addLine(to: CGPoint(x: 5.2, y: 18.5))
                p.closeSubpath()
                p.move(to: CGPoint(x: 8.8, y: 14))
                p.addLine(to: CGPoint(x: 15.2, y: 14))
            }
            ctx.stroke(a, with: fill, style: stroke)

        case "junie":
            let j = Path { p in
                p.move(to: CGPoint(x: 14.5, y: 5.5))
                p.addLine(to: CGPoint(x: 14.5, y: 14.7))
                p.addArc(center: CGPoint(x: 10.7, y: 14.7), radius: 3.8, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
            }
            ctx.stroke(j, with: fill, style: stroke)
            ctx.fill(Path(ellipseIn: CGRect(x: 13.3, y: 4.3, width: 2.4, height: 2.4)), with: fill)

        case "vibe":
            let v = Path { p in
                p.move(to: CGPoint(x: 5.5, y: 6.5))
                p.addLine(to: CGPoint(x: 12, y: 18))
                p.addLine(to: CGPoint(x: 18.5, y: 6.5))
            }
            ctx.stroke(v, with: fill, style: stroke)

        case "muse":
            ctx.stroke(Path(ellipseIn: CGRect(x: 4.5, y: 4.5, width: 15, height: 15)), with: fill, style: fineStroke)
            let plus = Path { p in
                p.move(to: CGPoint(x: 12, y: 8.5))
                p.addLine(to: CGPoint(x: 12, y: 15.5))
                p.move(to: CGPoint(x: 8.5, y: 12))
                p.addLine(to: CGPoint(x: 15.5, y: 12))
            }
            ctx.stroke(plus, with: fill, style: fineStroke)

        case "amp":
            let bolt = Path { p in
                p.move(to: CGPoint(x: 13.2, y: 4))
                p.addLine(to: CGPoint(x: 6.5, y: 13))
                p.addLine(to: CGPoint(x: 11.5, y: 13))
                p.addLine(to: CGPoint(x: 10.8, y: 20))
                p.addLine(to: CGPoint(x: 17.5, y: 11))
                p.addLine(to: CGPoint(x: 12.5, y: 11))
                p.closeSubpath()
            }
            ctx.stroke(bolt, with: fill, style: stroke)

        case "omp", "pi":
            let piPath = Path { p in
                p.move(to: CGPoint(x: 5, y: 7.2))
                p.addLine(to: CGPoint(x: 19, y: 7.2))
                p.move(to: CGPoint(x: 9.2, y: 7.2))
                p.addLine(to: CGPoint(x: 9.2, y: 18))
                p.move(to: CGPoint(x: 14.8, y: 7.2))
                p.addLine(to: CGPoint(x: 14.8, y: 15.5))
                p.addQuadCurve(to: CGPoint(x: 17.2, y: 18), control: CGPoint(x: 14.8, y: 18))
            }
            ctx.stroke(piPath, with: fill, style: stroke)

        case "opencode":
            let code = Path { p in
                p.move(to: CGPoint(x: 8.5, y: 7))
                p.addLine(to: CGPoint(x: 4, y: 12))
                p.addLine(to: CGPoint(x: 8.5, y: 17))
                p.move(to: CGPoint(x: 15.5, y: 7))
                p.addLine(to: CGPoint(x: 20, y: 12))
                p.addLine(to: CGPoint(x: 15.5, y: 17))
                p.move(to: CGPoint(x: 13.2, y: 6))
                p.addLine(to: CGPoint(x: 10.8, y: 18))
            }
            ctx.stroke(code, with: fill, style: stroke)

        case "cline":
            let c = Path { p in
                p.addArc(center: CGPoint(x: 12, y: 12), radius: 6.2, startAngle: .degrees(-38), endAngle: .degrees(38), clockwise: true)
                p.move(to: CGPoint(x: 12, y: 12))
                p.addLine(to: CGPoint(x: 18.5, y: 12))
            }
            ctx.stroke(c, with: fill, style: stroke)

        case "kilo":
            let k = Path { p in
                p.move(to: CGPoint(x: 6.5, y: 5.5))
                p.addLine(to: CGPoint(x: 6.5, y: 18.5))
                p.move(to: CGPoint(x: 16.5, y: 6))
                p.addLine(to: CGPoint(x: 9.7, y: 12))
                p.addLine(to: CGPoint(x: 16.5, y: 18))
                p.move(to: CGPoint(x: 6.5, y: 12))
                p.addLine(to: CGPoint(x: 9.7, y: 12))
            }
            ctx.stroke(k, with: fill, style: stroke)

        case "goose":
            let g = Path { p in
                p.move(to: CGPoint(x: 7, y: 16.5))
                p.addCurve(to: CGPoint(x: 13, y: 10), control1: CGPoint(x: 7, y: 12.5), control2: CGPoint(x: 9.5, y: 10))
                p.addLine(to: CGPoint(x: 15.5, y: 10))
                p.addArc(center: CGPoint(x: 15.5, y: 8), radius: 2, startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
                p.addLine(to: CGPoint(x: 13.7, y: 6))
                p.move(to: CGPoint(x: 5.5, y: 18))
                p.addLine(to: CGPoint(x: 18, y: 18))
            }
            ctx.stroke(g, with: fill, style: stroke)

        case "hermes":
            let h = Path { p in
                p.move(to: CGPoint(x: 5.5, y: 9.5))
                p.addLine(to: CGPoint(x: 12, y: 6))
                p.addLine(to: CGPoint(x: 18.5, y: 9.5))
                p.addLine(to: CGPoint(x: 12, y: 13))
                p.closeSubpath()
                p.move(to: CGPoint(x: 5.5, y: 14.5))
                p.addLine(to: CGPoint(x: 12, y: 18))
                p.addLine(to: CGPoint(x: 18.5, y: 14.5))
            }
            ctx.stroke(h, with: fill, style: stroke)

        case "openclaw":
            let claw = Path { p in
                p.move(to: CGPoint(x: 8, y: 6.5))
                p.addLine(to: CGPoint(x: 5.5, y: 12))
                p.addLine(to: CGPoint(x: 8, y: 17.5))
                p.move(to: CGPoint(x: 12, y: 5.5))
                p.addLine(to: CGPoint(x: 12, y: 18.5))
                p.move(to: CGPoint(x: 16, y: 6.5))
                p.addLine(to: CGPoint(x: 18.5, y: 12))
                p.addLine(to: CGPoint(x: 16, y: 17.5))
            }
            ctx.stroke(claw, with: fill, style: stroke)

        default:
            // Standard `custom` plug glyph
            let plug = Path { p in
                p.move(to: CGPoint(x: 9, y: 4))
                p.addLine(to: CGPoint(x: 9, y: 8))
                p.move(to: CGPoint(x: 15, y: 4))
                p.addLine(to: CGPoint(x: 15, y: 8))
                p.move(to: CGPoint(x: 6, y: 8))
                p.addLine(to: CGPoint(x: 18, y: 8))
                p.addLine(to: CGPoint(x: 18, y: 11.5))
                p.addArc(center: CGPoint(x: 12, y: 11.5), radius: 6, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
                p.closeSubpath()
                p.move(to: CGPoint(x: 12, y: 17.5))
                p.addLine(to: CGPoint(x: 12, y: 20))
            }
            ctx.stroke(plug, with: fill, style: stroke)
        }
    }
}
#endif

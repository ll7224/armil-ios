---
name: Armil
description: Minimalist iOS engineering cockpit — 90% neutral monochrome space with 10% single accent, strict 4pt grid, flat single-layer surfaces, and Keystone Joint geometric iconography.
colors:
  canvas: "#ffffff"
  surface: "#f5f5f7"
  surface-hover: "#ececef"
  border: "#e5e5e7"
  text-primary: "#181818"
  text-secondary: "#6a6a6a"
  text-inverse: "#ffffff"
  accent: "#1f5fae"
  accent-soft: "rgba(31, 95, 174, 0.08)"
  on-accent: "#ffffff"
  stop: "#c9362c"
  on-stop: "#ffffff"
  scrim: "rgba(24, 24, 24, 0.24)"
  canvas-dark: "#111112"
  surface-dark: "#1c1c1e"
  surface-hover-dark: "#262629"
  border-dark: "#2c2c2e"
  text-primary-dark: "#f5f5f7"
  text-secondary-dark: "#a1a1a6"
  accent-dark: "#6eb2ff"
  accent-soft-dark: "rgba(110, 178, 255, 0.12)"
  on-accent-dark: "#111112"
  stop-dark: "#ff7866"
  on-stop-dark: "#111112"
  scrim-dark: "rgba(0, 0, 0, 0.52)"
typography:
  title:
    fontFamily: "Geist, -apple-system, PingFang SC, sans-serif"
    fontSize: "18pt"
    fontWeight: 600
    lineHeight: 1.35
  title-strong:
    fontFamily: "Geist, -apple-system, PingFang SC, sans-serif"
    fontSize: "18pt"
    fontWeight: 700
    lineHeight: 1.35
  body-lg:
    fontFamily: "Geist, -apple-system, PingFang SC, sans-serif"
    fontSize: "16pt"
    fontWeight: 400
    lineHeight: 1.5
  body-lg-medium:
    fontFamily: "Geist, -apple-system, PingFang SC, sans-serif"
    fontSize: "16pt"
    fontWeight: 500
    lineHeight: 1.5
  body:
    fontFamily: "Geist, -apple-system, PingFang SC, sans-serif"
    fontSize: "14pt"
    fontWeight: 400
    lineHeight: 1.5
  body-medium:
    fontFamily: "Geist, -apple-system, PingFang SC, sans-serif"
    fontSize: "14pt"
    fontWeight: 500
    lineHeight: 1.5
  code:
    fontFamily: "Geist Mono, SF Mono, ui-monospace, monospace"
    fontSize: "14pt"
    fontWeight: 400
    lineHeight: 1.5
rounded:
  sm: "8pt"
  md: "12pt"
  lg: "16pt"
  xl: "24pt"
  2xl: "32pt"
  max: "40pt"
spacing:
  unit: "4pt"
  xs: "8pt"
  sm: "12pt"
  md: "16pt"
  lg: "24pt"
  xl: "36pt"
---

# Design System: Armil (iOS)

> Mandatory visual and interaction specification for all SwiftUI screens, components, launch views, and assets in Armil.

## 1. Creative North Star & Color Discipline

- **90/10 Neutral Order**: 90% of every screen stays pure white / neutral light gray (`#FFFFFF` / `#F5F5F7`) or deep charcoal (`#111112` / `#1C1C1E`), reserving at most 10% for the single accent (`#1F5FAE` light / `#6EB2FF` dark).
- **Functional Stop Red**: `--stop` (`#C9362C` light / `#FF7866` dark) is strictly reserved for **Interrupt**, **Tool Approval warning**, **Bypass-Permissions confirmation**, and **Offline/409 error banners**. Structured questions from agents MUST use neutral surfaces — never warning red.
- **Zero Gradients & Zero Drop Shadows**: No gradient fills, no neon glows, no elevated card drop shadows. Sheets and dialogs separate from background using a single `1pt` hairline border and soft scrim (`0.24` light / `0.52` dark).
- **WCAG AA Contrast**: Every interactive label, tag, and monochrome metadata text must achieve ≥ `4.5:1` contrast in both Light and Dark mode (`#6A6A6A` on `#FFFFFF` and `#A1A1A6` on `#111112`).

## 2. Typography & Copy Discipline

- **Bundled Fonts**: Bundle `Geist` (Regular / Medium / Semibold / Bold) and `Geist Mono` (Regular) locally in the app bundle with system CJK fallback (`PingFang SC`) and Dynamic Type scaling support.
- **Strict 3-Step Ramp**: Only `18pt` (titles/wordmark), `16pt` (primary body/messages), and `14pt` (metadata, mono tokens, controls). Tabular numerals (`fontFeature(.monospacedDigit)`) for timers, latencies, and diff stats.
- **No Taglines or Explanatory Filler**: Zero marketing slogans, hero subtitles, or onboarding carousels. Hierarchy comes from alignment, weight, luminance, and whitespace alone.
- **International Open-Source Terminology**: Clean developer terms in English and Chinese (`Queue / 待办`, `Chat / 对话`, `Model & Agent / 模型与引擎`, `Effort / 思考强度`, `Diff / 改动`, `Approve / Deny`, `Accept / Follow up`, `Interrupt / 打断`).

## 3. Layout, Touch Targets & Safe Areas

- **4pt Hard Grid**: Every padding, margin, and gap is an integer multiple of `4pt`.
- **Flat Single-Layer Surfaces**: Never nest bordered boxes inside bordered cards. Separate rows with `8pt`–`12pt` spacing and soft `surface` fills instead of horizontal divider rules.
- **Touch Targets**: Every interactive control MUST meet ≥ `44 × 44pt` hit area.
- **Bottom Safe Area**: Reserve `36pt` clear above the iOS Home Indicator for every primary bottom action, composer bar, and sheet footer.
- **Scaled Radii (`8pt`–`40pt`)**: Small pills/tags `8pt`, controls/rows `12pt`, overlays/viewfinders `16pt`, Focus Stack sheet `20pt`, bottom sheets `24pt`.

## 4. Iconography & Brand Mark System

### UI Icons
- Follow **Reicon** geometry (`18pt` glyph, `1.5pt` stroke width, centered inside a `24 × 24pt` transparent bounding box).

### Four-Level Keystone Joint (`assets/icons/`)
Architectural geometric interlocking bars representing precision control:

| Level | Files | Usage |
|---|---|---|
| **Ⅰ Elevation · Beam** | `1_light.svg`, `1_dark.svg` | Monochrome mark & documentation header |
| **Ⅱ Plan · Core** | `2_light.svg`, `2_dark.svg` | Small in-app glyphs (`≤ 32pt`) & notification badge |
| **Ⅲ Isometric · Keystone ★** | `3_light.svg`, `3_dark.svg`, `3layers_*.svg`, `ios_app_icon_1024.svg` | App Icon (3-layer `back / key / front` for Apple Liquid Glass) & Cold Launch Tenon-Drop animation |
| **Ⅳ Six-Bar · Unlock** | `4_light.svg`, `4_dark.svg` | First-Run Pairing hero (`72 × 72pt`) & About screen |

## 5. Launch & Motion Discipline

- **Pixel-Matched Cold Launch Handoff**: Static `UILaunchScreen` locks the `96 × 96pt` Level Ⅲ Keystone mark at exact geometric screen center (`centerX / centerY`). The SwiftUI launch view mounts at the identical `(centerX, centerY)` coordinate (top banners float independently without shifting the mark by even `1pt`).
- **Tenon-Drop Lock-In**: Center `key` bar translates `Y: -112pt → 0pt` over `420ms` with `cubic-bezier(0.22, 1, 0.36, 1)` ease-out on cold launch.
- **Reduce Motion (`UIAccessibility.isReduceMotionEnabled`)**: Instantly locks the keystone at `Y: 0pt` (`0ms`) and disables spring slide transitions across the app.
- **Center-Origin Slide-to-Confirm Rail**: Knob rests at horizontal center (`50%`); full travel to right (`≥ 84%`) approves/accepts, full travel to left (`≤ 16%`) denies/follows up; releasing early springs back to center. VoiceOver / keyboard exposes an explicit two-step confirm action with 2-second timeout.

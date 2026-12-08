import AppKit
import SwiftUI

// MARK: - Brand

enum Brand {
    static let ink = Color(red: 0.31, green: 0.36, blue: 0.98)
    static let violet = Color(red: 0.58, green: 0.34, blue: 0.97)
    static let rose = Color(red: 0.97, green: 0.40, blue: 0.62)
    static let amber = Color(red: 1.00, green: 0.70, blue: 0.30)
    static let deepInk = Color(red: 0.13, green: 0.13, blue: 0.38)

    static let gradient = LinearGradient(colors: [ink, violet], startPoint: .topLeading, endPoint: .bottomTrailing)
    /// Colors for the animated "thinking" ring.
    static let glow: [Color] = [ink, violet, rose, amber, ink]
}

// MARK: - Command styling

enum CommandStyle {
    private static let symbols: [String: String] = [
        "rewrite": "pencil.line",
        "workplace": "briefcase.fill",
        "corporate": "building.2.fill",
        "friendly": "face.smiling.inverse",
        "shorten": "scissors",
        "humor": "theatermasks.fill",
        "voice-message": "text.bubble.fill",
        "voice-reply": "arrowshape.turn.up.left.fill",
        "voice-edit": "waveform",
        "translate-es-formal": "person.crop.circle.badge.checkmark",
        "translate-en-casual": "bubble.left.and.bubble.right.fill",
        "show-en-casual": "bubble.left.and.bubble.right.fill",
        "positive": "hand.thumbsup.fill",
        "negative": "hand.thumbsdown.fill",
        "summarize": "text.append",
        "bullets": "list.bullet",
        "questions": "questionmark.bubble.fill",
        "improve": "wand.and.stars",
        "expand": "arrow.up.left.and.arrow.down.right",
        "title": "textformat.size",
        "keypoints": "list.star",
    ]

    /// Globes for generated "translate-<code>" / "show-<code>" commands, by where the language is spoken.
    private static let languageSymbols: [String: String] = [
        "en": "character.bubble.fill",
        "es": "globe.americas.fill", "pt": "globe.americas.fill",
        "fa": "globe.asia.australia.fill", "ar": "globe.asia.australia.fill", "he": "globe.asia.australia.fill",
        "zh": "globe.asia.australia.fill", "ja": "globe.asia.australia.fill", "ko": "globe.asia.australia.fill",
        "hi": "globe.central.south.asia.fill", "ur": "globe.central.south.asia.fill", "bn": "globe.central.south.asia.fill",
        "tr": "globe.europe.africa.fill", "de": "globe.europe.africa.fill", "fr": "globe.europe.africa.fill",
        "it": "globe.europe.africa.fill", "ru": "globe.europe.africa.fill", "nl": "globe.europe.africa.fill",
    ]

    static func symbol(for id: String) -> String {
        if let symbol = symbols[id] { return symbol }
        if id.hasPrefix("voice-translate-") { return "mic.fill" }
        for prefix in ["translate-", "show-"] where id.hasPrefix(prefix) {
            return languageSymbols[String(id.dropFirst(prefix.count))] ?? "globe"
        }
        return "sparkles"
    }

    static func tint(for group: String) -> Color {
        switch group {
        case "Rewrite": return Brand.ink
        case "Translate": return Color(red: 0.12, green: 0.68, blue: 0.62)
        case "Reply": return Color(red: 0.98, green: 0.55, blue: 0.20)
        case "Show": return Color(red: 0.16, green: 0.52, blue: 0.92)
        case "Voice": return Color(red: 0.95, green: 0.27, blue: 0.38)
        default: return Brand.violet
        }
    }

    static func symbol(forGroup group: String) -> String {
        switch group {
        case "Rewrite": return "pencil.line"
        case "Translate": return "translate"
        case "Reply": return "arrowshape.turn.up.left.fill"
        case "Show": return "eye.fill"
        case "Voice": return "mic.fill"
        default: return "wand.and.rays"
        }
    }
}

// MARK: - Small components

/// A rounded-square icon tile, like System Settings' sidebar icons.
struct IconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                tint.gradient,
                in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
    }
}

/// A single keyboard key.
struct KeyCap: View {
    let label: String
    var compact = false

    var body: some View {
        Text(label)
            .font(.system(size: compact ? 10 : 11.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary.opacity(0.85))
            .lineLimit(1)
            .fixedSize()
            .frame(minWidth: compact ? 16 : 20, minHeight: compact ? 16 : 20)
            .padding(.horizontal, label.count > 1 ? 5 : 2)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.background.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
            .shadow(color: .black.opacity(0.08), radius: 0, y: 1)
    }
}

/// A shortcut drawn as separate keycaps: ⌥ ⇧ R.
struct Keycaps: View {
    let shortcut: Shortcut
    var compact = false

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { KeyCap(label: $0.element, compact: compact) }
        }
    }

    private var tokens: [String] {
        var result: [String] = []
        var rest = Substring(shortcut.display)
        while let first = rest.first, "⌃⌥⇧⌘".contains(first) {
            result.append(String(first))
            rest = rest.dropFirst()
        }
        if !rest.isEmpty { result.append(String(rest)) }
        return result
    }
}

/// A capsule showing whether something is set up.
struct StatusPill: View {
    let title: String
    let ok: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
            Text(title)
        }
        .font(.system(size: 11.5, weight: .medium))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill((ok ? Color.green : Color.orange).opacity(0.12)))
    }
}

// MARK: - App mark

/// Nib's app icon artwork: a pen nib on an ink gradient squircle.
struct NibMark: View {
    var size: CGFloat = 64

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [Brand.deepInk, Brand.ink, Brand.violet],
                                      startPoint: .bottomLeading, endPoint: .topTrailing))
            // Soft light from the top-left, like ink catching light.
            shape.fill(RadialGradient(colors: [.white.opacity(0.35), .clear],
                                      center: UnitPoint(x: 0.25, y: 0.12),
                                      startRadius: 0, endRadius: size * 0.75))
            // A warm glow under the nib.
            Circle()
                .fill(RadialGradient(colors: [Brand.rose.opacity(0.55), .clear],
                                     center: .center, startRadius: 0, endRadius: size * 0.42))
                .frame(width: size * 0.9, height: size * 0.9)
                .offset(x: size * 0.18, y: size * 0.22)
                .blendMode(.screen)
            // A wet ink stroke leaving the tip.
            InkStroke()
                .stroke(LinearGradient(colors: [Brand.amber, Brand.rose], startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: size * 0.045, lineCap: .round))
                .frame(width: size, height: size)
            NibShape()
                .fill(LinearGradient(colors: [.white, Color(white: 0.86)], startPoint: .top, endPoint: .bottom),
                      style: FillStyle(eoFill: true))
                .frame(width: size * 0.34, height: size * 0.56)
                .shadow(color: Brand.deepInk.opacity(0.45), radius: size * 0.03, y: size * 0.02)
                .rotationEffect(.degrees(32))
                .offset(x: size * 0.03, y: -size * 0.06)
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.05)],
                                              startPoint: .top, endPoint: .bottom),
                               lineWidth: max(1, size * 0.008))
        }
        .frame(width: size, height: size)
        .clipShape(shape)
    }
}

/// A fountain-pen nib pointing down, with its slit and breather hole cut out.
struct NibShape: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height) }
        var path = Path()
        path.move(to: p(0.5, 1.0))
        path.addCurve(to: p(0.92, 0.30), control1: p(0.66, 0.80), control2: p(0.92, 0.55))
        path.addLine(to: p(0.92, 0.10))
        path.addQuadCurve(to: p(0.08, 0.10), control: p(0.5, -0.04))
        path.addLine(to: p(0.08, 0.30))
        path.addCurve(to: p(0.5, 1.0), control1: p(0.08, 0.55), control2: p(0.34, 0.80))
        path.closeSubpath()
        // Collar line, breather hole and slit (cut out via even-odd fill).
        path.addRect(CGRect(x: rect.minX + 0.08 * rect.width, y: rect.minY + 0.20 * rect.height,
                            width: 0.84 * rect.width, height: 0.035 * rect.height))
        let hole = 0.085 * rect.width
        path.addEllipse(in: CGRect(x: p(0.5, 0.47).x - hole, y: p(0.5, 0.47).y - hole, width: hole * 2, height: hole * 2))
        path.addRect(CGRect(x: p(0.5, 0.5).x - 0.018 * rect.width, y: p(0.5, 0.5).y,
                            width: 0.036 * rect.width, height: 0.47 * rect.height))
        return path
    }
}

/// A short handwritten swoosh starting under the nib's tip.
private struct InkStroke: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height) }
        var path = Path()
        path.move(to: p(0.34, 0.735))
        path.addCurve(to: p(0.56, 0.72), control1: p(0.40, 0.80), control2: p(0.48, 0.80))
        path.addCurve(to: p(0.76, 0.70), control1: p(0.62, 0.66), control2: p(0.70, 0.66))
        return path
    }
}

/// The full 1024×1024 icon canvas, following the macOS icon grid (824pt body + shadow).
struct NibAppIcon: View {
    var body: some View {
        NibMark(size: 824)
            .shadow(color: .black.opacity(0.28), radius: 18, y: 12)
            .frame(width: 1024, height: 1024)
    }
}

// MARK: - Glass

extension View {
    /// Liquid Glass on macOS 26+, a material background before that.
    @ViewBuilder
    func nibGlass(cornerRadius: CGFloat) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08)))
        }
    }

    @ViewBuilder
    func nibButtonStyle(prominent: Bool) -> some View {
        if #available(macOS 26.0, *) {
            if prominent { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
        }
    }
}

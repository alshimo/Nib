import AppKit
import SwiftUI

enum IndicatorPhase: Equatable {
    case working(String)
    /// Recording speech; shows live levels and a Done button.
    case recording(String)
    case done(String)
    case failed(String)
    /// A result to read, copy or paste: "show" commands, copied results,
    /// or when focus moved away so Nib didn't paste.
    case result(ResultCard)

    var isWorking: Bool { if case .working = self { return true } else { return false } }
    var isRecording: Bool { if case .recording = self { return true } else { return false } }
    /// Changing kind restarts the timer.
    var kind: Int {
        switch self { case .working: 0; case .recording: 1; case .done: 2; case .failed: 3; case .result: 4 }
    }
    var isCard: Bool { if case .result = self { return true } else { return false } }
}

struct ResultCard: Equatable {
    var text: String
    var title: String
    var reason: String? = nil
    /// The text the command ran on, offered as "Copy Original".
    var original: String? = nil
    /// Offer "Paste", which replaces the selection in the app the command ran in.
    var canPaste = false
    /// Right-to-left result (Persian), so it reads naturally.
    /// True when at least a quarter of the letters are Persian/Arabic/Hebrew, so mixed text
    /// with English names, @mentions and product terms still counts.
    var isRightToLeft: Bool { Self.isRightToLeft(text) }

    static func isRightToLeft(_ text: String) -> Bool {
        var rtl = 0, letters = 0
        for scalar in text.unicodeScalars where CharacterSet.letters.contains(scalar) {
            letters += 1
            if (0x0590...0x08FF).contains(scalar.value) || (0xFB1D...0xFEFC).contains(scalar.value) { rtl += 1 }
        }
        return rtl >= 2 && rtl * 4 >= letters
    }

    /// The text as displayed. Each paragraph's direction comes from its first strong letter, so a
    /// Persian line starting with "@here" or an English name would lay out left to right. A leading
    /// right-to-left mark on every line makes the whole paragraph right to left.
    var displayText: String {
        guard isRightToLeft else { return text }
        return text.components(separatedBy: "\n").map { "\u{200F}" + $0 }.joined(separator: "\n")
    }
}

@MainActor
final class IndicatorModel: ObservableObject {
    @Published var phase: IndicatorPhase = .working("")
    @Published var symbol = "pencil.tip"
    @Published var tint = Brand.ink
    @Published var startedAt = Date()
    /// Recent microphone levels (0…1), oldest first.
    @Published var levels: [CGFloat] = Array(repeating: 0, count: IndicatorModel.barCount)
    static let barCount = 18
}

/// A panel that floats near the selection and never takes focus from the app you're typing in.
private final class IndicatorPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class Indicator {
    static let shared = Indicator()

    var onCancel: (() -> Void)?
    var onFinishRecording: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onPaste: ((String) -> Void)?

    let model = IndicatorModel()
    private var anchor: NSRect?
    private var hideWork: DispatchWorkItem?
    private var generation = 0
    private lazy var hosting = NSHostingView(rootView: IndicatorView(
        model: model,
        cancel: { [weak self] in self?.onCancel?() },
        copy: { text in
            TextBridge.copyToClipboard(text)
            Indicator.shared.show(.done("Copied to clipboard"))
        },
        paste: { [weak self] text in self?.onPaste?(text) },
        dismiss: { [weak self] in self?.hide() },
        openSettings: { [weak self] in self?.hide(); self?.onOpenSettings?() },
        finishRecording: { [weak self] in self?.onFinishRecording?() }
    ))

    private lazy var panel: IndicatorPanel = {
        let panel = IndicatorPanel(contentRect: .zero,
                                   styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = hosting
        return panel
    }()

    /// - Parameters:
    ///   - symbol/tint: the command's icon, shown while working.
    func show(_ phase: IndicatorPhase, anchor newAnchor: NSRect? = nil,
              symbol: String? = nil, tint: Color? = nil) {
        if let newAnchor { anchor = newAnchor }
        hideWork?.cancel()
        generation += 1
        let wasVisible = panel.isVisible && panel.alphaValue > 0.5

        if phase.kind != model.phase.kind || !wasVisible {
            model.startedAt = Date()
            switch phase {
            case .done, .result: Sounds.play(.success)
            case .failed: Sounds.play(.failure)
            default: break
            }
        }
        if phase.isRecording && !model.phase.isRecording {
            model.levels = Array(repeating: 0, count: IndicatorModel.barCount)
        }
        withAnimation(.spring(duration: 0.4, bounce: 0.25)) {
            if let symbol { model.symbol = symbol }
            if let tint { model.tint = tint }
            model.phase = phase
        }

        hosting.layoutSubtreeIfNeeded()
        let target = frame(for: hosting.fittingSize)
        if wasVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(target, display: true)
            }
        } else {
            panel.setFrame(target, display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                panel.animator().alphaValue = 1
            }
        }

        switch phase {
        case .done: scheduleHide(after: 1.1)
        case .failed: scheduleHide(after: 6)
        case .working, .recording, .result: break
        }
    }

    func pushLevel(_ level: CGFloat) {
        var levels = model.levels
        levels.removeFirst()
        levels.append(level)
        model.levels = levels
    }

    func hide() {
        hideWork?.cancel()
        generation += 1
        let current = generation
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.panel.orderOut(nil)
                self.anchor = nil
            }
        })
    }

    private func scheduleHide(after seconds: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Below the selection when we know where it is, otherwise next to the pointer.
    private func frame(for size: NSSize) -> NSRect {
        let gap: CGFloat = 2 // the view already has padding for its shadow
        let target = anchor ?? NSRect(origin: NSEvent.mouseLocation, size: .zero).offsetBy(dx: 8, dy: -8)
        let screen = NSScreen.screens.first { $0.frame.intersects(target.insetBy(dx: -1, dy: -1)) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame

        var origin = NSPoint(x: target.minX - IndicatorView.outerPadding,
                             y: target.minY - gap - size.height)
        if origin.y < visible.minY { origin.y = target.maxY + gap } // no room below: go above
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        return NSRect(origin: origin, size: size)
    }
}

// MARK: - View

struct IndicatorView: View {
    static let outerPadding: CGFloat = 16

    @ObservedObject var model: IndicatorModel
    let cancel: () -> Void
    let copy: (String) -> Void
    var paste: (String) -> Void = { _ in }
    let dismiss: () -> Void
    let openSettings: () -> Void
    var finishRecording: () -> Void = {}

    private let radius: CGFloat = 19

    var body: some View {
        content
            .padding(.leading, model.phase.isCard ? 14 : 7)
            .padding(.trailing, model.phase.isCard ? 14 : 10)
            .padding(.vertical, model.phase.isCard ? 14 : 6)
            .frame(minHeight: 38)
            .nibGlass(cornerRadius: model.phase.isCard ? 22 : radius)
            .overlay {
                if model.phase.isWorking {
                    ThinkingRing(cornerRadius: radius).transition(.opacity)
                } else if model.phase.isRecording {
                    RecordingRing(cornerRadius: radius).transition(.opacity)
                }
            }
            .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
            .padding(Self.outerPadding)
            .fixedSize()
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .working(let message):
            HStack(spacing: 9) {
                badge
                Text(message).font(.system(size: 13, weight: .medium)).fixedSize()
                TimelineView(.periodic(from: model.startedAt, by: 0.1)) { context in
                    Text(String(format: "%.1fs", max(0, context.date.timeIntervalSince(model.startedAt))))
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                Button(action: cancel) { KeyCap(label: "esc", compact: true) }
                    .buttonStyle(.plain)
                    .help("Cancel")
            }
        case .recording(let message):
            HStack(spacing: 9) {
                badge
                Text(message).font(.system(size: 13, weight: .medium)).fixedSize()
                LevelBars(levels: model.levels)
                TimelineView(.periodic(from: model.startedAt, by: 0.5)) { context in
                    let seconds = Int(max(0, context.date.timeIntervalSince(model.startedAt)))
                    Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Button("Done", action: finishRecording)
                    .controlSize(.small)
                    .nibButtonStyle(prominent: true)
                Button(action: cancel) { KeyCap(label: "esc", compact: true) }
                    .buttonStyle(.plain)
                    .help("Cancel and discard the recording")
            }
        case .done(let message):
            HStack(spacing: 9) {
                badge
                Text(message).font(.system(size: 13, weight: .medium)).fixedSize()
            }
        case .failed(let message):
            HStack(spacing: 9) {
                badge
                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .frame(maxWidth: 300, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
                if message.contains("Settings") {
                    Button("Settings", action: openSettings).controlSize(.small).nibButtonStyle(prominent: false)
                }
                Button(action: dismiss) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        case .result(let card):
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    badge
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.title).font(.system(size: 13, weight: .semibold))
                        if let reason = card.reason {
                            Text(reason).font(.system(size: 11.5)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, card.reason == nil ? 4 : 0)
                    Spacer(minLength: 8)
                    Button(action: dismiss) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                ScrollView {
                    Text(card.displayText)
                        .font(.system(size: 13.5))
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .multilineTextAlignment(card.isRightToLeft ? .trailing : .leading)
                        .environment(\.layoutDirection, card.isRightToLeft ? .rightToLeft : .leftToRight)
                        .frame(maxWidth: .infinity, alignment: card.isRightToLeft ? .trailing : .leading)
                        .padding(10)
                }
                .frame(maxHeight: card.canPaste ? 320 : 200)
                .fixedSize(horizontal: false, vertical: true)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                HStack(spacing: 8) {
                    if let original = card.original {
                        Button { copy(original) } label: { Label("Original", systemImage: "text.quote") }
                            .nibButtonStyle(prominent: false)
                            .help("Copy the original text")
                    }
                    Spacer()
                    if card.canPaste {
                        Button { paste(card.text) } label: { Label("Replace", systemImage: "arrow.down.doc") }
                            .nibButtonStyle(prominent: false)
                            .help("Replace your selection with this text")
                    } else {
                        Button("Dismiss", action: dismiss).nibButtonStyle(prominent: false)
                    }
                    Button { copy(card.text) } label: { Label("Copy", systemImage: "doc.on.doc") }
                        .nibButtonStyle(prominent: true)
                        .keyboardShortcut(.defaultAction)
                }
                .controlSize(.regular)
            }
            .frame(width: 380)
        }
    }

    /// The round icon on the left; morphs between the command icon, ✓ and ⚠︎.
    private var badge: some View {
        let (symbol, tint): (String, Color) = {
            switch model.phase {
            case .working: return (model.symbol, model.tint)
            case .recording: return ("mic.fill", .red)
            case .done: return ("checkmark", .green)
            case .failed: return ("exclamationmark", .orange)
            case .result(let card): return (card.canPaste ? model.symbol : "doc.on.clipboard.fill", model.tint)
            }
        }()
        return ZStack {
            Circle().fill(tint.gradient)
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, options: .repeating, isActive: model.phase.isWorking || model.phase.isRecording)
        }
        .frame(width: 26, height: 26)
        .shadow(color: tint.opacity(0.35), radius: 4, y: 1)
    }
}

/// A slowly rotating gradient outline, the "thinking" cue while a request runs.
private struct ThinkingRing: View {
    let cornerRadius: CGFloat

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let angle = Angle.degrees(t.truncatingRemainder(dividingBy: 2.6) / 2.6 * 360)
            let gradient = AngularGradient(colors: Brand.glow, center: .center, angle: angle)
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            ZStack {
                shape.strokeBorder(gradient, lineWidth: 4).blur(radius: 7).opacity(0.55)
                shape.strokeBorder(gradient, lineWidth: 1.5)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Live microphone level bars.
private struct LevelBars: View {
    let levels: [CGFloat]

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(Color.red.opacity(0.45 + 0.55 * level))
                    .frame(width: 2.5, height: 3 + level * 17)
            }
        }
        .frame(height: 20)
        .animation(.linear(duration: 0.08), value: levels)
    }
}

/// A soft red outline that breathes while recording.
private struct RecordingRing: View {
    let cornerRadius: CGFloat

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let pulse = 0.35 + 0.3 * (0.5 + 0.5 * sin(t * 3))
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            ZStack {
                shape.strokeBorder(Color.red, lineWidth: 4).blur(radius: 7).opacity(pulse)
                shape.strokeBorder(Color.red.opacity(0.8), lineWidth: 1.2)
            }
        }
        .allowsHitTesting(false)
    }
}

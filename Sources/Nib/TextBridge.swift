import AppKit
import ApplicationServices
import Carbon

/// Where the user was when they pressed the shortcut.
struct TargetContext {
    let pid: pid_t
    let appName: String
    let window: AXUIElement?
    let focused: AXUIElement?
    /// Selected text as Accessibility reports it (may be empty in Electron/web apps).
    let accessibilityText: String
    /// On-screen rect of the selection, in Cocoa (bottom-left origin) coordinates.
    let anchor: NSRect?
}

struct SourceText {
    let text: String
    let fromClipboard: Bool
}

/// Reads the selection from the frontmost app and pastes results back into it.
@MainActor
enum TextBridge {
    // MARK: Accessibility helpers

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func selectionBounds(_ element: AXUIElement) -> NSRect? {
        guard let range = attribute(element, kAXSelectedTextRangeAttribute) else { return nil }
        var boundsValue: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXBoundsForRangeParameterizedAttribute as CFString, range, &boundsValue) == .success,
            let boundsValue, CFGetTypeID(boundsValue) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(boundsValue as! AXValue, .cgRect, &rect),
              rect.width > 0 || rect.height > 0,
              rect.width < 10_000, rect.height < 10_000 else { return nil }
        // AX uses a top-left origin relative to the primary screen.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    // MARK: Capture

    /// Fast, synchronous snapshot of the frontmost app's focus and selection.
    static func inspectFrontmost() -> TargetContext? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 1.0)
        let focused = element(appElement, kAXFocusedUIElementAttribute)
        let window = element(appElement, kAXFocusedWindowAttribute)
        let text = focused.flatMap { attribute($0, kAXSelectedTextAttribute) as? String } ?? ""
        return TargetContext(
            pid: app.processIdentifier,
            appName: app.localizedName ?? "the app",
            window: window,
            focused: focused,
            accessibilityText: text,
            anchor: focused.flatMap(selectionBounds)
        )
    }

    private static let persian = try! NSRegularExpression(pattern: "[\\u0600-\\u06FF]")
    private static let latin = try! NSRegularExpression(pattern: "[A-Za-z]")

    static func isMixedPersianLatin(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return persian.firstMatch(in: text, range: range) != nil && latin.firstMatch(in: text, range: range) != nil
    }

    /// Resolves the text to process: Accessibility selection, then a real ⌘C,
    /// then the clipboard.
    static func resolveSource(_ context: TargetContext, preferCopyForMixedScript: Bool,
                              allowClipboard: Bool = true) async -> SourceText? {
        let axText = context.accessibilityText.trimmingCharacters(in: .whitespacesAndNewlines)
        let needsCopy = axText.isEmpty || (preferCopyForMixedScript && isMixedPersianLatin(axText))
        if !needsCopy { return SourceText(text: axText, fromClipboard: false) }

        if let copied = await copySelection()?.trimmingCharacters(in: .whitespacesAndNewlines), !copied.isEmpty {
            return SourceText(text: copied, fromClipboard: false)
        }
        if !axText.isEmpty { return SourceText(text: axText, fromClipboard: false) }
        guard allowClipboard else { return nil }

        if let clip = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
            return SourceText(text: clip, fromClipboard: true)
        }
        return nil
    }

    /// Sends ⌘C, waits for the pasteboard to change, then restores the user's clipboard.
    static func copySelection() async -> String? {
        await waitForModifierRelease()
        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot(pasteboard)
        let before = pasteboard.changeCount
        postKeystroke(CGKeyCode(kVK_ANSI_C), flags: .maskCommand)

        var changed = false
        for _ in 0..<60 { // up to ~600 ms; Electron apps can be slow
            try? await Task.sleep(nanoseconds: 10_000_000)
            if pasteboard.changeCount != before { changed = true; break }
        }
        guard changed else { return nil }
        // Apps can write several representations after clearing; give them a moment.
        try? await Task.sleep(nanoseconds: 30_000_000)
        let text = pasteboard.string(forType: .string)
        snapshot.restore(to: pasteboard)
        return text
    }

    // MARK: Delivery

    /// True when the same app and window still have focus.
    static func targetStillFocused(_ context: TargetContext) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == context.pid else { return false }
        guard let originalWindow = context.window else { return true }
        let appElement = AXUIElementCreateApplication(context.pid)
        guard let currentWindow = element(appElement, kAXFocusedWindowAttribute) else { return true }
        return CFEqual(originalWindow, currentWindow)
    }

    /// Pastes with ⌘V, then restores the previous clipboard unless something new was copied.
    static func paste(_ text: String) async {
        await waitForModifierRelease()
        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot(pasteboard)

        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        // Ask clipboard managers (nspasteboard.org convention) not to record this.
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))
        pasteboard.writeObjects([item])
        let ours = pasteboard.changeCount

        postKeystroke(CGKeyCode(kVK_ANSI_V), flags: .maskCommand)
        // The target reads the pasteboard asynchronously; don't pull it away too early.
        try? await Task.sleep(nanoseconds: 450_000_000)
        if pasteboard.changeCount == ours { snapshot.restore(to: pasteboard) }
    }

    static func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: Keystrokes

    /// The shortcut's modifiers are usually still held when it fires; synthetic ⌘C
    /// would become ⌥⇧⌘C. Wait (briefly) for the user to let go.
    private static func waitForModifierRelease() async {
        let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskShift, .maskControl]
        for _ in 0..<80 {
            if CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private static func postKeystroke(_ key: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cgAnnotatedSessionEventTap)
        up?.post(tap: .cgAnnotatedSessionEventTap)
    }
}

/// A full copy of the pasteboard (every item and type), so rich content survives.
struct PasteboardSnapshot {
    private let items: [[(NSPasteboard.PasteboardType, Data)]]

    init(_ pasteboard: NSPasteboard) {
        items = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let restored = items.map { entries -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: type) }
            return item
        }
        pasteboard.writeObjects(restored)
    }
}

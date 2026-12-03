import AppKit
import SwiftUI

/// Design-review helpers:
///   Nib --render-icon <file.png>   writes the 1024×1024 app icon (used by the build)
///   Nib --snapshot <directory>     renders Settings pages and indicator states to PNGs
@MainActor
enum Snapshots {
    static var requestedDirectory: URL? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--snapshot"), args.count > index + 1 else { return nil }
        return URL(fileURLWithPath: args[index + 1], isDirectory: true)
    }

    static func renderIconIfRequested() -> Int32? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--render-icon"), args.count > index + 1 else { return nil }
        let renderer = ImageRenderer(content: NibAppIcon())
        renderer.scale = 1
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("Couldn't render the icon\n".utf8))
            return 1
        }
        do {
            try data.write(to: URL(fileURLWithPath: args[index + 1]))
            return 0
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    /// `--render-dmg-background <dir>`: writes background.png and background@2x.png
    /// for the disk image window (660×400 points).
    static func renderDMGBackgroundIfRequested() -> Int32? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--render-dmg-background"), args.count > index + 1 else { return nil }
        let directory = URL(fileURLWithPath: args[index + 1], isDirectory: true)
        for (scale, name) in [(1.0, "background.png"), (2.0, "background@2x.png")] {
            let renderer = ImageRenderer(content: DMGBackground())
            renderer.scale = scale
            guard let image = renderer.cgImage,
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
                  (try? data.write(to: directory.appendingPathComponent(name))) != nil else {
                FileHandle.standardError.write(Data("Couldn't render the DMG background\n".utf8))
                return 1
            }
        }
        return 0
    }

    static func render(into directory: URL, settingsWindow: @escaping (SettingsPage) -> NSWindow) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var jobs: [(String, () -> NSWindow)] = SettingsPage.allCases.map { page in
            ("settings-\(page.rawValue)", { settingsWindow(page) })
        }
        let model = IndicatorModel()
        let states: [(String, IndicatorPhase)] = [
            ("indicator-working", .working("Rewriting for workplace…")),
            ("indicator-done", .done("Text rewritten and pasted")),
            ("indicator-failed", .failed("OpenAI error 401: Incorrect API key provided. Check your key in Nib Settings.")),
            ("indicator-result", .result(ResultCard(text: "Hey, can you send me the report tomorrow? I need it for the client meeting.",
                                                    title: "Reply copied",
                                                    reason: "It’s on your clipboard. Paste it where you want to send it."))),
            ("indicator-show", .result(ResultCard(text: "سلام، می‌تونی گزارش رو فردا برام بفرستی؟ برای جلسه با مشتری لازمش دارم.",
                                                  title: "Persian translation",
                                                  original: "Hi, can you send me the report tomorrow? I need it for the client meeting.",
                                                  canPaste: true))),
            ("indicator-recording", .recording("Listening… ⌥⇧D to finish")),
        ]
        for (name, phase) in states {
            jobs.append((name, {
                model.phase = phase
                model.symbol = "briefcase.fill"
                model.startedAt = Date().addingTimeInterval(-1.4)
                model.levels = (0..<IndicatorModel.barCount).map { CGFloat(abs(sin(Double($0) * 0.7))) * 0.9 }
                let view = IndicatorView(model: model, cancel: {}, copy: { _ in }, dismiss: {}, openSettings: {})
                    .background(Color(nsColor: .windowBackgroundColor))
                let hosting = NSHostingView(rootView: view)
                hosting.layoutSubtreeIfNeeded()
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = hosting
                return window
            }))
        }
        run(jobs[...], directory: directory)
    }

    private static func run(_ jobs: ArraySlice<(String, () -> NSWindow)>, directory: URL) {
        guard let (name, make) = jobs.first else { NSApp.terminate(nil); return }
        let window = make()
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000)) // off-screen
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            let view = window.contentView?.superview ?? window.contentView!
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: directory.appendingPathComponent("\(name).png"))
            }
            window.orderOut(nil)
            run(jobs.dropFirst(), directory: directory)
        }
    }
}

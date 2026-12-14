import AppKit
import SwiftUI

/// Settings → About: version, updates, links and credits.
struct AboutPage: View {
    @ObservedObject private var updater = AppUpdater.shared
    @State private var copied = false

    private static let repo = URL(string: "https://github.com/alshimo/Nib")!

    private var version: String { updater.currentVersion }
    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }
    private var versionLine: String { "Nib \(version) (\(build))" }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    NibMark(size: 96)
                        .shadow(color: Brand.ink.opacity(0.35), radius: 14, y: 6)
                        .padding(.top, 8)
                    Text("Nib").font(.system(size: 28, weight: .bold, design: .rounded))
                    Text("Rewrite, translate and dictate text in any app.")
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Text("Version \(version)")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Build \(build)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(versionLine, forType: .string)
                            withAnimation { copied = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { withAnimation { copied = false } }
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11, weight: .semibold))
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .buttonStyle(.borderless)
                        .help("Copy version")
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(Brand.ink.opacity(0.10)))
                    .padding(.top, 2)

                    HStack(spacing: 8) {
                        Button { updater.checkForUpdates() } label: {
                            Label("Check for Updates", systemImage: "arrow.down.circle")
                        }
                        .nibButtonStyle(prominent: true)
                        .disabled(!updater.canCheckForUpdates)
                        Button { open("releases/tag/v\(version)") } label: {
                            Label("What’s New", systemImage: "sparkles")
                        }
                        .nibButtonStyle(prominent: false)
                    }
                    .padding(.top, 4)

                    if let date = updater.lastChecked {
                        Text("Last checked for updates \(date.formatted(.relative(presentation: .named))).")
                            .font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }

            Section("Links") {
                LinkRow(symbol: "chevron.left.forwardslash.chevron.right", tint: .gray,
                        title: "Source code", subtitle: "github.com/alshimo/Nib") { open("") }
                LinkRow(symbol: "list.bullet.rectangle.fill", tint: Brand.violet,
                        title: "All releases", subtitle: "Downloads and release notes") { open("releases") }
                LinkRow(symbol: "exclamationmark.bubble.fill", tint: .orange,
                        title: "Report a problem or suggest a feature",
                        subtitle: "Opens a new GitHub issue with your version filled in") { reportIssue() }
            }

            Section("Privacy") {
                SettingRow(symbol: "lock.fill", tint: .green, title: "Your text goes only to your AI provider",
                           subtitle: "Selected text and voice recordings are sent only to the AI provider you chose (OpenAI, xAI or OpenRouter), with your own key, and only when you run a command. API keys are stored in the Keychain; recordings are deleted after transcription.") {
                    EmptyView()
                }
            }

            Section {
                Text("Made by [alshimo](https://github.com/alshimo). Updates powered by [Sparkle](https://sparkle-project.org).")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .formStyle(.grouped)
    }

    private func open(_ path: String) {
        NSWorkspace.shared.open(path.isEmpty ? Self.repo : Self.repo.appendingPathComponent(path))
    }

    private func reportIssue() {
        var components = URLComponents(url: Self.repo.appendingPathComponent("issues/new"), resolvingAgainstBaseURL: false)!
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        components.queryItems = [URLQueryItem(name: "body", value: "\n\n---\n\(versionLine) · macOS \(os)")]
        if let url = components.url { NSWorkspace.shared.open(url) }
    }
}

private struct LinkRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingRow(symbol: symbol, tint: tint, title: title, subtitle: subtitle) {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

import AVFoundation
import AppKit
import Combine
import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, ai, voice, languages, commands, context, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .ai: return "AI Models"
        case .voice: return "Voice"
        case .languages: return "Languages"
        case .commands: return "Commands"
        case .context: return "Context"
        case .about: return "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .ai: return "sparkles"
        case .voice: return "mic.fill"
        case .languages: return "globe"
        case .commands: return "command"
        case .context: return "person.text.rectangle.fill"
        case .about: return "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .general: return .gray
        case .ai: return Brand.violet
        case .voice: return CommandStyle.tint(for: "Voice")
        case .languages: return CommandStyle.tint(for: "Translate")
        case .commands: return Brand.ink
        case .context: return Color(red: 0.98, green: 0.55, blue: 0.20)
        case .about: return Brand.ink
        }
    }
}

/// The selected Settings page, so the app can open Settings at a given page.
@MainActor
final class SettingsRouter: ObservableObject {
    @Published var page: SettingsPage?
    init(page: SettingsPage = .general) { self.page = page }
}

struct SettingsView: View {
    @ObservedObject private var router: SettingsRouter
    private var page: SettingsPage? { router.page }

    init(page: SettingsPage = .general) { router = SettingsRouter(page: page) }
    init(router: SettingsRouter) { self.router = router }

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, selection: $router.page) { page in
                Label {
                    Text(page.title)
                } icon: {
                    IconTile(symbol: page.symbol, tint: page.tint, size: 22)
                }
                .padding(.vertical, 2)
                .tag(page)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 240)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch page ?? .general {
                case .general: GeneralPage()
                case .ai: AIPage()
                case .voice: VoicePage()
                case .languages: LanguagesPage()
                case .commands: CommandsPage()
                case .context: ContextPage()
                case .about: AboutPage()
                }
            }
            .environmentObject(router)
            .navigationTitle((page ?? .general).title)
            .background(WindowTitle(title: "Nib · \((page ?? .general).title)"))
        }
        .frame(minWidth: 780, minHeight: 580)
    }
}

// MARK: - General

private struct GeneralPage: View {
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var updater = AppUpdater.shared
    @EnvironmentObject private var router: SettingsRouter
    @State private var trusted = TextBridge.isTrusted
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    NibMark(size: 68)
                        .shadow(color: Brand.ink.opacity(0.35), radius: 10, y: 4)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Nib").font(.system(size: 22, weight: .bold, design: .rounded))
                        Text("Select text anywhere, press a shortcut, and Nib rewrites it in place.")
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            StatusPill(title: "Accessibility", ok: trusted)
                            if settings.accessMode == .service {
                                StatusPill(title: "Nib’s service", ok: !settings.serviceConfig.isPaused)
                            } else {
                                StatusPill(title: "API key", ok: settings.hasAnyKey)
                            }
                            StatusPill(title: shortcutSummary, ok: !settings.shortcuts.isEmpty)
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(.vertical, 6)
            }

            Section("How it works") {
                HStack(spacing: 0) {
                    Step(symbol: "text.cursor", title: "Select text", detail: "in any app")
                    Arrow()
                    Step(symbol: "command", title: "Press a shortcut", detail: "set in Commands")
                    Arrow()
                    Step(symbol: "sparkles", title: "It’s rewritten", detail: "right where it was")
                }
                .padding(.vertical, 4)
            }

            Section {
                ChecklistRow(done: settings.requestSettings().canRun, title: "Choose how Nib runs",
                             detail: "Nib’s free service works out of the box with a few models and a daily allowance. Your own OpenAI or OpenRouter key unlocks every model and feature; you pay them directly, usually a fraction of a cent per command.",
                             action: "AI Models") { router.page = .ai }
                ChecklistRow(done: trusted, title: "Allow Accessibility",
                             detail: "So Nib can read what you selected and paste the result back.",
                             action: "Allow…") {
                    TextBridge.requestTrust()
                    NSWorkspace.shared.open(URL(string:
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
                ChecklistRow(done: !settings.shortcuts.isEmpty, title: "Give commands shortcuts",
                             detail: "Every command is also in the menu bar menu; a shortcut makes it one keypress.",
                             action: "Commands") { router.page = .commands }
                ChecklistRow(done: nil, title: "Use it anywhere",
                             detail: "Select text in Slack, Mail, a browser, anywhere, and press a shortcut. Voice: press, speak, press again. Show commands open a card instead of replacing your text.",
                             action: nil) {}
            } header: {
                Text("Getting started")
            }

            Section {
                HStack(alignment: .top, spacing: 12) {
                    IconTile(symbol: "lock.shield.fill", tint: .green, size: 28)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Nothing is logged, under any circumstances.")
                            .font(.system(size: 13, weight: .semibold))
                        Text("With your own API key, your text and voice go straight from this Mac to OpenAI or OpenRouter; no Nib server is in the path. With Nib’s free service, requests go through a Nib server that forwards them to OpenAI and keeps nothing: no text, no audio, no logs, no account. It holds only an anonymous install token and today’s request count, so the free allowance is shared fairly. Nib has no analytics or crash reporting, so no one, including Nib’s developer, can see what you select, say or type. Keys stay in your macOS Keychain, usage counts stay in this app, and voice recordings are deleted right after transcription. The only other connection is to GitHub, to check for updates.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 12) {
                            Link("OpenAI data policy", destination: URL(string: "https://platform.openai.com/docs/guides/your-data")!)
                            Link("OpenRouter privacy", destination: URL(string: "https://openrouter.ai/docs/features/privacy-and-logging")!)
                            Link("App source", destination: URL(string: "https://github.com/alshimo/Nib")!)
                            Link("Service source", destination: NibService.sourceURL)
                        }
                        .font(.system(size: 11.5))
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Privacy")
            } footer: {
                FormFooter("What OpenAI or OpenRouter does with requests is governed by its own policy; both offer no-training settings. The service’s code is public, so you can check what it keeps.")
            }

            Section {
                SettingRow(symbol: "hand.raised.fill", tint: .blue, title: "Accessibility",
                           subtitle: "Needed to read your selection and paste the result.") {
                    if trusted {
                        Label("Allowed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).labelStyle(.titleAndIcon)
                    } else {
                        Button("Allow…") {
                            TextBridge.requestTrust()
                            NSWorkspace.shared.open(URL(string:
                                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                        .nibButtonStyle(prominent: true)
                    }
                }
                SettingRow(symbol: "power", tint: .green, title: "Launch at login",
                           subtitle: "Keep Nib ready in the menu bar.") {
                    Toggle("", isOn: Binding(get: { settings.launchAtLogin },
                                             set: { settings.launchAtLogin = $0 }))
                        .toggleStyle(.switch).labelsHidden()
                }
                SettingRow(symbol: "speaker.wave.2.fill", tint: .purple, title: "Sound effects",
                           subtitle: "A quiet pop when a command finishes, a soft thud when it fails.") {
                    Toggle("", isOn: $settings.soundEffects).toggleStyle(.switch).labelsHidden()
                }
            } header: {
                Text("System")
            }

            Section {
                SettingRow(symbol: "arrow.down.circle.fill", tint: Brand.violet, title: "Automatic updates",
                           subtitle: updateSubtitle) {
                    Toggle("", isOn: $updater.automaticallyChecks)
                        .toggleStyle(.switch).labelsHidden()
                }
                SettingRow(symbol: "info.circle.fill", tint: .gray, title: "Version \(updater.currentVersion)",
                           subtitle: "New versions install in place and keep your settings.") {
                    Button("Check Now") { updater.checkForUpdates() }
                        .nibButtonStyle(prominent: false)
                        .disabled(!updater.canCheckForUpdates)
                }
            } header: {
                Text("Updates")
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in trusted = TextBridge.isTrusted }
    }

    private var updateSubtitle: String {
        guard let date = updater.lastChecked else { return "Check for new versions once a day." }
        return "Checks once a day. Last checked \(date.formatted(.relative(presentation: .named)))."
    }

    private var shortcutSummary: String {
        let count = settings.shortcuts.count
        return count == 0 ? "No shortcuts" : "\(count) shortcut\(count == 1 ? "" : "s")"
    }
}

/// A getting-started item: a check mark once done, otherwise a button to the place that does it.
private struct ChecklistRow: View {
    /// nil for a tip that has no done state.
    let done: Bool?
    let title: String
    let detail: String
    let action: String?
    let perform: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done == true ? "checkmark.circle.fill" : (done == false ? "circle" : "lightbulb.fill"))
                .font(.system(size: 18))
                .foregroundStyle(done == true ? Color.green : (done == false ? Color.secondary : Brand.amber))
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if let action, done != true {
                Button(action, action: perform).nibButtonStyle(prominent: false)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct Step: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Brand.gradient)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Brand.ink.opacity(0.1)))
            Text(title).font(.system(size: 12, weight: .semibold))
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct Arrow: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.tertiary)
            .padding(.bottom, 30)
    }
}

/// Section footer text, read left to right (grouped Forms right-align footers by default).
struct FormFooter: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A Form row with an icon tile, a title + subtitle, and a trailing control.
struct SettingRow<Trailing: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    var subtitle: String?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, tint: tint, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.vertical, 2)
    }
}

// MARK: - AI

private struct AIPage: View {
    @ObservedObject private var settings = SettingsStore.shared
    private let catalog = PromptCatalog.shared

    var body: some View {
        Form {
            Section {
                Picker(selection: $settings.accessMode) {
                    Text("Nib’s free service").tag(AccessMode.service)
                    Text("My own API keys").tag(AccessMode.ownKeys)
                } label: {
                    SettingLabel(symbol: "key.fill", tint: .green, title: "Run commands with",
                                 subtitle: settings.accessMode == .service
                                    ? "Choose “My own API keys” to enter a key."
                                    : "Your keys are used for everything; the service is never contacted.")
                }
                .pickerStyle(.radioGroup)
                AccessSummary()
            } header: {
                Text("Access")
            } footer: {
                FormFooter("Nothing is logged under any circumstances. With your own keys, no Nib server is in the path at all. With Nib’s service, your request goes through a Nib server that forwards it to OpenAI and keeps nothing: no text, no audio, no logs, no account. It only counts today’s requests for an anonymous install token.")
            }

            if settings.accessMode == .ownKeys {
            Section {
                ProviderRow(name: "OpenAI", symbol: "circle.hexagongrid.fill", tint: .black,
                            prompt: "sk-…", key: $settings.openAIKey,
                            link: URL(string: "https://platform.openai.com/api-keys")!)
                KeyGuide(provider: "OpenAI", note: "Needed for voice. GPT models use it directly.", steps: [
                    ("Create an account", "platform.openai.com is separate from a ChatGPT subscription", "https://platform.openai.com/signup"),
                    ("Add credit", "Billing → Add to credit balance; $5 lasts a long time", "https://platform.openai.com/settings/organization/billing/overview"),
                    ("Create a key", "API keys → Create new secret key, then paste it above", "https://platform.openai.com/api-keys"),
                ])
                ProviderRow(name: "OpenRouter", symbol: "arrow.triangle.branch", tint: Brand.ink,
                            prompt: "sk-or-…", key: $settings.openRouterKey,
                            link: URL(string: "https://openrouter.ai/keys")!)
                KeyGuide(provider: "OpenRouter", note: "One key for Claude, Gemini, DeepSeek, GPT and free models.", steps: [
                    ("Sign in", "openrouter.ai, with Google, GitHub or email", "https://openrouter.ai/"),
                    ("Add credits", "Credits → Add credits; free models work without any", "https://openrouter.ai/credits"),
                    ("Create a key", "Keys → Create key, then paste it above", "https://openrouter.ai/keys"),
                ])
            } header: {
                Text("Your own keys")
            } footer: {
                FormFooter("Keys are stored in your Keychain and sent only to the provider that issued them. GPT models use your OpenAI key when it’s set; every other model goes through OpenRouter. Both are pay as you go: a typical rewrite costs well under a cent.")
            }
            }

            Section("Default model") {
                Picker(selection: defaultModel) {
                    ForEach(modelChoices, id: \.self) { Text($0).tag($0) }
                } label: {
                    SettingLabel(symbol: "cpu", tint: Brand.violet, title: "Model",
                                 subtitle: settings.accessMode == .service
                                    ? "Nib’s service offers \(modelChoices.count) models; your own key unlocks all \(catalog.models.count)."
                                    : "Used unless a command picks its own.")
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        SettingLabel(symbol: "thermometer.medium", tint: .orange, title: "Temperature",
                                     subtitle: "Ignored by GPT‑5 and Claude models.")
                        Spacer()
                        Text(settings.temperature, format: .number.precision(.fractionLength(1)))
                            .font(.system(.body, design: .rounded).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(get: { settings.temperature },
                                          set: { settings.temperature = ($0 * 10).rounded() / 10 }),
                           in: 0...2) {
                        EmptyView()
                    } minimumValueLabel: {
                        Text("Precise").font(.caption).foregroundStyle(.secondary)
                    } maximumValueLabel: {
                        Text("Creative").font(.caption).foregroundStyle(.secondary)
                    }
                }

                HStack {
                    SettingLabel(symbol: "text.word.spacing", tint: .teal, title: "Max output tokens")
                    Spacer()
                    TextField("", value: $settings.maxTokens, format: .number)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                    Stepper("", value: $settings.maxTokens, in: 100...16_000, step: 100).labelsHidden()
                }
            }

            Section {
                SettingLabel(symbol: "chart.bar.fill", tint: .orange, title: "Usage",
                             subtitle: "What Nib has used on this Mac, by model. Your provider’s dashboard has the exact bill.")
                UsageView()
            } header: {
                Text("Usage")
            }
        }
        .formStyle(.grouped)
        .task { if settings.accessMode == .service { settings.refreshServiceConfig() } }
    }

    private var modelChoices: [String] {
        let models = settings.availableModels
        if settings.accessMode == .service { return models }
        return models.contains(settings.defaultModel) ? models : [settings.defaultModel] + models
    }

    /// On the service, a default the service doesn't offer reads as the service's own default.
    private var defaultModel: Binding<String> {
        Binding(get: {
            modelChoices.contains(settings.defaultModel) ? settings.defaultModel : settings.serviceConfig.defaultModel
        }, set: { settings.defaultModel = $0 })
    }
}

/// What the chosen access mode gives, and whether the service is reachable.
private struct AccessSummary: View {
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Color.clear.frame(width: 28, height: 1)
            VStack(alignment: .leading, spacing: 4) {
                if settings.accessMode == .service {
                    Text("No account or key needed. ").font(.system(size: 12, weight: .semibold))
                        + Text(settings.serviceConfig.summary + ". Your own key unlocks every model, "
                               + (settings.serviceConfig.transcription.enabled ? "longer recordings" : "voice") + " and no daily limit.")
                            .font(.system(size: 12))
                    status
                } else {
                    Text("Every model and feature, no limits. ").font(.system(size: 12, weight: .semibold))
                        + Text("Requests go straight to OpenAI or OpenRouter with your key; you pay them directly.")
                            .font(.system(size: 12))
                }
            }
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 2)
    }

    @ViewBuilder private var status: some View {
        HStack(spacing: 5) {
            switch (settings.serviceConfig.isPaused, settings.serviceStatus) {
            case (true, _):
                Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
                Text("Paused: \(settings.serviceConfig.message ?? "back soon")")
            case (_, .online):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Service online")
            case (_, .unreachable(let reason)):
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                Text("Couldn’t reach the service: \(reason)").lineLimit(2)
                Button("Retry") { settings.refreshServiceConfig() }.buttonStyle(.link)
            case (_, .checking):
                ProgressView().controlSize(.mini)
                Text("Checking the service…")
            case (_, .unknown):
                Image(systemName: "circle.dotted").foregroundStyle(.secondary)
                Text("Not checked yet")
            }
        }
        .font(.system(size: 11.5))
    }
}

private struct SettingLabel: View {
    let symbol: String
    let tint: Color
    let title: String
    var subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, tint: tint, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle { Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary) }
            }
        }
    }
}

/// Three short steps to get a key, each a link.
private struct KeyGuide: View {
    let provider: String
    let note: String
    let steps: [(title: String, detail: String, url: String)]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Color.clear.frame(width: 28, height: 1)
            VStack(alignment: .leading, spacing: 6) {
                Text("How to get \(provider == "OpenAI" ? "an" : "a") \(provider) key · \(note)")
                    .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                HStack(alignment: .top, spacing: 8) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        Link(destination: URL(string: step.url)!) {
                            HStack(alignment: .top, spacing: 6) {
                                Text("\(index + 1)")
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .frame(width: 16, height: 16)
                                    .background(Circle().fill(Brand.ink.opacity(0.15)))
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 3) {
                                        Text(step.title).font(.system(size: 11.5, weight: .medium))
                                        Image(systemName: "arrow.up.right").font(.system(size: 8, weight: .bold))
                                    }
                                    Text(step.detail).font(.system(size: 10.5)).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.04)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.primary)
                    }
                }
            }
        }
        .padding(.bottom, 4)
    }
}

private struct ProviderRow: View {
    let name: String
    let symbol: String
    let tint: Color
    let prompt: String
    @Binding var key: String
    let link: URL

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, tint: tint, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                HStack(spacing: 4) {
                    Circle().fill(key.isEmpty ? Color.secondary.opacity(0.5) : .green).frame(width: 6, height: 6)
                    Text(key.isEmpty ? "Not connected" : "Connected")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 120, alignment: .leading)
            SecureField("", text: $key, prompt: Text(prompt))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity)
            Link(destination: link) {
                Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
            }
            .help("Get a \(name) key")
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Voice

private struct VoicePage: View {
    @ObservedObject private var settings = SettingsStore.shared
    @State private var micStatus = VoiceRecorder.permissionStatus
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()
    private let catalog = PromptCatalog.shared

    var body: some View {
        Form {
            Section {
                HStack(spacing: 0) {
                    Step(symbol: "command", title: "Press a voice shortcut", detail: "select text first for Reply/Edit")
                    Arrow()
                    Step(symbol: "waveform", title: "Speak", detail: "any language, mixed is fine")
                    Arrow()
                    Step(symbol: "checkmark", title: "Press it again", detail: "or click Done · Esc cancels")
                }
                .padding(.vertical, 4)
            }

            Section("Setup") {
                SettingRow(symbol: "mic.fill", tint: .red, title: "Microphone",
                           subtitle: "Nib records only while a voice command is active.") {
                    switch micStatus {
                    case .authorized:
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .notDetermined:
                        Button("Allow…") {
                            Task { _ = await VoiceRecorder.requestPermission(); micStatus = VoiceRecorder.permissionStatus }
                        }
                        .nibButtonStyle(prominent: true)
                    default:
                        Button("Open System Settings") {
                            NSWorkspace.shared.open(URL(string:
                                "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                        }
                    }
                }
                if settings.accessMode == .service {
                    SettingRow(symbol: "key.fill", tint: .green, title: "Nib’s service",
                               subtitle: settings.serviceConfig.transcription.enabled
                                ? "Voice is included: up to \(max(1, settings.serviceConfig.transcription.maxSeconds / 60)) minutes per recording. Your own OpenAI key allows 5."
                                : "Voice isn’t part of the free service. Switch to your own OpenAI key in AI Models to use it.") {
                        if settings.serviceConfig.transcription.enabled {
                            Label("Included", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Label("Not included", systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
                        }
                    }
                } else {
                    SettingRow(symbol: "circle.hexagongrid.fill", tint: .black, title: "OpenAI key",
                               subtitle: "Transcription uses OpenAI; OpenRouter can’t transcribe audio.") {
                        if settings.openAIKey.isEmpty {
                            Label("Missing", systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
                        } else {
                            Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }
                }
            }

            Section {
                Picker(selection: $settings.voiceLanguage) {
                    ForEach(settings.voiceLanguageChoices, id: \.code) { Text($0.name).tag($0.code) }
                } label: {
                    SettingLabel(symbol: "globe", tint: .blue, title: "Spoken language",
                                 subtitle: "Your languages from Languages. A fixed language handles mixed-in English terms; if you also speak whole English messages, choose Detect automatically.")
                }
                if settings.accessMode == .service {
                    if settings.serviceConfig.transcription.enabled {
                        HStack {
                            SettingLabel(symbol: "waveform.badge.magnifyingglass", tint: .teal, title: "Transcription model",
                                         subtitle: "Chosen by Nib’s service.")
                            Spacer()
                            Text(settings.serviceConfig.transcription.model).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Picker(selection: $settings.transcriptionModel) {
                        ForEach(SettingsStore.transcriptionModels, id: \.self) { Text($0).tag($0) }
                    } label: {
                        SettingLabel(symbol: "waveform.badge.magnifyingglass", tint: .teal, title: "Transcription model")
                    }
                }
            } header: {
                Text("Transcription")
            }

            Section {
                SettingLabel(symbol: "character.book.closed.fill", tint: .brown, title: "Vocabulary",
                             subtitle: "Words Nib should always spell your way, in every command, typed or spoken, and in every language: names, products, company terms and jargon.")
                VocabularyEditor(text: $settings.voiceVocabulary)
            } footer: {
                FormFooter("The written result uses the Voice model from Commands (or your default model). Recordings stop after 5 minutes and are deleted right after transcription.")
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in micStatus = VoiceRecorder.permissionStatus }
    }
}

// MARK: - Languages

private struct LanguagesPage: View {
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        Form {
            Section {
                HStack(spacing: 0) {
                    Step(symbol: "plus.circle", title: "Add a language", detail: "any language, or your own name for one")
                    Arrow()
                    Step(symbol: "translate", title: "Commands appear", detail: "Translate to · Show in · Voice →")
                    Arrow()
                    Step(symbol: "command", title: "Give them shortcuts", detail: "in Commands")
                }
                .padding(.vertical, 4)
            }

            Section {
                SettingLabel(symbol: "globe", tint: CommandStyle.tint(for: "Translate"), title: "Translation languages",
                             subtitle: "Each one adds “Translate to” (replaces your text), “Show in” (a card next to it) and “Voice →” (speak, it’s typed in that language).")
                LanguagesEditor(languages: $settings.languages)
            } header: {
                Text("Languages")
            } footer: {
                FormFooter("Casual English and formal Spanish stay available while English and Spanish are listed. Removing a language removes its commands and their shortcuts. Spoken language for voice is set in Voice.")
            }

            Section {
                ForEach(settings.groups.compactMap { group -> (name: String, commands: [NibCommand])? in
                    let own = group.commands.filter { $0.language != nil }
                    return own.isEmpty ? nil : (group.name, own)
                }, id: \.name) { group in
                    HStack(alignment: .top, spacing: 12) {
                        IconTile(symbol: CommandStyle.symbol(forGroup: group.name),
                                 tint: CommandStyle.tint(for: group.name), size: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.name)
                            Text(group.commands.map(\.title).joined(separator: " · "))
                                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Your commands")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Commands

private struct CommandsPage: View {
    @ObservedObject private var settings = SettingsStore.shared
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        Form {
            Section {
                // Search lives in the page, not the toolbar, so the window chrome
                // stays identical across Settings pages.
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search", text: $search, prompt: Text("Search commands"))
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .focused($searchFocused)
                        .onExitCommand { search = ""; searchFocused = false }
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("Clear search")
                    } else {
                        Text("⌘F").font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(searchFocused ? Brand.ink.opacity(0.6) : Color.primary.opacity(0.12)))
                .background(
                    Button("") { searchFocused = true }
                        .keyboardShortcut("f", modifiers: .command)
                        .opacity(0).allowsHitTesting(false)
                )
                HStack(spacing: 10) {
                    Image(systemName: "keyboard").foregroundStyle(Brand.gradient).font(.title3)
                    Text("Click a shortcut, then press the keys. **Esc** cancels, **⌫** clears. A shortcut another app already uses can’t be assigned.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            ForEach(filteredGroups, id: \.name) { group in
                Section {
                    ForEach(group.commands) { CommandRow(command: $0) }
                } header: {
                    Label(group.name, systemImage: CommandStyle.symbol(forGroup: group.name))
                        .foregroundStyle(CommandStyle.tint(for: group.name))
                }
            }
            if filteredGroups.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .formStyle(.grouped)
    }

    private var filteredGroups: [(name: String, commands: [NibCommand])] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let groups = settings.groups
        guard !query.isEmpty else { return groups }
        return groups.compactMap { group in
            let matches = group.commands.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || ($0.description ?? "").localizedCaseInsensitiveContains(query)
            }
            return matches.isEmpty ? nil : (group.name, matches)
        }
    }
}

private struct CommandRow: View {
    let command: NibCommand
    @ObservedObject private var settings = SettingsStore.shared
    private let catalog = PromptCatalog.shared

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: CommandStyle.symbol(for: command.id),
                     tint: CommandStyle.tint(for: command.group), size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(command.title)
                if command.isVoice && !settings.voiceAvailable {
                    Label("Not in Nib’s free service; needs your own OpenAI key", systemImage: "lock.fill")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                } else if settings.conflictingShortcuts.contains(command.id) {
                    Label("Shortcut is taken by another app", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5)).foregroundStyle(.orange)
                } else if let description = command.description, !description.isEmpty {
                    Text(description).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            modelMenu
            ShortcutRecorder(commandID: command.id)
        }
        .padding(.vertical, 1)
        .opacity(command.isVoice && !settings.voiceAvailable ? 0.55 : 1)
    }

    private var override: String? { settings.modelOverrides[command.preferenceName] }

    private var modelMenu: some View {
        Menu {
            Button {
                settings.modelOverrides[command.preferenceName] = nil
            } label: {
                if override == nil { Label("Default (\(settings.defaultModel))", systemImage: "checkmark") }
                else { Text("Default (\(settings.defaultModel))") }
            }
            Divider()
            ForEach(settings.availableModels, id: \.self) { model in
                Button {
                    settings.modelOverrides[command.preferenceName] = model
                } label: {
                    if override == model { Label(model, systemImage: "checkmark") } else { Text(model) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "cpu").font(.system(size: 10, weight: .semibold))
                Text(override.map(Self.shortName) ?? "Default").font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(override == nil ? Color.secondary : Brand.violet)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill((override == nil ? Color.primary : Brand.violet).opacity(0.07)))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Model for \(command.title)")
    }

    private static func shortName(_ model: String) -> String {
        String(model.split(separator: "/").last ?? Substring(model))
    }
}

// MARK: - Personal context

private struct ContextPage: View {
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        Form {
            Section {
                ZStack(alignment: .topLeading) {
                    if settings.additionalContext.isEmpty {
                        Text("e.g. I’m a product engineer at a real-estate tech startup. I write to my team in Slack and to customers by email. I’m a native Persian speaker. We say “MR” not “PR”, and “Lucy” is our AI assistant.")
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8).padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $settings.additionalContext)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .padding(.top, 8)
                }
                .frame(minHeight: 260)
            } header: {
                Text("About you")
            } footer: {
                HStack(alignment: .top) {
                    FormFooter("Sent with every request to help with tone, names and terminology. Don’t put secrets here.")
                    Text("\(settings.additionalContext.count) characters").monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Shortcut recorder

/// A button that, when clicked, records the next key combination for a command.
/// Keys are captured by ShortcutCapture (an app-level key monitor), so it doesn't
/// depend on keyboard focus, which the surrounding Form would otherwise take.
struct ShortcutRecorder: View {
    let commandID: String
    @ObservedObject private var settings = SettingsStore.shared
    @State private var hovering = false

    private var recording: Bool { settings.recordingCommandID == commandID }
    private var shortcut: Shortcut? { settings.shortcuts[commandID] }

    var body: some View {
        Button {
            settings.recordingCommandID = recording ? nil : commandID
        } label: {
            Group {
                if recording {
                    HStack(spacing: 5) {
                        Circle().fill(Color.red).frame(width: 6, height: 6)
                        Text("Press keys…").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.accentColor)
                    }
                } else if let shortcut {
                    Keycaps(shortcut: shortcut, compact: true)
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                        Text("Record").font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .frame(width: 118, height: 26)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(recording ? Color.accentColor.opacity(0.12)
                      : Color.primary.opacity(hovering ? 0.07 : 0.04)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(recording ? Color.accentColor : Color.primary.opacity(0.08),
                              lineWidth: recording ? 1.5 : 0.75))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if shortcut != nil && !recording && hovering {
                Button { settings.assignShortcut(nil, to: commandID) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12))
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).padding(.trailing, 5)
                .help("Clear shortcut")
            }
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: recording)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(recording ? "Press a key combination. Esc cancels, ⌫ clears." : "Click to record a shortcut")
    }
}

/// Captures key presses app-wide while a shortcut is being recorded.
@MainActor
final class ShortcutCapture {
    static let shared = ShortcutCapture()
    private var monitor: Any?
    private var resignObserver: NSObjectProtocol?

    func update(recording: Bool) {
        if recording { start() } else { stop() }
    }

    private func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: ShortcutCapture.handle)
        // Clicking away from Settings cancels recording.
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SettingsStore.shared.recordingCommandID = nil }
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        monitor = nil
        resignObserver = nil
    }

    /// Returns nil to swallow the key so it doesn't also type into Settings.
    /// Local monitors are called on the main thread.
    private nonisolated static func handle(_ event: NSEvent) -> NSEvent? {
        let settings = SettingsStore.shared
        guard let id = settings.recordingCommandID else { return event }
        let bare = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        if bare && event.keyCode == 53 { // Esc: cancel
            settings.recordingCommandID = nil
        } else if bare && (event.keyCode == 51 || event.keyCode == 117) { // ⌫ / ⌦: clear
            settings.assignShortcut(nil, to: id)
            settings.recordingCommandID = nil
        } else if let shortcut = Shortcut(event: event) {
            settings.assignShortcut(shortcut, to: id)
            settings.recordingCommandID = nil
        } else {
            NSSound.beep() // needs a modifier (or a function key); keep recording
        }
        return nil
    }
}

/// Sets the hosting window's title (bridged navigation titles don't reach a plain NSWindow).
private struct WindowTitle: NSViewRepresentable {
    let title: String
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { view.window?.title = title }
    }
}

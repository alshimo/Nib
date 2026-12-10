import AppKit
import Combine
import Security
import ServiceManagement

enum Keychain {
    private static let service = "com.alshimo.nib"

    static func get(_ account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func set(_ value: String, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { SecItemDelete(base as CFDictionary); return }
        let data = Data(trimmed.utf8)
        let status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}

/// App settings. API keys live in the Keychain; everything else in UserDefaults.
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    private let defaults = UserDefaults.standard
    private enum Key {
        static let defaultModel = "defaultModel"
        static let temperature = "temperature"
        static let maxTokens = "maxTokens"
        static let additionalContext = "additionalContext"
        static let modelOverrides = "modelOverrides"
        static let shortcuts = "shortcuts"
        static let voiceLanguage = "voiceLanguage"
        static let voiceVocabulary = "voiceVocabulary"
        static let transcriptionModel = "transcriptionModel"
        static let languages = "languages"
        static let accessMode = "accessMode"
        static let soundEffects = "soundEffects"
        static let serviceConfig = "serviceConfig"
    }

    static let transcriptionModels = ["gpt-4o-transcribe", "gpt-4o-mini-transcribe", "whisper-1"]

    @Published var openAIKey: String { didSet { Keychain.set(openAIKey, for: "openai"); adoptOwnKeys() } }
    @Published var openRouterKey: String { didSet { Keychain.set(openRouterKey, for: "openrouter"); adoptOwnKeys() } }

    /// A quiet sound when a command finishes or fails.
    @Published var soundEffects: Bool { didSet { defaults.set(soundEffects, forKey: Key.soundEffects) } }

    /// Nib's service or the user's own keys. Adding a key switches to own keys (see adoptOwnKeys).
    @Published var accessMode: AccessMode {
        didSet {
            defaults.set(accessMode.rawValue, forKey: Key.accessMode)
            if accessMode == .service { refreshServiceConfig() }
        }
    }
    /// The anonymous token nib-server issued to this install; empty until the first request.
    @Published var serviceToken: String { didSet { Keychain.set(serviceToken, for: "nib-service") } }
    /// What the service offers, as last fetched (or the built-in fallback).
    @Published var serviceConfig: ServiceConfig {
        didSet { defaults.set(try? JSONEncoder().encode(serviceConfig), forKey: Key.serviceConfig) }
    }
    enum ServiceStatus: Equatable { case unknown, checking, online, unreachable(String) }
    /// Whether the service answered the last config check. Runtime only.
    @Published var serviceStatus: ServiceStatus = .unknown

    var hasAnyKey: Bool { !openAIKey.isEmpty || !openRouterKey.isEmpty }
    /// Models the user can pick right now: the service's list, or the whole catalog with own keys.
    var availableModels: [String] { accessMode == .service ? serviceConfig.models : PromptCatalog.shared.models }
    /// Voice needs the user's own OpenAI key unless the service says it includes transcription.
    var voiceAvailable: Bool { accessMode == .ownKeys || serviceConfig.transcription.enabled }

    /// A key that's just been added is meant to be used: leave the service for the user's own keys.
    private func adoptOwnKeys() {
        if accessMode == .service && hasAnyKey { accessMode = .ownKeys }
    }

    /// Fetches the service's current models and limits in the background (no-op while rendering snapshots).
    func refreshServiceConfig() {
        guard serviceStatus != .checking, !CommandLine.arguments.contains("--snapshot") else { return }
        serviceStatus = .checking
        Task { [weak self] in
            guard let self else { return }
            do {
                let config = try await NibService.fetchConfig()
                await MainActor.run { self.serviceConfig = config; self.serviceStatus = .online }
            } catch {
                let reason = error.localizedDescription
                await MainActor.run { self.serviceStatus = .unreachable(reason) }
            }
        }
    }
    @Published var defaultModel: String { didSet { defaults.set(defaultModel, forKey: Key.defaultModel) } }
    @Published var temperature: Double { didSet { defaults.set(temperature, forKey: Key.temperature) } }
    @Published var maxTokens: Int { didSet { defaults.set(maxTokens, forKey: Key.maxTokens) } }
    @Published var additionalContext: String { didSet { defaults.set(additionalContext, forKey: Key.additionalContext) } }
    /// Keyed by NibCommand.preferenceName.
    @Published var modelOverrides: [String: String] { didSet { defaults.set(modelOverrides, forKey: Key.modelOverrides) } }
    /// Keyed by NibCommand.id.
    @Published var shortcuts: [String: Shortcut] {
        didSet { defaults.set(try? JSONEncoder().encode(shortcuts), forKey: Key.shortcuts) }
    }

    /// Spoken language hint for transcription: a code from `languages`, or empty to auto-detect.
    @Published var voiceLanguage: String { didSet { defaults.set(voiceLanguage, forKey: Key.voiceLanguage) } }

    /// The spoken-language choices: auto-detect, then the translation languages.
    var voiceLanguageChoices: [(code: String, name: String)] {
        [("", "Detect automatically")] + languages.map { ($0.code, $0.name) }
    }
    /// Names and terms that transcription should spell correctly.
    @Published var voiceVocabulary: String { didSet { defaults.set(voiceVocabulary, forKey: Key.voiceVocabulary) } }
    @Published var transcriptionModel: String { didSet { defaults.set(transcriptionModel, forKey: Key.transcriptionModel) } }

    /// Languages with Translate/Show commands, in menu order. Removing one drops its shortcuts.
    @Published var languages: [Language] {
        didSet {
            defaults.set(try? JSONEncoder().encode(languages), forKey: Key.languages)
            let valid = Set(commands.map(\.id))
            let kept = shortcuts.filter { valid.contains($0.key) }
            if kept.count != shortcuts.count { shortcuts = kept }
            // A removed language can't stay the spoken-language hint.
            if !voiceLanguage.isEmpty, !languages.contains(where: { $0.code == voiceLanguage }) { voiceLanguage = "" }
        }
    }

    /// All commands for the current languages (see PromptCatalog.commands(for:)).
    var commands: [NibCommand] { PromptCatalog.shared.commands(for: languages) }
    var groups: [(name: String, commands: [NibCommand])] { PromptCatalog.groups(of: commands) }
    func command(id: String) -> NibCommand? { commands.first { $0.id == id } }

    // Runtime state, not persisted.
    @Published var isRecordingShortcut = false
    /// The command whose shortcut is being recorded. Global hotkeys are paused meanwhile.
    @Published var recordingCommandID: String? {
        didSet {
            let recording = recordingCommandID != nil
            if isRecordingShortcut != recording { isRecordingShortcut = recording }
            MainActor.assumeIsolated { ShortcutCapture.shared.update(recording: recording) }
        }
    }

    /// Sets a command's shortcut, taking it away from any other command that had it.
    func assignShortcut(_ shortcut: Shortcut?, to commandID: String) {
        if let shortcut {
            for (id, existing) in shortcuts where existing == shortcut && id != commandID {
                shortcuts[id] = nil
            }
        }
        shortcuts[commandID] = shortcut
    }
    @Published var conflictingShortcuts: Set<String> = []

    private init() {
        let savedOpenAIKey = Keychain.get("openai")
        let savedOpenRouterKey = Keychain.get("openrouter")
        openAIKey = savedOpenAIKey
        openRouterKey = savedOpenRouterKey
        // Installs that already have a key keep using it; new ones start on the service.
        accessMode = defaults.string(forKey: Key.accessMode).flatMap(AccessMode.init(rawValue:))
            ?? (savedOpenAIKey.isEmpty && savedOpenRouterKey.isEmpty ? .service : .ownKeys)
        serviceToken = Keychain.get("nib-service")
        soundEffects = defaults.object(forKey: Key.soundEffects) as? Bool ?? true
        serviceConfig = defaults.data(forKey: Key.serviceConfig)
            .flatMap { try? JSONDecoder().decode(ServiceConfig.self, from: $0) } ?? .fallback
        defaultModel = defaults.string(forKey: Key.defaultModel) ?? PromptCatalog.shared.defaultModel
        temperature = defaults.object(forKey: Key.temperature) as? Double ?? 0.3
        maxTokens = defaults.object(forKey: Key.maxTokens) as? Int ?? 1_000
        additionalContext = defaults.string(forKey: Key.additionalContext) ?? ""
        modelOverrides = defaults.dictionary(forKey: Key.modelOverrides) as? [String: String] ?? [:]
        let savedVoiceLanguage = defaults.string(forKey: Key.voiceLanguage) ?? "fa"
        voiceLanguage = savedVoiceLanguage
        // Starts empty: the vocabulary is the user's own names and terms.
        voiceVocabulary = defaults.string(forKey: Key.voiceVocabulary) ?? ""
        transcriptionModel = defaults.string(forKey: Key.transcriptionModel) ?? "gpt-4o-transcribe"
        var savedShortcuts = defaults.data(forKey: Key.shortcuts)
            .flatMap { try? JSONDecoder().decode([String: Shortcut].self, from: $0) } ?? [:]
        // "Voice → English" used to be the fixed voice-translate command.
        if let old = savedShortcuts.removeValue(forKey: "voice-translate"), savedShortcuts["voice-translate-en"] == nil {
            savedShortcuts["voice-translate-en"] = old
        }
        shortcuts = savedShortcuts
        languages = defaults.data(forKey: Key.languages)
            .flatMap { try? JSONDecoder().decode([Language].self, from: $0) }
            ?? Self.seedLanguages(shortcuts: savedShortcuts, voiceLanguage: savedVoiceLanguage)
    }

    /// First run after languages became editable: the defaults, plus the spoken language and any
    /// language whose translation command already had a shortcut, so nothing that worked stops working.
    private static func seedLanguages(shortcuts: [String: Shortcut], voiceLanguage: String) -> [Language] {
        var seed = Language.defaults
        if !seed.contains(where: { $0.code == voiceLanguage }), let spoken = Language.known(code: voiceLanguage) {
            seed.append(spoken)
        }
        for id in shortcuts.keys.sorted() {
            for prefix in ["voice-translate-", "translate-", "show-"] where id.hasPrefix(prefix) {
                let code = String(id.dropFirst(prefix.count))
                if !seed.contains(where: { $0.code == code }), let language = Language.known(code: code) {
                    seed.append(language)
                }
            }
        }
        return seed
    }

    func requestSettings() -> AIRequestSettings {
        AIRequestSettings(openAIKey: openAIKey, openRouterKey: openRouterKey, defaultModel: defaultModel,
                          modelOverrides: modelOverrides, temperature: temperature, maxTokens: maxTokens,
                          additionalContext: additionalContext, vocabulary: voiceVocabulary, accessMode: accessMode,
                          service: serviceAccess)
    }

    func transcriptionSettings() -> TranscriptionSettings {
        TranscriptionSettings(apiKey: openAIKey,
                              model: accessMode == .service ? serviceConfig.transcription.model : transcriptionModel,
                              language: voiceLanguage, vocabulary: voiceVocabulary,
                              service: accessMode == .service ? serviceAccess : nil)
    }

    private var serviceAccess: ServiceAccess {
        ServiceAccess(url: NibService.baseURL, token: serviceToken, config: serviceConfig)
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Nib: launch at login change failed: \(error.localizedDescription)")
            }
        }
    }
}

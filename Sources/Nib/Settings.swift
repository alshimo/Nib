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
    }

    static let transcriptionModels = ["gpt-4o-transcribe", "gpt-4o-mini-transcribe", "whisper-1"]
    static let voiceLanguages: [(code: String, name: String)] = [
        ("", "Detect automatically"), ("fa", "Persian"), ("en", "English"), ("tr", "Turkish"),
        ("es", "Spanish"), ("ar", "Arabic"), ("de", "German"), ("fr", "French"),
    ]

    @Published var openAIKey: String { didSet { Keychain.set(openAIKey, for: "openai") } }
    @Published var openRouterKey: String { didSet { Keychain.set(openRouterKey, for: "openrouter") } }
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

    /// Spoken language hint for transcription; empty means auto-detect.
    @Published var voiceLanguage: String { didSet { defaults.set(voiceLanguage, forKey: Key.voiceLanguage) } }
    /// Names and terms that transcription should spell correctly.
    @Published var voiceVocabulary: String { didSet { defaults.set(voiceVocabulary, forKey: Key.voiceVocabulary) } }
    @Published var transcriptionModel: String { didSet { defaults.set(transcriptionModel, forKey: Key.transcriptionModel) } }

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
        openAIKey = Keychain.get("openai")
        openRouterKey = Keychain.get("openrouter")
        defaultModel = defaults.string(forKey: Key.defaultModel) ?? PromptCatalog.shared.defaultModel
        temperature = defaults.object(forKey: Key.temperature) as? Double ?? 0.3
        maxTokens = defaults.object(forKey: Key.maxTokens) as? Int ?? 1_000
        additionalContext = defaults.string(forKey: Key.additionalContext) ?? ""
        modelOverrides = defaults.dictionary(forKey: Key.modelOverrides) as? [String: String] ?? [:]
        voiceLanguage = defaults.string(forKey: Key.voiceLanguage) ?? "fa"
        voiceVocabulary = defaults.string(forKey: Key.voiceVocabulary)
            ?? "Rechat, CRM, API, Slack, GitLab, backend, frontend, PostgreSQL, OAuth, SSO"
        transcriptionModel = defaults.string(forKey: Key.transcriptionModel) ?? "gpt-4o-transcribe"
        shortcuts = defaults.data(forKey: Key.shortcuts)
            .flatMap { try? JSONDecoder().decode([String: Shortcut].self, from: $0) } ?? [:]
    }

    func requestSettings() -> AIRequestSettings {
        AIRequestSettings(openAIKey: openAIKey, openRouterKey: openRouterKey, defaultModel: defaultModel,
                          modelOverrides: modelOverrides, temperature: temperature, maxTokens: maxTokens,
                          additionalContext: additionalContext)
    }

    func transcriptionSettings() -> TranscriptionSettings {
        TranscriptionSettings(apiKey: openAIKey, model: transcriptionModel,
                              language: voiceLanguage, vocabulary: voiceVocabulary)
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

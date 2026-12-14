import Foundation

/// The AI provider the user brings their own key for. Exactly one is active at a time: every
/// own-key request, text and voice, goes to it with its key, and nowhere else. There is no
/// fallback to another provider, another key, or Nib's service.
///
/// To add a provider (Gemini, say): add a case here and a `ProviderConfig` in `config`, then a
/// `TextStyle`/`TranscriptionStyle` only if its HTTP shape differs from the ones below.
enum ProviderID: String, Codable, CaseIterable, Identifiable {
    case openai, xai, openrouter
    var id: String { rawValue }

    var config: ProviderConfig {
        switch self {
        case .openai: return .openAI
        case .xai: return .xAI
        case .openrouter: return .openRouter
        }
    }
}

/// Everything provider-specific: endpoints, model IDs, key storage and help links. Prompts, UI
/// logic and the request pipeline stay provider-neutral and read what they need from here.
struct ProviderConfig {
    enum TextStyle { case openAI, xAI, openRouter }
    enum TranscriptionStyle { case openAI, xAI }

    struct Transcription {
        let url: URL
        let style: TranscriptionStyle
        /// The first is the default; OpenAI lets the user pick, the others have one.
        let models: [String]
    }

    struct Step {
        let title: String
        let detail: String
        let url: String
    }

    let id: ProviderID
    /// Shown in the provider menu ("xAI (Grok)").
    let name: String
    /// Used in sentences and errors ("xAI").
    let shortName: String
    let keychainAccount: String
    let keyPlaceholder: String
    /// Where the user creates a key.
    let consoleURL: URL
    let billingURL: URL
    let statusURL: URL?
    let privacyURL: URL
    let keyNote: String
    let setupSteps: [Step]

    let chatURL: URL
    let textStyle: TextStyle
    /// Fixed text models; nil means the provider's share of Nib's catalog (see `textModels`).
    let fixedTextModels: [String]?
    /// Sent as `reasoning_effort` for short text tasks, where the provider supports it.
    let reasoningEffort: String?
    let transcription: Transcription?
    /// A GET that proves the key is accepted without sending any user content.
    let keyCheckURL: URL

    var supportsVoice: Bool { transcription != nil }

    func textModels(_ catalog: PromptCatalog = .shared) -> [String] {
        if let fixedTextModels { return fixedTextModels }
        switch id {
        case .openai: return catalog.models.filter(AIClient.isOpenAIModel)
        default: return catalog.models
        }
    }

    func defaultTextModel(_ catalog: PromptCatalog = .shared) -> String {
        let models = textModels(catalog)
        return models.contains(catalog.defaultModel) ? catalog.defaultModel : models.first ?? catalog.defaultModel
    }

    /// The model actually used: the user's choice when this provider serves it, else its default.
    func resolveModel(_ chosen: String, catalog: PromptCatalog = .shared) -> String {
        textModels(catalog).contains(chosen) ? chosen : defaultTextModel(catalog)
    }

    /// The model ID as the provider's API spells it.
    func wireModel(_ model: String) -> String {
        textStyle == .openRouter && AIClient.isOpenAIModel(model) ? "openai/\(model)" : model
    }

    func completionParameters(model: String, temperature: Double, maxTokens: Int) -> [String: Any] {
        switch textStyle {
        case .openAI, .openRouter:
            return AIClient.completionParameters(model: model, temperature: temperature, maxTokens: maxTokens)
        case .xAI:
            // Grok 4.7 reasons; temperature is left to the model, and the effort is kept low so
            // short rewrites stay quick. max_completion_tokens counts visible output only.
            var params: [String: Any] = ["max_completion_tokens": min(max(maxTokens, 1), 16_000)]
            if let reasoningEffort { params["reasoning_effort"] = reasoningEffort }
            return params
        }
    }

    var missingKeyMessage: String {
        "Add your \(shortName) API key in Nib Settings → AI Models, or choose another provider there."
    }

    // MARK: The providers

    static let openAI = ProviderConfig(
        id: .openai, name: "OpenAI", shortName: "OpenAI", keychainAccount: "openai", keyPlaceholder: "sk-…",
        consoleURL: URL(string: "https://platform.openai.com/api-keys")!,
        billingURL: URL(string: "https://platform.openai.com/settings/organization/billing/overview")!,
        statusURL: URL(string: "https://status.openai.com")!,
        privacyURL: URL(string: "https://platform.openai.com/docs/guides/your-data")!,
        keyNote: "An OpenAI platform API key, separate from a ChatGPT subscription.",
        setupSteps: [
            Step(title: "Create an account", detail: "platform.openai.com is separate from a ChatGPT subscription", url: "https://platform.openai.com/signup"),
            Step(title: "Add credit", detail: "Billing → Add to credit balance; $5 lasts a long time", url: "https://platform.openai.com/settings/organization/billing/overview"),
            Step(title: "Create a key", detail: "API keys → Create new secret key, then paste it above", url: "https://platform.openai.com/api-keys"),
        ],
        chatURL: URL(string: "https://api.openai.com/v1/chat/completions")!, textStyle: .openAI,
        fixedTextModels: nil, reasoningEffort: nil,
        transcription: Transcription(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!, style: .openAI,
                                     models: ["gpt-4o-transcribe", "gpt-4o-mini-transcribe", "whisper-1"]),
        keyCheckURL: URL(string: "https://api.openai.com/v1/models")!)

    static let xAI = ProviderConfig(
        id: .xai, name: "xAI (Grok)", shortName: "xAI", keychainAccount: "xai", keyPlaceholder: "xai-…",
        consoleURL: URL(string: "https://console.x.ai/team/default/api-keys")!,
        billingURL: URL(string: "https://console.x.ai/team/default/billing")!,
        statusURL: URL(string: "https://status.x.ai")!,
        privacyURL: URL(string: "https://x.ai/legal/privacy-policy")!,
        keyNote: "A developer API key from the xAI Console, paid from prepaid API credits. This isn’t a Grok subscription: SuperGrok and X Premium are separate.",
        setupSteps: [
            Step(title: "Open the xAI Console", detail: "console.x.ai, separate from a Grok subscription", url: "https://console.x.ai"),
            Step(title: "Add API credits", detail: "Billing → buy prepaid credits", url: "https://console.x.ai/team/default/billing"),
            Step(title: "Create a key", detail: "API Keys → Create API Key, then paste it above", url: "https://console.x.ai/team/default/api-keys"),
        ],
        chatURL: URL(string: "https://api.x.ai/v1/chat/completions")!, textStyle: .xAI,
        fixedTextModels: ["grok-4.7"], reasoningEffort: "low",
        transcription: Transcription(url: URL(string: "https://api.x.ai/v1/stt")!, style: .xAI,
                                     models: ["grok-voice-transcribe-2.0"]),
        keyCheckURL: URL(string: "https://api.x.ai/v1/api-key")!)

    static let openRouter = ProviderConfig(
        id: .openrouter, name: "OpenRouter", shortName: "OpenRouter", keychainAccount: "openrouter", keyPlaceholder: "sk-or-…",
        consoleURL: URL(string: "https://openrouter.ai/keys")!,
        billingURL: URL(string: "https://openrouter.ai/credits")!,
        statusURL: URL(string: "https://status.openrouter.ai")!,
        privacyURL: URL(string: "https://openrouter.ai/docs/features/privacy-and-logging")!,
        keyNote: "One key for Claude, Gemini, DeepSeek, GPT and free models. Text only: OpenRouter can’t transcribe voice.",
        setupSteps: [
            Step(title: "Sign in", detail: "openrouter.ai, with Google, GitHub or email", url: "https://openrouter.ai/"),
            Step(title: "Add credits", detail: "Credits → Add credits; free models work without any", url: "https://openrouter.ai/credits"),
            Step(title: "Create a key", detail: "Keys → Create key, then paste it above", url: "https://openrouter.ai/keys"),
        ],
        chatURL: URL(string: "https://openrouter.ai/api/v1/chat/completions")!, textStyle: .openRouter,
        fixedTextModels: nil, reasoningEffort: nil, transcription: nil,
        keyCheckURL: URL(string: "https://openrouter.ai/api/v1/key")!)
}

// MARK: - Errors

/// A provider's error, rewritten so the user knows what to do. The provider's own message is kept
/// (shortened) because it often names the exact problem. Never includes the key or the request.
struct ProviderError: LocalizedError {
    enum Kind: Equatable { case invalidKey, noCredit, forbidden, rateLimited, unavailable, modelNotFound, badRequest, other }

    let kind: Kind
    let status: Int
    let message: String
    var errorDescription: String? { message }

    static func from(status: Int, data: Data, provider: ProviderConfig, model: String? = nil) -> ProviderError {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let errorObject = json?["error"] as? [String: Any]
        let detail = (errorObject?["message"] as? String)
            ?? (json?["error"] as? String)
            ?? (json?["message"] as? String)
            ?? String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let code = (errorObject?["code"] as? String) ?? (errorObject?["type"] as? String) ?? (json?["code"] as? String) ?? ""
        let haystack = (detail + " " + code).lowercased()
        let name = provider.shortName

        func mentions(_ words: [String]) -> Bool { words.contains { haystack.contains($0) } }
        let creditWords = ["insufficient_quota", "insufficient credit", "credits", "credit balance", "balance",
                           "spending limit", "billing", "quota", "payment required", "exhausted"]
        let keyWords = ["api key", "api-key", "apikey", "authorization token", "invalid_api_key", "incorrect api key", "unauthorized"]

        let kind: Kind
        switch status {
        case 401: kind = .invalidKey
        case 402: kind = .noCredit
        case 403: kind = mentions(creditWords) ? .noCredit : (mentions(keyWords) ? .invalidKey : .forbidden)
        case 429: kind = mentions(["insufficient_quota", "credit", "billing", "spending limit", "exhausted"]) ? .noCredit : .rateLimited
        case 404: kind = mentions(["model"]) ? .modelNotFound : .other
        case 400, 422: kind = mentions(keyWords) ? .invalidKey : (mentions(creditWords) ? .noCredit : .badRequest)
        case 500...599: kind = .unavailable
        default: kind = .other
        }

        let said = detail.isEmpty ? "" : " (\(name) said: \(String(detail.prefix(200))))"
        let message: String
        switch kind {
        case .invalidKey:
            message = "\(name) didn’t accept your API key. Check or replace it in Nib Settings → AI Models."
        case .noCredit:
            message = "Your \(name) account is out of API credit or reached its spending limit. Add credit at \(provider.billingURL.host ?? provider.billingURL.absoluteString), then try again.\(said)"
        case .forbidden:
            message = "\(name) refused the request: your key or team doesn’t have permission, or is blocked.\(said)"
        case .rateLimited:
            message = "\(name) is rate-limiting your key. Wait a moment and try again.\(said)"
        case .unavailable:
            let statusPage = provider.statusURL.map { " Status: \($0.host ?? $0.absoluteString)." } ?? ""
            message = "\(name) is having problems right now (error \(status)). Try again shortly.\(statusPage)"
        case .modelNotFound:
            message = "\(name) says \(model.map { "“\($0)”" } ?? "the model") isn’t available to your key.\(said)"
        case .badRequest, .other:
            message = "\(name) error \(status)\(detail.isEmpty ? "" : ": \(String(detail.prefix(300)))")"
        }
        return ProviderError(kind: kind, status: status, message: message)
    }
}

// MARK: - Key check

enum KeyCheck {
    /// Whether the provider accepts the key. Sends no recording or text, only the key itself;
    /// a working key says nothing about the account's balance.
    static func request(provider: ProviderConfig, key: String) -> URLRequest {
        var request = URLRequest(url: provider.keyCheckURL, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue("Bearer \(key.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        return request
    }

    /// nil when the key is accepted, otherwise what's wrong.
    static func problem(provider: ProviderConfig, data: Data, response: URLResponse) -> String? {
        guard let http = response as? HTTPURLResponse else { return "No answer from \(provider.shortName)." }
        guard (200..<300).contains(http.statusCode) else {
            return ProviderError.from(status: http.statusCode, data: data, provider: provider).message
        }
        if provider.id == .xai, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if json["api_key_disabled"] as? Bool == true { return "This xAI key is disabled. Enable it or create a new one in the xAI Console." }
            if json["api_key_blocked"] as? Bool == true { return "This xAI key is blocked. Create a new one in the xAI Console." }
            if json["team_blocked"] as? Bool == true { return "Your xAI team is blocked. Check the xAI Console." }
        }
        return nil
    }

    static func run(provider: ProviderConfig, key: String) async -> String? {
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "Enter a key first." }
        do {
            let (data, response) = try await URLSession.shared.data(for: request(provider: provider, key: key))
            return problem(provider: provider, data: data, response: response)
        } catch {
            return "Couldn’t reach \(provider.shortName): \(error.localizedDescription)"
        }
    }
}

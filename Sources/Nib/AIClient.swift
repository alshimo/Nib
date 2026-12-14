import AVFoundation
import Foundation

/// Everything a request needs, captured once so settings edits mid-request don't matter.
struct AIRequestSettings {
    /// The one provider own-key requests go to.
    var provider: ProviderID = .openai
    /// That provider's key, and only that one: other providers' keys never reach a request.
    var apiKey: String = ""
    var defaultModel: String
    var modelOverrides: [String: String]
    var temperature: Double
    var maxTokens: Int
    var additionalContext: String
    /// The user's names and terms (comma-separated), spelled their way in every command's output.
    var vocabulary: String = ""
    var accessMode: AccessMode = .ownKeys
    var service: ServiceAccess = ServiceAccess(url: NibService.defaultURL, token: "", config: .fallback)

    var hasKey: Bool { !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var usesService: Bool { accessMode == .service }
    /// The service needs no key; own keys need the selected provider's.
    var canRun: Bool { usesService || hasKey }

    /// The configured model when the active provider (or the service) offers it, else its default.
    func model(for command: NibCommand) -> String {
        let override = modelOverrides[command.preferenceName]?.trimmingCharacters(in: .whitespaces) ?? ""
        let chosen = override.isEmpty ? defaultModel : override
        guard usesService else { return provider.config.resolveModel(chosen) }
        return service.config.models.contains(chosen) ? chosen : service.config.defaultModel
    }
}

/// How to reach Nib's service for one request.
struct ServiceAccess {
    var url: URL
    var token: String
    var config: ServiceConfig
}

struct AIError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Port of src/lib/ai.ts `processText` for chat-completion commands.
enum AIClient {
    static let timeout: TimeInterval = 60

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isOpenAIModel(_ model: String) -> Bool { matches(model, #"^(?:gpt-|o\d)"#) }

    static func buildMessages(
        template: PromptTemplate,
        styleRule: String,
        text: String,
        additionalContext: String,
        vocabularyRule: String = ""
    ) -> [[String: String]] {
        let context = additionalContext.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts = [template.system]
        if !context.isEmpty { parts.append("Additional user context:\n\(context)") }
        if !vocabularyRule.isEmpty { parts.append(vocabularyRule) }
        parts.append(styleRule)
        let system = parts.joined(separator: "\n\n")
        let user = template.user.contains("{text}")
            ? template.user.replacingOccurrences(of: "{text}", with: text)
            : "\(template.user.trimmingCharacters(in: .whitespacesAndNewlines))\n\n<source_text>\n\(text)\n</source_text>"
        return [["role": "system", "content": system], ["role": "user", "content": user]]
    }

    static func completionParameters(model: String, temperature: Double, maxTokens: Int) -> [String: Any] {
        let tokens = min(max(maxTokens, 1), 16_000)
        if matches(model, #"^(?:openai/)?gpt-5(?:$|[-.])"#) {
            var params: [String: Any] = ["max_completion_tokens": tokens]
            if matches(model, #"^(?:openai/)?gpt-5\.(?:[4-9]|\d{2,})(?:$|[-.])"#) {
                params["reasoning_effort"] = "none"
            }
            return params
        }
        if matches(model, #"^anthropic/claude-"#) {
            return ["max_tokens": tokens]
        }
        let safeTemperature = temperature.isFinite ? min(max(temperature, 0), 2) : 0.3
        return ["temperature": safeTemperature, "max_tokens": tokens]
    }

    struct Route {
        let url: URL
        let key: String
        let model: String
        let provider: String
        /// nil for Nib's service.
        var providerID: ProviderID? = nil
    }

    /// Where a request goes: Nib's service, or the selected provider with its own key. Never both,
    /// and never another provider: a missing key is an error, not a reason to go elsewhere.
    static func route(model: String, settings: AIRequestSettings) throws -> Route {
        if settings.usesService {
            return Route(url: settings.service.url.appendingPathComponent("v1/chat"), key: settings.service.token,
                         model: model, provider: NibService.name)
        }
        let provider = settings.provider.config
        guard settings.hasKey else { throw AIError(provider.missingKeyMessage) }
        return Route(url: provider.chatURL, key: settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                     model: provider.wireModel(model), provider: provider.shortName, providerID: provider.id)
    }

    static func makeRequest(command: NibCommand, text: String, settings: AIRequestSettings,
                            maxTokens: Int? = nil, catalog: PromptCatalog = .shared) throws -> URLRequest {
        try prepare(command: command, text: text, settings: settings, maxTokens: maxTokens, catalog: catalog).request
    }

    /// - Parameter extraInstruction: appended to the user message (used when retrying a short translation).
    static func prepare(command: NibCommand, text: String, settings: AIRequestSettings,
                        maxTokens: Int? = nil, extraInstruction: String? = nil,
                        catalog: PromptCatalog = .shared) throws -> (request: URLRequest, route: Route) {
        guard var template = catalog.template(for: command) else {
            throw AIError("Unknown action: \(command.action)")
        }
        if let extraInstruction {
            template = PromptTemplate(system: template.system, user: template.user + "\n\n" + extraInstruction,
                                      keepLineBreaks: template.keepLineBreaks)
        }
        let route = try route(model: settings.model(for: command), settings: settings)
        let tokens = maxTokens ?? settings.maxTokens
        var body = route.providerID.map {
            $0.config.completionParameters(model: route.model, temperature: settings.temperature, maxTokens: tokens)
        } ?? completionParameters(model: route.model, temperature: settings.temperature, maxTokens: tokens)
        body["model"] = route.model
        body["messages"] = buildMessages(template: template, styleRule: catalog.styleRule(for: template, text: text),
                                         text: text, additionalContext: settings.additionalContext,
                                         vocabularyRule: catalog.vocabularyRule(for: settings.vocabulary))

        var request = URLRequest(url: route.url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(route.key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if route.providerID == .openrouter { request.setValue("Nib", forHTTPHeaderField: "X-Title") }
        if settings.usesService { request.setValue(NibService.clientVersion, forHTTPHeaderField: NibService.clientHeader) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return (request, route)
    }

    /// - Parameters:
    ///   - maxTokens: overrides the configured limit (voice output can be long).
    ///   - requireComplete: fail instead of returning output cut off by the token limit.
    static func run(command: NibCommand, text: String, settings: AIRequestSettings,
                    maxTokens: Int? = nil, requireComplete: Bool = false, extraInstruction: String? = nil) async throws -> String {
        let (request, route) = try prepare(command: command, text: text, settings: settings, maxTokens: maxTokens,
                                           extraInstruction: extraInstruction)
        let data: Data
        let response: URLResponse
        if settings.usesService {
            (data, response) = try await sendToService(token: settings.service.token) { token in
                var withToken = settings
                withToken.service.token = token
                return try prepare(command: command, text: text, settings: withToken, maxTokens: maxTokens,
                                   extraInstruction: extraInstruction).request
            }
        } else {
            (data, response) = try await send(request, provider: route.provider)
        }
        let output = try parse(data: data, response: response, provider: route.provider, providerID: route.providerID,
                               model: route.model, requireComplete: requireComplete)
        if let usage = usage(from: data, route: route) {
            await MainActor.run {
                ledger().record(model: usageLabel(model: route.model, viaService: settings.usesService),
                                          inputTokens: usage.input, outputTokens: usage.output, cost: usage.cost)
            }
        }
        return output
    }

    /// Service requests are listed apart in Usage: their cost is Nib's, not the user's.
    static func usageLabel(model: String, viaService: Bool) -> String {
        viaService ? "\(model) (Nib)" : model
    }

    /// Where usage is counted. Replaceable for tests, so they never touch the real ledger.
    static var ledger: @MainActor () -> UsageLedger = { UsageLedger.shared }

    /// Where a new install token is kept. Replaceable for tests.
    static var storeServiceToken: @MainActor (String) -> Void = { SettingsStore.shared.serviceToken = $0 }

    static func registerWithService(url: URL) async throws -> String {
        let token = try await NibService.register(base: url)
        await MainActor.run { storeServiceToken(token) }
        return token
    }

    /// Sends a request to Nib's service: registers this install first when it has no token, and once
    /// more if the service no longer recognizes the token (its data was reset, for example).
    static func sendToService(token: String, url: URL = NibService.baseURL,
                              make: (String) throws -> URLRequest) async throws -> (Data, URLResponse) {
        var token = token
        if token.isEmpty { token = try await registerWithService(url: url) }
        var (data, response) = try await send(try make(token), provider: NibService.name)
        if ServiceError.from(data: data, response: response)?.isInvalidToken == true {
            token = try await registerWithService(url: url)
            (data, response) = try await send(try make(token), provider: NibService.name)
        }
        return (data, response)
    }

    /// Token counts from a completion, with the cost OpenRouter, xAI or the service reports, or an
    /// estimate from the price table for OpenAI.
    static func usage(from data: Data, route: Route, catalog: PromptCatalog = .shared) -> (input: Int, output: Int, cost: Double?)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let usage = json["usage"] as? [String: Any] else { return nil }
        let input = usage["prompt_tokens"] as? Int ?? 0
        let output = usage["completion_tokens"] as? Int ?? 0
        let cost: Double?
        if route.providerID == .openrouter || route.providerID == nil {
            cost = (usage["cost"] as? NSNumber)?.doubleValue
        } else if route.providerID == .xai {
            // 1 USD = 10,000,000,000 ticks.
            cost = (usage["cost_in_usd_ticks"] as? NSNumber).map { $0.doubleValue / 10_000_000_000 }
        } else {
            cost = catalog.estimatedCost(model: route.model, inputTokens: input, outputTokens: output)
        }
        return (input, output, cost)
    }

    static func send(_ request: URLRequest, provider: String) async throws -> (Data, URLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError where error.code == .timedOut {
            throw AIError("\(provider) didn’t respond within \(Int(timeout)) seconds.")
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw AIError("Couldn’t reach \(provider): \(error.localizedDescription) Check your connection and try again.")
        }
        return (data, response)
    }

    static func parse(data: Data, response: URLResponse, provider: String, providerID: ProviderID? = nil,
                      model: String? = nil, requireComplete: Bool = false) throws -> String {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        // The service writes its errors for the user; providers' errors are explained.
        if provider == NibService.name, let error = ServiceError.from(data: data, response: response) { throw error }
        if let providerID, let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ProviderError.from(status: http.statusCode, data: data, provider: providerID.config, model: model)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let detail = (json?["error"] as? [String: Any])?["message"] as? String
                ?? String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let trimmed = String(detail.prefix(300))
            throw AIError("\(provider) error \(http.statusCode)\(trimmed.isEmpty ? "" : ": \(trimmed)")")
        }
        let choice = (json?["choices"] as? [[String: Any]])?.first
        if requireComplete && choice?["finish_reason"] as? String == "length" {
            throw AIError("The result was cut off. Try a shorter recording.")
        }
        let content = ((choice?["message"] as? [String: Any])?["content"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !content.isEmpty else { throw AIError("\(provider) returned an empty response.") }
        return normalizeOutput(content)
    }

    /// Mirrors text-output.ts `stripQuotes`: replace em dashes, trim.
    static func normalizeOutput(_ text: String) -> String {
        text.replacingOccurrences(of: "[ \t]*\u{2014}[ \t]*", with: ", ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Voice

struct TranscriptionSettings {
    /// The selected provider's key (ignored on the service).
    var apiKey: String
    var model: String
    /// ISO-639-1 code, or empty to auto-detect.
    var language: String
    var vocabulary: String
    /// Set when transcription goes through Nib's service instead of the user's own key.
    var service: ServiceAccess? = nil
    /// The provider own-key transcription goes to. Same as the text provider, always.
    var provider: ProviderID = .openai

    var usesService: Bool { service != nil }

    /// Only real ISO codes go to the API; a custom language (slug code) falls back to auto-detect.
    var apiLanguage: String { Language.known(code: language) != nil ? language : "" }

    func prompt(catalog: PromptCatalog = .shared) -> String {
        let prompts = catalog.transcriptionPrompts ?? [:]
        let base = prompts[language] ?? prompts["default"] ?? ""
        let terms = Vocabulary.parse(vocabulary)
        guard !terms.isEmpty else { return base }
        let leads = catalog.transcriptionVocabulary ?? [:]
        let lead = leads[language] ?? leads["default"] ?? ""
        let list = Vocabulary.join(terms) + "."
        return [base, lead, list].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Vocabulary as xAI key terms: at most 100, each at most 50 characters.
    var keyTerms: [String] {
        Array(Vocabulary.parse(vocabulary).filter { $0.count <= 50 }.prefix(100))
    }

    /// Languages for which xAI's `format=true` (numbers, punctuation) has an effect.
    static let xAIFormatLanguages: Set<String> = ["ar", "zh", "en", "fr", "de", "ja", "pt", "ru", "es", "sv", "vi"]
}

extension AIClient {
    /// The user message for voice commands: JSON keeps the selected text apart from what was said.
    /// - Parameter vocabulary: the user's terms, so the model can fix ones the transcription misheard.
    static func voiceInput(transcript: String, selectedText: String?, vocabulary: String = "") -> String {
        var payload = ["speech_transcript": transcript]
        if let selectedText, !selectedText.isEmpty { payload["selected_text"] = selectedText }
        let terms = Vocabulary.parse(vocabulary)
        if !terms.isEmpty { payload["vocabulary"] = Vocabulary.join(terms) }
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(data: data, encoding: .utf8) ?? transcript
    }

    /// Voice translations must cover the whole transcript. Models sometimes summarize long speech;
    /// a translation with far fewer words than the transcript is treated as cut short.
    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    static func looksShortened(transcript: String, output: String) -> Bool {
        let source = wordCount(transcript)
        guard source >= 12 else { return false }
        return Double(wordCount(output)) < Double(source) * 0.6
    }

    /// Runs a voice translation and, if the result looks shortened, asks once more for the full text,
    /// keeping whichever answer is longer.
    static func runVoiceTranslation(command: NibCommand, transcript: String, selectedText: String?,
                                    vocabulary: String = "", settings: AIRequestSettings) async throws -> String {
        let input = voiceInput(transcript: transcript, selectedText: selectedText, vocabulary: vocabulary)
        let maxTokens = voiceMaxTokens(transcript: transcript, configured: settings.maxTokens)
        let first = try await run(command: command, text: input, settings: settings, maxTokens: maxTokens, requireComplete: true)
        guard looksShortened(transcript: transcript, output: first) else { return first }
        try Task.checkCancellation()
        let note = "Your previous answer had \(wordCount(first)) words for a transcript of \(wordCount(transcript)) words, "
            + "so it left things out. Translate the complete transcript again, sentence by sentence, keeping everything."
        let second = try await run(command: command, text: input, settings: settings, maxTokens: maxTokens,
                                   requireComplete: true, extraInstruction: note)
        return wordCount(second) > wordCount(first) ? second : first
    }

    /// Voice output can be much longer than a typical rewrite.
    static func voiceMaxTokens(transcript: String, configured: Int) -> Int {
        max(configured, min(12_000, transcript.count / 2 + 2_048))
    }

    /// - Parameter seconds: the recording's length, sent to the service so it can enforce its limit.
    static func makeTranscriptionRequest(audio: Data, fileName: String, settings: TranscriptionSettings,
                                         seconds: Double? = nil, token: String? = nil) -> URLRequest {
        let boundary = "nib-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        func file() {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\nContent-Type: audio/mp4\r\n\r\n".utf8))
            body.append(audio)
            body.append(Data("\r\n".utf8))
        }
        let style = settings.service == nil ? settings.provider.config.transcription?.style ?? .openAI : .openAI
        switch style {
        case .openAI:
            file()
            field("model", settings.model)
            field("response_format", "json")
            if !settings.apiLanguage.isEmpty { field("language", settings.apiLanguage) }
            let prompt = settings.prompt()
            if !prompt.isEmpty { field("prompt", prompt) }
            if let seconds, settings.usesService { field("duration_seconds", String(format: "%.1f", seconds)) }
        case .xAI:
            // xAI detects the language and follows switches mid-sentence; a set language only biases it.
            // It takes no free-text prompt, so the vocabulary goes in as key terms. The file goes last.
            field("model", settings.model)
            if !settings.apiLanguage.isEmpty {
                field("language", settings.apiLanguage)
                if TranscriptionSettings.xAIFormatLanguages.contains(settings.apiLanguage) { field("format", "true") }
            }
            for term in settings.keyTerms { field("keyterm", term) }
            file()
        }
        body.append(Data("--\(boundary)--\r\n".utf8))

        var request: URLRequest
        if let service = settings.service {
            request = NibService.request("v1/transcribe", base: service.url, token: token ?? service.token, timeout: 120)
        } else {
            let url = settings.provider.config.transcription?.url ?? ProviderConfig.openAI.transcription!.url
            request = URLRequest(url: url, timeoutInterval: 120)
            request.setValue("Bearer \(settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines))",
                             forHTTPHeaderField: "Authorization")
        }
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    static func voiceUnsupportedMessage(_ provider: ProviderConfig) -> String {
        "\(provider.shortName) can’t transcribe voice. Choose OpenAI or xAI (Grok) in Nib Settings → AI Models to use voice."
    }

    /// Why the service can't transcribe this recording, or nil when it can.
    static func serviceVoiceProblem(config: ServiceConfig, seconds: Double) -> String? {
        guard config.transcription.enabled else {
            return "Voice isn’t part of \(NibService.name). Choose OpenAI or xAI (Grok) with your own key in Nib Settings → AI Models to use it."
        }
        guard seconds <= Double(config.transcription.maxSeconds) + 1 else {
            let minutes = max(1, config.transcription.maxSeconds / 60)
            return "\(NibService.name) transcribes up to \(minutes) minute\(minutes == 1 ? "" : "s") at a time. "
                + "Record less, or use your own OpenAI or xAI key (Nib Settings → AI Models)."
        }
        return nil
    }

    static func transcribe(fileURL: URL, settings: TranscriptionSettings) async throws -> String {
        let provider = settings.provider.config
        if !settings.usesService {
            guard provider.supportsVoice else { throw AIError(voiceUnsupportedMessage(provider)) }
            guard !settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AIError(provider.missingKeyMessage)
            }
        }
        let audio = try Data(contentsOf: fileURL)
        guard !audio.isEmpty else { throw AIError("The recording was empty.") }
        guard audio.count < 24 * 1024 * 1024 else { throw AIError("The recording is too long to transcribe.") }
        let seconds = audioSeconds(fileURL)
        let data: Data
        let response: URLResponse
        if let service = settings.service {
            if let problem = serviceVoiceProblem(config: service.config, seconds: seconds) { throw AIError(problem) }
            (data, response) = try await sendToService(token: service.token, url: service.url) { token in
                makeTranscriptionRequest(audio: audio, fileName: "recording.m4a", settings: settings,
                                         seconds: seconds, token: token)
            }
            if let error = ServiceError.from(data: data, response: response) { throw error }
        } else {
            let request = makeTranscriptionRequest(audio: audio, fileName: "recording.m4a", settings: settings)
            (data, response) = try await send(request, provider: provider.shortName)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw ProviderError.from(status: http.statusCode, data: data, provider: provider, model: settings.model)
            }
        }
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let detail = (json?["error"] as? [String: Any])?["message"] as? String ?? ""
            throw AIError("Transcription error \(http.statusCode)\(detail.isEmpty ? "" : ": \(detail.prefix(300))")")
        }
        let heard = (json?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let text = Vocabulary.joinSplitTerms(in: heard, terms: Vocabulary.parse(settings.vocabulary))
        guard !text.isEmpty else { throw AIError("No speech was recognized. Try again, a bit closer to the mic.") }
        let cost = transcriptionCost(model: settings.model, seconds: seconds)
        let label = usageLabel(model: settings.model, viaService: settings.usesService)
        await MainActor.run { ledger().recordTranscription(model: label, seconds: seconds, cost: cost) }
        return text
    }

    static func audioSeconds(_ url: URL) -> Double {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    /// Estimated from the per-minute price table, or nil when the model isn't listed.
    static func transcriptionCost(model: String, seconds: Double, catalog: PromptCatalog = .shared) -> Double? {
        guard let perMinute = catalog.transcriptionPricingPerMinute?[model] else { return nil }
        return perMinute * seconds / 60
    }
}

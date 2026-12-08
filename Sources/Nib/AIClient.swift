import Foundation

/// Everything a request needs, captured once so settings edits mid-request don't matter.
struct AIRequestSettings {
    var openAIKey: String
    var openRouterKey: String
    var defaultModel: String
    var modelOverrides: [String: String]
    var temperature: Double
    var maxTokens: Int
    var additionalContext: String

    var hasAnyKey: Bool { !openAIKey.isEmpty || !openRouterKey.isEmpty }

    func model(for command: NibCommand) -> String {
        let override = modelOverrides[command.preferenceName]?.trimmingCharacters(in: .whitespaces) ?? ""
        return override.isEmpty ? defaultModel : override
    }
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
        additionalContext: String
    ) -> [[String: String]] {
        let context = additionalContext.trimmingCharacters(in: .whitespacesAndNewlines)
        let system = context.isEmpty
            ? "\(template.system)\n\n\(styleRule)"
            : "\(template.system)\n\nAdditional user context:\n\(context)\n\n\(styleRule)"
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
    }

    static func route(model: String, settings: AIRequestSettings) throws -> Route {
        let openAI = isOpenAIModel(model)
        if openAI && !settings.openAIKey.isEmpty {
            return Route(url: URL(string: "https://api.openai.com/v1/chat/completions")!,
                         key: settings.openAIKey, model: model, provider: "OpenAI")
        }
        if !settings.openRouterKey.isEmpty {
            return Route(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!,
                         key: settings.openRouterKey, model: openAI ? "openai/\(model)" : model,
                         provider: "OpenRouter")
        }
        if openAI { throw AIError("Add an OpenAI or OpenRouter API key in Nib Settings.") }
        throw AIError("“\(model)” needs an OpenRouter API key, or choose an OpenAI model.")
    }

    static func makeRequest(command: NibCommand, text: String, settings: AIRequestSettings,
                            maxTokens: Int? = nil, catalog: PromptCatalog = .shared) throws -> URLRequest {
        guard let template = catalog.template(for: command) else {
            throw AIError("Unknown action: \(command.action)")
        }
        let route = try route(model: settings.model(for: command), settings: settings)
        var body = completionParameters(model: route.model, temperature: settings.temperature,
                                        maxTokens: maxTokens ?? settings.maxTokens)
        body["model"] = route.model
        body["messages"] = buildMessages(template: template, styleRule: catalog.styleRule(for: template, text: text),
                                         text: text, additionalContext: settings.additionalContext)

        var request = URLRequest(url: route.url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(route.key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if route.provider == "OpenRouter" { request.setValue("Nib", forHTTPHeaderField: "X-Title") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// - Parameters:
    ///   - maxTokens: overrides the configured limit (voice output can be long).
    ///   - requireComplete: fail instead of returning output cut off by the token limit.
    static func run(command: NibCommand, text: String, settings: AIRequestSettings,
                    maxTokens: Int? = nil, requireComplete: Bool = false) async throws -> String {
        let request = try makeRequest(command: command, text: text, settings: settings, maxTokens: maxTokens)
        let provider = request.url?.host?.contains("openrouter") == true ? "OpenRouter" : "OpenAI"
        let (data, response) = try await send(request, provider: provider)
        return try parse(data: data, response: response, provider: provider, requireComplete: requireComplete)
    }

    private static func send(_ request: URLRequest, provider: String) async throws -> (Data, URLResponse) {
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
            throw AIError("\(provider) request failed: \(error.localizedDescription)")
        }
        return (data, response)
    }

    static func parse(data: Data, response: URLResponse, provider: String,
                      requireComplete: Bool = false) throws -> String {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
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
    var apiKey: String
    var model: String
    /// ISO-639-1 code, or empty to auto-detect.
    var language: String
    var vocabulary: String

    /// Only real ISO codes go to the API; a custom language (slug code) falls back to auto-detect.
    var apiLanguage: String { Language.known(code: language) != nil ? language : "" }

    func prompt(catalog: PromptCatalog = .shared) -> String {
        let prompts = catalog.transcriptionPrompts ?? [:]
        let base = prompts[language] ?? prompts["default"] ?? ""
        let terms = vocabulary.trimmingCharacters(in: .whitespacesAndNewlines)
        return terms.isEmpty ? base : "\(base) \(terms)"
    }
}

extension AIClient {
    /// The user message for voice commands: JSON keeps the selected text apart from what was said.
    static func voiceInput(transcript: String, selectedText: String?) -> String {
        var payload = ["speech_transcript": transcript]
        if let selectedText, !selectedText.isEmpty { payload["selected_text"] = selectedText }
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(data: data, encoding: .utf8) ?? transcript
    }

    /// Voice output can be much longer than a typical rewrite.
    static func voiceMaxTokens(transcript: String, configured: Int) -> Int {
        max(configured, min(12_000, transcript.count / 2 + 2_048))
    }

    static func makeTranscriptionRequest(audio: Data, fileName: String,
                                         settings: TranscriptionSettings) -> URLRequest {
        let boundary = "nib-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\nContent-Type: audio/mp4\r\n\r\n".utf8))
        body.append(audio)
        body.append(Data("\r\n".utf8))
        field("model", settings.model)
        field("response_format", "json")
        if !settings.apiLanguage.isEmpty { field("language", settings.apiLanguage) }
        let prompt = settings.prompt()
        if !prompt.isEmpty { field("prompt", prompt) }
        body.append(Data("--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!,
                                 timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("Bearer \(settings.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    static func transcribe(fileURL: URL, settings: TranscriptionSettings) async throws -> String {
        guard !settings.apiKey.isEmpty else {
            throw AIError("Voice needs an OpenAI API key (OpenRouter can’t transcribe audio). Add one in Nib Settings.")
        }
        let audio = try Data(contentsOf: fileURL)
        guard !audio.isEmpty else { throw AIError("The recording was empty.") }
        guard audio.count < 24 * 1024 * 1024 else { throw AIError("The recording is too long to transcribe.") }
        let request = makeTranscriptionRequest(audio: audio, fileName: "recording.m4a", settings: settings)
        let (data, response) = try await send(request, provider: "OpenAI")
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let detail = (json?["error"] as? [String: Any])?["message"] as? String ?? ""
            throw AIError("OpenAI transcription error \(http.statusCode)\(detail.isEmpty ? "" : ": \(detail.prefix(300))")")
        }
        let text = (json?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { throw AIError("No speech was recognized. Try again, a bit closer to the mic.") }
        return text
    }
}

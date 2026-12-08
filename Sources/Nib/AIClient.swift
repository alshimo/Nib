import AVFoundation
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
        return (request, route)
    }

    /// - Parameters:
    ///   - maxTokens: overrides the configured limit (voice output can be long).
    ///   - requireComplete: fail instead of returning output cut off by the token limit.
    static func run(command: NibCommand, text: String, settings: AIRequestSettings,
                    maxTokens: Int? = nil, requireComplete: Bool = false, extraInstruction: String? = nil) async throws -> String {
        let (request, route) = try prepare(command: command, text: text, settings: settings, maxTokens: maxTokens,
                                           extraInstruction: extraInstruction)
        let (data, response) = try await send(request, provider: route.provider)
        let output = try parse(data: data, response: response, provider: route.provider, requireComplete: requireComplete)
        if let usage = usage(from: data, route: route) {
            await MainActor.run {
                UsageLedger.shared.record(model: route.model, inputTokens: usage.input,
                                          outputTokens: usage.output, cost: usage.cost)
            }
        }
        return output
    }

    /// Token counts from a completion, with the cost OpenRouter reports or an estimate for OpenAI.
    static func usage(from data: Data, route: Route, catalog: PromptCatalog = .shared) -> (input: Int, output: Int, cost: Double?)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let usage = json["usage"] as? [String: Any] else { return nil }
        let input = usage["prompt_tokens"] as? Int ?? 0
        let output = usage["completion_tokens"] as? Int ?? 0
        let cost: Double?
        if route.provider == "OpenRouter" {
            cost = (usage["cost"] as? NSNumber)?.doubleValue
        } else {
            cost = catalog.estimatedCost(model: route.model, inputTokens: input, outputTokens: output)
        }
        return (input, output, cost)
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
                                    settings: AIRequestSettings) async throws -> String {
        let input = voiceInput(transcript: transcript, selectedText: selectedText)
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
        let seconds = audioSeconds(fileURL)
        let cost = transcriptionCost(model: settings.model, seconds: seconds)
        await MainActor.run { UsageLedger.shared.recordTranscription(model: settings.model, seconds: seconds, cost: cost) }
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

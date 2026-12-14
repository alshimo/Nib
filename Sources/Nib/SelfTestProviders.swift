import Foundation

/// Offline checks of provider selection, key isolation and errors. Every HTTP request is answered
/// by `MockHTTP`, which also counts them, so "no fallback" is checked by what was actually sent.
/// Keys below are placeholders, not real credentials.
extension SelfTest {
    static func providerChecks(check: (Bool, String) -> Void, command: (String) -> NibCommand?) {
        let rewrite = command("rewrite")!
        let voiceMessage = command("voice-message")!
        let testLedger = MainActor.assumeIsolated { UsageLedger(defaults: UserDefaults(suiteName: "nib.selftest.\(UUID().uuidString)")!) }
        MainActor.assumeIsolated { AIClient.ledger = { testLedger } }
        URLProtocol.registerClass(MockHTTP.self)
        defer { URLProtocol.unregisterClass(MockHTTP.self) }

        let keys: [ProviderID: String] = [.openai: "test-openai-key", .xai: "test-xai-key", .openrouter: "test-openrouter-key"]
        func own(_ provider: ProviderID, key: String? = nil) -> AIRequestSettings {
            AIRequestSettings(provider: provider, apiKey: key ?? keys[provider] ?? "", defaultModel: "gpt-5.6-luna",
                              modelOverrides: ["voice": "gpt-5.6-sol"], temperature: 0.3, maxTokens: 1_000,
                              additionalContext: "", vocabulary: "Rekord")
        }
        func bodyJSON(_ request: URLRequest?) -> [String: Any] {
            (request?.httpBody).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        }
        func run(_ settings: AIRequestSettings, _ cmd: NibCommand = rewrite, text: String = "hello") -> Result<String, Error> {
            blocking { try await AIClient.run(command: cmd, text: text, settings: settings) }
        }
        func message(_ result: Result<String, Error>) -> String {
            if case .failure(let error) = result { return error.localizedDescription }
            return ""
        }
        func kind(_ result: Result<String, Error>) -> ProviderError.Kind? {
            if case .failure(let error as ProviderError) = result { return error.kind }
            return nil
        }

        // Migration: existing installs keep what they had.
        check(SettingsStore.initialProvider(stored: nil, openAIKey: "k", openRouterKey: "") == .openai
              && SettingsStore.initialProvider(stored: nil, openAIKey: "k", openRouterKey: "r") == .openai
              && SettingsStore.initialProvider(stored: nil, openAIKey: "", openRouterKey: "") == .openai,
              "migration: existing OpenAI users (and new installs) get OpenAI")
        check(SettingsStore.initialProvider(stored: nil, openAIKey: "", openRouterKey: "r") == .openrouter,
              "migration: an OpenRouter-only install stays on OpenRouter")
        check(SettingsStore.initialProvider(stored: "xai", openAIKey: "k", openRouterKey: "") == .xai
              && SettingsStore.initialProvider(stored: "bogus", openAIKey: "k", openRouterKey: "") == .openai,
              "a saved provider is kept; an unknown one falls back to the migration rule")
        check(SettingsStore.initialAccessMode(stored: nil, keys: [.openai: "", .xai: ""]) == .service
              && SettingsStore.initialAccessMode(stored: nil, keys: [.openai: "k"]) == .ownKeys
              && SettingsStore.initialAccessMode(stored: "service", keys: [.openai: "k"]) == .service
              && SettingsStore.initialAccessMode(stored: "ownKeys", keys: [:]) == .ownKeys,
              "access mode: new installs on the service, existing key users on their keys, saved choice kept")

        // Provider config
        check(ProviderConfig.xAI.textModels() == ["grok-4.7"] && ProviderConfig.xAI.transcription?.models == ["grok-voice-transcribe-2.0"]
              && ProviderConfig.xAI.chatURL.absoluteString == "https://api.x.ai/v1/chat/completions"
              && ProviderConfig.xAI.transcription?.url.absoluteString == "https://api.x.ai/v1/stt", "xAI endpoints and models")
        check(ProviderConfig.openAI.textModels().allSatisfy(AIClient.isOpenAIModel) && !ProviderConfig.openAI.textModels().isEmpty,
              "OpenAI offers only OpenAI models")
        check(!ProviderConfig.openRouter.supportsVoice && ProviderConfig.openAI.supportsVoice && ProviderConfig.xAI.supportsVoice,
              "voice: OpenAI and xAI, not OpenRouter")
        check(ProviderID.allCases.map { $0.config.keychainAccount } == ["openai", "xai", "openrouter"],
              "one Keychain item per provider; OpenAI's and OpenRouter's keep their old names")
        let xaiParams = ProviderConfig.xAI.completionParameters(model: "grok-4.7", temperature: 0.7, maxTokens: 900)
        check(xaiParams["reasoning_effort"] as? String == "low" && xaiParams["max_completion_tokens"] as? Int == 900
              && xaiParams["temperature"] == nil && xaiParams["max_tokens"] == nil, "xAI: low reasoning, max_completion_tokens, no temperature")

        // Switching OpenAI → xAI → OpenAI: each step uses only that provider's endpoint and key.
        var switched = true
        for provider in [ProviderID.openai, .xai, .openai] {
            let request = try? AIClient.makeRequest(command: rewrite, text: "hi", settings: own(provider))
            let body = bodyJSON(request)
            switched = switched && request?.url == provider.config.chatURL
                && request?.value(forHTTPHeaderField: "Authorization") == "Bearer \(keys[provider]!)"
                && body["model"] as? String == (provider == .xai ? "grok-4.7" : "gpt-5.6-luna")
        }
        check(switched, "OpenAI → xAI → OpenAI: endpoint, key and model follow the selection")
        let xaiRequest = try? AIClient.makeRequest(command: voiceMessage, text: "{}", settings: own(.xai))
        let xaiBody = bodyJSON(xaiRequest)
        check(xaiBody["model"] as? String == "grok-4.7" && xaiBody["reasoning_effort"] as? String == "low"
              && (xaiBody["messages"] as? [[String: String]])?.first?["content"]?.contains("Rekord") == true,
              "xAI: voice cleanup runs on grok-4.7 (an OpenAI override is ignored) with the vocabulary")

        // Mocked text requests
        MockHTTP.reset(.init(status: 200, body: #"{"choices":[{"message":{"content":"فردا deploy نکن. Don't deploy Rekord."},"finish_reason":"stop"}],"usage":{"prompt_tokens":10,"completion_tokens":5,"cost_in_usd_ticks":20000000}}"#))
        let ok = run(own(.xai))
        let sent = MockHTTP.sent
        check((try? ok.get()) == "فردا deploy نکن. Don't deploy Rekord.", "xAI text: mixed Persian/English and negation come back untouched")
        check(sent.count == 1 && sent.first?.url?.host == "api.x.ai" && sent.first?.url?.path == "/v1/chat/completions"
              && sent.first?.value(forHTTPHeaderField: "Authorization") == "Bearer test-xai-key", "xAI text: one request, to xAI, with the xAI key")
        let grokUsage = MainActor.assumeIsolated { testLedger.byModel["grok-4.7"] }
        check(grokUsage.map { $0.requests == 1 && abs($0.cost - 0.002) < 1e-9 } == true, "xAI cost read from cost_in_usd_ticks")

        let credit = #"{"code":"The caller does not have permission to execute the specified operation","error":"Your team has either used all available credits or reached its monthly spending limit."}"#
        let failures: [(ProviderID, Int, String, ProviderError.Kind, String)] = [
            (.xai, 403, credit, .noCredit, "console.x.ai"),
            (.xai, 400, #"{"error":"Incorrect API key provided: te***ey."}"#, .invalidKey, "AI Models"),
            (.xai, 401, "", .invalidKey, "didn’t accept your API key"),
            (.xai, 429, #"{"error":"Too many requests"}"#, .rateLimited, "Wait a moment"),
            (.xai, 503, "", .unavailable, "status.x.ai"),
            (.openai, 429, #"{"error":{"message":"You exceeded your current quota","type":"insufficient_quota","code":"insufficient_quota"}}"#, .noCredit, "platform.openai.com"),
            (.openai, 401, #"{"error":{"message":"Incorrect API key provided","code":"invalid_api_key"}}"#, .invalidKey, "AI Models"),
            (.openai, 500, "", .unavailable, "status.openai.com"),
        ]
        for (provider, status, body, expected, hint) in failures {
            MockHTTP.reset(.init(status: status, body: body))
            let result = run(own(provider))
            let requests = MockHTTP.sent
            check(kind(result) == expected && message(result).contains(hint) && requests.count == 1
                  && requests.allSatisfy { $0.url?.host == provider.config.chatURL.host }
                  && !message(result).contains(keys[provider]!),
                  "\(provider.config.shortName) \(status) → \(expected): actionable, one request, no fallback, key not shown")
        }

        // Key isolation: the selected provider's key or nothing.
        MockHTTP.reset(.init(status: 200, body: "{}"))
        let noXAIKey = run(own(.xai, key: ""))
        check(message(noXAIKey).contains("xAI API key") && MockHTTP.sent.isEmpty,
              "xAI without its key fails before any request, even with other keys saved")
        check((try? AIClient.route(model: "grok-4.7", settings: own(.xai)))?.key == "test-xai-key"
              && (try? AIClient.route(model: "gpt-5.6-luna", settings: own(.openai)))?.key == "test-openai-key",
              "each route carries only its provider's key")

        // Speech to text
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("nib-selftest-\(UUID().uuidString).m4a")
        try? Data(repeating: 7, count: 64).write(to: audio)
        defer { try? FileManager.default.removeItem(at: audio) }
        let xaiVoice = TranscriptionSettings(apiKey: "test-xai-key", model: "grok-voice-transcribe-2.0", language: "fa",
                                             vocabulary: "Rekord, PostgreSQL, \(String(repeating: "x", count: 60))", provider: .xai)
        let multipart = AIClient.makeTranscriptionRequest(audio: Data([1, 2, 3]), fileName: "r.m4a", settings: xaiVoice)
        let form = String(decoding: multipart.httpBody ?? Data(), as: UTF8.self)
        check(multipart.url?.absoluteString == "https://api.x.ai/v1/stt"
              && multipart.value(forHTTPHeaderField: "Authorization") == "Bearer test-xai-key"
              && form.contains("name=\"model\"\r\n\r\ngrok-voice-transcribe-2.0") && form.contains("name=\"language\"\r\n\r\nfa")
              && form.contains("name=\"keyterm\"\r\n\r\nRekord") && form.contains("name=\"keyterm\"\r\n\r\nPostgreSQL")
              && !form.contains("xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx") && !form.contains("name=\"prompt\"")
              && !form.contains("name=\"format\"") && !form.contains("response_format"),
              "xAI STT request: model, language hint, vocabulary as key terms (≤50 chars), no prompt; no format for Persian")
        let fieldStarts = form.ranges(of: "; name=\"").map(\.lowerBound)
        check(form.range(of: "; name=\"file\"")?.lowerBound == fieldStarts.last && fieldStarts.count > 1, "xAI STT: file is the last field")
        let english = TranscriptionSettings(apiKey: "k", model: "grok-voice-transcribe-2.0", language: "en", vocabulary: "", provider: .xai)
        let auto = TranscriptionSettings(apiKey: "k", model: "grok-voice-transcribe-2.0", language: "", vocabulary: "", provider: .xai)
        let englishForm = String(decoding: AIClient.makeTranscriptionRequest(audio: Data([1]), fileName: "r.m4a", settings: english).httpBody ?? Data(), as: UTF8.self)
        let autoForm = String(decoding: AIClient.makeTranscriptionRequest(audio: Data([1]), fileName: "r.m4a", settings: auto).httpBody ?? Data(), as: UTF8.self)
        check(englishForm.contains("name=\"format\"\r\n\r\ntrue") && !autoForm.contains("name=\"language\"") && !autoForm.contains("name=\"format\""),
              "xAI STT: format only with a supported language; detect automatically sends neither")

        MockHTTP.reset(.init(status: 200, body: #"{"text":"فردا re kord رو deploy نکن, don't deploy","language":"fa","duration":2.5}"#))
        let transcript = blocking { try await AIClient.transcribe(fileURL: audio, settings: xaiVoice) }
        check((try? transcript.get()) == "فردا Rekord رو deploy نکن, don't deploy" && MockHTTP.sent.count == 1
              && MockHTTP.sent.first?.url?.host == "api.x.ai", "xAI STT: mixed Persian/English kept, negation kept, vocabulary joined")
        MockHTTP.reset(.init(status: 401, body: ""))
        let rejected = blocking { try await AIClient.transcribe(fileURL: audio, settings: xaiVoice) }
        if case .failure(let error as ProviderError) = rejected {
            check(error.kind == .invalidKey && MockHTTP.sent.count == 1, "xAI STT 401: key error, no retry elsewhere")
        } else { check(false, "xAI STT 401: key error, no retry elsewhere") }

        MockHTTP.reset(.init(status: 200, body: #"{"text":"hi"}"#))
        let openAIVoice = TranscriptionSettings(apiKey: "test-openai-key", model: "gpt-4o-transcribe", language: "fa", vocabulary: "", provider: .openai)
        _ = blocking { try await AIClient.transcribe(fileURL: audio, settings: openAIVoice) }
        check(MockHTTP.sent.count == 1 && MockHTTP.sent.first?.url?.absoluteString == "https://api.openai.com/v1/audio/transcriptions"
              && MockHTTP.sent.first?.value(forHTTPHeaderField: "Authorization") == "Bearer test-openai-key", "OpenAI STT unchanged")

        MockHTTP.reset(.init(status: 200, body: "{}"))
        let routerVoice = TranscriptionSettings(apiKey: "test-openrouter-key", model: "", language: "", vocabulary: "", provider: .openrouter)
        let noVoice = blocking { try await AIClient.transcribe(fileURL: audio, settings: routerVoice) }
        let missingVoiceKey = blocking { try await AIClient.transcribe(fileURL: audio, settings: TranscriptionSettings(
            apiKey: "", model: "grok-voice-transcribe-2.0", language: "", vocabulary: "", provider: .xai)) }
        if case .failure(let a) = noVoice, case .failure(let b) = missingVoiceKey {
            check(a.localizedDescription.contains("can’t transcribe") && b.localizedDescription.contains("xAI API key") && MockHTTP.sent.isEmpty,
                  "voice on OpenRouter or without the xAI key fails without any request")
        } else { check(false, "voice on OpenRouter or without the xAI key fails without any request") }

        // Nib's free tier: text only, never paid for by a provider failure.
        let serviceURL = URL(string: "https://nib.example")!
        var free = AIRequestSettings(provider: .xai, apiKey: "test-xai-key", defaultModel: "gpt-5.6-luna", modelOverrides: [:],
                                     temperature: 0.3, maxTokens: 1_000, additionalContext: "", accessMode: .service,
                                     service: ServiceAccess(url: serviceURL, token: "nib_t", config: .fallback))
        MockHTTP.reset(.init(status: 200, body: #"{"choices":[{"message":{"content":"ok"}}]}"#))
        _ = run(free)
        check(MockHTTP.sent.count == 1 && MockHTTP.sent.first?.url?.absoluteString == "https://nib.example/v1/chat"
              && MockHTTP.sent.first?.value(forHTTPHeaderField: "Authorization") == "Bearer nib_t",
              "free tier: text goes to the service with the install token, never a provider key")
        let freeVoice = TranscriptionSettings(apiKey: "", model: "", language: "fa", vocabulary: "",
                                              service: free.service, provider: .xai)
        MockHTTP.reset(.init(status: 200, body: "{}"))
        let freeVoiceResult = blocking { try await AIClient.transcribe(fileURL: audio, settings: freeVoice) }
        if case .failure(let error) = freeVoiceResult {
            check(error.localizedDescription.contains("isn’t part") && MockHTTP.sent.isEmpty, "free tier: voice stays off, nothing sent")
        } else { check(false, "free tier: voice stays off, nothing sent") }
        free.accessMode = .ownKeys
        MockHTTP.reset(.init(status: 402, body: #"{"error":"Payment required"}"#))
        let ownFailure = run(free)
        check(kind(ownFailure) == .noCredit && MockHTTP.sent.count == 1 && MockHTTP.sent.allSatisfy { $0.url?.host == "api.x.ai" },
              "an out-of-credit key is never retried on Nib’s service")

        // Key check: GET with the key only.
        let checkRequest = KeyCheck.request(provider: .xAI, key: " test-xai-key ")
        check(checkRequest.httpMethod == "GET" && checkRequest.httpBody == nil && checkRequest.url?.absoluteString == "https://api.x.ai/v1/api-key"
              && checkRequest.value(forHTTPHeaderField: "Authorization") == "Bearer test-xai-key", "key check sends no content")
        func reply(_ status: Int) -> HTTPURLResponse { HTTPURLResponse(url: serviceURL, statusCode: status, httpVersion: nil, headerFields: nil)! }
        check(KeyCheck.problem(provider: .xAI, data: Data(#"{"api_key_blocked":false,"api_key_disabled":false,"team_blocked":false}"#.utf8), response: reply(200)) == nil
              && KeyCheck.problem(provider: .xAI, data: Data(#"{"api_key_disabled":true}"#.utf8), response: reply(200))?.contains("disabled") == true
              && KeyCheck.problem(provider: .openAI, data: Data(), response: reply(401))?.contains("didn’t accept") == true,
              "key check: accepted, disabled and rejected keys")

        // Prompts
        let catalog = PromptCatalog.shared
        check(["voice-translate-fa", "voice-message", "voice-reply", "voice-edit"].allSatisfy {
            catalog.template(for: command($0)!)!.system.contains("\"don't deploy\" must never become \"deploy\"")
        }, "voice prompts keep negations")
        check(AIClient.voiceInput(transcript: "فردا deploy نکن", selectedText: nil).contains("فردا deploy نکن"),
              "the transcript reaches the cleanup step as spoken")
    }

    /// Runs async work to completion from synchronous self-test code.
    static func blocking<T>(_ body: @escaping @Sendable () async throws -> T) -> Result<T, Error> {
        let box = ResultBox<T>()
        Task.detached {
            let result: Result<T, Error>
            do { result = .success(try await body()) } catch { result = .failure(error) }
            await MainActor.run { box.result = result }
        }
        while box.result == nil { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02)) }
        return box.result!
    }
}

final class ResultBox<T>: @unchecked Sendable {
    var result: Result<T, Error>?
}

/// Answers every request with a canned reply and remembers what was asked.
final class MockHTTP: URLProtocol {
    struct Reply { var status: Int; var body: String }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var reply = Reply(status: 200, body: "{}")
    nonisolated(unsafe) private static var requests: [URLRequest] = []

    static func reset(_ newReply: Reply) {
        lock.lock(); reply = newReply; requests = []; lock.unlock()
    }

    static var sent: [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return requests
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.requests.append(request)
        let reply = Self.reply
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

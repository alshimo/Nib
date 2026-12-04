import Foundation

/// Command-line checks, run before the app starts:
///   Nib --self-test                         offline checks of the catalog and request building
///   Nib --complete <command-id> [--model m] reads stdin, calls the API with
///                                            OPENAI_API_KEY / OPENROUTER_API_KEY, prints the result
enum SelfTest {
    static func runIfRequested() -> Int32? {
        let args = CommandLine.arguments
        if args.contains("--self-test") { return offline() }
        if let index = args.firstIndex(of: "--complete") { return complete(args: args, index: index) }
        if let index = args.firstIndex(of: "--voice-check") { return voiceCheck(args: args, index: index) }
        return nil
    }

    private static func offline() -> Int32 {
        var failures = 0
        func check(_ condition: Bool, _ name: String) {
            print(condition ? "ok   \(name)" : "FAIL \(name)")
            if !condition { failures += 1 }
        }

        let catalog = PromptCatalog.shared
        check(!catalog.commands.isEmpty, "catalog has commands (\(catalog.commands.count))")
        check(catalog.commands.allSatisfy { catalog.templates[$0.action] != nil }, "every command has a template")
        check(catalog.models.contains(catalog.defaultModel), "default model is in the model list")

        let rewrite = catalog.command(id: "rewrite")!
        let template = catalog.templates[rewrite.action]!
        let messages = AIClient.buildMessages(template: template, styleRule: catalog.outputStyleRule,
                                              text: "hello {text} world", additionalContext: "I work at Acme")
        check(messages.count == 2, "two messages")
        check(messages[0]["content"]!.contains("Additional user context:\nI work at Acme"), "context in system prompt")
        check(messages[0]["content"]!.hasSuffix(catalog.outputStyleRule), "style rule ends system prompt")
        check(messages[1]["content"]!.contains("<source_text>\nhello {text} world\n</source_text>"), "source wrapped once")

        let multiline = catalog.styleRule(for: template, text: "first line\nsecond line\n\nfourth")
        check(multiline.contains("written on 4 lines") && multiline.hasSuffix(catalog.outputStyleRule), "multi-line rewrite keeps line breaks")
        check(catalog.styleRule(for: template, text: "one line") == catalog.outputStyleRule, "single line gets no line rule")
        check(catalog.outputStyleRule.contains("digits stay digits"), "numbers stay as written")
        check(catalog.command(id: "corporate").map { $0.group == "Rewrite" && catalog.templates[$0.action]?.keepLineBreaks == true } == true,
              "corporate rewrite in Rewrite group")
        let summary = catalog.templates[catalog.command(id: "summarize")!.action]!
        check(catalog.styleRule(for: summary, text: "a\nb") == catalog.outputStyleRule, "summaries may reflow lines")
        check(["rewrite", "workplace", "corporate", "friendly", "shorten", "humor", "translate-en", "translate-fa", "show-fa"].allSatisfy {
            catalog.templates[catalog.command(id: $0)!.action]?.keepLineBreaks == true }, "rewrites and translations keep lines")

        let gpt56 = AIClient.completionParameters(model: "gpt-5.6-luna", temperature: 0.3, maxTokens: 1_000)
        check(gpt56["max_completion_tokens"] as? Int == 1_000 && gpt56["reasoning_effort"] as? String == "none",
              "gpt-5.6 uses max_completion_tokens + no reasoning")
        check(gpt56["temperature"] == nil, "gpt-5 omits temperature")
        let gpt50 = AIClient.completionParameters(model: "gpt-5", temperature: 0.3, maxTokens: 50_000)
        check(gpt50["reasoning_effort"] == nil && gpt50["max_completion_tokens"] as? Int == 16_000,
              "gpt-5 keeps reasoning, clamps tokens")
        let claude = AIClient.completionParameters(model: "anthropic/claude-sonnet-5", temperature: 0.3, maxTokens: 10)
        check(claude["temperature"] == nil && claude["max_tokens"] as? Int == 10, "claude omits temperature")
        let mini = AIClient.completionParameters(model: "gpt-4o-mini", temperature: 9, maxTokens: 10)
        check(mini["temperature"] as? Double == 2, "temperature clamped")

        var settings = AIRequestSettings(openAIKey: "a", openRouterKey: "", defaultModel: "gpt-5.6-luna",
                                         modelOverrides: ["translateEs": "z-ai/glm-5.2"], temperature: 0.3,
                                         maxTokens: 1_000, additionalContext: "")
        check((try? AIClient.route(model: "gpt-5.6-luna", settings: settings))?.provider == "OpenAI", "gpt → OpenAI")
        check((try? AIClient.route(model: "z-ai/glm-5.2", settings: settings)) == nil, "non-OpenAI needs OpenRouter key")
        settings.openRouterKey = "b"
        check((try? AIClient.route(model: "z-ai/glm-5.2", settings: settings))?.provider == "OpenRouter", "other → OpenRouter")
        settings.openAIKey = ""
        check((try? AIClient.route(model: "gpt-4o-mini", settings: settings))?.model == "openai/gpt-4o-mini",
              "gpt via OpenRouter gets openai/ prefix")
        check(settings.model(for: catalog.command(id: "translate-es-formal")!) == "z-ai/glm-5.2",
              "override shared by preferenceName")
        check(settings.model(for: rewrite) == "gpt-5.6-luna", "no override → default")

        // Show
        let shown = catalog.commands.filter(\.showsResult)
        check(shown.map(\.id) == ["show-en", "show-fa", "show-tr", "show-es", "show-en-casual"], "five show commands")
        check(shown.allSatisfy { catalog.templates[$0.action] != nil && $0.translationInput && !$0.isVoice },
              "show commands reuse translation templates")
        check(ResultCard(text: "سلام، حالت چطوره؟ امروز کار زیادی داریم.", title: "").isRightToLeft, "Persian result is RTL")
        check(!ResultCard(text: "Hello, how are you? Lots to do today.", title: "").isRightToLeft, "English result is LTR")
        let mixed = ResultCard(text: "@here خب، First Weber برای Xpressdocs کاملاً جدید است.\nآیا می‌توانیم یک XPD agent تهیه کنیم؟", title: "")
        check(mixed.isRightToLeft, "Persian with English names and @mentions is RTL")
        check(mixed.displayText.components(separatedBy: "\n").allSatisfy { $0.hasPrefix("\u{200F}") }, "every RTL line starts right to left")
        check(!ResultCard(text: "Please send the contract to Ali (علی) today.", title: "").isRightToLeft, "English with one Persian word is LTR")

        // Vocabulary
        check(Vocabulary.parse(" Rechat, CRM;crm\nSlack ,, ") == ["Rechat", "CRM", "Slack"], "vocabulary parse trims, splits, dedupes")
        check(Vocabulary.join(["A", "B"]) == "A, B", "vocabulary join")

        // Voice
        let voiceCommands = catalog.commands.filter(\.isVoice)
        check(voiceCommands.count == 4, "four voice commands")
        check(catalog.command(id: "voice-reply")?.copiesResult == true
              && catalog.command(id: "voice-reply")?.needsSelection == true, "voice reply copies and needs a selection")
        check(catalog.command(id: "voice-translate")?.copiesResult == false
              && catalog.command(id: "voice-translate")?.needsSelection == false, "voice translate pastes, no selection")
        let input = AIClient.voiceInput(transcript: "say yes", selectedText: "Can you join?")
        check(input == #"{"selected_text":"Can you join?","speech_transcript":"say yes"}"#, "voice input JSON")
        check(!AIClient.voiceInput(transcript: "hi", selectedText: nil).contains("selected_text"), "no selected_text when absent")
        check(AIClient.voiceMaxTokens(transcript: String(repeating: "a", count: 100), configured: 1_000) == 2_098,
              "voice token budget grows with transcript")
        let persian = TranscriptionSettings(apiKey: "k", model: "gpt-4o-transcribe", language: "fa", vocabulary: "Rechat, CRM")
        check(persian.prompt().hasPrefix("تمام گفتار") && persian.prompt().hasSuffix("Rechat, CRM"), "Persian transcription prompt + vocabulary")
        let auto = TranscriptionSettings(apiKey: "k", model: "whisper-1", language: "", vocabulary: "")
        check(auto.prompt().hasPrefix("Transcribe all"), "default transcription prompt")
        let multipart = AIClient.makeTranscriptionRequest(audio: Data([1, 2, 3]), fileName: "r.m4a", settings: auto)
        let bodyText = String(decoding: multipart.httpBody ?? Data(), as: UTF8.self)
        check(bodyText.contains("name=\"model\"\r\n\r\nwhisper-1") && !bodyText.contains("name=\"language\""),
              "multipart has model, omits language when auto")

        check(AIClient.normalizeOutput("  a \u{2014} b\u{2014}c ") == "a, b, c", "em dashes replaced")
        check(TextBridge_isMixed("سلام API"), "mixed Persian/Latin detected")
        check(!TextBridge_isMixed("hello"), "plain English not mixed")

        print(failures == 0 ? "\nAll checks passed." : "\n\(failures) check(s) failed.")
        return failures == 0 ? 0 : 1
    }

    private static func TextBridge_isMixed(_ text: String) -> Bool {
        MainActor.assumeIsolated { TextBridge.isMixedPersianLatin(text) }
    }

    /// `Nib --voice-check <audio.m4a> [command-id]`: transcribes a file with the key and voice
    /// settings saved in Nib, then runs a voice command on it (default: voice-message).
    private static func voiceCheck(args: [String], index: Int) -> Int32 {
        guard args.count > index + 1 else {
            FileHandle.standardError.write(Data("Usage: Nib --voice-check <audio.m4a> [command-id]\n".utf8))
            return 2
        }
        let url = URL(fileURLWithPath: args[index + 1])
        let commandID = args.count > index + 2 ? args[index + 2] : "voice-message"
        guard let command = PromptCatalog.shared.command(id: commandID), command.isVoice else {
            FileHandle.standardError.write(Data("Not a voice command: \(commandID)\n".utf8))
            return 2
        }
        let store = SettingsStore.shared
        let transcription = store.transcriptionSettings()
        let settings = store.requestSettings()
        var code: Int32 = 0
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let started = Date()
                let transcript = try await AIClient.transcribe(fileURL: url, settings: transcription)
                print("transcript (\(transcription.model), \(String(format: "%.1fs", Date().timeIntervalSince(started)))):\n\(transcript)\n")
                let output = try await AIClient.run(
                    command: command, text: AIClient.voiceInput(transcript: transcript, selectedText: nil),
                    settings: settings,
                    maxTokens: AIClient.voiceMaxTokens(transcript: transcript, configured: settings.maxTokens),
                    requireComplete: true)
                print("\(command.title) (\(settings.model(for: command)), \(String(format: "%.1fs", Date().timeIntervalSince(started))) total):\n\(output)")
            } catch {
                FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
                code = 1
            }
            done.signal()
        }
        done.wait()
        return code
    }

    private static func complete(args: [String], index: Int) -> Int32 {
        guard args.count > index + 1, let command = PromptCatalog.shared.command(id: args[index + 1]) else {
            FileHandle.standardError.write(Data("Usage: Nib --complete <command-id> [--model m] < text\n".utf8))
            return 2
        }
        let env = ProcessInfo.processInfo.environment
        let model = args.firstIndex(of: "--model").flatMap { args.count > $0 + 1 ? args[$0 + 1] : nil }
        // Without keys in the environment, use the ones saved in Nib.
        let saved = (env["OPENAI_API_KEY"] ?? env["OPENROUTER_API_KEY"]) == nil ? SettingsStore.shared.requestSettings() : nil
        let settings = AIRequestSettings(
            openAIKey: env["OPENAI_API_KEY"] ?? saved?.openAIKey ?? "",
            openRouterKey: env["OPENROUTER_API_KEY"] ?? saved?.openRouterKey ?? "",
            defaultModel: model ?? PromptCatalog.shared.defaultModel, modelOverrides: [:],
            temperature: 0.3, maxTokens: 1_000, additionalContext: "")
        let input = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        var code: Int32 = 0
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let started = Date()
                let output = try await AIClient.run(command: command, text: input, settings: settings)
                print(output)
                FileHandle.standardError.write(Data(String(format: "[%@, %.2fs]\n",
                    settings.defaultModel, Date().timeIntervalSince(started)).utf8))
            } catch {
                FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
                code = 1
            }
            done.signal()
        }
        done.wait()
        return code
    }
}

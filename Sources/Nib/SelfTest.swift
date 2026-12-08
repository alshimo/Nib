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
        let commands = catalog.commands(for: Language.defaults)
        func command(_ id: String) -> NibCommand? { commands.first { $0.id == id } }
        check(!commands.isEmpty, "catalog has commands (\(commands.count))")
        check(commands.allSatisfy { catalog.template(for: $0) != nil }, "every command has a template")
        check(catalog.models.contains(catalog.defaultModel), "default model is in the model list")

        // Languages
        check(Language.defaults.map(\.code) == ["en", "es", "fa"], "default languages: English, Spanish, Persian")
        check(commands.filter { $0.group == "Translate" }.map(\.id)
              == ["translate-en", "translate-en-casual", "translate-es", "translate-es-formal", "translate-fa"],
              "translate commands follow the language list, variants after their language")
        let german = catalog.commands(for: [Language(code: "de", name: "German")])
        check(german.map(\.id).filter { $0.hasPrefix("translate-") || $0.hasPrefix("show-") } == ["translate-de", "show-de"],
              "one language → its two commands, no English/Spanish variants")
        let translateDe = german.first { $0.id == "translate-de" }!
        check(translateDe.title == "Translate to German" && translateDe.preferenceName == "translateDe"
              && translateDe.successMessage == "German translation pasted", "generated command text")
        check(PromptCatalog.groups(of: german).map(\.name) == ["Rewrite", "Voice", "Translate", "Show", "Reply", "Transform"],
              "group order is kept when a group has only generated commands")
        let deTemplate = catalog.template(for: translateDe)!
        check(deTemplate.user.contains("into natural, clear German") && !deTemplate.user.contains("{language}")
              && !deTemplate.user.contains("{notes}") && deTemplate.user.contains("{text}"), "template fills {language} and {notes}, keeps {text}")
        let faTemplate = catalog.template(for: command("translate-fa")!)!
        check(faTemplate.user.contains("RTL/LTR") && deTemplate.user.contains("another language.\n\n<source_text>"),
              "language notes added for Persian, none for German")
        check(catalog.template(for: command("translate-es-formal")!)?.user.contains("usted") == true, "variants keep their own template")
        check(Language.resolve("german") == Language(code: "de", name: "German")
              && Language.resolve("DE")?.name == "German", "resolve by name or code")
        check(Language.resolve("Brazilian Portuguese!") == Language(code: "brazilian-portuguese", name: "Brazilian Portuguese!")
              && Language(code: "brazilian-portuguese", name: "").capitalizedCode == "BrazilianPortuguese", "custom language gets a slug code")
        check(Language.resolve("  ") == nil, "blank input is not a language")
        check(Language.matches("per").first?.code == "fa", "search finds Persian")

        let rewrite = command("rewrite")!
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
        check(command("corporate").map { $0.group == "Rewrite" && catalog.templates[$0.action]?.keepLineBreaks == true } == true,
              "corporate rewrite in Rewrite group")
        let summary = catalog.templates[command("summarize")!.action]!
        check(catalog.styleRule(for: summary, text: "a\nb") == catalog.outputStyleRule, "summaries may reflow lines")
        check(["rewrite", "workplace", "corporate", "friendly", "shorten", "humor", "translate-en", "translate-fa", "show-fa"].allSatisfy {
            catalog.templates[command($0)!.action]?.keepLineBreaks == true }, "rewrites and translations keep lines")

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
        check(settings.model(for: command("translate-es-formal")!) == "z-ai/glm-5.2"
              && settings.model(for: command("show-es")!) == "z-ai/glm-5.2", "override shared by preferenceName")
        check(settings.model(for: rewrite) == "gpt-5.6-luna", "no override → default")

        // Show
        let shown = commands.filter(\.showsResult)
        check(shown.map(\.id) == ["show-en", "show-en-casual", "show-es", "show-fa"], "four show commands by default")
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
        let voiceCommands = commands.filter(\.isVoice)
        check(voiceCommands.map(\.id) == ["voice-translate-en", "voice-translate-es", "voice-translate-fa", "voice-message", "voice-reply", "voice-edit"],
              "a Voice → command per language, then message, reply, edit")
        let voiceEs = command("voice-translate-es")!
        check(voiceEs.title == "Voice → Spanish" && voiceEs.isVoice && !voiceEs.needsSelection && voiceEs.preferenceName == "voice",
              "generated voice translation command")
        check(catalog.template(for: voiceEs)!.system.contains("fluent Spanish") && catalog.template(for: command("voice-translate-fa")!)!.system.contains("RTL/LTR"),
              "voice translation prompt names the language and adds its notes")
        let longTranscript = Array(repeating: "word", count: 40).joined(separator: " ")
        check(AIClient.looksShortened(transcript: longTranscript, output: Array(repeating: "w", count: 15).joined(separator: " "))
              && !AIClient.looksShortened(transcript: longTranscript, output: Array(repeating: "w", count: 30).joined(separator: " "))
              && !AIClient.looksShortened(transcript: "short one", output: "x"), "shortened voice translation detected by word count")
        let retried = try? AIClient.prepare(command: voiceEs, text: "{}", settings: settings, extraInstruction: "Keep everything.").request
        check(retried.flatMap { String(data: $0.httpBody ?? Data(), encoding: .utf8) }?.contains("Keep everything.") == true,
              "retry instruction reaches the request")
        check(command("voice-reply")?.copiesResult == true
              && command("voice-reply")?.needsSelection == true, "voice reply copies and needs a selection")
        check(command("voice-translate-en")?.copiesResult == false
              && command("voice-translate-en")?.needsSelection == false, "voice translate pastes, no selection")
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
        let custom = TranscriptionSettings(apiKey: "k", model: "whisper-1", language: "brazilian-portuguese", vocabulary: "")
        let customBody = String(decoding: AIClient.makeTranscriptionRequest(audio: Data([1]), fileName: "r.m4a", settings: custom).httpBody ?? Data(), as: UTF8.self)
        check(!customBody.contains("name=\"language\"") && persian.apiLanguage == "fa",
              "custom spoken language auto-detects; ISO codes are sent")

        check(AIClient.normalizeOutput("  a \u{2014} b\u{2014}c ") == "a, b, c", "em dashes replaced")

        // Usage
        let openRouterReply = Data(#"{"choices":[{"message":{"content":"hi"}}],"usage":{"prompt_tokens":120,"completion_tokens":30,"cost":0.00042}}"#.utf8)
        let viaRouter = AIClient.Route(url: URL(string: "https://openrouter.ai")!, key: "k", model: "z-ai/glm-5.2", provider: "OpenRouter")
        let routerUsage = AIClient.usage(from: openRouterReply, route: viaRouter)
        check(routerUsage?.input == 120 && routerUsage?.output == 30 && routerUsage?.cost == 0.00042, "OpenRouter usage and exact cost parsed")
        let openAIReply = Data(#"{"choices":[{"message":{"content":"hi"}}],"usage":{"prompt_tokens":1000000,"completion_tokens":1000000}}"#.utf8)
        let direct = AIClient.Route(url: URL(string: "https://api.openai.com")!, key: "k", model: "gpt-5.6-luna", provider: "OpenAI")
        check(AIClient.usage(from: openAIReply, route: direct)?.cost.map { abs($0 - 1.40) < 0.0001 } == true, "OpenAI cost estimated from the price table")
        let unknown = AIClient.Route(url: URL(string: "https://api.openai.com")!, key: "k", model: "gpt-9", provider: "OpenAI")
        check(AIClient.usage(from: openAIReply, route: unknown).map { $0.cost == nil } == true, "unknown model → no cost, tokens still counted")
        check(AIClient.transcriptionCost(model: "whisper-1", seconds: 120).map { abs($0 - 0.012) < 0.0001 } == true, "transcription cost per minute")
        check(catalog.models.filter(AIClient.isOpenAIModel).allSatisfy { catalog.pricing?[$0] != nil }, "every OpenAI model in the list has a price")
        let ledger = MainActor.assumeIsolated { UsageLedger(defaults: UserDefaults(suiteName: "nib.selftest.\(UUID().uuidString)")!) }
        MainActor.assumeIsolated {
            ledger.record(model: "a", inputTokens: 10, outputTokens: 5, cost: 0.01)
            ledger.record(model: "a", inputTokens: 1, outputTokens: 1, cost: nil)
            ledger.recordTranscription(model: "whisper-1", seconds: 30, cost: 0.003)
        }
        let total = MainActor.assumeIsolated { ledger.total }
        check(total.requests == 3 && total.tokens == 17 && abs(total.cost - 0.013) < 0.0001 && total.unpricedRequests == 1
              && total.audioSeconds == 30, "ledger totals")
        check(UsageLedger.money(0.0042) == "$0.0042" && UsageLedger.money(1.5) == "$1.50", "money formatting")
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
        guard let command = SettingsStore.shared.command(id: commandID), command.isVoice else {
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
        guard args.count > index + 1, let command = SettingsStore.shared.command(id: args[index + 1]) else {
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

import Foundation

/// A paste-back command, defined in Resources/prompts.json.
struct NibCommand: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let description: String?
    let group: String
    let action: String
    /// Key for per-command model overrides (some commands share one).
    let preferenceName: String
    let processingMessage: String
    let successMessage: String
    /// Translation commands copy mixed Persian/English selections with ⌘C,
    /// because Accessibility can return them in visual rather than logical order.
    let translationInput: Bool
    /// `output`: "paste" (default), "copy" (to clipboard), or "show" (a result card).
    /// Voice commands record speech first.
    var voice: Bool? = nil
    var output: String? = nil
    var requiresSelection: Bool? = nil
    /// The language this command belongs to (its code). A static command with a language
    /// only appears while that language is in the user's list; generated commands set it too.
    var language: String? = nil
    /// The language's name, substituted for `{language}` in the template (generated commands only).
    var languageName: String? = nil

    var isVoice: Bool { voice == true }
    var copiesResult: Bool { output == "copy" }
    var showsResult: Bool { output == "show" }
    var needsSelection: Bool { requiresSelection == true }
}

struct PromptTemplate: Codable {
    let system: String
    let user: String
    /// Rewrites and translations: keep a multi-line selection on the same lines.
    var keepLineBreaks: Bool? = nil
}

struct ModelPrice: Codable {
    let input: Double
    let output: Double
}

struct PromptCatalog: Codable {
    let outputStyleRule: String
    /// Added for `keepLineBreaks` templates when the text spans several lines; `{lines}` is the count.
    var lineBreakRule: String? = nil
    let defaultModel: String
    let models: [String]
    /// USD per 1M tokens, for estimating direct OpenAI spend (OpenRouter reports exact cost).
    var pricing: [String: ModelPrice]? = nil
    /// USD per minute of audio, by transcription model.
    var transcriptionPricingPerMinute: [String: Double]? = nil
    /// Fixed commands. Translation commands come from `languageCommands` instead.
    let commands: [NibCommand]
    /// Command templates instantiated once per language in the user's list. `{code}`, `{Code}`
    /// (capitalized) and `{language}` are replaced with the language's code and name.
    var languageCommands: [NibCommand]? = nil
    /// Extra instructions appended to the translation prompt, keyed by language code.
    var translationNotes: [String: String]? = nil
    let templates: [String: PromptTemplate]
    /// Transcription hints keyed by language code ("fa"), with a "default".
    var transcriptionPrompts: [String: String]? = nil
    /// Lead-in for the user's vocabulary in the transcription prompt, keyed like `transcriptionPrompts`.
    var transcriptionVocabulary: [String: String]? = nil
    /// Added to every command's system prompt when the user has a vocabulary; `{terms}` is the list.
    var vocabularyRule: String? = nil

    static let shared: PromptCatalog = {
        guard let url = Bundle.main.url(forResource: "prompts", withExtension: "json") else {
            fatalError("prompts.json is missing from the app bundle. Rebuild with scripts/build.sh.")
        }
        do {
            return try JSONDecoder().decode(PromptCatalog.self, from: Data(contentsOf: url))
        } catch {
            fatalError("prompts.json is invalid: \(error)")
        }
    }()

    /// Every command for these languages, in menu order: the fixed groups in catalog order, with
    /// each language's generated commands (and its fixed variants) at the top of their group.
    func commands(for languages: [Language]) -> [NibCommand] {
        var result: [NibCommand] = []
        var started = Set<String>()
        for command in commands {
            if started.insert(command.group).inserted {
                for language in languages {
                    result += (languageCommands ?? []).filter { $0.group == command.group }
                        .map { $0.resolved(for: language) }
                    result += commands.filter { $0.group == command.group && $0.language == language.code }
                }
            }
            // Language variants were placed with their language above (or their language isn't listed).
            if command.language == nil { result.append(command) }
        }
        return result
    }

    /// The template for a command, with `{language}` and `{notes}` filled in for language commands.
    func template(for command: NibCommand) -> PromptTemplate? {
        guard let template = templates[command.action] else { return nil }
        guard let name = command.languageName else { return template }
        let notes = translationNotes?[command.language ?? ""] ?? ""
        func fill(_ text: String) -> String {
            text.replacingOccurrences(of: "{language}", with: name)
                .replacingOccurrences(of: "{notes}", with: notes.isEmpty ? "" : " " + notes)
        }
        return PromptTemplate(system: fill(template.system), user: fill(template.user),
                              keepLineBreaks: template.keepLineBreaks)
    }

    static func groups(of commands: [NibCommand]) -> [(name: String, commands: [NibCommand])] {
        var order: [String] = []
        var byGroup: [String: [NibCommand]] = [:]
        for command in commands {
            if byGroup[command.group] == nil { order.append(command.group) }
            byGroup[command.group, default: []].append(command)
        }
        return order.map { ($0, byGroup[$0] ?? []) }
    }

    /// Estimated cost of a direct OpenAI request, or nil when the model isn't in the price table.
    func estimatedCost(model: String, inputTokens: Int, outputTokens: Int) -> Double? {
        guard let price = pricing?[model] else { return nil }
        return (Double(inputTokens) * price.input + Double(outputTokens) * price.output) / 1_000_000
    }

    /// The rules that end the system prompt for this template and source text.
    /// The vocabulary instruction for these terms, or empty when there are none.
    func vocabularyRule(for vocabulary: String) -> String {
        let terms = Vocabulary.parse(vocabulary)
        guard !terms.isEmpty, let rule = vocabularyRule else { return "" }
        return rule.replacingOccurrences(of: "{terms}", with: Vocabulary.join(terms))
    }

    func styleRule(for template: PromptTemplate, text: String) -> String {
        let lines = text.components(separatedBy: .newlines).count
        guard template.keepLineBreaks == true, lines > 1, let rule = lineBreakRule else { return outputStyleRule }
        return rule.replacingOccurrences(of: "{lines}", with: String(lines)) + "\n\n" + outputStyleRule
    }
}

extension NibCommand {
    /// A language command template filled in for one language.
    func resolved(for language: Language) -> NibCommand {
        func fill(_ text: String) -> String {
            text.replacingOccurrences(of: "{code}", with: language.code)
                .replacingOccurrences(of: "{Code}", with: language.capitalizedCode)
                .replacingOccurrences(of: "{language}", with: language.name)
        }
        return NibCommand(id: fill(id), title: fill(title), description: description.map(fill), group: group,
                          action: action, preferenceName: fill(preferenceName),
                          processingMessage: fill(processingMessage), successMessage: fill(successMessage),
                          translationInput: translationInput, voice: voice, output: output,
                          requiresSelection: requiresSelection, language: language.code, languageName: language.name)
    }
}

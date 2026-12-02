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

    var isVoice: Bool { voice == true }
    var copiesResult: Bool { output == "copy" }
    var showsResult: Bool { output == "show" }
    var needsSelection: Bool { requiresSelection == true }
}

struct PromptTemplate: Codable {
    let system: String
    let user: String
}

struct PromptCatalog: Codable {
    let outputStyleRule: String
    let defaultModel: String
    let models: [String]
    let commands: [NibCommand]
    let templates: [String: PromptTemplate]
    /// Transcription hints keyed by language code ("fa"), with a "default".
    var transcriptionPrompts: [String: String]? = nil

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

    func command(id: String) -> NibCommand? { commands.first { $0.id == id } }

    var groups: [(name: String, commands: [NibCommand])] {
        var order: [String] = []
        var byGroup: [String: [NibCommand]] = [:]
        for command in commands {
            if byGroup[command.group] == nil { order.append(command.group) }
            byGroup[command.group, default: []].append(command)
        }
        return order.map { ($0, byGroup[$0] ?? []) }
    }
}

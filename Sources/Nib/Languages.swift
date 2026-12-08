import SwiftUI

/// A language the user translates into. Each one gets a "Translate to" and a "Show in" command.
struct Language: Codable, Hashable, Identifiable {
    /// ISO 639-1 code when the language is known ("de"), otherwise a slug of the name.
    let code: String
    /// English name, as shown in menus and sent to the model.
    let name: String

    var id: String { code }

    /// "en" → "En", "brazilian-portuguese" → "BrazilianPortuguese" (for preference keys).
    var capitalizedCode: String {
        code.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }

    static let defaults = [
        Language(code: "en", name: "English"),
        Language(code: "es", name: "Spanish"),
        Language(code: "fa", name: "Persian"),
    ]

    /// Shown as quick picks under the editor.
    static let popular = ["tr", "ar", "de", "fr", "it", "pt", "ru", "zh", "ja", "ko", "hi", "nl"]

    /// Every two-letter ISO language with an English name, sorted by name.
    static let known: [Language] = {
        let english = Locale(identifier: "en_US")
        return Locale.LanguageCode.isoLanguageCodes
            .map(\.identifier)
            .filter { $0.count == 2 }
            .compactMap { code in english.localizedString(forLanguageCode: code).map { Language(code: code, name: $0) } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }()

    static func known(code: String) -> Language? { known.first { $0.code == code } }

    /// Known languages whose name starts with (first) or contains the query.
    static func matches(_ query: String) -> [Language] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let starts = known.filter { $0.name.range(of: q, options: [.caseInsensitive, .anchored]) != nil }
        let contains = known.filter { $0.name.localizedCaseInsensitiveContains(q) && !starts.contains($0) }
        return starts + contains
    }

    /// The language for what the user typed: a known name or code, else a custom language.
    static func resolve(_ input: String) -> Language? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let exact = known.first(where: { $0.name.caseInsensitiveCompare(text) == .orderedSame }) { return exact }
        if let byCode = known(code: text.lowercased()) { return byCode }
        let slug = text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        guard !slug.isEmpty else { return nil }
        let name = text.prefix(1).uppercased() + text.dropFirst()
        return Language(code: slug, name: name)
    }
}

/// Adds and removes translation languages; the first suggestion is added on Return.
struct LanguagesEditor: View {
    @Binding var languages: [Language]
    @State private var draft = ""
    @State private var flashed: String?
    @FocusState private var fieldFocused: Bool

    private var suggestions: [Language] {
        let existing = Set(languages.map(\.code))
        return Array(Language.matches(draft).filter { !existing.contains($0.code) }.prefix(8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            inputRow
            if !draft.isEmpty { matchesRow }
            chips
            footer
            if draft.isEmpty { popularRow }
        }
        .padding(.vertical, 4)
    }

    // MARK: Pieces

    private var inputRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(draft.isEmpty ? Color.secondary : Brand.ink)
                TextField("Language", text: $draft, prompt: Text("Type a language, then press Return"))
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .focused($fieldFocused)
                    .onSubmit(addDraft)
                    .onExitCommand { draft = "" }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(fieldFocused ? Brand.ink.opacity(0.6) : Color.primary.opacity(0.12)))

            Button("Add", action: addDraft)
                .nibButtonStyle(prominent: true)
                .disabled(Language.resolve(draft) == nil)
        }
    }

    @ViewBuilder private var matchesRow: some View {
        let matches = suggestions
        if matches.isEmpty {
            if let custom = Language.resolve(draft) {
                Text("Not a language Nib knows. Return adds “\(custom.name)” anyway; the model is told its name.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        } else {
            FlowLayout(spacing: 5) {
                ForEach(matches) { language in
                    SuggestionChip(title: language.name, highlighted: language == matches.first) { add(language) }
                }
            }
        }
    }

    @ViewBuilder private var chips: some View {
        if languages.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "globe")
                    .font(.system(size: 20)).foregroundStyle(.tertiary)
                Text("No languages. Add one to get Translate and Show commands for it.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        } else {
            FlowLayout(spacing: 6) {
                ForEach(languages) { language in
                    LanguageChip(language: language, highlighted: flashed == language.code) { remove(language) }
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.3, bounce: 0.3), value: languages)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(languages.isEmpty
                 ? "Translation commands appear in the menu and in Commands once you add a language."
                 : "\(languages.count) language\(languages.count == 1 ? "" : "s") · each has Translate to, Show in and Voice → commands")
                .foregroundStyle(.secondary)
            Spacer()
            if languages != Language.defaults {
                Button("Reset to Defaults") {
                    withAnimation { languages = Language.defaults }
                }
                .buttonStyle(.link)
                .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 11.5))
    }

    @ViewBuilder private var popularRow: some View {
        let existing = Set(languages.map(\.code))
        let available = Language.popular.filter { !existing.contains($0) }.compactMap(Language.known(code:))
        if !available.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Suggestions").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                FlowLayout(spacing: 5) {
                    ForEach(available) { language in
                        SuggestionChip(title: language.name, highlighted: false) { add(language) }
                    }
                }
            }
        }
    }

    // MARK: Editing

    private func addDraft() {
        guard let language = suggestions.first ?? Language.resolve(draft) else { return }
        add(language)
        fieldFocused = true
    }

    private func add(_ language: Language) {
        draft = ""
        if languages.contains(where: { $0.code == language.code }) {
            flash(language.code)
            return
        }
        withAnimation { languages.append(language) }
    }

    private func remove(_ language: Language) {
        withAnimation { languages.removeAll { $0.code == language.code } }
    }

    private func flash(_ code: String) {
        withAnimation(.easeOut(duration: 0.15)) { flashed = code }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            withAnimation(.easeOut(duration: 0.4)) { flashed = nil }
        }
    }
}

private struct LanguageChip: View {
    let language: Language
    let highlighted: Bool
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: CommandStyle.symbol(for: "translate-\(language.code)"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(CommandStyle.tint(for: "Translate"))
            Text(language.name)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            Text(language.code)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .frame(width: 14, height: 14)
                    .background(Circle().fill(Color.primary.opacity(hovering ? 0.15 : 0.0)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(hovering ? .primary : .secondary)
            .help("Remove \(language.name) and its commands")
        }
        .padding(.leading, 10).padding(.trailing, 5).padding(.vertical, 5)
        .background(Capsule().fill(highlighted ? Color.orange.opacity(0.28) : Brand.ink.opacity(hovering ? 0.18 : 0.11)))
        .overlay(Capsule().strokeBorder(highlighted ? Color.orange.opacity(0.8) : Brand.ink.opacity(0.18)))
        .scaleEffect(highlighted ? 1.06 : 1)
        .onHover { hovering = $0 }
    }
}

private struct SuggestionChip: View {
    let title: String
    let highlighted: Bool
    let add: () -> Void

    var body: some View {
        Button(action: add) {
            Label(title, systemImage: "plus")
                .font(.system(size: 11.5, weight: highlighted ? .semibold : .regular))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().strokeBorder(highlighted ? Brand.ink.opacity(0.6) : Color.primary.opacity(0.15),
                                                   style: StrokeStyle(lineWidth: 1, dash: highlighted ? [] : [3, 2])))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(highlighted ? Brand.ink : Color.secondary)
        .help(highlighted ? "Return adds \(title)" : "Add \(title)")
    }
}

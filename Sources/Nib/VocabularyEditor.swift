import SwiftUI

/// Terms are stored as one comma-separated string (sent as-is in the transcription prompt).
enum Vocabulary {
    /// Above this the prompt gets long enough to hurt transcription more than it helps.
    static let recommendedLimit = 40

    static let suggestions = [
        "Slack", "GitHub", "GitLab", "Jira", "Figma", "Notion", "Zoom", "Google Meet",
        "API", "SDK", "CRM", "OAuth", "SSO", "PostgreSQL", "Kubernetes", "TypeScript",
        "React", "iOS", "macOS", "PR", "QA", "MVP", "KPI", "OKR",
    ]

    /// Splits on commas, semicolons and new lines; trims; drops empties and case-insensitive duplicates.
    static func parse(_ text: String) -> [String] {
        var seen = Set<String>()
        return text
            .components(separatedBy: CharacterSet(charactersIn: ",;\n،"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    static func join(_ terms: [String]) -> String { terms.joined(separator: ", ") }
}

struct VocabularyEditor: View {
    @Binding var text: String
    @State private var draft = ""
    @State private var flashed: String?
    @State private var undoText: String?
    @FocusState private var fieldFocused: Bool

    private var terms: [String] { Vocabulary.parse(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            inputRow
            chips
            footer
            suggestionsRow
        }
        .padding(.vertical, 4)
    }

    // MARK: Pieces

    private var inputRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(draft.isEmpty ? Color.secondary : Brand.ink)
                TextField("Term", text: $draft, prompt: Text("Add a name or term, then press Return"))
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .focused($fieldFocused)
                    .onSubmit(addDraft)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(fieldFocused ? Brand.ink.opacity(0.6) : Color.primary.opacity(0.12)))

            Button("Add", action: addDraft)
                .nibButtonStyle(prominent: true)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    @ViewBuilder private var chips: some View {
        if terms.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "character.book.closed")
                    .font(.system(size: 20)).foregroundStyle(.tertiary)
                Text("No terms yet. Add the names of people, products and companies you mention often, so they’re spelled your way.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        } else {
            FlowLayout(spacing: 6) {
                ForEach(terms, id: \.self) { term in
                    TermChip(term: term, highlighted: flashed?.lowercased() == term.lowercased()) {
                        remove(term)
                    }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.3, bounce: 0.3), value: terms)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if terms.count > Vocabulary.recommendedLimit {
                Label("\(terms.count) terms. Long lists can make transcription less accurate; keep the ones you really use.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else {
                Text(terms.isEmpty ? "Separate several with commas when pasting a list."
                                   : "\(terms.count) term\(terms.count == 1 ? "" : "s") · sent with each recording as a spelling hint")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let undoText {
                Button("Undo") {
                    withAnimation { text = undoText; self.undoText = nil }
                }
                .buttonStyle(.link)
            } else if !terms.isEmpty {
                Button("Clear All") {
                    withAnimation { undoText = text; text = "" }
                }
                .buttonStyle(.link)
                .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 11.5))
    }

    @ViewBuilder private var suggestionsRow: some View {
        let existing = Set(terms.map { $0.lowercased() })
        let available = Vocabulary.suggestions.filter { !existing.contains($0.lowercased()) }
        if !available.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Suggestions").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                FlowLayout(spacing: 5) {
                    ForEach(available.prefix(14), id: \.self) { word in
                        Button { add([word]) } label: {
                            Label(word, systemImage: "plus")
                                .font(.system(size: 11.5))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().strokeBorder(Color.primary.opacity(0.15),
                                                                   style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Editing

    private func addDraft() {
        add(Vocabulary.parse(draft))
        draft = ""
        fieldFocused = true
    }

    private func add(_ new: [String]) {
        var current = terms
        let lowered = Set(current.map { $0.lowercased() })
        let fresh = new.filter { !lowered.contains($0.lowercased()) }
        if fresh.isEmpty, let duplicate = new.first {
            flash(duplicate)
            return
        }
        current.append(contentsOf: fresh)
        undoText = nil
        withAnimation { text = Vocabulary.join(current) }
    }

    private func remove(_ term: String) {
        undoText = nil
        withAnimation { text = Vocabulary.join(terms.filter { $0 != term }) }
    }

    private func flash(_ term: String) {
        withAnimation(.easeOut(duration: 0.15)) { flashed = term }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            withAnimation(.easeOut(duration: 0.4)) { flashed = nil }
        }
    }
}

private struct TermChip: View {
    let term: String
    let highlighted: Bool
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Text(term)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .frame(width: 14, height: 14)
                    .background(Circle().fill(Color.primary.opacity(hovering ? 0.15 : 0.0)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(hovering ? .primary : .secondary)
            .help("Remove \(term)")
        }
        .padding(.leading, 10).padding(.trailing, 5).padding(.vertical, 4)
        .background(Capsule().fill(highlighted ? Color.orange.opacity(0.28) : Brand.ink.opacity(hovering ? 0.18 : 0.11)))
        .overlay(Capsule().strokeBorder(highlighted ? Color.orange.opacity(0.8) : Brand.ink.opacity(0.18)))
        .scaleEffect(highlighted ? 1.06 : 1)
        .onHover { hovering = $0 }
    }
}

/// Lays children out left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, width: width)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let used = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var indices: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row(y: row.y + row.height + spacing)
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

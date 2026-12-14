import Combine
import Foundation
import SwiftUI

/// Tokens, requests and spend for one model, kept on this Mac only.
struct ModelUsage: Codable, Equatable {
    var requests = 0
    var inputTokens = 0
    var outputTokens = 0
    /// Seconds of audio transcribed (transcription models only).
    var audioSeconds: Double = 0
    /// USD: as reported by OpenRouter and xAI, estimated from the price table for direct OpenAI requests.
    var cost: Double = 0
    /// Requests whose cost couldn't be worked out (no price for the model).
    var unpricedRequests = 0

    var tokens: Int { inputTokens + outputTokens }
}

/// A local running total of API usage, so you can see roughly what Nib costs you.
/// Nothing here leaves the Mac; it's stored in UserDefaults next to the other settings.
@MainActor
final class UsageLedger: ObservableObject {
    static let shared = UsageLedger()

    @Published private(set) var byModel: [String: ModelUsage]
    @Published private(set) var since: Date

    private let defaults: UserDefaults
    private static let usageKey = "usageByModel"
    private static let sinceKey = "usageSince"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        byModel = defaults.data(forKey: Self.usageKey)
            .flatMap { try? JSONDecoder().decode([String: ModelUsage].self, from: $0) } ?? [:]
        since = defaults.object(forKey: Self.sinceKey) as? Date ?? Date()
        if defaults.object(forKey: Self.sinceKey) == nil { defaults.set(since, forKey: Self.sinceKey) }
    }

    /// Records one chat completion. `cost` is nil when the price is unknown.
    func record(model: String, inputTokens: Int, outputTokens: Int, cost: Double?) {
        var usage = byModel[model] ?? ModelUsage()
        usage.requests += 1
        usage.inputTokens += inputTokens
        usage.outputTokens += outputTokens
        if let cost { usage.cost += cost } else { usage.unpricedRequests += 1 }
        byModel[model] = usage
        save()
    }

    /// Records one transcription of `seconds` of audio.
    func recordTranscription(model: String, seconds: Double, cost: Double?) {
        var usage = byModel[model] ?? ModelUsage()
        usage.requests += 1
        usage.audioSeconds += seconds
        if let cost { usage.cost += cost } else { usage.unpricedRequests += 1 }
        byModel[model] = usage
        save()
    }

    func reset() {
        byModel = [:]
        since = Date()
        save()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(byModel), forKey: Self.usageKey)
        defaults.set(since, forKey: Self.sinceKey)
    }

    /// Models by spend, then by requests.
    var rows: [(model: String, usage: ModelUsage)] {
        byModel.map { ($0.key, $0.value) }
            .sorted { ($0.1.cost, $0.1.requests, $1.0) > ($1.1.cost, $1.1.requests, $0.0) }
    }

    var total: ModelUsage {
        byModel.values.reduce(into: ModelUsage()) { total, usage in
            total.requests += usage.requests
            total.inputTokens += usage.inputTokens
            total.outputTokens += usage.outputTokens
            total.audioSeconds += usage.audioSeconds
            total.cost += usage.cost
            total.unpricedRequests += usage.unpricedRequests
        }
    }

    nonisolated static func money(_ value: Double) -> String {
        value < 0.01 && value > 0 ? String(format: "$%.4f", value) : String(format: "$%.2f", value)
    }

    nonisolated static func count(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName))
    }
}

/// The Usage section on the AI Models page.
struct UsageView: View {
    @ObservedObject private var ledger = UsageLedger.shared
    @State private var confirmingReset = false

    var body: some View {
        if ledger.byModel.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "chart.bar").font(.system(size: 20)).foregroundStyle(.tertiary)
                Text("No requests yet. Tokens and an approximate cost per model will show up here as you use Nib.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        } else {
            VStack(spacing: 0) {
                header
                ForEach(ledger.rows, id: \.model) { row in
                    Divider()
                    line(name: row.model, usage: row.usage, bold: false)
                }
                Divider()
                line(name: "Total", usage: ledger.total, bold: true)
            }
            .font(.system(size: 12))
            HStack {
                Text(footnote).font(.system(size: 11.5)).foregroundStyle(.secondary)
                Spacer()
                if confirmingReset {
                    Button("Reset", role: .destructive) { ledger.reset(); confirmingReset = false }
                        .buttonStyle(.link).foregroundStyle(.red)
                    Button("Keep") { confirmingReset = false }.buttonStyle(.link)
                } else {
                    Button("Reset…") { confirmingReset = true }
                        .buttonStyle(.link).foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11.5))
        }
    }

    private var header: some View {
        HStack {
            Text("Model").frame(maxWidth: .infinity, alignment: .leading)
            Text("Requests").frame(width: 70, alignment: .trailing)
            Text("Tokens in / out").frame(width: 120, alignment: .trailing)
            Text("Cost").frame(width: 72, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        .padding(.bottom, 4)
    }

    private func line(name: String, usage: ModelUsage, bold: Bool) -> some View {
        HStack {
            Text(name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Text(UsageLedger.count(usage.requests)).frame(width: 70, alignment: .trailing)
            Group {
                if usage.audioSeconds > 0 && usage.tokens == 0 {
                    Text("\(Int((usage.audioSeconds / 60).rounded(.up))) min audio")
                } else {
                    Text("\(UsageLedger.count(usage.inputTokens)) / \(UsageLedger.count(usage.outputTokens))")
                }
            }
            .frame(width: 120, alignment: .trailing)
            Text(usage.requests == usage.unpricedRequests ? "–" : UsageLedger.money(usage.cost))
                .frame(width: 72, alignment: .trailing)
        }
        .fontWeight(bold ? .semibold : .regular)
        .monospacedDigit()
        .padding(.vertical, 4)
    }

    private var footnote: String {
        var text = "Since \(ledger.since.formatted(date: .abbreviated, time: .omitted)), counted on this Mac only. "
        text += "OpenRouter and xAI text costs are what they reported; OpenAI costs are estimates from list prices; xAI transcription has no listed price."
        if ledger.byModel.keys.contains(where: { $0.hasSuffix(" (Nib)") }) {
            text += " Rows marked (Nib) ran on Nib’s free service and cost you nothing; the figure is what Nib paid."
        }
        if ledger.total.unpricedRequests > 0 {
            text += " \(ledger.total.unpricedRequests) request\(ledger.total.unpricedRequests == 1 ? "" : "s") had no known price."
        }
        return text
    }
}

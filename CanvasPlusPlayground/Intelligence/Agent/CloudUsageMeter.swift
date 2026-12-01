//
//  CloudUsageMeter.swift
//  CanvasPlusPlayground
//

import Foundation
import Observation

/// Counts the requests this device sends to Gemini, per calendar month.
///
/// `CloudEgress` reports every request it sends, whichever feature made it (the assistant, Ask,
/// exam dates, Crunch, …), with the token counts Gemini returns. Kept in `UserDefaults`, so it
/// survives relaunches; the settings page reads it live.
@MainActor
@Observable
final class CloudUsageMeter {
    static let shared = CloudUsageMeter()

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let now: () -> Date

    /// This month's totals.
    private(set) var thisMonth: CloudUsage

    init(defaults: UserDefaults = .standard, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
        thisMonth = Self.load(defaults.data(forKey: Self.key(for: now(), calendar: calendar)))
    }

    /// One request that reached Gemini. Tokens come from the reply's `usageMetadata`, so a request
    /// that failed before Gemini answered counts as a request with no tokens.
    func record(promptTokens: Int, outputTokens: Int) {
        let key = Self.key(for: now(), calendar: calendar)
        var usage = Self.load(defaults.data(forKey: key))
        usage.calls += 1
        usage.promptTokens += promptTokens
        usage.outputTokens += outputTokens
        defaults.set(try? JSONEncoder().encode(usage), forKey: key)
        thisMonth = usage
    }

    /// Re-reads this month's totals, e.g. after the month rolls over.
    func refresh() {
        thisMonth = Self.load(defaults.data(forKey: Self.key(for: now(), calendar: calendar)))
    }

    static func key(for date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "cloud.usage.%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    private static func load(_ data: Data?) -> CloudUsage {
        data.flatMap { try? JSONDecoder().decode(CloudUsage.self, from: $0) } ?? CloudUsage()
    }
}

/// Requests and tokens sent to Gemini, with a rough cost.
struct CloudUsage: Codable, Equatable {
    /// Approximate Gemini Flash list prices in USD per million tokens. A rough guide only.
    static let inputPricePerMillion = 0.30
    static let outputPricePerMillion = 2.50

    var calls = 0
    var promptTokens = 0
    var outputTokens = 0

    var estimatedCost: Double {
        Double(promptTokens) / 1_000_000 * Self.inputPricePerMillion
            + Double(outputTokens) / 1_000_000 * Self.outputPricePerMillion
    }

    init(calls: Int = 0, promptTokens: Int = 0, outputTokens: Int = 0) {
        self.calls = calls
        self.promptTokens = promptTokens
        self.outputTokens = outputTokens
    }
}

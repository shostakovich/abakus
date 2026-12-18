import Foundation

/// `Abakus.Kasse.Suggestions`: the category to suggest for an expense's title, learned from earlier expenses. A title
/// (as its key: the lower-case runs of letters) suggests the category it had most often among its last ten expenses,
/// on a tie the most recent one. Otherwise a single word of the title suggests a category if two thirds of its last
/// ten expenses agree; filler words never do.
public struct KasseSuggestions: Hashable, Sendable {
    private struct Support: Hashable, Sendable {
        var categoryId: String
        var count: Int
    }

    private static let window = 10
    private static let fillers: Set = [
        "und", "oder", "für", "mit", "ohne", "bei", "von", "vom", "zu", "zum", "zur", "in", "im", "an", "am", "auf",
        "aus", "nach", "über", "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer",
    ]
    private static let letters: Set<Unicode.GeneralCategory> = [
        .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
    ]

    private var titles: [String: String] = [:]
    private var words: [String: Support] = [:]

    /// Learns from `history`, the expenses' titles and categories, newest first.
    public init(history: [(title: String, categoryId: String)]) {
        var titles: [String: [String]] = [:]
        var words: [String: [String]] = [:]
        for (title, categoryId) in history {
            let key = Self.titleKey(title)
            var seen: Set<String> = []
            for word in Self.words(of: key) where seen.insert(word).inserted && !Self.fillers.contains(word) {
                Self.remember(&words, word, categoryId)
            }
            Self.remember(&titles, key, categoryId)
        }
        self.titles = titles.mapValues { Self.majority($0).categoryId }
        self.words = words.compactMapValues { recent in
            let best = Self.majority(recent)
            return 3 * best.count >= 2 * recent.count ? best : nil
        }
    }

    /// The key of a title: its runs of letters in lower case, joined by single spaces.
    public static func titleKey(_ title: String) -> String {
        var runs: [String] = []
        var run = String.UnicodeScalarView()
        for scalar in title.lowercased().unicodeScalars {
            if letters.contains(scalar.properties.generalCategory) {
                run.append(scalar)
            } else if !run.isEmpty {
                runs.append(String(run))
                run = String.UnicodeScalarView()
            }
        }
        if !run.isEmpty { runs.append(String(run)) }
        return runs.joined(separator: " ")
    }

    /// The category to suggest for `title`, or nil.
    public func suggest(_ title: String) -> String? {
        let key = Self.titleKey(title)
        if let categoryId = titles[key] { return categoryId }
        var best: Support?
        for word in Self.words(of: key) {
            if let support = words[word], support.count > best?.count ?? 0 { best = support }
        }
        return best?.categoryId
    }

    private static func words(of key: String) -> [String] {
        key.split(separator: " ").map(String.init)
    }

    private static func remember(_ map: inout [String: [String]], _ key: String, _ categoryId: String) {
        guard !key.isEmpty else { return }
        if map[key, default: []].count < window { map[key, default: []].append(categoryId) }
    }

    private static func majority(_ recent: [String]) -> Support {
        var counts: [String: Int] = [:]
        for categoryId in recent { counts[categoryId, default: 0] += 1 }
        var best = recent[0]
        for categoryId in recent where counts[categoryId, default: 0] > counts[best, default: 0] { best = categoryId }
        return Support(categoryId: best, count: counts[best, default: 0])
    }
}

extension Kasse {
    /// The suggestions learned from the live expenses with an active category, as `Abakus.Kasse.Expenses`
    /// `category_history/0` has them.
    public var categorySuggestions: KasseSuggestions {
        let active = Set(categories.filter { !$0.isArchived }.map(\.id))
        return KasseSuggestions(
            history: expenses.compactMap { expense in
                guard !expense.isReimbursement, let categoryId = expense.categoryId, active.contains(categoryId)
                else { return nil }
                return (expense.title, categoryId)
            })
    }
}

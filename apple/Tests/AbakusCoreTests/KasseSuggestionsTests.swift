import Foundation
import Testing

@testable import AbakusCore

/// The suggestions of `sync/examples/kasse_suggestions.json`, which the server computes alike.
struct KasseSuggestionsFile: Decodable, Sendable {
    struct Key: Decodable, Sendable {
        let title: String
        let key: String
    }

    struct Example: Decodable, Sendable, CustomTestStringConvertible {
        struct Entry: Decodable, Sendable {
            let title: String
            let categoryId: String
            let times: Int

            private enum CodingKeys: String, CodingKey {
                case title, times
                case categoryId = "category_id"
            }
        }

        let name: String
        let history: [Entry]
        let suggestions: [String: String?]

        var testDescription: String { name }
    }

    let keys: [Key]
    let examples: [Example]

    static var file: KasseSuggestionsFile {
        get throws {
            let url = SharedCase.folder.deletingLastPathComponent().appendingPathComponent(
                "examples/kasse_suggestions.json")
            return try JSONDecoder().decode(KasseSuggestionsFile.self, from: Data(contentsOf: url))
        }
    }
}

@Suite struct KasseSuggestionsTests {
    @Test func keysTitlesAsTheServerDoes() throws {
        for key in try KasseSuggestionsFile.file.keys {
            #expect(Array(KasseSuggestions.titleKey(key.title).unicodeScalars) == Array(key.key.unicodeScalars))
        }
    }

    @Test(arguments: try KasseSuggestionsFile.file.examples)
    func suggestsAsTheServerDoes(_ example: KasseSuggestionsFile.Example) {
        let suggestions = KasseSuggestions(
            history: example.history.flatMap { Array(repeating: ($0.title, $0.categoryId), count: $0.times) })
        for (title, categoryId) in example.suggestions {
            #expect(suggestions.suggest(title) == categoryId, "\(title)")
        }
    }

    @Test func learnsFromTheLiveExpensesWithAnActiveCategory() {
        let today = DateWithoutTime(year: 2026, month: 11, day: 6)
        let kasse = Kasse(
            categories: [
                KasseCategory(id: "food", name: "Lebensmittel"),
                KasseCategory(id: "old", name: "Alt", archivedAt: .distantPast),
            ],
            expenses: [
                KasseExpense(id: "1", title: "Markt", date: today, amount: 10, categoryId: "food"),
                KasseExpense(id: "2", title: "Laden", date: today, amount: 10, categoryId: "old"),
                KasseExpense(
                    id: "3", title: "Rückzahlung", date: today, amount: 10, categoryId: "food", isReimbursement: true),
            ])

        let suggestions = kasse.categorySuggestions
        #expect(suggestions.suggest("Markt") == "food")
        #expect(suggestions.suggest("Laden") == nil)
        #expect(suggestions.suggest("Rückzahlung") == nil)
    }
}

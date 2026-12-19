import Foundation

/// The web's search of the Kasse's expenses: text in the title or the note, folded as the server folds them, a
/// category, and a person who paid or shares.
public struct KasseFilter: Hashable, Sendable {
    public var text: String
    public var categoryId: String?
    public var personId: String?

    public init(text: String = "", categoryId: String? = nil, personId: String? = nil) {
        self.text = text
        self.categoryId = categoryId
        self.personId = personId
    }

    private var term: String { text.trimmingCharacters(in: .whitespacesAndNewlines).caseFolded }

    public var isEmpty: Bool { term.isEmpty && categoryId == nil && personId == nil }

    public func matches(_ expense: KasseExpense) -> Bool {
        if let categoryId, expense.categoryId != categoryId { return false }
        if let personId, !expense.involves(personId) { return false }
        let term = term
        return term.isEmpty || expense.title.caseFolded.contains(term) || expense.notes.caseFolded.contains(term)
    }
}

extension String {
    /// Unicode case folding, as Erlang's `string:casefold/1`: "Straße" and "STRASSE" are both "strasse".
    var caseFolded: String { folding(options: .caseInsensitive, locale: nil) }
}

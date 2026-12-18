import AbakusCore
import Foundation
import Observation

public struct KasseExpenseRow: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var dateText: String
    public var amountText: String

    /// What VoiceOver reads for the row.
    public var accessibilityLabel: String { "\(title), \(dateText), \(amountText)" }
}

/// The Kasse's Ausgaben: the group's expenses, newest first.
@MainActor
@Observable
public final class KasseExpensesViewModel {
    nonisolated public static let title = "Ausgaben"
    nonisolated public static let emptyTitle = "Noch keine Ausgaben."

    @ObservationIgnored private let store: BudgetStore

    public init(store: BudgetStore) {
        self.store = store
    }

    /// The Kasse keeps euros, whatever the budget's currency; without period headings yet, a row names its year.
    public var rows: [KasseExpenseRow] {
        let formatter = BudgetFormatter(metaData: BudgetMetaData())
        return store.kasse.expenses.map { expense in
            KasseExpenseRow(
                id: expense.id, title: expense.title, dateText: formatter.dateLong(expense.date),
                amountText: formatter.currency(expense.amount))
        }
    }
}

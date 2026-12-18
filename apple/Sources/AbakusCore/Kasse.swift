import Foundation

/// The group's shared expenses (ADR 0033), beside the budget; live rows only.
public struct Kasse: Hashable, Sendable {
    /// Newest first, as the web lists them.
    public private(set) var expenses: [KasseExpense]

    public init(expenses: [KasseExpense] = []) {
        self.expenses = expenses.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    public init(syncedRows rows: SyncRows) {
        self.init(
            expenses: (rows["kasse_expenses"] ?? [:]).filter { !$0.value.isDeleted }
                .compactMap { KasseExpense(id: $0.key, row: $0.value) })
    }
}

public struct KasseExpense: Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var date: DateWithoutTime
    public var amount: Decimal

    public init(id: String, title: String, date: DateWithoutTime, amount: Decimal) {
        self.id = id
        self.title = title
        self.date = date
        self.amount = amount
    }

    init?(id: String, row: SyncRow) {
        guard let date = row.date("date"), let amount = row.amount("amount_cents") else { return nil }
        self.init(id: id, title: row.text("title") ?? "", date: date, amount: amount)
    }
}

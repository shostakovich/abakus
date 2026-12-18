import Foundation

/// The group's shared expenses (ADR 0033), beside the budget, in the web's orders.
public struct Kasse: Hashable, Sendable {
    /// Archived ones too, by name.
    public private(set) var participants: [KasseParticipant]
    /// Archived ones too, not the deleted ones, in their order.
    public private(set) var categories: [KasseCategory]
    /// Live ones, newest first.
    public private(set) var expenses: [KasseExpense]

    public init(
        participants: [KasseParticipant] = [], categories: [KasseCategory] = [], expenses: [KasseExpense] = []
    ) {
        self.participants = participants.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
        self.categories = categories.sorted {
            ($0.position, $0.name.lowercased(), $0.id) < ($1.position, $1.name.lowercased(), $1.id)
        }
        self.expenses = expenses.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    public init(syncedRows rows: SyncRows) {
        func live(_ table: String) -> [String: SyncRow] { (rows[table] ?? [:]).filter { !$0.value.isDeleted } }
        let shares = Dictionary(grouping: live("kasse_expense_shares").values, by: { $0.text("expense_id") ?? "" })
        let rules = Set(live("kasse_recurring_expenses").keys)
        self.init(
            participants: (rows["kasse_participants"] ?? [:]).map { KasseParticipant(id: $0.key, row: $0.value) },
            categories: live("kasse_categories").map { KasseCategory(id: $0.key, row: $0.value) },
            expenses: live("kasse_expenses").compactMap { id, row in
                KasseExpense(id: id, row: row, shares: shares[id] ?? [], liveRules: rules)
            })
    }

    public func participant(_ id: String) -> KasseParticipant? {
        participants.first { $0.id == id }
    }

    /// What the person paid minus their shares over all expenses; positive means the others owe them. An expense
    /// without a share counts for nobody, as on the server.
    public func balance(of participantId: String) -> Decimal {
        expenses.filter { !$0.shares.isEmpty }.reduce(0) { $0 + $1.change(for: participantId) }
    }
}

public struct KasseParticipant: Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var isArchived: Bool

    public init(id: String, name: String, isArchived: Bool = false) {
        self.id = id
        self.name = name
        self.isArchived = isArchived
    }

    init(id: String, row: SyncRow) {
        self.init(id: id, name: row.text("name") ?? "", isArchived: row.text("archived_at") != nil)
    }
}

public struct KasseCategory: Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var position: Int
    public var isArchived: Bool

    public init(id: String, name: String, position: Int = 0, isArchived: Bool = false) {
        self.id = id
        self.name = name
        self.position = position
        self.isArchived = isArchived
    }

    init(id: String, row: SyncRow) {
        self.init(
            id: id, name: row.text("name") ?? "", position: row.integer("position") ?? 0,
            isArchived: row.text("archived_at") != nil)
    }
}

/// What one participant bears of an expense, in euros.
public struct KasseShare: Hashable, Sendable {
    public var participantId: String
    public var amount: Decimal

    public init(participantId: String, amount: Decimal) {
        self.participantId = participantId
        self.amount = amount
    }
}

/// An expense or a reimbursement, in euros; a foreign one keeps its original amount in minor units of its currency.
public struct KasseExpense: Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var date: DateWithoutTime
    public var amount: Decimal
    public var notes: String
    public var categoryId: String?
    public var paidById: String?
    public var isReimbursement: Bool
    public var originalAmount: Int
    public var originalCurrency: String
    /// Made by a recurring rule that is not deleted.
    public var isRecurring: Bool
    /// By participant id; a reimbursement's one share is the recipient's.
    public private(set) var shares: [KasseShare]

    public init(
        id: String, title: String, date: DateWithoutTime, amount: Decimal, notes: String = "",
        categoryId: String? = nil, paidById: String? = nil, isReimbursement: Bool = false, originalAmount: Int? = nil,
        originalCurrency: String = "EUR", isRecurring: Bool = false, shares: [KasseShare] = []
    ) {
        self.id = id
        self.title = title
        self.date = date
        self.amount = amount
        self.notes = notes
        self.categoryId = categoryId
        self.paidById = paidById
        self.isReimbursement = isReimbursement
        self.originalAmount = originalAmount ?? SyncFormat.cents(amount)
        self.originalCurrency = originalCurrency
        self.isRecurring = isRecurring
        self.shares = shares.sorted { $0.participantId < $1.participantId }
    }

    init?(id: String, row: SyncRow, shares: [SyncRow], liveRules: Set<String>) {
        guard let date = row.date("date"), let amount = row.amount("amount_cents") else { return nil }
        self.init(
            id: id, title: row.text("title") ?? "", date: date, amount: amount, notes: row.text("notes") ?? "",
            categoryId: row.text("category_id"), paidById: row.text("paid_by_id"),
            isReimbursement: row.bool("reimbursement") ?? false, originalAmount: row.integer("original_amount"),
            originalCurrency: row.text("original_currency") ?? "EUR",
            isRecurring: row.text("recurring_expense_id").map(liveRules.contains) ?? false,
            shares: shares.compactMap { share in
                guard let participantId = share.text("participant_id"), let amount = share.amount("amount_cents")
                else { return nil }
                return KasseShare(participantId: participantId, amount: amount)
            })
    }

    public var isForeign: Bool { !KasseCurrency.isEuro(originalCurrency) }

    public func share(of participantId: String) -> Decimal {
        shares.first { $0.participantId == participantId }?.amount ?? 0
    }

    /// Whether the person paid it or has a share of it.
    public func involves(_ participantId: String) -> Bool {
        paidById == participantId || shares.contains { $0.participantId == participantId }
    }

    /// What the expense changes in the person's balance: what they paid minus their share.
    public func change(for participantId: String) -> Decimal {
        (paidById == participantId ? amount : 0) - share(of: participantId)
    }
}

public enum KasseCurrency {
    private static let zeroDecimals: Set = [
        "JPY", "KRW", "ISK", "HUF", "CLP", "VND", "XAF", "XOF", "PYG", "UGX", "IDR",
    ]
    private static let threeDecimals: Set = ["KWD", "BHD", "OMR", "JOD", "TND", "LYD", "IQD"]

    public static func normalized(_ code: String) -> String {
        code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// An empty currency means euros too.
    public static func isEuro(_ code: String) -> Bool {
        ["", "EUR"].contains(normalized(code))
    }

    /// The decimal places of a currency's minor unit, as `Abakus.Money.decimals/1` has them.
    public static func decimals(_ code: String) -> Int {
        let code = normalized(code)
        return zeroDecimals.contains(code) ? 0 : threeDecimals.contains(code) ? 3 : 2
    }
}

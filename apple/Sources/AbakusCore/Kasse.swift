import Foundation

/// The group's shared expenses (ADR 0033), beside the budget, in the web's orders.
public struct Kasse: Hashable, Sendable {
    static let defaultGroupName = "Kasse"

    /// The settings row's name; nil while there is none, as before anybody named the group.
    var storedGroupName: String?
    /// Archived ones too, by name.
    public internal(set) var participants: [KasseParticipant]
    /// Archived ones too, not the deleted ones, in their order.
    public internal(set) var categories: [KasseCategory]
    /// Live ones, newest first.
    public internal(set) var expenses: [KasseExpense]
    /// Newest first.
    public internal(set) var activities: [KasseActivity]
    /// Deleted ones stay deleted: nobody brings an expense back.
    public internal(set) var deletedExpenseIds: Set<String>
    /// Live ones, by currency, the newest first.
    public internal(set) var manualRates: [KasseManualRate]
    /// Live ones, the active ones first, by next date.
    public internal(set) var recurringExpenses: [KasseRecurringExpense]
    /// The budget owner's choices of a reimbursement's budget account, by expense id; only theirs hold any.
    public internal(set) var budgetAccounts: [String: KasseBudgetAccount]

    public init(
        groupName: String? = nil, participants: [KasseParticipant] = [], categories: [KasseCategory] = [],
        expenses: [KasseExpense] = [], activities: [KasseActivity] = [], deletedExpenseIds: Set<String> = [],
        manualRates: [KasseManualRate] = [], recurringExpenses: [KasseRecurringExpense] = [],
        budgetAccounts: [String: KasseBudgetAccount] = [:]
    ) {
        storedGroupName = groupName
        self.participants = participants.sorted(by: Self.byName)
        self.categories = categories.sorted(by: Self.inOrder)
        self.expenses = expenses.sorted(by: Self.newestFirst)
        self.activities = activities.sorted { $0.id > $1.id }
        self.deletedExpenseIds = deletedExpenseIds
        self.manualRates = manualRates.sorted(by: Self.byCurrencyNewestFirst)
        self.recurringExpenses = recurringExpenses.sorted(by: Self.byDueDate)
        self.budgetAccounts = budgetAccounts
    }

    /// The group's name, "Kasse" until somebody names it.
    public var groupName: String { storedGroupName ?? Self.defaultGroupName }

    static func byName(_ lhs: KasseParticipant, _ rhs: KasseParticipant) -> Bool {
        (lhs.name.lowercased(), lhs.id) < (rhs.name.lowercased(), rhs.id)
    }

    static func inOrder(_ lhs: KasseCategory, _ rhs: KasseCategory) -> Bool {
        (lhs.position, lhs.name.lowercased(), lhs.id) < (rhs.position, rhs.name.lowercased(), rhs.id)
    }

    static func byCurrencyNewestFirst(_ lhs: KasseManualRate, _ rhs: KasseManualRate) -> Bool {
        (lhs.currency, rhs.date) < (rhs.currency, lhs.date)
    }

    static func newestFirst(_ lhs: KasseExpense, _ rhs: KasseExpense) -> Bool {
        (lhs.date, lhs.id) > (rhs.date, rhs.id)
    }

    public init(syncedRows rows: SyncRows) {
        func live(_ table: String) -> [String: SyncRow] { (rows[table] ?? [:]).filter { !$0.value.isDeleted } }
        let shares = Dictionary(grouping: live("kasse_expense_shares").values, by: { $0.text("expense_id") ?? "" })
        let rules = Set(live("kasse_recurring_expenses").keys)
        self.init(
            groupName: rows["kasse_settings"]?[EntityID.kasseSettings]?.text("group_name"),
            participants: (rows["kasse_participants"] ?? [:]).map { KasseParticipant(id: $0.key, row: $0.value) },
            categories: live("kasse_categories").map { KasseCategory(id: $0.key, row: $0.value) },
            expenses: live("kasse_expenses").compactMap { id, row in
                KasseExpense(id: id, row: row, shares: shares[id] ?? [], liveRules: rules)
            },
            activities: (rows["kasse_activities"] ?? [:]).map { KasseActivity(id: $0.key, row: $0.value) },
            deletedExpenseIds: Set((rows["kasse_expenses"] ?? [:]).filter(\.value.isDeleted).keys),
            manualRates: live("kasse_manual_rates").compactMap { KasseManualRate(id: $0.key, row: $0.value) },
            recurringExpenses: live("kasse_recurring_expenses").compactMap {
                KasseRecurringExpense(id: $0.key, row: $0.value)
            },
            budgetAccounts: Self.budgetAccounts(rows["kasse_reimbursement_accounts"] ?? [:]))
    }

    public func expense(_ id: String) -> KasseExpense? {
        expenses.first { $0.id == id }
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
    public var archivedAt: Date?

    public init(id: String, name: String, archivedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.archivedAt = archivedAt
    }

    init(id: String, row: SyncRow) {
        self.init(id: id, name: row.text("name") ?? "", archivedAt: row.archivedAt)
    }

    public var isArchived: Bool { archivedAt != nil }
}

public struct KasseCategory: Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var position: Int
    public var archivedAt: Date?

    public init(id: String, name: String, position: Int = 0, archivedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.position = position
        self.archivedAt = archivedAt
    }

    init(id: String, row: SyncRow) {
        self.init(
            id: id, name: row.text("name") ?? "", position: row.integer("position") ?? 0,
            archivedAt: row.archivedAt)
    }

    public var isArchived: Bool { archivedAt != nil }
}

/// What one participant bears of an expense, in euros, and their weight in its split.
public struct KasseShare: Hashable, Sendable {
    public var participantId: String
    public var amount: Decimal
    public var weight: Int

    public init(participantId: String, amount: Decimal, weight: Int = 1) {
        self.participantId = participantId
        self.amount = amount
        self.weight = weight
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
    /// Units of the original currency per 1 €, as decimal text.
    public var fxRate: String?
    /// `ecb` or `manual` for a foreign expense.
    public var fxSource: String?
    public var splitMode: KasseSplitMode
    public var recurringExpenseId: String?
    /// Made by a recurring rule that is not deleted.
    public var isRecurring: Bool
    /// By participant id; a reimbursement's one share is the recipient's.
    public internal(set) var shares: [KasseShare]

    public init(
        id: String, title: String, date: DateWithoutTime, amount: Decimal, notes: String = "",
        categoryId: String? = nil, paidById: String? = nil, isReimbursement: Bool = false, originalAmount: Int? = nil,
        originalCurrency: String = "EUR", fxRate: String? = "1.0", fxSource: String? = nil,
        splitMode: KasseSplitMode = .equal, recurringExpenseId: String? = nil, isRecurring: Bool = false,
        shares: [KasseShare] = []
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
        self.fxRate = fxRate
        self.fxSource = fxSource
        self.splitMode = splitMode
        self.recurringExpenseId = recurringExpenseId
        self.isRecurring = isRecurring
        self.shares = shares.sorted { $0.participantId < $1.participantId }
    }

    init?(id: String, row: SyncRow, shares: [SyncRow], liveRules: Set<String>) {
        guard let date = row.date("date"), let amount = row.amount("amount_cents") else { return nil }
        self.init(
            id: id, title: row.text("title") ?? "", date: date, amount: amount, notes: row.text("notes") ?? "",
            categoryId: row.text("category_id"), paidById: row.text("paid_by_id"),
            isReimbursement: row.bool("reimbursement") ?? false, originalAmount: row.integer("original_amount"),
            originalCurrency: row.text("original_currency") ?? "EUR", fxRate: row.text("fx_rate"),
            fxSource: row.text("fx_source"), splitMode: row.enumValue("split_mode") ?? .equal,
            recurringExpenseId: row.text("recurring_expense_id"),
            isRecurring: row.text("recurring_expense_id").map(liveRules.contains) ?? false,
            shares: shares.compactMap { share in
                guard let participantId = share.text("participant_id"), let amount = share.amount("amount_cents")
                else { return nil }
                return KasseShare(participantId: participantId, amount: amount, weight: share.integer("weight") ?? 1)
            })
    }

    public var isForeign: Bool { !KasseCurrency.isEuro(originalCurrency) }

    /// "Rückzahlung" or "Ausgabe".
    public var kind: String { isReimbursement ? "Rückzahlung" : "Ausgabe" }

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

/// An entry of the activity log, which its writer creates with the change and nobody changes.
public struct KasseActivity: Hashable, Identifiable, Sendable {
    public var id: String
    public var actorId: String?
    /// `expense_created`, `expense_updated`, `expense_deleted`, …
    public var action: String
    public var expenseId: String?
    /// The text of a JSON object, as `KasseActivityDetails` writes it.
    public var details: String
    public var insertedAt: Date

    public init(
        id: String, actorId: String?, action: String, expenseId: String?, details: String, insertedAt: Date
    ) {
        self.id = id
        self.actorId = actorId
        self.action = action
        self.expenseId = expenseId
        self.details = details
        self.insertedAt = insertedAt
    }

    init(id: String, row: SyncRow) {
        self.init(
            id: id, actorId: row.text("actor_id"), action: row.text("action") ?? "", expenseId: row.text("expense_id"),
            details: row.text("details") ?? "{}", insertedAt: row.moment("inserted_at") ?? .distantPast)
    }
}

extension Dictionary where Key == String, Value == SyncValue {
    /// A moment that does not read still archives.
    fileprivate var archivedAt: Date? {
        text("archived_at").map { SyncFormat.moment($0) ?? .distantPast }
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

    /// Three ASCII capitals, as `Abakus.Currency.valid?/1` takes a code.
    public static func isValid(_ code: String) -> Bool {
        code.count == 3 && code.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) }
    }

    /// `Abakus.Money.to_eur_cents/3`: minor units at `rate` (units per 1 €) in euro cents, half away from zero.
    public static func euroCents(minor: Int, currency: String, rate: Double) -> Result<Int, KasseSplit.Failure> {
        guard rate > 0 else { return .failure(KasseSplit.Failure(message: "Der Wechselkurs muss größer als 0 sein.")) }
        let cents = Double(minor) / pow(10, Double(decimals(currency))) / rate * 100
        guard cents >= -0x1p63 && cents < 0x1p63 else {
            return .failure(KasseSplit.Failure(message: "Der Betrag ist zu groß."))
        }
        return .success(Int(cents.rounded()))
    }

    /// The decimal places of a currency's minor unit, as `Abakus.Money.decimals/1` has them.
    public static func decimals(_ code: String) -> Int {
        let code = normalized(code)
        return zeroDecimals.contains(code) ? 0 : threeDecimals.contains(code) ? 3 : 2
    }
}

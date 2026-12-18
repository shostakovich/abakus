import Foundation
import Testing

@testable import AbakusCore

/// The budget owner's choice of a reimbursement's budget account, a row of theirs named after the expense.
@MainActor
@Suite struct KasseBudgetAccountTests {
    static let anna = "0190abcd-0000-7000-8000-000000000001"
    static let ben = "0190abcd-0000-7000-8000-000000000002"
    static let giro = "0190abcd-0000-7000-8000-0000000000a1"
    static let tagesgeld = "0190abcd-0000-7000-8000-0000000000a2"
    static let payback = "0190abcd-0000-7000-8000-000000000e30"
    static let now = Date(timeIntervalSince1970: 1_793_620_800)

    private let database: BudgetDatabase
    private let store: BudgetStore

    init() throws {
        database = try BudgetDatabase()
        var setup: [SyncMessage] = []
        func row(_ table: String, _ id: String, _ fields: SyncRow) {
            setup += fields.map {
                SyncMessage(
                    table: table, rowId: id, column: $0.key, value: $0.value, clock: "2026-11-01T08:00:00.000Z-0000-web"
                )
            }
        }
        row("kasse_participants", Self.anna, ["name": .text("Anna")])
        row("kasse_participants", Self.ben, ["name": .text("Ben")])
        try database.receive(setup)
        try database.setIdentity(SyncIdentity(participantId: Self.anna, ownsBudget: true))
        store = try BudgetStore.open(database, today: { date("2026-11-02") }, now: { Self.now })
    }

    private var reimbursement: KasseExpenseInput {
        var input = KasseExpenseInput(
            id: Self.payback, title: "Rückzahlung", date: date("2026-11-02"), paidById: Self.ben, amount: 50,
            parts: [KasseSplitPart(participantId: Self.anna, weight: 0)])
        input.isReimbursement = true
        return input
    }

    private var rowId: String { EntityID.kasseReimbursementAccount(expenseId: Self.payback) }

    private func sent() throws -> [SyncMessage] {
        let messages = try database.outbox()
        try database.markSent(messages)
        return messages
    }

    private func fields(_ messages: [SyncMessage]) -> [String: SyncValue] {
        Dictionary(
            uniqueKeysWithValues: messages.filter { $0.table == "kasse_reimbursement_accounts" && $0.rowId == rowId }
                .map { ($0.column, $0.value) })
    }

    @Test func aReimbursementWithItsAccountWritesTheRowWithTheExpensesClock() throws {
        try store.perform(.saveExpense(reimbursement, budgetAccount: .account(Self.giro)))

        let messages = try sent()
        #expect(Set(messages.map(\.clock)).count == 1)
        #expect(fields(messages) == ["expense_id": .text(Self.payback), "account_id": .text(Self.giro)])
        #expect(store.kasse.budgetAccounts[Self.payback] == .account(Self.giro))
        #expect(try database.kasse().budgetAccounts[Self.payback] == .account(Self.giro))
    }

    @Test func leftOpenTheRowLosesItsAccountAndChosenAgainItGetsOne() throws {
        try store.perform(.saveExpense(reimbursement, budgetAccount: .account(Self.giro)))
        _ = try sent()

        try store.perform(.saveExpense(reimbursement, budgetAccount: .open))
        #expect(fields(try sent()) == ["account_id": .null])
        #expect(try database.kasse().budgetAccounts[Self.payback] == .open)

        try store.perform(.saveExpense(reimbursement, budgetAccount: .account(Self.tagesgeld)))
        #expect(fields(try sent()) == ["account_id": .text(Self.tagesgeld)])
    }

    @Test func leftOpenWithoutARowItWritesOneWithoutAccount() throws {
        try store.perform(.saveExpense(reimbursement))
        _ = try sent()

        try store.perform(.saveExpense(reimbursement, budgetAccount: .open))
        #expect(fields(try sent()) == ["expense_id": .text(Self.payback)])
        #expect(try database.kasse().budgetAccounts[Self.payback] == .open)
    }

    @Test func aDeletedRowReadsAsOpen() throws {
        try database.receive(
            [
                SyncMessage(
                    table: "kasse_reimbursement_accounts", rowId: rowId, column: "expense_id",
                    value: .text(Self.payback), clock: "2026-11-01T08:00:00.000Z-0000-web"),
                SyncMessage(
                    table: "kasse_reimbursement_accounts", rowId: rowId, column: "account_id",
                    value: .text(Self.giro), clock: "2026-11-01T08:00:00.000Z-0000-web"),
                SyncMessage(
                    table: "kasse_reimbursement_accounts", rowId: rowId, column: "deleted_at",
                    value: .text("2026-11-01T08:00:00.000000Z"), clock: "2026-11-01T08:00:00.000Z-0000-web"),
            ])
        #expect(try database.kasse().budgetAccounts[Self.payback] == .open)
    }

    @Test func anUnchangedReimbursementWritesOnlyItsAccountAndNoChoiceKeepsIt() throws {
        try store.perform(.saveExpense(reimbursement))
        _ = try sent()
        #expect(store.kasse.budgetAccounts[Self.payback] == nil)

        try store.perform(.saveExpense(reimbursement, budgetAccount: .account(Self.giro)))
        let messages = try sent()
        #expect(Set(messages.map(\.table)) == ["kasse_reimbursement_accounts"])

        var changed = reimbursement
        changed.amount = 60
        try store.perform(.saveExpense(changed))
        #expect(fields(try sent()).isEmpty)
        #expect(store.kasse.budgetAccounts[Self.payback] == .account(Self.giro))
    }

    @Test func aRefusedExpenseSavesNoAccount() throws {
        var input = reimbursement
        input.amount = 0
        #expect(throws: KasseExpenseError.self) {
            try store.perform(.saveExpense(input, budgetAccount: .account(Self.giro)))
        }
        #expect(store.kasse.budgetAccounts.isEmpty)
    }
}

import Foundation
import Testing

@testable import AbakusCore

@MainActor
@Suite struct KasseCommandTests {
    static let anna = "0190abcd-0000-7000-8000-000000000001"
    static let ben = "0190abcd-0000-7000-8000-000000000002"
    static let cleo = "0190abcd-0000-7000-8000-000000000003"
    static let food = "0190abcd-0000-7000-8000-0000000000c1"
    /// Its rotation is even, so Anna, the first, takes the odd cent.
    static let hotel = "0190abcd-0000-7000-8000-000000000e10"
    static let november2 = date("2026-11-02")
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
        row("kasse_participants", Self.cleo, ["name": .text("Cleo")])
        row("kasse_categories", Self.food, ["name": .text("Lebensmittel")])
        row(
            "kasse_expenses", Self.hotel,
            [
                "title": .text("Hotel"), "date": .text("2026-11-01"), "paid_by_id": .text(Self.anna),
                "amount_cents": .integer(20000), "original_amount": .integer(20000), "fx_rate": .text("1.0"),
                "split_mode": .text("equal"),
            ])
        for (person, cents, deleted) in [(Self.anna, 10000, false), (Self.ben, 10000, false), (Self.cleo, 0, true)] {
            row(
                "kasse_expense_shares", EntityID.kasseExpenseShare(expenseId: Self.hotel, participantId: person),
                [
                    "expense_id": .text(Self.hotel), "participant_id": .text(person), "weight": .integer(1),
                    "amount_cents": .integer(cents),
                    "deleted_at": deleted ? .text("2026-11-01T09:00:00.000000Z") : .null,
                ])
        }
        try database.receive(setup)
        try database.setIdentity(SyncIdentity(participantId: Self.anna, ownsBudget: false))
        store = try BudgetStore.open(database, today: { Self.november2 }, now: { Self.now })
    }

    private func input(_ id: String = "0190abcd-0000-7000-8000-000000000e20") -> KasseExpenseInput {
        KasseExpenseInput(
            id: id, title: "  Wochenmarkt ", date: Self.november2, categoryId: Self.food, paidById: Self.anna,
            amount: decimal("30.01"),
            parts: [KasseSplitPart(participantId: Self.ben), KasseSplitPart(participantId: Self.anna)])
    }

    private var hotelInput: KasseExpenseInput {
        KasseExpenseInput(try! #require(store.kasse.expense(Self.hotel)))
    }

    private func outbox() throws -> [SyncMessage] {
        try database.outbox()
    }

    private func fields(_ messages: [SyncMessage], _ table: String, _ id: String) -> [String: SyncValue] {
        Dictionary(
            uniqueKeysWithValues: messages.filter { $0.table == table && $0.rowId == id }.map { ($0.column, $0.value) })
    }

    private func entry(_ messages: [SyncMessage]) throws -> [String: SyncValue] {
        let id = try #require(messages.first { $0.table == "kasse_activities" }?.rowId)
        return fields(messages, "kasse_activities", id)
    }

    @Test func aNewExpenseIsListedAtOnceAndWrittenWithItsSharesAndEntryWithOneClock() throws {
        try store.perform(.saveExpense(input()))

        let expense = try #require(store.kasse.expense(input().id))
        #expect(expense.title == "Wochenmarkt")
        #expect(expense.shares.map(\.amount).reduce(0, +) == decimal("30.01"))
        #expect(store.kasse.balance(of: Self.anna) == 115)

        let messages = try outbox()
        #expect(Set(messages.map(\.clock)).count == 1)
        #expect(
            fields(messages, "kasse_expenses", expense.id) == [
                "title": .text("Wochenmarkt"), "date": .text("2026-11-02"), "category_id": .text(Self.food),
                "paid_by_id": .text(Self.anna), "notes": .text(""), "reimbursement": .bool(false),
                "split_mode": .text("equal"), "amount_cents": .integer(3001), "original_amount": .integer(3001),
                "original_currency": .text("EUR"), "fx_rate": .text("1.0"), "fx_source": .null,
            ])
        let shares = [Self.anna, Self.ben].map {
            fields(
                messages, "kasse_expense_shares", EntityID.kasseExpenseShare(expenseId: expense.id, participantId: $0))
        }
        #expect(shares.map { $0["weight"] } == [.integer(1), .integer(1)])
        #expect(shares.compactMap { $0["amount_cents"]?.integer }.reduce(0, +) == 3001)
        #expect(shares.map { $0["participant_id"] } == [.text(Self.anna), .text(Self.ben)])
        let logged = try entry(messages)
        #expect(logged["action"] == .text("expense_created"))
        #expect(logged["actor_id"] == .text(Self.anna))
        #expect(logged["expense_id"] == .text(expense.id))
        #expect(logged["details"] == .text(#"{"title":"Wochenmarkt","amount_cents":3001}"#))
        #expect(logged["inserted_at"] == .text("2026-11-02T12:00:00.000000Z"))
    }

    @Test func aMoneyChangeWritesTheWholeBlockWithEveryShareAndOneClock() throws {
        var changed = hotelInput
        changed.amount = 240
        try store.perform(.saveExpense(changed))

        let messages = try outbox()
        #expect(Set(messages.map(\.clock)).count == 1)
        #expect(
            Set(fields(messages, "kasse_expenses", Self.hotel).keys) == Set(KasseExpense.moneyColumns))
        #expect(fields(messages, "kasse_expenses", Self.hotel)["amount_cents"] == .integer(24000))
        let share = { (person: String) in
            self.fields(
                messages, "kasse_expense_shares",
                EntityID.kasseExpenseShare(expenseId: Self.hotel, participantId: person))
        }
        #expect(share(Self.anna) == ["weight": .integer(1), "amount_cents": .integer(12000), "deleted_at": .null])
        #expect(share(Self.ben) == ["weight": .integer(1), "amount_cents": .integer(12000), "deleted_at": .null])
        #expect(
            share(Self.cleo) == [
                "weight": .integer(1), "amount_cents": .integer(0), "deleted_at": .text("2026-11-01T09:00:00.000000Z"),
            ])
        #expect(
            try entry(messages)["details"]
                == .text(
                    #"{"title":"Hotel","amount_cents":24000,"changes":["#
                        + #"{"field":"Betrag","old":"200,00 €","new":"240,00 €"},"#
                        + #"{"field":"Originalbetrag","old":"200,00 €","new":"240,00 €"},"#
                        + #"{"field":"Aufteilung","old":"Gleichmäßig: Anna 100,00 €, Ben 100,00 €","#
                        + #""new":"Gleichmäßig: Anna 120,00 €, Ben 120,00 €"}]}"#))
    }

    @Test func aPersonLeavingTheSplitLeavesADeletedShareInTheBlock() throws {
        var changed = hotelInput
        changed.parts = [KasseSplitPart(participantId: Self.ben)]
        try store.perform(.saveExpense(changed))

        let messages = try outbox()
        let anna = fields(
            messages, "kasse_expense_shares",
            EntityID.kasseExpenseShare(expenseId: Self.hotel, participantId: Self.anna))
        #expect(anna["deleted_at"] == .text("2026-11-02T12:00:00.000000Z"))
        #expect(store.kasse.expense(Self.hotel)?.shares.map(\.participantId) == [Self.ben])
        #expect(store.kasse.balance(of: Self.anna) == 200)
        #expect(Set(messages.map(\.clock)).count == 1)
    }

    @Test func aTitleChangeWritesOnlyTheTitleAndItsEntry() throws {
        var changed = hotelInput
        changed.title = "Hotel am See"
        try store.perform(.saveExpense(changed))

        let messages = try outbox()
        #expect(fields(messages, "kasse_expenses", Self.hotel) == ["title": .text("Hotel am See")])
        #expect(!messages.contains { $0.table == "kasse_expense_shares" })
        #expect(
            try entry(messages)["details"]
                == .text(
                    #"{"title":"Hotel am See","amount_cents":20000,"#
                        + #""changes":[{"field":"Titel","old":"Hotel","new":"Hotel am See"}]}"#))
    }

    @Test func aPayerChangeKeepsTheStoredSharesButWritesThemInTheBlock() throws {
        var changed = hotelInput
        changed.paidById = Self.ben
        try store.perform(.saveExpense(changed))

        let messages = try outbox()
        #expect(store.kasse.expense(Self.hotel)?.shares.map(\.amount) == [100, 100])
        #expect(messages.filter { $0.table == "kasse_expense_shares" }.count == 9)
        #expect(fields(messages, "kasse_expenses", Self.hotel)["paid_by_id"] == .text(Self.ben))
    }

    @Test func anExpenseSavedUnchangedWritesNothing() throws {
        try store.perform(.saveExpense(hotelInput))
        #expect(try outbox().isEmpty)
    }

    @Test func deletingLeavesATombstoneAndAnEntryAndNothingBringsItBack() throws {
        let saved = hotelInput
        try store.perform(.deleteExpense(id: Self.hotel))

        let messages = try outbox()
        #expect(fields(messages, "kasse_expenses", Self.hotel) == ["deleted_at": .text("2026-11-02T12:00:00.000000Z")])
        #expect(!messages.contains { $0.table == "kasse_expense_shares" })
        #expect(try entry(messages)["action"] == .text("expense_deleted"))
        #expect(try entry(messages)["details"] == .text(#"{"title":"Hotel","amount_cents":20000}"#))
        #expect(store.kasse.expense(Self.hotel) == nil)
        #expect(store.kasse.balance(of: Self.anna) == 0)

        #expect(throws: KasseExpenseError.on(.expense, "Diese Ausgabe wurde inzwischen gelöscht.")) {
            try store.perform(.saveExpense(saved))
        }
        let reopened = try BudgetStore.open(database)
        #expect(reopened.kasse.deletedExpenseIds == [Self.hotel])
    }

    @Test func refusesWhatTheServerRefuses() {
        var empty = input()
        empty.title = " "
        empty.paidById = nil
        empty.amount = 0
        #expect(
            throws: KasseExpenseError(messages: [
                .title: "Bitte einen Titel angeben.", .paidBy: "Bitte angeben, wer bezahlt hat.",
                .amount: "Der Betrag muss größer als 0 sein.",
            ])
        ) { try store.perform(.saveExpense(empty)) }

        var nobody = input()
        nobody.parts = []
        #expect(throws: KasseExpenseError.on(.parts, "Mindestens eine Person muss an der Ausgabe beteiligt sein.")) {
            try store.perform(.saveExpense(nobody))
        }

        var stranger = input()
        stranger.categoryId = "gone"
        stranger.parts.append(KasseSplitPart(participantId: "stranger"))
        #expect(
            throws: KasseExpenseError(messages: [
                .category: "Unbekannte Kategorie.", .parts: "Unbekannte Person in der Ausgabe.",
            ])
        ) { try store.perform(.saveExpense(stranger)) }
        #expect(store.kasse.expenses.count == 1)
    }

    @Test func aLineBreakInTheNotesCountsAsOneCharacterAsOnTheServer() throws {
        var long = input()
        long.notes = String(repeating: "x\r\n", count: 1000)
        try store.perform(.saveExpense(long))
        #expect(store.kasse.expense(long.id)?.notes.unicodeScalars.count == 2998)

        long.notes += "x"
        #expect(throws: KasseExpenseError.on(.notes, "Die Notiz ist zu lang (höchstens 2000 Zeichen).")) {
            try store.perform(.saveExpense(long))
        }
    }
}

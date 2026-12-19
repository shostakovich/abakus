import Foundation
import Testing

@testable import AbakusCore

@MainActor
@Suite struct KasseForeignTests {
    static let anna = "0190abcd-0000-7000-8000-000000000001"
    static let ben = "0190abcd-0000-7000-8000-000000000002"
    static let bangkok = "0190abcd-0000-7000-8000-000000000e30"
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
        row(
            "kasse_expenses", Self.bangkok,
            [
                "title": .text("Tuk-Tuk"), "date": .text("2026-11-01"), "paid_by_id": .text(Self.anna),
                "amount_cents": .integer(3148), "original_amount": .integer(120_000),
                "original_currency": .text("THB"), "fx_rate": .text("38.1230"), "fx_source": .text("ecb"),
                "split_mode": .text("equal"),
            ])
        for (person, cents) in [(Self.anna, 1574), (Self.ben, 1574)] {
            row(
                "kasse_expense_shares", EntityID.kasseExpenseShare(expenseId: Self.bangkok, participantId: person),
                [
                    "expense_id": .text(Self.bangkok), "participant_id": .text(person), "weight": .integer(1),
                    "amount_cents": .integer(cents),
                ])
        }
        try database.receive(setup)
        try database.setIdentity(SyncIdentity(participantId: Self.anna, ownsBudget: false))
        store = try BudgetStore.open(database, today: { Self.november2 }, now: { Self.now })
    }

    private func dinner(rate: String? = "38.123") -> KasseExpenseInput {
        var input = KasseExpenseInput(
            id: "0190abcd-0000-7000-8000-000000000e31", title: "Abendessen", date: Self.november2,
            paidById: Self.anna,
            parts: [KasseSplitPart(participantId: Self.anna), KasseSplitPart(participantId: Self.ben)])
        input.originalAmount = 120_000
        input.originalCurrency = "thb"
        input.fxRate = rate
        input.fxSource = "manual"
        return input
    }

    private func fields(_ table: String, _ id: String) throws -> [String: SyncValue] {
        Dictionary(
            uniqueKeysWithValues: try database.outbox().filter { $0.table == table && $0.rowId == id }.map {
                ($0.column, $0.value)
            })
    }

    @Test func aForeignExpenseConvertsItsAmountAsTheServerDoes() throws {
        try store.perform(.saveExpense(dinner()))

        let expense = try #require(store.kasse.expense(dinner().id))
        #expect(expense.amount == decimal("31.48"))
        #expect(expense.shares.map(\.amount) == [decimal("15.74"), decimal("15.74")])
        let written = try fields("kasse_expenses", expense.id)
        #expect(written["amount_cents"] == .integer(3148))
        #expect(written["original_amount"] == .integer(120_000))
        #expect(written["original_currency"] == .text("THB"))
        #expect(written["fx_rate"] == .text("38.123"))
        #expect(written["fx_source"] == .text("manual"))
    }

    @Test func aForeignExpenseWithoutARateOrAmountIsNotSaved() throws {
        #expect(throws: KasseExpenseError.on(.rate, "Bitte einen Wechselkurs für THB angeben.")) {
            try store.perform(.saveExpense(dinner(rate: nil)))
        }
        var nothing = dinner()
        nothing.originalAmount = 0
        #expect(throws: KasseExpenseError.on(.amount, "Bitte den Betrag in THB angeben.")) {
            try store.perform(.saveExpense(nothing))
        }
        var tiny = dinner(rate: "17000")
        tiny.originalAmount = 1
        tiny.originalCurrency = "IDR"
        #expect(
            throws: KasseExpenseError.on(.amount, "Umgerechnet ergibt der Betrag 0 € – bitte Betrag und Kurs prüfen.")
        ) { try store.perform(.saveExpense(tiny)) }
        var unknown = dinner()
        unknown.originalCurrency = "TH"
        #expect(throws: KasseExpenseError.on(.currency, "Ungültige Währung „TH“.")) {
            try store.perform(.saveExpense(unknown))
        }
        #expect(try database.outbox().isEmpty)
    }

    @Test func amountsThatNoLongerAddUpToTheOriginalAreRefusedWhenTheEuroCentsStay() throws {
        var input = dinner(rate: "1.0")
        input.originalAmount = 10_000
        input.originalCurrency = "USD"
        input.splitMode = .amount
        input.parts = [
            KasseSplitPart(participantId: Self.anna, weight: 6000),
            KasseSplitPart(participantId: Self.ben, weight: 4000),
        ]
        try store.perform(.saveExpense(input))

        input.originalAmount = 20_000
        input.fxRate = "2.0"
        let error = #expect(throws: KasseExpenseError.self) { try store.perform(.saveExpense(input)) }
        #expect(error.map { Array($0.messages.keys) } == [.parts])
        #expect(store.kasse.expense(input.id)?.originalAmount == 10_000)
    }

    @Test func aTitleChangeOfAForeignExpenseKeepsItsRateAsStored() throws {
        var input = KasseExpenseInput(try #require(store.kasse.expense(Self.bangkok)))
        input.title = "Tuk-Tuk zum Markt"
        input.fxRate = "38.123"
        try store.perform(.saveExpense(input))

        #expect(try fields("kasse_expenses", Self.bangkok) == ["title": .text("Tuk-Tuk zum Markt")])
        #expect(store.kasse.expense(Self.bangkok)?.fxRate == "38.1230")
    }

    @Test func aManualRateIsSavedWithItsEntryAndDeletedAsATombstone() throws {
        let november1 = date("2026-11-01")
        let id = EntityID.kasseManualRate(currency: "USD", date: november1)
        try store.perform(.putManualRate(currency: " usd", date: november1, rate: 1.085))

        #expect(store.kasse.manualRates == [KasseManualRate(currency: "USD", date: november1, rate: "1.085")])
        #expect(
            try fields("kasse_manual_rates", id) == [
                "currency": .text("USD"), "date": .text("2026-11-01"), "rate": .text("1.085"),
            ])
        #expect(
            store.kasse.activities.map { KasseActivityDetails(json: $0.details).text } == [
                "Manueller Kurs für USD ab 01.11.2026 gespeichert: 1 € = 1,085 USD"
            ])
        #expect(store.kasse.activities.first?.action == "settings_updated")

        try store.perform(.deleteManualRate(currency: "USD", date: november1))
        #expect(store.kasse.manualRates.isEmpty)
        #expect(try database.outbox().last { $0.table == "kasse_manual_rates" }?.column == "deleted_at")
        #expect(
            store.kasse.activities.contains {
                KasseActivityDetails(json: $0.details).text == "Manueller Kurs für USD ab 01.11.2026 gelöscht"
            })

        try store.perform(.putManualRate(currency: "USD", date: november1, rate: 1.09))
        #expect(try BudgetStore.open(database).kasse.manualRates.map(\.rate) == ["1.09"])
        #expect(
            try database.outbox().last { $0.table == "kasse_manual_rates" && $0.column == "deleted_at" }?.value == .null
        )
    }

    @Test func aManualRateIsRefusedAsTheServerRefusesIt() {
        #expect(
            throws: KasseManualRateError(messages: [
                .currency: "Für Euro braucht es keinen Kurs.", .rate: "Der Kurs muss größer als 0 sein.",
            ])
        ) { try store.perform(.putManualRate(currency: "eur", date: Self.november2, rate: nil)) }
        #expect(
            throws: KasseManualRateError(messages: [
                .currency: "Bitte einen dreistelligen Währungscode angeben (z. B. USD).",
                .rate: "Der Kurs muss größer als 0 sein.",
            ])
        ) { try store.perform(.putManualRate(currency: "US", date: Self.november2, rate: 2e9)) }
        #expect(throws: KasseManualRateError(messages: [.rateList: "Diesen manuellen Kurs gibt es nicht (mehr)."])) {
            try store.perform(.deleteManualRate(currency: "USD", date: Self.november2))
        }
    }
}

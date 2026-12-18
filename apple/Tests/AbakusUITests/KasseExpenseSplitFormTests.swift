import AbakusCore
import Foundation
import Testing

@testable import AbakusUI

/// The expense form's split modes, reimbursements, suggested category and history, as `Abakus.Kasse.Expenses.Form`
/// and the web's expense page have them.
@MainActor
@Suite struct KasseExpenseSplitFormTests {
    private static let anna = "0190abcd-0000-7000-8000-000000000001"
    private static let ben = "0190abcd-0000-7000-8000-000000000002"
    private static let today = DateWithoutTime(year: 2026, month: 11, day: 6)
    private static let market = "0190abcd-0000-7000-8000-000000000e20"
    private static let nbsp = "\u{a0}"

    private static let kasse = Kasse(
        participants: [KasseParticipant(id: anna, name: "Anna"), KasseParticipant(id: ben, name: "Ben")],
        categories: [KasseCategory(id: "food", name: "Lebensmittel"), KasseCategory(id: "fun", name: "Freizeit")],
        expenses: [
            KasseExpense(
                id: market, title: "Wochenmarkt", date: today, amount: decimal("30.01"), categoryId: "food",
                paidById: anna,
                shares: [
                    KasseShare(participantId: anna, amount: 15),
                    KasseShare(participantId: ben, amount: decimal("15.01")),
                ])
        ],
        activities: [
            KasseActivity(
                id: "0190abcd-0000-7000-8000-00000000a001", actorId: anna, action: "expense_created", expenseId: market,
                details: #"{"title":"Wochenmarkt","amount_cents":3001}"#,
                insertedAt: Date(timeIntervalSince1970: 1_793_000_000)),
            KasseActivity(
                id: "0190abcd-0000-7000-8000-00000000a002", actorId: ben, action: "expense_updated", expenseId: market,
                details:
                    #"{"title":"Wochenmarkt","amount_cents":3001,"changes":[{"field":"Notiz","old":"","new":"Bio"}]}"#,
                insertedAt: Date(timeIntervalSince1970: 1_793_003_600)),
        ])

    private let store: BudgetStore
    private let model: KasseExpensesViewModel

    init() {
        store = BudgetStore(
            budget: RegisterFixture().budget, kasse: Self.kasse,
            identity: SyncIdentity(participantId: Self.anna, ownsBudget: false), today: { Self.today })
        model = KasseExpensesViewModel(store: store)
    }

    private func newForm(amount: String = "30,01") throws -> KasseExpenseForm {
        model.addExpenseClicked()
        let form = try #require(model.form)
        form.title = "Kino"
        form.amountText = amount
        return form
    }

    private func saved(_ title: String) throws -> KasseExpense {
        try #require(store.kasse.expenses.first { $0.title == title })
    }

    @Test func aSplitByPercentStartsEvenAndShowsItsSum() throws {
        let form = try newForm()
        form.splitMode = .percent

        #expect(form.showsWeights)
        #expect(form.weightUnit == "%")
        #expect(form.people.map(\.weightText) == ["50", "50"])
        #expect(form.splitSum == KasseSplitSum(text: "Summe 100 %.", isError: false))

        form.setWeight("70", of: Self.anna)
        #expect(form.splitSum == KasseSplitSum(text: "Summe 120 % – 20 zu viel %.", isError: true))
        #expect(form.people.allSatisfy { $0.shareText == nil })

        form.setWeight("30", of: Self.ben)
        #expect(form.people.map(\.shareText) == ["21,01\(Self.nbsp)€", "9,00\(Self.nbsp)€"])
        model.formConfirmed()

        let kino = try saved("Kino")
        #expect(kino.splitMode == .percent)
        #expect(kino.shares.map(\.weight) == [7000, 3000])
        #expect(kino.shares.map(\.amount) == [decimal("21.01"), 9])
    }

    @Test func aSplitByAmountsTellsWhatIsMissingOrTooMuch() throws {
        let form = try newForm(amount: "30")
        form.splitMode = .amount
        #expect(form.people.map(\.weightText) == ["15,00", "15,00"])

        form.setWeight("20", of: Self.anna)
        #expect(form.splitSum == KasseSplitSum(text: "5,00\(Self.nbsp)€ zu viel.", isError: true))
        form.setWeight("5", of: Self.ben)
        #expect(form.splitSum == KasseSplitSum(text: "Noch 5,00\(Self.nbsp)€ offen.", isError: true))
        form.setWeight("10", of: Self.ben)
        #expect(form.splitSum == KasseSplitSum(text: "Passt: 30,00\(Self.nbsp)€.", isError: false))
    }

    @Test func aSplitByShares() throws {
        let form = try newForm(amount: "30")
        form.splitMode = .shares
        #expect(form.people.map(\.weightText) == ["1", "1"])
        #expect(form.splitSum == nil)

        form.setWeight("2", of: Self.anna)
        #expect(form.people.map(\.shareText) == ["20,00\(Self.nbsp)€", "10,00\(Self.nbsp)€"])

        form.setWeight("x", of: Self.ben)
        #expect(form.splitSum == KasseSplitSum(text: "Bitte nur gültige Zahlen eingeben.", isError: true))
        model.formConfirmed()
        #expect(form.errors[.parts] == "Ben: Anteile müssen ganze Zahlen sein („x“).")
    }

    @Test func choosingPeopleRefillsPercentages() throws {
        let form = try newForm()
        form.splitMode = .percent
        form.toggle(Self.ben)
        #expect(form.people.map(\.weightText) == ["100", ""])

        form.selectAllClicked()
        #expect(form.people.map(\.weightText) == ["50", "50"])
    }

    @Test func aReimbursementGoesToExactlyOnePerson() throws {
        model.addExpenseClicked()
        let form = try #require(model.form)
        form.amountText = "50"
        form.isReimbursement = true

        #expect(form.title == "Rückzahlung")
        #expect(form.people.map(\.isSelected) == [false, true])
        #expect([form.payerLabel, form.forWhomTitle] == ["Zurückgezahlt von", "An wen?"])
        #expect(!form.showsWeights)
        #expect(form.splitSum == nil)

        form.toggle(Self.anna)
        #expect(form.people.map(\.isSelected) == [true, false])
        model.formConfirmed()
        #expect(form.errors[.parts] == "Bei einer Rückzahlung müssen Zahler und Empfänger verschieden sein.")

        form.toggle(Self.anna)
        model.formConfirmed()
        #expect(
            form.errors[.parts]
                == "Eine Rückzahlung geht an genau eine Person – bitte genau einen Empfänger ankreuzen.")

        form.toggle(Self.ben)
        model.formConfirmed()
        let reimbursement = try saved("Rückzahlung")
        #expect(reimbursement.isReimbursement)
        #expect(reimbursement.shares.map(\.participantId) == [Self.ben])
        #expect(reimbursement.shares.map(\.amount) == [50])
    }

    @Test func aTitleSuggestsTheCategoryOfEarlierExpenses() throws {
        model.addExpenseClicked()
        let form = try #require(model.form)

        form.title = "Wochenmarkt"
        #expect(form.categoryId == "food")
        #expect(form.isCategorySuggested)

        form.title = "Tankstelle"
        #expect(form.categoryId == nil)
        #expect(!form.isCategorySuggested)

        form.categoryId = "fun"
        form.title = "Wochenmarkt"
        #expect(form.categoryId == "fun")
        #expect(!form.isCategorySuggested)
    }

    @Test func aSavedSplitShowsItsSharesAsSaved() throws {
        model.expenseClicked(Self.market)
        let form = try #require(model.form)

        #expect(form.amountText == "30,01")
        #expect(form.people.map(\.shareText) == ["15,00\(Self.nbsp)€", "15,01\(Self.nbsp)€"])
    }

    @Test func theFormShowsTheExpensesHistoryNewestFirst() throws {
        model.expenseClicked(Self.market)

        let history = model.formHistory
        #expect(
            history.map(\.text) == [
                "Ben hat „Wochenmarkt“ geändert.", "Anna hat „Wochenmarkt“ angelegt (30,01\(Self.nbsp)€).",
            ])
        #expect(history.first?.changes == [KasseActivityEntry.Change(field: "Notiz", old: "–", new: "Bio")])
    }

    @Test func anEntryTellsItsTimeAndAnAutomaticOne() throws {
        let entry = KasseActivityEntry(
            KasseActivity(
                id: "a", actorId: nil, action: "settings_updated", expenseId: nil,
                details: #"{"text":"Kategorie „Reise“ angelegt"}"#,
                insertedAt: Date(timeIntervalSince1970: 1_793_000_000)),
            names: [:], timeZone: try #require(TimeZone(identifier: "Europe/Berlin")))

        #expect(entry.text == "Automatisch: Kategorie „Reise“ angelegt")
        #expect(entry.timeText == "26.10.2026, 08:33")
    }

    @Test func changingTheSplitWritesTheMoneyBlockWithTheDeletedShare() throws {
        let database = try BudgetDatabase()
        let messages = Self.kasse.syncedRows.flatMap { table, rows in
            rows.flatMap { id, row in
                row.map {
                    SyncMessage(
                        table: table, rowId: id, column: $0.key, value: $0.value,
                        clock: "2026-11-01T08:00:00.000Z-0000-web")
                }
            }
        }
        let names =
            Self.kasse.participants.map { ("kasse_participants", $0.id, $0.name) }
            + Self.kasse.categories.map { ("kasse_categories", $0.id, $0.name) }
        let named = names.map { table, id, name in
            SyncMessage(
                table: table, rowId: id, column: "name", value: .text(name), clock: "2026-11-01T08:00:00.000Z-0000-web")
        }
        try database.receive(named + messages)
        try database.setIdentity(SyncIdentity(participantId: Self.anna, ownsBudget: false))
        let model = KasseExpensesViewModel(store: try BudgetStore.open(database, today: { Self.today }))

        model.expenseClicked(Self.market)
        let form = try #require(model.form)
        form.splitMode = .percent
        form.toggle(Self.ben)
        model.formConfirmed()

        let sent = try database.outbox()
        #expect(Set(sent.map(\.clock)).count == 1)
        #expect(
            sent.contains { $0.table == "kasse_expenses" && $0.column == "split_mode" && $0.value == .text("percent") })
        let benShare = EntityID.kasseExpenseShare(expenseId: Self.market, participantId: Self.ben)
        #expect(sent.contains { $0.rowId == benShare && $0.column == "deleted_at" && $0.value != .null })
    }
}

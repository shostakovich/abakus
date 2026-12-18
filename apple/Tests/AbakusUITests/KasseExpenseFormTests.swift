import AbakusCore
import Foundation
import Testing

@testable import AbakusUI

@MainActor
@Suite struct KasseExpenseFormTests {
    private static let anna = "0190abcd-0000-7000-8000-000000000001"
    private static let ben = "0190abcd-0000-7000-8000-000000000002"
    private static let cleo = "0190abcd-0000-7000-8000-000000000003"
    private static let today = DateWithoutTime(year: 2026, month: 11, day: 6)

    private static let kasse = Kasse(
        participants: [
            KasseParticipant(id: anna, name: "Anna"), KasseParticipant(id: ben, name: "Ben"),
            KasseParticipant(id: cleo, name: "Cleo", archivedAt: .distantPast),
        ],
        categories: [KasseCategory(id: "food", name: "Lebensmittel")],
        expenses: [
            KasseExpense(
                id: "0190abcd-0000-7000-8000-000000000e10", title: "Hotel", date: today, amount: 200,
                paidById: anna,
                shares: [KasseShare(participantId: anna, amount: 100), KasseShare(participantId: ben, amount: 100)]),
            KasseExpense(
                id: "0190abcd-0000-7000-8000-000000000e11", title: "Ferienhaus", date: today, amount: 200,
                notes: "Drei Nächte", paidById: ben, splitMode: .percent,
                shares: [
                    KasseShare(participantId: anna, amount: 140, weight: 7000),
                    KasseShare(participantId: ben, amount: 60, weight: 3000),
                ]),
            KasseExpense(
                id: "0190abcd-0000-7000-8000-000000000e12", title: "Tempel", date: today, amount: 32,
                notes: "Eintritt", paidById: ben, originalAmount: 120_000, originalCurrency: "THB", fxRate: "37.5",
                fxSource: "ecb",
                shares: [KasseShare(participantId: anna, amount: 16), KasseShare(participantId: ben, amount: 16)]),
        ])

    private let dialogs = DialogStack()
    private let store: BudgetStore
    private let model: KasseExpensesViewModel

    init() {
        store = BudgetStore(
            budget: RegisterFixture().budget, kasse: Self.kasse,
            identity: SyncIdentity(participantId: Self.anna, ownsBudget: false), today: { Self.today })
        model = KasseExpensesViewModel(store: store, dialogs: dialogs)
    }

    @Test func plusOpensANewExpensePaidByTheReaderForEveryActivePerson() throws {
        model.addExpenseClicked()

        let form = try #require(model.form)
        #expect(form.sheetTitle == "Ausgabe hinzufügen")
        #expect(form.confirmTitle == "Anlegen")
        #expect(form.date == Self.today)
        #expect(form.paidById == Self.anna)
        #expect(form.people.map(\.name) == ["Anna", "Ben"])
        #expect(form.people.allSatisfy { $0.isSelected })
        #expect(form.payerChoices.map(\.name) == ["Anna", "Ben"])
    }

    @Test func savingAddsTheExpenseAndChangesTheBalanceAtOnce() throws {
        model.addExpenseClicked()
        let form = try #require(model.form)
        form.title = "Wochenmarkt"
        form.amountText = "30,01"
        form.categoryId = "food"

        #expect(form.people.compactMap(\.shareText).sorted() == ["15,00\u{a0}€", "15,01\u{a0}€"])
        model.formConfirmed()

        #expect(model.form == nil)
        let market = try #require(store.kasse.expenses.first { $0.title == "Wochenmarkt" })
        #expect(market.amount == decimal("30.01"))
        #expect(market.categoryId == "food")
        #expect(market.shares.map(\.participantId) == [Self.anna, Self.ben])
        #expect(store.kasse.activities.first?.action == "expense_created")
        #expect(store.kasse.activities.first?.actorId == Self.anna)
        #expect([-41, decimal("-40.99")].contains(store.kasse.balance(of: Self.anna)))
    }

    @Test func aFormHasChangesOnceSomethingIsEnteredSoASwipeKeepsIt() throws {
        model.addExpenseClicked()
        let new = try #require(model.form)
        #expect(!new.hasChanges)
        new.amountText = "12"
        #expect(new.hasChanges)
        model.formCancelled()

        model.expenseClicked(Self.hotel)
        let saved = try #require(model.form)
        #expect(!saved.hasChanges)
        saved.toggle(Self.ben)
        #expect(saved.hasChanges)
        saved.toggle(Self.ben)
        #expect(!saved.hasChanges)
    }

    @Test func aDateItsRuleHasAnExpenseOnAlreadyStandsAtTheDateAndKeepsTheForm() throws {
        let kasse = Kasse(
            participants: Self.kasse.participants,
            expenses: [
                KasseExpense(
                    id: "0190abcd-0000-7000-8000-000000000e20", title: "Miete", date: Self.today, amount: 600,
                    paidById: Self.anna, recurringExpenseId: "rule",
                    shares: [KasseShare(participantId: Self.anna, amount: 600)]),
                KasseExpense(
                    id: "0190abcd-0000-7000-8000-000000000e21", title: "Miete",
                    date: DateWithoutTime(year: 2026, month: 12, day: 6), amount: 600, paidById: Self.anna,
                    recurringExpenseId: "rule", shares: [KasseShare(participantId: Self.anna, amount: 600)]),
            ])
        let model = KasseExpensesViewModel(
            store: BudgetStore(
                budget: RegisterFixture().budget, kasse: kasse,
                identity: SyncIdentity(participantId: Self.anna, ownsBudget: false), today: { Self.today }))
        model.expenseClicked("0190abcd-0000-7000-8000-000000000e21")
        let form = try #require(model.form)
        form.title = "Kaltmiete"
        form.date = Self.today
        model.formConfirmed()

        #expect(model.form === form)
        #expect(form.errors == [.date: "Für diesen Termin gibt es schon eine Ausgabe dieser Wiederholung."])
        form.date = DateWithoutTime(year: 2026, month: 12, day: 7)
        #expect(form.errors.isEmpty)
    }

    @Test func errorsStandAtTheirFieldsAndGoWhenTheFieldChanges() throws {
        model.addExpenseClicked()
        let form = try #require(model.form)
        model.formConfirmed()
        #expect(form.errors == [.amount: "Bitte einen Betrag eingeben."])

        form.amountText = "12"
        form.selectAllClicked()
        model.formConfirmed()
        #expect(form.errors == [.parts: "Bitte mindestens eine Person ankreuzen, für die bezahlt wurde."])

        form.selectAllClicked()
        model.formConfirmed()
        #expect(form.errors == [.title: "Bitte einen Titel angeben."])
        form.title = "Kino"
        #expect(form.errors[.title] == nil)
        #expect(model.form != nil)
    }

    @Test func anExpenseOpensForChangingAndKeepsItsShares() throws {
        model.expenseClicked("0190abcd-0000-7000-8000-000000000e10")
        let form = try #require(model.form)
        #expect(form.sheetTitle == "Ausgabe bearbeiten")
        #expect(form.confirmTitle == "Speichern")
        #expect(form.amountText == "200,00")
        #expect(!form.isForeign)

        form.title = "Hotel am See"
        model.formConfirmed()

        let hotel = try #require(store.kasse.expense("0190abcd-0000-7000-8000-000000000e10"))
        #expect(hotel.title == "Hotel am See")
        #expect(hotel.shares.map(\.amount) == [100, 100])
        #expect(store.kasse.activities.first?.action == "expense_updated")
    }

    @Test func aForeignExpenseOpensInItsCurrencyAndANoteChangeKeepsItsMoney() throws {
        model.expenseClicked("0190abcd-0000-7000-8000-000000000e12")
        let form = try #require(model.form)
        #expect(form.currency == "")
        #expect(form.currencyOther == "THB")
        #expect(form.amountText == "1.200,00")
        #expect(form.rateText == "37,5")
        #expect(form.rateHint == "EZB-Kurs.")
        #expect(!form.showsLoadRate)
        #expect(form.euroAmountText == "32,00\u{a0}€")

        form.notes = "Eintritt und Führung"
        model.formConfirmed()

        let temple = try #require(store.kasse.expense("0190abcd-0000-7000-8000-000000000e12"))
        #expect(temple.notes == "Eintritt und Führung")
        #expect(temple.amount == 32)
        #expect(temple.originalAmount == 120_000)
        #expect(temple.fxRate == "37.5")
        #expect(temple.fxSource == "ecb")
    }

    @Test func aForeignExpenseWithoutARateOnTheDeviceAsksForOneByHandAndSavesNothing() throws {
        model.addExpenseClicked()
        let form = try #require(model.form)
        form.title = "Garküche"
        form.currency = ""
        form.currencyOther = "thb"
        form.amountText = "1.200"
        #expect(form.rateText == "")
        #expect(form.rateHint == "Kein Kurs verfügbar. Kurs bitte von Hand eintragen.")
        #expect(form.euroAmountText == "–")

        model.formConfirmed()
        #expect(model.form === form)
        #expect(
            form.errors == [
                .rate: "Für THB ist am 06.11.2026 kein Wechselkurs verfügbar. Kurs bitte von Hand eintragen."
            ])
        #expect(!store.kasse.expenses.contains { $0.title == "Garküche" })

        form.rateText = "37,5"
        #expect(form.errors.isEmpty)
        #expect(form.rateHint == "Von Hand eingetragener Kurs.")
        #expect(form.euroAmountText == "32,00\u{a0}€")
        model.formConfirmed()

        #expect(model.form == nil)
        let meal = try #require(store.kasse.expenses.first { $0.title == "Garküche" })
        #expect(meal.amount == 32)
        #expect(meal.originalAmount == 120_000)
        #expect(meal.originalCurrency == "THB")
        #expect(meal.fxRate == "37.5")
        #expect(meal.fxSource == "manual")
    }

    @Test func aCurrencyTakesTheRateTheDeviceHoldsForTheExpensesDay() throws {
        let store = BudgetStore(
            budget: RegisterFixture().budget, kasse: Self.kasse,
            ecbRates: KasseECBRates(["USD": ["2026-11-05": "1.16"]]),
            identity: SyncIdentity(participantId: Self.anna, ownsBudget: false), today: { Self.today })
        let model = KasseExpensesViewModel(store: store)
        model.addExpenseClicked()
        let form = try #require(model.form)
        form.title = "Diner"
        form.currency = "USD"
        form.amountText = "11,60"
        #expect(form.rateText == "1,16")
        #expect(form.rateHint == "EZB-Kurs vom 05.11.2026.")
        #expect(form.unit == "USD")
        #expect(form.euroAmountText == "10,00\u{a0}€")

        form.date = DateWithoutTime(year: 2026, month: 10, day: 20)
        #expect(form.rateText == "")
        form.date = Self.today
        #expect(form.rateText == "1,16")

        form.rateText = "1,2"
        #expect(form.showsLoadRate)
        form.loadRateClicked()
        #expect(form.rateText == "1,16")
        #expect(!form.showsLoadRate)

        form.splitMode = .amount
        #expect(form.weightUnit == "USD")
        #expect(form.people.map(\.weightText) == ["5,80", "5,80"])
        #expect(form.splitSum?.text == "Passt: 11,60\u{a0}USD.")
        model.formConfirmed()

        let diner = try #require(store.kasse.expenses.first { $0.title == "Diner" })
        #expect(diner.amount == 10)
        #expect(diner.fxRate == "1.16")
        #expect(diner.fxSource == "ecb")
        #expect(diner.shares.map(\.weight) == [580, 580])
        #expect(diner.shares.map(\.amount) == [5, 5])
    }

    @Test func deletingAsksOnceAndTakesTheExpenseOutOfTheList() throws {
        model.expenseClicked("0190abcd-0000-7000-8000-000000000e10")
        model.deleteClicked()
        let question = try #require(dialogs.presented.last)
        #expect(question.dialog.instruction == "Diese Ausgabe wirklich löschen?")

        question.answer(KasseDeleteChoice.delete)

        #expect(model.form == nil)
        #expect(store.kasse.expense("0190abcd-0000-7000-8000-000000000e10") == nil)
        #expect(store.kasse.activities.first?.action == "expense_deleted")
    }

    @Test func cancellingTheQuestionKeepsTheExpense() throws {
        model.expenseClicked("0190abcd-0000-7000-8000-000000000e10")
        model.deleteClicked()
        try #require(dialogs.presented.last).answer(KasseDeleteChoice.cancel)

        #expect(model.form != nil)
        #expect(store.kasse.expense("0190abcd-0000-7000-8000-000000000e10") != nil)
    }

    private static let hotel = "0190abcd-0000-7000-8000-000000000e10"

    /// Hotel, 200 € paid by Anna for Anna and Ben, as the device holds it, the device signed in as Anna.
    private func hotelDatabase() throws -> BudgetDatabase {
        let database = try BudgetDatabase()
        let hotel = Self.hotel
        var rows: [(String, String, [String: SyncValue])] = [
            ("kasse_participants", Self.anna, ["name": .text("Anna")]),
            ("kasse_participants", Self.ben, ["name": .text("Ben")]),
            (
                "kasse_expenses", hotel,
                [
                    "title": .text("Hotel"), "date": .text("2026-11-06"), "paid_by_id": .text(Self.anna),
                    "amount_cents": .integer(20000), "original_amount": .integer(20000), "fx_rate": .text("1.0"),
                ]
            ),
        ]
        for person in [Self.anna, Self.ben] {
            rows.append(
                (
                    "kasse_expense_shares", EntityID.kasseExpenseShare(expenseId: hotel, participantId: person),
                    [
                        "expense_id": .text(hotel), "participant_id": .text(person), "weight": .integer(1),
                        "amount_cents": .integer(10000),
                    ]
                ))
        }
        try database.receive(
            rows.flatMap { table, id, fields in
                fields.map {
                    SyncMessage(
                        table: table, rowId: id, column: $0.key, value: $0.value,
                        clock: "2026-11-01T08:00:00.000Z-0000-web")
                }
            })
        try database.setIdentity(SyncIdentity(participantId: Self.anna, ownsBudget: false))
        return database
    }

    @Test func savingTheFormWritesTheMoneyBlockWithOneClock() throws {
        let database = try hotelDatabase()
        let model = KasseExpensesViewModel(store: try BudgetStore.open(database, today: { Self.today }))

        model.expenseClicked(Self.hotel)
        try #require(model.form).amountText = "240,00"
        model.formConfirmed()

        let sent = try database.outbox()
        #expect(Set(sent.map(\.clock)).count == 1)
        #expect(
            Set(sent.filter { $0.table == "kasse_expenses" }.map(\.column)) == [
                "paid_by_id", "reimbursement", "amount_cents", "original_amount", "original_currency", "fx_rate",
                "fx_source", "split_mode",
            ])
        #expect(
            sent.filter { $0.table == "kasse_expense_shares" && $0.column == "amount_cents" }.map(\.value) == [
                .integer(12000), .integer(12000),
            ])
        #expect(sent.contains { $0.table == "kasse_activities" && $0.column == "action" })
    }

    @Test func aSaveKeepsWhatASyncChangedWhileTheFormWasOpen() throws {
        let database = try hotelDatabase()
        let store = try BudgetStore.open(database, today: { Self.today })
        let model = KasseExpensesViewModel(store: store)
        model.expenseClicked(Self.hotel)

        let later = "2026-11-06T09:00:00.000Z-0000-web"
        try store.receive(
            [
                SyncMessage(
                    table: "kasse_expenses", rowId: Self.hotel, column: "amount_cents", value: .integer(30000),
                    clock: later),
                SyncMessage(
                    table: "kasse_expenses", rowId: Self.hotel, column: "original_amount", value: .integer(30000),
                    clock: later),
                SyncMessage(
                    table: "kasse_expenses", rowId: Self.hotel, column: "notes", value: .text("Mit Frühstück"),
                    clock: later),
            ]
                + [Self.anna, Self.ben].map {
                    SyncMessage(
                        table: "kasse_expense_shares",
                        rowId: EntityID.kasseExpenseShare(expenseId: Self.hotel, participantId: $0),
                        column: "amount_cents",
                        value: .integer(15000), clock: later)
                })
        try #require(model.form).title = "Hotel am See"
        model.formConfirmed()

        let hotel = try #require(store.kasse.expense(Self.hotel))
        #expect([hotel.title, hotel.notes] == ["Hotel am See", "Mit Frühstück"])
        #expect(hotel.amount == 300)
        #expect(
            Set(try database.outbox().map { "\($0.table).\($0.column)" }).subtracting(
                [
                    "kasse_activities.actor_id", "kasse_activities.action", "kasse_activities.expense_id",
                    "kasse_activities.details", "kasse_activities.inserted_at",
                ]) == ["kasse_expenses.title"])
    }

    @Test func makingRecurringKeepsWhatASyncChangedWhileTheQuestionWasOpen() throws {
        let database = try hotelDatabase()
        let store = try BudgetStore.open(database, today: { Self.today })
        let dialogs = DialogStack()
        let model = KasseExpensesViewModel(store: store, dialogs: dialogs)
        model.expenseClicked(Self.hotel)
        try #require(model.form).title = "Hotel am See"
        model.makeRecurringClicked()

        try store.receive([
            SyncMessage(
                table: "kasse_expenses", rowId: Self.hotel, column: "notes", value: .text("Mit Frühstück"),
                clock: "2026-11-06T09:00:00.000Z-0000-web")
        ])
        try #require(dialogs.presented.last).answer(KasseRecurringChoice.frequency(.monthly))

        let hotel = try #require(store.kasse.expense(Self.hotel))
        #expect([hotel.title, hotel.notes] == ["Hotel am See", "Mit Frühstück"])
        #expect(hotel.isRecurring)
        #expect(!(try database.outbox().contains { $0.table == "kasse_expenses" && $0.column == "notes" }))
    }

    @Test func nothingIsWrittenOnceTheDeviceNoLongerEntersExpenses() throws {
        model.expenseClicked(Self.hotel)
        model.deleteClicked()
        let question = try #require(dialogs.presented.last)
        try store.identify(SyncIdentity(participantId: nil, ownsBudget: true))

        question.answer(KasseDeleteChoice.delete)
        try #require(model.form).title = "Hotel am See"
        model.formConfirmed()
        model.deleteClicked()
        model.makeRecurringClicked()

        #expect(store.kasse.expense(Self.hotel)?.title == "Hotel")
        #expect(store.kasse.activities.isEmpty)
        #expect(dialogs.presented.isEmpty)
    }

    @Test func onlyAParticipantEntersExpenses() {
        let owner = KasseExpensesViewModel(
            store: BudgetStore(
                budget: RegisterFixture().budget, kasse: Self.kasse,
                identity: SyncIdentity(participantId: nil, ownsBudget: true), today: { Self.today }))
        #expect(!owner.canAddExpense)
        owner.addExpenseClicked()
        #expect(owner.form == nil)
    }
}

import AbakusCore
import Foundation
import Testing

@testable import AbakusUI

@MainActor
@Suite struct KasseRecurringPagesTests {
    private static let anna = "0190abcd-0000-7000-8000-000000000001"
    private static let ben = "0190abcd-0000-7000-8000-000000000002"
    private static let hotel = "0190abcd-0000-7000-8000-000000000e10"
    private static let rent = "0190abcd-0000-7000-8000-000000000e11"
    private static let temple = "0190abcd-0000-7000-8000-000000000e12"
    private static let today = DateWithoutTime(year: 2026, month: 11, day: 6)

    private static let expenses = [
        KasseExpense(
            id: hotel, title: "Hotel", date: DateWithoutTime(year: 2026, month: 9, day: 6), amount: 200,
            categoryId: "trip", paidById: anna,
            shares: [KasseShare(participantId: anna, amount: 100), KasseShare(participantId: ben, amount: 100)]),
        KasseExpense(
            id: rent, title: "Miete", date: DateWithoutTime(year: 2026, month: 10, day: 1), amount: 600,
            categoryId: "home", paidById: ben, recurringExpenseId: "rent-rule", isRecurring: true,
            shares: [KasseShare(participantId: anna, amount: 300), KasseShare(participantId: ben, amount: 300)]),
        KasseExpense(
            id: temple, title: "Tempel", date: DateWithoutTime(year: 2026, month: 10, day: 6), amount: 32,
            paidById: ben, originalAmount: 120_000, originalCurrency: "THB", fxRate: "37.5", fxSource: "ecb",
            recurringExpenseId: "temple-rule", isRecurring: true,
            shares: [KasseShare(participantId: anna, amount: 16), KasseShare(participantId: ben, amount: 16)]),
    ]

    private static let kasse = Kasse(
        participants: [KasseParticipant(id: anna, name: "Anna"), KasseParticipant(id: ben, name: "Ben")],
        categories: [
            KasseCategory(id: "trip", name: "Reise", position: 10),
            KasseCategory(id: "home", name: "Miete", position: 20),
        ],
        expenses: expenses,
        recurringExpenses: [
            KasseRecurringExpense(
                id: "temple-rule", template: KasseRecurringTemplate(expenses[2]), frequency: .yearly,
                startDate: DateWithoutTime(year: 2026, month: 10, day: 6),
                nextDate: DateWithoutTime(year: 2027, month: 10, day: 6), isActive: false),
            KasseRecurringExpense(
                id: "rent-rule", template: KasseRecurringTemplate(expenses[1]), frequency: .monthly,
                startDate: DateWithoutTime(year: 2026, month: 10, day: 1),
                nextDate: DateWithoutTime(year: 2026, month: 12, day: 1)),
        ])

    private let dialogs = DialogStack()
    private let store = BudgetStore(
        budget: RegisterFixture().budget, kasse: kasse,
        identity: SyncIdentity(participantId: anna, ownsBudget: false), today: { today })

    @Test func theRulesShowHowOftenWhoPaysAndTheNextDateTheActiveOnesFirst() {
        let model = KasseRecurringViewModel(store: store)

        #expect(
            model.rows == [
                KasseRecurringRow(
                    id: "rent-rule", title: "Miete", symbol: "key", frequencyText: "Monatlich seit 01.10.2026",
                    payerText: "Zahlt Ben", nextText: "Nächster Termin 01.12.2026", isActive: true,
                    amountText: "600,00\u{a0}€"),
                KasseRecurringRow(
                    id: "temple-rule", title: "Tempel", symbol: "tag", frequencyText: "Jährlich seit 06.10.2026",
                    payerText: "Zahlt Ben", nextText: nil, isActive: false, amountText: "1.200,00\u{a0}THB"),
            ])
        #expect(model.rows[1].accessibilityLabel.hasSuffix("Zahlt Ben, pausiert"))
        #expect(model.canChange)
    }

    @Test func aRuleIsPausedResumedRefreshedAndDeletedAfterItsQuestion() throws {
        let model = KasseRecurringViewModel(store: store)

        model.pauseClicked(model.rows[0])
        #expect(model.notice == KasseSettingsNotice(text: "Pausiert.", isError: false))
        #expect(model.rows.map(\.isActive) == [false, false])

        model.resumeClicked(try #require(model.rows.first { $0.id == "temple-rule" }))
        #expect(store.kasse.recurringExpense("temple-rule")?.nextDate == DateWithoutTime(year: 2027, month: 10, day: 6))
        #expect(model.notice?.text == "Fortgesetzt. Fällige Termine erscheinen nach der nächsten Synchronisierung.")

        model.refreshClicked(model.rows[0])
        #expect(model.notice?.text == "Vorlage aus der letzten Ausgabe übernommen.")

        model.deleteClicked(model.rows[0])
        #expect(model.deleteQuestion == "Wiederholung von „Tempel“ löschen?")
        model.cancelDeletion()
        #expect(model.rows.count == 2)

        model.deleteClicked(model.rows[0])
        model.confirmDeletion()
        #expect(model.rows.map(\.id) == ["rent-rule"])
        #expect(model.notice?.text == "Wiederholung gelöscht. Bereits angelegte Ausgaben bleiben erhalten.")
        #expect(store.kasse.expense(Self.temple)?.isRecurring == false)
    }

    @Test func anExpenseIsSetUpAsShownInTheFormAfterChoosingHowOften() throws {
        let model = KasseExpensesViewModel(store: store, dialogs: dialogs)
        model.expenseClicked(Self.hotel)
        #expect(!model.isFormRecurring)
        try #require(model.form).title = "Ferienwohnung"

        model.makeRecurringClicked()
        let question = try #require(dialogs.presented.last)
        #expect(question.dialog.instruction == "„Ferienwohnung“ als wiederkehrend einrichten")
        #expect(question.dialog.commandLinks.map(\.title) == ["Wöchentlich", "Monatlich", "Jährlich"])
        #expect(
            question.dialog.commandLinks.map(\.detail) == [
                "Nächster Termin 13.09.2026; 8 verpasste Termine werden mit der nächsten Synchronisierung eingetragen",
                "Nächster Termin 06.10.2026; 2 verpasste Termine werden mit der nächsten Synchronisierung eingetragen",
                "Nächster Termin 06.09.2027",
            ])
        #expect(question.dialog.defaultChoice == AnyDialogChoice(KasseRecurringChoice.frequency(.monthly)))
        #expect(store.kasse.expense(Self.hotel)?.title == "Hotel")

        question.answer(KasseRecurringChoice.frequency(.monthly))

        #expect(model.form == nil)
        let hotel = try #require(store.kasse.expense(Self.hotel))
        #expect(hotel.title == "Ferienwohnung")
        #expect(hotel.isRecurring)
        let rule = try #require(hotel.recurringExpenseId.flatMap(store.kasse.recurringExpense))
        #expect((rule.template.title, rule.frequency, rule.nextDate) == ("Ferienwohnung", .monthly, date(10, 6)))
        #expect(store.kasse.activities.map(\.action).prefix(2).sorted() == ["expense_updated", "recurring_created"])
    }

    @Test func cancellingHowOftenKeepsTheFormAndWritesNothing() throws {
        let model = KasseExpensesViewModel(store: store, dialogs: dialogs)
        model.expenseClicked(Self.hotel)
        try #require(model.form).title = "Ferienwohnung"

        model.makeRecurringClicked()
        try #require(dialogs.presented.last).answer(KasseRecurringChoice.cancel)

        #expect(model.form?.title == "Ferienwohnung")
        #expect(store.kasse == Self.kasse)
    }

    @Test func aFormThatDoesNotSaveShowsItsErrorsInsteadOfAsking() throws {
        let model = KasseExpensesViewModel(store: store, dialogs: dialogs)
        model.expenseClicked(Self.hotel)
        try #require(model.form).title = " "

        model.makeRecurringClicked()

        #expect(dialogs.presented.isEmpty)
        #expect(model.form?.errors[.title] == "Bitte einen Titel angeben.")
    }

    @Test func aRecurringExpenseOffersNoSecondRule() throws {
        let model = KasseExpensesViewModel(store: store, dialogs: dialogs)
        model.expenseClicked(Self.rent)
        #expect(model.isFormRecurring)

        model.makeRecurringClicked()
        #expect(dialogs.presented.isEmpty)
    }

    @Test func theNoteTellsWhatTheServerEntersAndSkipsAfterTheNextSync() {
        func note(_ missed: Int, _ existing: Int) -> String {
            KasseExpensesViewModel.note(
                KasseRecurringPreview(frequency: .weekly, nextDate: Self.today, missed: missed, existing: existing))
        }
        #expect(note(0, 0) == "")
        #expect(note(1, 0) == "1 verpasster Termin wird mit der nächsten Synchronisierung eingetragen")
        #expect(
            note(3, 1)
                == "2 verpasste Termine werden mit der nächsten Synchronisierung eingetragen; "
                + "1 bereits als Ausgabe vorhandener Termin wird übersprungen")
        #expect(note(2, 2) == "2 bereits als Ausgabe vorhandene Termine werden übersprungen")
        #expect(
            note(401, 0)
                == "401 verpasste Termine werden mit der nächsten Synchronisierung eingetragen – die ersten 400 Termine "
                + "sofort, der Rest in den Stunden danach")
        #expect(
            note(1001, 5)
                == "mehr als 1000 verpasste Termine werden mit der nächsten Synchronisierung eingetragen – die ersten "
                + "400 Termine sofort, der Rest in den Stunden danach; mindestens 5 bereits als Ausgabe vorhandene "
                + "Termine werden übersprungen")
    }

    private func date(_ month: Int, _ day: Int) -> DateWithoutTime {
        DateWithoutTime(year: 2026, month: month, day: day)
    }
}

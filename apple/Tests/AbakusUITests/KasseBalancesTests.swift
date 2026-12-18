import AbakusCore
import Foundation
import Testing

@testable import AbakusUI

/// Salden and Aktivität as on the web: each person's balance, the suggested reimbursements, "Als erstattet
/// markieren" with the filled reimbursement, and the activity log under its period headings.
@MainActor
@Suite struct KasseBalancesTests {
    private static let anna = "0190abcd-0000-7000-8000-000000000001"
    private static let ben = "0190abcd-0000-7000-8000-000000000002"
    private static let cleo = "0190abcd-0000-7000-8000-000000000003"
    private static let dora = "0190abcd-0000-7000-8000-000000000004"
    /// A Friday.
    private static let today = DateWithoutTime(year: 2026, month: 11, day: 6)
    private static let nbsp = "\u{a0}"
    private static let minus = "\u{2212}"
    private static let berlin = TimeZone(identifier: "Europe/Berlin")!

    /// 6 November 2026, 14:00 in Berlin.
    private static let now = Date(timeIntervalSince1970: 1_793_970_000)

    private static func moment(daysBefore days: Double) -> Date {
        now.addingTimeInterval(-days * 86_400)
    }

    private static let kasse = Kasse(
        participants: [
            KasseParticipant(id: anna, name: "Anna"), KasseParticipant(id: ben, name: "Ben"),
            KasseParticipant(id: cleo, name: "Cleo"),
            KasseParticipant(id: dora, name: "Dora", archivedAt: .distantPast),
        ],
        expenses: [
            KasseExpense(
                id: "e1", title: "Hotel", date: today, amount: 90, paidById: anna,
                shares: [
                    KasseShare(participantId: anna, amount: 30), KasseShare(participantId: ben, amount: 30),
                    KasseShare(participantId: cleo, amount: 30),
                ]),
            KasseExpense(
                id: "e2", title: "Kino", date: today, amount: 10, paidById: dora,
                shares: [KasseShare(participantId: dora, amount: 5), KasseShare(participantId: ben, amount: 5)]),
        ],
        activities: [
            KasseActivity(
                id: "0190abcd-0000-7000-8000-00000000a001", actorId: dora, action: "expense_created", expenseId: "gone",
                details: #"{"title":"Altes","amount_cents":500}"#, insertedAt: moment(daysBefore: 40)),
            KasseActivity(
                id: "0190abcd-0000-7000-8000-00000000a002", actorId: anna, action: "expense_created", expenseId: "e1",
                details: #"{"title":"Hotel","amount_cents":9000}"#, insertedAt: moment(daysBefore: 1)),
            KasseActivity(
                id: "0190abcd-0000-7000-8000-00000000a003", actorId: nil, action: "settings_updated",
                expenseId: nil, details: #"{"text":"Kategorie „Reise“ angelegt"}"#, insertedAt: moment(daysBefore: 0)),
        ])

    private let store: BudgetStore
    private let expenses: KasseExpensesViewModel
    private let balances: KasseBalancesViewModel
    private let activity: KasseActivityViewModel

    init() {
        store = BudgetStore(
            budget: RegisterFixture().budget, kasse: Self.kasse,
            identity: SyncIdentity(participantId: Self.ben, ownsBudget: false), today: { Self.today },
            now: { Self.now })
        expenses = KasseExpensesViewModel(store: store)
        balances = KasseBalancesViewModel(store: store, expenses: expenses)
        activity = KasseActivityViewModel(store: store, expenses: expenses, timeZone: Self.berlin)
    }

    @Test func eachPersonsBalanceStandsAsOnTheWebWithTheArchivedOnlyWhileTheyAreOwed() {
        let rows = balances.rows
        #expect(rows.map(\.name) == ["Anna", "Ben", "Cleo", "Dora (archiviert)"])
        #expect(
            rows.map(\.amountText) == [
                "+60,00\(Self.nbsp)€", "\(Self.minus)35,00\(Self.nbsp)€", "\(Self.minus)30,00\(Self.nbsp)€",
                "+5,00\(Self.nbsp)€",
            ])
        #expect(rows.map(\.tone) == [.positive, .negative, .negative, .positive])
        #expect(rows.map(\.width) == [100, 58, 50, 8])
        #expect(rows.map(\.isReader) == [false, true, false, false])
        #expect(rows[0].accessibilityLabel == "Anna: +60,00\(Self.nbsp)€")

        let settled = KasseBalancesViewModel(
            store: BudgetStore(
                budget: RegisterFixture().budget,
                kasse: Kasse(participants: Self.kasse.participants),
                identity: SyncIdentity(participantId: Self.ben, ownsBudget: false), today: { Self.today }),
            expenses: expenses)
        #expect(settled.rows.map(\.name) == ["Anna", "Ben", "Cleo"])
        #expect(settled.rows.map(\.width) == [0, 0, 0])
        #expect(settled.reimbursements.isEmpty)
    }

    @Test func theSuggestedReimbursementsSettleEverything() {
        #expect(
            balances.reimbursements.map(\.title) == ["Ben schuldet Anna", "Cleo schuldet Anna", "Cleo schuldet Dora"])
        #expect(
            balances.reimbursements.map(\.amountText) == [
                "35,00\(Self.nbsp)€", "25,00\(Self.nbsp)€", "5,00\(Self.nbsp)€",
            ])
        #expect(balances.canSettle)
    }

    @Test func markingAReimbursementAsPaidOpensItFilledAndSettlesUp() throws {
        let reimbursement = try #require(balances.reimbursements.first)
        balances.settleClicked(reimbursement)

        let form = try #require(expenses.form)
        #expect(form.isNew)
        #expect(form.isReimbursement)
        #expect(form.title == "Rückzahlung")
        #expect(form.date == Self.today)
        #expect(form.paidById == Self.ben)
        #expect(form.amountText == "35,00")
        #expect(form.people.filter(\.isSelected).map(\.id) == [Self.anna])
        #expect(form.people.map(\.name) == ["Anna", "Ben", "Cleo"])

        expenses.formConfirmed()
        #expect(expenses.form == nil)
        #expect(balances.rows.first { $0.name == "Ben" }?.amountText == "0,00\(Self.nbsp)€")
        #expect(balances.reimbursements.map(\.title) == ["Cleo schuldet Anna", "Cleo schuldet Dora"])

        let newest = try #require(activity.sections.first)
        #expect(newest.title == "Heute")
        #expect(newest.entries.first?.text == "Ben hat „Rückzahlung“ angelegt (35,00\(Self.nbsp)€).")
    }

    @Test func anArchivedPersonKeepsTheirPlaceInTheFilledReimbursement() throws {
        let reimbursement = try #require(balances.reimbursements.last)
        balances.settleClicked(reimbursement)

        let form = try #require(expenses.form)
        #expect(form.people.map(\.name) == ["Anna", "Ben", "Cleo", "Dora (archiviert)"])
        #expect(form.paidById == Self.cleo)
        #expect(form.people.filter(\.isSelected).map(\.id) == [Self.dora])
        #expect(form.amountText == "5,00")

        expenses.formConfirmed()
        #expect(expenses.form == nil)
        #expect(!balances.rows.map(\.name).contains("Dora (archiviert)"))
        #expect(balances.reimbursements.map(\.title) == ["Ben schuldet Anna", "Cleo schuldet Anna"])
    }

    @Test func aLargeReimbursementSavesItsAmountInFull() throws {
        let ben = SyncIdentity(participantId: Self.ben, ownsBudget: false)
        let store = BudgetStore(
            budget: RegisterFixture().budget,
            kasse: Kasse(
                participants: Self.kasse.participants,
                expenses: [
                    KasseExpense(
                        id: "e1", title: "Auto", date: Self.today, amount: decimal("2469.12"), paidById: Self.anna,
                        shares: [
                            KasseShare(participantId: Self.anna, amount: decimal("1234.56")),
                            KasseShare(participantId: Self.ben, amount: decimal("1234.56")),
                        ])
                ]),
            identity: ben, today: { Self.today })
        let expenses = KasseExpensesViewModel(store: store)
        let balances = KasseBalancesViewModel(store: store, expenses: expenses)
        balances.settleClicked(try #require(balances.reimbursements.first))

        #expect(expenses.form?.amountText == "1.234,56")
        expenses.formConfirmed()
        let saved = try #require(store.kasse.expenses.first { $0.isReimbursement })
        #expect(SyncFormat.cents(saved.amount) == 123_456)
        #expect(balances.reimbursements.isEmpty)
    }

    @Test func onlyAParticipantMarksAReimbursementAsPaid() {
        let owner = BudgetStore(
            budget: RegisterFixture().budget, kasse: Self.kasse,
            identity: SyncIdentity(participantId: nil, ownsBudget: true), today: { Self.today })
        let expenses = KasseExpensesViewModel(store: owner)
        let balances = KasseBalancesViewModel(store: owner, expenses: expenses)
        #expect(!balances.canSettle)
        balances.settleClicked(balances.reimbursements[0])
        #expect(expenses.form == nil)
    }

    @Test func theActivityStandsNewestFirstUnderTheWebsPeriodHeadings() {
        let sections = activity.sections
        #expect(sections.map(\.title) == ["Heute", "Gestern", "Früher in diesem Jahr"])
        #expect(
            sections.map { $0.entries.map(\.text) } == [
                ["Automatisch: Kategorie „Reise“ angelegt"],
                ["Anna hat „Hotel“ angelegt (90,00\(Self.nbsp)€)."],
                ["Dora hat „Altes“ angelegt (5,00\(Self.nbsp)€)."],
            ])
        #expect(!activity.isEmpty)
    }

    @Test func anEntryOpensItsExpenseWhileTheExpenseLives() throws {
        let entries = activity.sections.flatMap(\.entries)
        #expect(entries.map(activity.opensExpense) == [false, true, false])

        activity.entryClicked(entries[0])
        #expect(expenses.form == nil)
        activity.entryClicked(entries[2])
        #expect(expenses.form == nil)
        activity.entryClicked(entries[1])
        #expect(expenses.form?.expenseId == "e1")
    }

    @Test func anEmptyLogSaysSo() {
        let empty = KasseActivityViewModel(
            store: BudgetStore(budget: RegisterFixture().budget, kasse: Kasse(), today: { Self.today }),
            expenses: expenses)
        #expect(empty.isEmpty)
        #expect(empty.sections.isEmpty)
        #expect(KasseActivityViewModel.emptyTitle == "Noch keine Aktivität.")
    }
}

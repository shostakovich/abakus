import Foundation
import Testing

@testable import AbakusCore

@Suite struct KasseTests {
    private let anna = "0190abcd-0000-7000-8000-000000000001"
    private let ben = "0190abcd-0000-7000-8000-000000000002"
    private let cleo = "0190abcd-0000-7000-8000-000000000003"

    private func rows(_ tables: [String: [String: SyncRow]]) -> SyncRows { tables }

    private func expenseRow(
        date: String, paidBy: String, cents: Int, _ extra: SyncRow = [:]
    ) -> SyncRow {
        ["title": .text("Hotel"), "date": .text(date), "paid_by_id": .text(paidBy), "amount_cents": .integer(cents)]
            .merging(extra) { $1 }
    }

    private func share(_ expense: String, _ participant: String, cents: Int, deleted: Bool = false) -> SyncRow {
        [
            "expense_id": .text(expense), "participant_id": .text(participant), "amount_cents": .integer(cents),
            "deleted_at": deleted ? .text("2026-11-03T10:00:00.000000Z") : .null,
        ]
    }

    @Test func readsTheGroupFromItsRows() {
        let kasse = Kasse(
            syncedRows: rows([
                "kasse_participants": [
                    ben: ["name": .text("ben")], anna: ["name": .text("Anna")],
                    cleo: ["name": .text("Cleo"), "archived_at": .text("2026-10-01T10:00:00.000000Z")],
                ],
                "kasse_categories": [
                    "c1": ["name": .text("Reise"), "position": .integer(1)],
                    "c2": ["name": .text("Lebensmittel"), "position": .integer(0)],
                    "c3": ["name": .text("Alt"), "position": .integer(0), "deleted_at": .text("2026-10-01")],
                    "c4": ["name": .text("Kino"), "position": .integer(1), "archived_at": .text("2026-10-01")],
                ],
                "kasse_recurring_expenses": [
                    "r1": ["frequency": .text("monthly")], "r2": ["deleted_at": .text("2026-10-01")],
                ],
                "kasse_expenses": [
                    "e1": expenseRow(
                        date: "2026-11-02", paidBy: anna, cents: 3600,
                        [
                            "notes": .text("Zwei Nächte"), "category_id": .text("c1"),
                            "original_amount": .integer(1200),
                            "original_currency": .text("THB"), "recurring_expense_id": .text("r1"),
                        ]),
                    "e2": expenseRow(
                        date: "2026-11-02", paidBy: ben, cents: 500,
                        ["reimbursement": .bool(true), "recurring_expense_id": .text("r2")]),
                    "e3": expenseRow(date: "2026-11-01", paidBy: anna, cents: 100, ["deleted_at": .text("2026-11-03")]),
                ],
                "kasse_expense_shares": [
                    "s1": share("e1", ben, cents: 1800), "s2": share("e1", anna, cents: 1800),
                    "s3": share("e1", cleo, cents: 0, deleted: true), "s4": share("e2", anna, cents: 500),
                ],
            ]))

        #expect(kasse.participants.map(\.name) == ["Anna", "ben", "Cleo"])
        #expect(kasse.participants.map(\.isArchived) == [false, false, true])
        #expect(kasse.categories.map(\.name) == ["Lebensmittel", "Kino", "Reise"])
        #expect(kasse.categories.map(\.isArchived) == [false, true, false])
        #expect(kasse.expenses.map(\.id) == ["e2", "e1"])
        let hotel = kasse.expenses[1]
        #expect(hotel.shares.map(\.participantId) == [anna, ben])
        #expect(hotel.shares.map(\.amount) == [18, 18])
        #expect(hotel.amount == 36)
        #expect(hotel.originalAmount == 1200)
        #expect(hotel.originalCurrency == "THB")
        #expect(hotel.isForeign)
        #expect(hotel.isRecurring)
        #expect(hotel.notes == "Zwei Nächte")
        #expect(hotel.categoryId == "c1")
        let reimbursement = kasse.expenses[0]
        #expect(reimbursement.isReimbursement)
        #expect(!reimbursement.isRecurring)
        #expect(!reimbursement.isForeign)
        #expect(reimbursement.originalAmount == 500)
    }

    @Test func aBalanceIsWhatThePersonPaidMinusTheirShares() {
        let kasse = Kasse(expenses: [
            KasseExpense(
                id: "e1", title: "Hotel", date: DateWithoutTime(year: 2026, month: 11, day: 2), amount: 30.01,
                paidById: anna,
                shares: [KasseShare(participantId: anna, amount: 15.01), KasseShare(participantId: ben, amount: 15)]),
            KasseExpense(
                id: "e2", title: "Rückzahlung", date: DateWithoutTime(year: 2026, month: 11, day: 3), amount: 10,
                paidById: ben, isReimbursement: true, shares: [KasseShare(participantId: anna, amount: 10)]),
            KasseExpense(
                id: "e3", title: "Ohne Anteile", date: DateWithoutTime(year: 2026, month: 11, day: 3), amount: 99,
                paidById: cleo),
        ])

        #expect(kasse.balance(of: anna) == 5)
        #expect(kasse.balance(of: ben) == -5)
        #expect(kasse.balance(of: cleo) == 0)
        #expect(kasse.expenses.first { $0.id == "e1" }?.change(for: anna) == 15)
        #expect(kasse.expenses.first { $0.id == "e1" }?.change(for: ben) == -15)
        #expect(kasse.expenses.first { $0.id == "e1" }?.change(for: cleo) == 0)
    }

    @Test(arguments: [
        ("2026-10-05", "Bevorstehend"), ("2026-10-02", "Diese Woche"), ("2026-10-01", "Diese Woche"),
        ("2026-09-28", "Diese Woche"), ("2026-09-27", "Letzter Monat"), ("2026-08-31", "Früher in diesem Jahr"),
        ("2025-12-31", "Letztes Jahr"), ("2024-06-01", "Älter"),
    ])
    func anExpenseFallsUnderThePeriodHeadingsOfTheWeb(day: String, title: String) throws {
        let friday = try #require(DateWithoutTime(string: "2026-10-02"))
        #expect(KasseHeading(expenseOn: try #require(DateWithoutTime(string: day)), today: friday).title == title)
    }

    @Test func earlierThisMonthAndDecemberInJanuaryFollowTheWeb() throws {
        let early = KasseHeading(
            expenseOn: DateWithoutTime(year: 2026, month: 10, day: 5),
            today: DateWithoutTime(year: 2026, month: 10, day: 20))
        #expect(early == .earlierThisMonth)
        #expect(early.title == "Früher in diesem Monat")
        #expect(
            KasseHeading(
                expenseOn: DateWithoutTime(year: 2025, month: 12, day: 15),
                today: DateWithoutTime(year: 2026, month: 1, day: 20)) == .lastMonth)
    }

    @Test func aWeekStartsOnMonday() {
        #expect(
            DateWithoutTime(year: 2026, month: 10, day: 4).mondayOfWeek
                == DateWithoutTime(year: 2026, month: 9, day: 28))
        #expect(
            DateWithoutTime(year: 2026, month: 9, day: 28).mondayOfWeek
                == DateWithoutTime(year: 2026, month: 9, day: 28))
        #expect(
            DateWithoutTime(year: 1969, month: 12, day: 31).mondayOfWeek
                == DateWithoutTime(year: 1969, month: 12, day: 29))
    }

    @Test func theSearchFindsTitleOrNoteFoldedAsTheServerFoldsThem() {
        let expense = KasseExpense(
            id: "e1", title: "🍕 Straßenfest", date: DateWithoutTime(year: 2026, month: 11, day: 2), amount: 1,
            notes: "Mit ÄRZTEN")
        let filter = { (text: String) in KasseFilter(text: text).matches(expense) }

        #expect(filter("  STRASSEN "))
        #expect(filter("🍕 str"))
        #expect(filter("ärzten"))
        #expect(filter(""))
        #expect(!filter("pizza"))
        #expect(!filter("strassen  fest"))
    }

    @Test func theFiltersTakeTheCategoryAndWhoPaidOrShares() {
        let expense = KasseExpense(
            id: "e1", title: "Hotel", date: DateWithoutTime(year: 2026, month: 11, day: 2), amount: 1, categoryId: "c1",
            paidById: anna, shares: [KasseShare(participantId: ben, amount: 1)])

        #expect(KasseFilter(categoryId: "c1").matches(expense))
        #expect(!KasseFilter(categoryId: "c2").matches(expense))
        #expect(KasseFilter(personId: anna).matches(expense))
        #expect(KasseFilter(personId: ben).matches(expense))
        #expect(!KasseFilter(personId: cleo).matches(expense))
        #expect(!KasseFilter(text: "Hotel", categoryId: "c1", personId: cleo).matches(expense))
        #expect(KasseFilter().isEmpty)
        #expect(!KasseFilter(text: " x ").isEmpty)
        #expect(KasseFilter(text: "  ").isEmpty)
    }

    @Test func formatsSignedEurosAndForeignAmountsAsTheWeb() {
        let formatter = BudgetFormatter()
        #expect(formatter.signedCurrency(12.5) == "+12,50\u{a0}€")
        #expect(formatter.signedCurrency(-1234.5) == "\u{2212}1.234,50\u{a0}€")
        #expect(formatter.signedCurrency(0.001) == "0,00\u{a0}€")
        #expect(formatter.money(minorUnits: 120_000, currency: "THB") == "1.200,00\u{a0}THB")
        #expect(formatter.money(minorUnits: 4850, currency: "jpy") == "4.850\u{a0}JPY")
        #expect(formatter.money(minorUnits: 1_234_560, currency: "KWD") == "1.234,560\u{a0}KWD")
    }
}

import Foundation
import Testing

@testable import AbakusCore

/// The balances and settlements of `sync/examples/kasse_settlement.json`, which the server computes alike.
struct KasseSettlementExample: Decodable, Sendable, CustomTestStringConvertible {
    struct Expense: Decodable, Sendable {
        let paidById: String
        let amountCents: Int
        let shares: [String: Int]

        private enum CodingKeys: String, CodingKey {
            case shares
            case paidById = "paid_by_id"
            case amountCents = "amount_cents"
        }
    }

    struct Reimbursement: Decodable, Sendable {
        let from: String
        let to: String
        let amountCents: Int

        private enum CodingKeys: String, CodingKey {
            case from, to
            case amountCents = "amount_cents"
        }
    }

    let name: String
    let expenses: [Expense]
    let balances: [String: Int]
    let settlement: [Reimbursement]

    var testDescription: String { name }

    static var all: [KasseSettlementExample] {
        get throws {
            struct File: Decodable { let examples: [KasseSettlementExample] }
            let url = SharedCase.folder.deletingLastPathComponent().appendingPathComponent(
                "examples/kasse_settlement.json")
            return try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).examples
        }
    }
}

@Suite struct KasseSettlementTests {
    private static let day = DateWithoutTime(year: 2026, month: 11, day: 6)

    @Test(arguments: try KasseSettlementExample.all)
    func balancesAndSettlesAsTheServerDoes(_ example: KasseSettlementExample) {
        let kasse = Kasse(
            expenses: example.expenses.enumerated().map { index, expense in
                KasseExpense(
                    id: "e\(index)", title: "", date: Self.day, amount: SyncFormat.amount(cents: expense.amountCents),
                    paidById: expense.paidById,
                    shares: expense.shares.map {
                        KasseShare(participantId: $0.key, amount: SyncFormat.amount(cents: $0.value))
                    })
            })

        #expect(kasse.balances == example.balances)
        #expect(
            kasse.settlement
                == example.settlement.map { KasseReimbursement(fromId: $0.from, toId: $0.to, cents: $0.amountCents) })
    }

    @Test func anExpenseWithoutAShareCountsForNobody() {
        let kasse = Kasse(expenses: [
            KasseExpense(id: "e1", title: "Leer", date: Self.day, amount: 10, paidById: "anna"),
            KasseExpense(
                id: "e2", title: "Markt", date: Self.day, amount: 4, paidById: "ben",
                shares: [KasseShare(participantId: "anna", amount: 4)]),
        ])

        #expect(kasse.balances == ["anna": -400, "ben": 400])
        #expect(kasse.settlement == [KasseReimbursement(fromId: "anna", toId: "ben", cents: 400)])
    }

    @Test(arguments: [
        ("2026-10-21", "Heute"), ("2026-10-20", "Heute"), ("2026-10-19", "Gestern"), ("2026-10-18", "Letzte Woche"),
        ("2026-10-12", "Letzte Woche"), ("2026-10-11", "Früher in diesem Monat"), ("2026-09-30", "Letzter Monat"),
        ("2026-01-01", "Früher in diesem Jahr"), ("2025-03-01", "Letztes Jahr"), ("2023-03-01", "Älter"),
    ])
    func anActivityFallsUnderThePeriodHeadingsOfTheWeb(day: String, title: String) throws {
        let tuesday = try #require(DateWithoutTime(string: "2026-10-20"))
        #expect(KasseHeading(activityOn: try #require(DateWithoutTime(string: day)), today: tuesday).title == title)
    }

    @Test func anEarlierDayOfThisWeekIsEarlierThisWeek() {
        let heading = KasseHeading(
            activityOn: DateWithoutTime(year: 2026, month: 10, day: 19),
            today: DateWithoutTime(year: 2026, month: 10, day: 21))
        #expect(heading == .earlierThisWeek)
        #expect(heading.title == "Früher in dieser Woche")
    }
}

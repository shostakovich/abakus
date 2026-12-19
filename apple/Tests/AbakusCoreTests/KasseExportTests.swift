import Foundation
import Testing

@testable import AbakusCore

/// The exports of `sync/examples/kasse_export.json`, which the web writes alike.
struct KasseExportExample: Decodable, Sendable {
    /// A participant or a category.
    struct Named: Decodable, Sendable {
        let id: String
        let name: String
        let archived: Bool
    }

    struct Rule: Decodable, Sendable {
        let id: String
        let deleted: Bool
    }

    struct Share: Decodable, Sendable {
        let participantId: String
        let weight: Int
        let amountCents: Int
    }

    struct Expense: Decodable, Sendable {
        let id: String
        let date: String
        let title: String
        let categoryId: String?
        let paidById: String?
        let amountCents: Int
        let reimbursement: Bool
        let splitMode: String
        let originalAmount: Int
        let originalCurrency: String
        let fxRate: String?
        let fxSource: String?
        let notes: String
        let recurringExpenseId: String?
        let deleted: Bool
        let createdAt: String
        let updatedAt: String
        let shares: [Share]
    }

    struct File: Decodable, Sendable, Equatable {
        let filename: String
        let body: String
    }

    struct Export: Decodable, Sendable, CustomTestStringConvertible {
        let from: DateWithoutTime?
        let to: DateWithoutTime?
        let csv: File
        let json: File

        var testDescription: String { "from \(from?.description ?? "–") to \(to?.description ?? "–")" }
    }

    let groupName: String
    let exportedAt: String
    let today: DateWithoutTime
    let participants: [Named]
    let categories: [Named]
    let recurringExpenses: [Rule]
    let expenses: [Expense]
    let exports: [Export]

    static var file: KasseExportExample {
        get throws {
            let url = SharedCase.folder.deletingLastPathComponent().appendingPathComponent("examples/kasse_export.json")
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            return try decoder.decode(KasseExportExample.self, from: Data(contentsOf: url))
        }
    }

    private static let archivedAt = SyncValue.text("2026-09-30T12:00:00.000000Z")

    /// The rows a device holds of it, each expense with an activity entry when created and when last changed.
    var kasse: Kasse {
        var rows: SyncRows = [
            "kasse_settings": [EntityID.kasseSettings: ["group_name": .text(groupName)]],
            "kasse_participants": Dictionary(
                uniqueKeysWithValues: participants.map {
                    ($0.id, ["name": .text($0.name), "archived_at": $0.archived ? Self.archivedAt : .null])
                }),
            "kasse_categories": Dictionary(
                uniqueKeysWithValues: categories.map {
                    ($0.id, ["name": .text($0.name), "archived_at": $0.archived ? Self.archivedAt : .null])
                }),
            "kasse_recurring_expenses": Dictionary(
                uniqueKeysWithValues: recurringExpenses.map {
                    ($0.id, ["active": .bool(true), "deleted_at": $0.deleted ? Self.archivedAt : .null])
                }),
        ]
        for expense in expenses {
            rows["kasse_expenses", default: [:]][expense.id] = [
                "date": .text(expense.date), "title": .text(expense.title), "category_id": .of(expense.categoryId),
                "paid_by_id": .of(expense.paidById), "amount_cents": .integer(expense.amountCents),
                "reimbursement": .bool(expense.reimbursement), "split_mode": .text(expense.splitMode),
                "original_amount": .integer(expense.originalAmount),
                "original_currency": .text(expense.originalCurrency), "fx_rate": .of(expense.fxRate),
                "fx_source": .of(expense.fxSource), "notes": .text(expense.notes),
                "recurring_expense_id": .of(expense.recurringExpenseId),
                "deleted_at": expense.deleted ? Self.archivedAt : .null,
            ]
            for share in expense.shares {
                rows["kasse_expense_shares", default: [:]]["\(expense.id)/\(share.participantId)"] = [
                    "expense_id": .text(expense.id), "participant_id": .text(share.participantId),
                    "weight": .integer(share.weight), "amount_cents": .integer(share.amountCents),
                ]
            }
            for (action, moment) in [("expense_created", expense.createdAt), ("expense_updated", expense.updatedAt)] {
                rows["kasse_activities", default: [:]]["\(expense.id)/\(action)"] = [
                    "action": .text(action), "expense_id": .text(expense.id), "details": .text("{}"),
                    "inserted_at": .text(moment),
                ]
            }
        }
        return Kasse(syncedRows: rows)
    }
}

@Suite struct KasseExportTests {
    private static let now = SyncFormat.moment("2026-10-03T10:00:00.000000Z")!
    private static let today = DateWithoutTime(year: 2026, month: 10, day: 3)

    @Test(arguments: try KasseExportExample.file.exports)
    func writesTheExpensesAsTheWebDoes(_ export: KasseExportExample.Export) throws {
        let example = try KasseExportExample.file
        let kasse = example.kasse
        let period = KasseExportPeriod(from: export.from, to: export.to)
        let now = try #require(SyncFormat.moment(example.exportedAt))

        for (format, expected) in [(KasseExportFormat.csv, export.csv), (.json, export.json)] {
            let file = kasse.export(format, period: period, now: now, today: example.today)
            #expect(file.filename == expected.filename)
            #expect(Array(file.body.unicodeScalars) == Array(expected.body.unicodeScalars), "\(format)")
        }
    }

    @Test func anExpenseWithoutActivityEntriesHasNoTimestamps() throws {
        let kasse = Kasse(expenses: [
            KasseExpense(id: "e1", title: "Markt", date: Self.today, amount: 3, paidById: "anna")
        ])

        let body = kasse.export(.json, period: .all, now: Self.now, today: Self.today).body

        #expect(body.contains(#""created_at": null,"#))
        #expect(body.contains(#""updated_at": null"#))
    }

    @Test func refusesAnEndBeforeTheStart() {
        let day = Self.today
        #expect(KasseExportPeriod(from: day, to: day).isValid)
        #expect(KasseExportPeriod(from: nil, to: day).isValid)
        #expect(!KasseExportPeriod(from: day, to: DateWithoutTime(year: 2026, month: 10, day: 2)).isValid)
    }

    @Test(arguments: [
        ("=SUM(A1)", "'=SUM(A1)"), ("+49 Telefon", "'+49 Telefon"), ("-Rabatt", "'-Rabatt"), ("@home", "'@home"),
        ("\tTab", "'\tTab"), ("\rReturn", "'\rReturn"), ("\r\nZeile", "'\r\nZeile"), ("Miete", "Miete"),
        ("a=b", "a=b"), ("", ""),
    ])
    func keepsASpreadsheetFromReadingAFormula(_ text: String, _ cell: String) {
        #expect(Kasse.cell(text) == cell)
    }

    @Test(arguments: [
        (1.0, "1.0"), (1.125, "1.125"), (160.5, "160.5"), (100.0, "100.0"), (1000.0, "1.0e3"), (17000.0, "1.7e4"),
        (16500.0, "1.65e4"), (123_456.0, "123456.0"), (1_234_567.0, "1234567.0"), (1.0e6, "1.0e6"), (0.001, "0.001"),
        (0.0001, "0.0001"), (0.00085, "8.5e-4"), (1.0e-5, "1.0e-5"), (0.33, "0.33"), (12_345_678.9, "12345678.9"),
    ])
    func writesARateAsTheWebsJSONDoes(_ rate: Double, _ text: String) {
        #expect(KasseMoney.floatText(rate) == text)
    }

    @Test func writesJSONAsTheWebDoes() {
        let document = OrderedJSON.object([
            ("text", .string("ü€\u{01}\u{1F}\u{7F}\u{2028}😀\u{08}\u{0C}\"\\/\r\n\t")),
            ("none", .null),
            ("empty", .list([])),
            ("one", .list([.object([("x", .integer(1))])])),
        ])

        #expect(
            document.formatted == """
                {
                  "text": "ü€\\u0001\\u001F\u{7F}\u{2028}😀\\b\\f\\"\\\\/\\r\\n\\t",
                  "none": null,
                  "empty": [],
                  "one": [
                    { "x": 1 }
                  ]
                }

                """)
    }
}

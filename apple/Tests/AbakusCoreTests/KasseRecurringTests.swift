import Foundation
import Testing

@testable import AbakusCore

@MainActor
@Suite struct KasseRecurringTests {
    static let anna = "0190abcd-0000-7000-8000-000000000001"
    static let ben = "0190abcd-0000-7000-8000-000000000002"
    static let hotel = "0190abcd-0000-7000-8000-000000000e10"
    static let rent = "0190abcd-0000-7000-8000-000000000e20"
    static let laterRent = "0190abcd-0000-7000-8000-000000000e21"
    static let rule = "0190abcd-0000-7000-8000-0000000000f1"
    static let newRule = "0190abcd-0000-7000-8000-0000000000f2"
    static let now = Date(timeIntervalSince1970: 1_793_620_800)
    static let nowText = "2026-11-02T12:00:00.000000Z"
    /// As the server stored it, its keys in another order and with spaces, which no change of the device rewrites.
    static let rentTemplate =
        #"{"title": "Miete", "paid_by_id": "0190abcd-0000-7000-8000-000000000002", "amount_cents": 60000, "#
        + #""original_amount": 60000, "original_currency": "EUR", "fx_rate": "1.0", "fx_source": null, "#
        + #""category_id": null, "notes": "", "reimbursement": false, "split_mode": "equal", "parts": ["#
        + #"{"participant_id": "0190abcd-0000-7000-8000-000000000001", "weight": 1}, "#
        + #"{"participant_id": "0190abcd-0000-7000-8000-000000000002", "weight": 1}]}"#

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
        row("kasse_participants", Self.anna, ["name": .text("Anna"), "archived_at": .null])
        row("kasse_participants", Self.ben, ["name": .text("Ben"), "archived_at": .null])
        func expense(_ id: String, _ title: String, _ date: String, _ cents: Int, payer: String, rule: String?) {
            row(
                "kasse_expenses", id,
                [
                    "title": .text(title), "date": .text(date), "paid_by_id": .text(payer),
                    "amount_cents": .integer(cents), "original_amount": .integer(cents), "fx_rate": .text("1.0"),
                    "split_mode": .text("equal"), "recurring_expense_id": .of(rule),
                ])
            for person in [Self.anna, Self.ben] {
                row(
                    "kasse_expense_shares", EntityID.kasseExpenseShare(expenseId: id, participantId: person),
                    [
                        "expense_id": .text(id), "participant_id": .text(person), "weight": .integer(1),
                        "amount_cents": .integer(cents / 2), "deleted_at": .null,
                    ])
            }
        }
        expense(Self.hotel, "Hotel", "2026-10-01", 20000, payer: Self.anna, rule: nil)
        expense(Self.rent, "Miete", "2026-08-09", 60000, payer: Self.ben, rule: Self.rule)
        expense(Self.laterRent, "Kaltmiete", "2026-09-09", 50000, payer: Self.ben, rule: Self.rule)
        row(
            "kasse_recurring_expenses", Self.rule,
            [
                "template": .text(Self.rentTemplate), "frequency": .text("monthly"), "start_date": .text("2026-08-09"),
                "next_date": .text("2026-10-09"), "active": .bool(false), "created_by_id": .text(Self.ben),
                "deleted_at": .null,
            ])
        try database.receive(setup)
        try database.setIdentity(SyncIdentity(participantId: Self.anna, ownsBudget: false))
        store = try BudgetStore.open(database, today: { date("2026-11-02") }, now: { Self.now })
    }

    private func written(_ table: String) throws -> [String: [String: SyncValue]] {
        Dictionary(grouping: try database.outbox().filter { $0.table == table }, by: \.rowId).mapValues { messages in
            Dictionary(messages.map { ($0.column, $0.value) }) { _, newer in newer }
        }
    }

    private func entries() throws -> [[String: SyncValue]] {
        try written("kasse_activities").values.map { entry in
            #expect(entry["actor_id"] == .text(Self.anna))
            #expect(entry["inserted_at"] == .text(Self.nowText))
            return entry
        }
    }

    private func loggedTexts() throws -> [String] {
        try entries().map { KasseActivityDetails(json: $0["details"]?.text ?? "").text ?? "" }
    }

    @Test(arguments: [
        (KasseFrequency.weekly, "2026-01-05", "2026-01-05", "2026-01-12"),
        (.weekly, "2025-12-29", "2025-12-30", "2026-01-05"),
        (.weekly, "2026-03-01", "2026-01-01", "2026-03-01"),
        (.monthly, "2026-01-15", "2026-01-15", "2026-02-15"),
        (.monthly, "2026-01-31", "2026-01-31", "2026-02-28"),
        (.monthly, "2028-01-31", "2028-01-31", "2028-02-29"),
        (.monthly, "2026-01-31", "2026-02-28", "2026-03-31"),
        (.monthly, "2026-01-31", "2026-03-31", "2026-04-30"),
        (.monthly, "2026-12-31", "2026-12-31", "2027-01-31"),
        (.monthly, "2026-01-10", "2026-05-20", "2026-06-10"),
        (.monthly, "2026-05-10", "2026-01-01", "2026-05-10"),
        (.yearly, "2026-03-15", "2026-03-15", "2027-03-15"),
        (.yearly, "2028-02-29", "2028-02-29", "2029-02-28"),
        (.yearly, "2028-02-29", "2031-03-01", "2032-02-29"),
    ])
    func theNextOccurrenceCountsFromTheAnchorAsTheServerDoes(
        frequency: KasseFrequency, anchor: String, day: String, next: String
    ) {
        #expect(frequency.nextOccurrence(from: date(anchor), after: date(day)) == date(next))
    }

    @Test func aRuleTheDeviceHoldsIsWrittenAgainByNoChange() throws {
        let rule = try #require(store.kasse.recurringExpense(Self.rule))
        #expect(rule.template.title == "Miete")
        #expect(rule.template.parts.map(\.participantId) == [Self.anna, Self.ben])
        #expect(store.kasse.expense(Self.rent)?.isRecurring == true)

        try store.perform(.deleteExpense(id: Self.hotel))
        #expect(Set(try database.outbox().map(\.table)) == ["kasse_expenses", "kasse_activities"])
        #expect(try !database.save(database.kasse(), over: nil, now: Self.now))
    }

    @Test func anExpenseBecomesTheFirstOccurrenceOfANewRuleWithItsEntryAndOneClock() throws {
        try store.perform(.makeRecurring(expenseId: Self.hotel, ruleId: Self.newRule, .monthly))

        let template =
            #"{"amount_cents":20000,"category_id":null,"fx_rate":"1.0","fx_source":null,"notes":"","#
            + #""original_amount":20000,"original_currency":"EUR","paid_by_id":"\#(Self.anna)","parts":["#
            + #"{"participant_id":"\#(Self.anna)","weight":1},{"participant_id":"\#(Self.ben)","weight":1}],"#
            + #""reimbursement":false,"split_mode":"equal","title":"Hotel"}"#
        #expect(
            try written("kasse_recurring_expenses") == [
                Self.newRule: [
                    "template": .text(template), "frequency": .text("monthly"), "start_date": .text("2026-10-01"),
                    "next_date": .text("2026-11-01"), "active": .bool(true), "created_by_id": .text(Self.anna),
                ]
            ])
        #expect(try written("kasse_expenses") == [Self.hotel: ["recurring_expense_id": .text(Self.newRule)]])
        let entry = try #require(try entries().first)
        #expect(entry["action"] == .text("recurring_created"))
        #expect(entry["expense_id"] == .text(Self.hotel))
        #expect(
            KasseActivityDetails(json: entry["details"]?.text ?? "")
                == KasseActivityDetails(
                    title: "Hotel", amountCents: 20000, text: "„Hotel“ wiederholt sich jetzt monatlich."))
        #expect(Set(try database.outbox().map(\.clock)).count == 1)
        #expect(store.kasse.expense(Self.hotel)?.isRecurring == true)
        #expect(try BudgetStore.open(database).kasse.recurringExpense(Self.newRule)?.template.title == "Hotel")

        #expect(throws: KasseSettingsError("Diese Ausgabe gehört schon zu einer wiederkehrenden Ausgabe.")) {
            try store.perform(.makeRecurring(expenseId: Self.hotel, ruleId: Self.rule, .weekly))
        }
    }

    @Test func anOccurrenceCannotMoveToADateItsRuleHasAnExpenseOnAlready() throws {
        var moved = KasseExpenseInput(try #require(store.kasse.expense(Self.laterRent)))
        moved.date = date("2026-08-09")
        #expect(
            throws: KasseExpenseError.on(.expense, "Für diesen Termin gibt es schon eine Ausgabe dieser Wiederholung.")
        ) { try store.perform(.saveExpense(moved)) }
        #expect(store.kasse.expense(Self.laterRent)?.date == date("2026-09-09"))

        moved.date = date("2026-10-01")
        try store.perform(.saveExpense(moved))
        #expect(store.kasse.expense(Self.laterRent)?.date == date("2026-10-01"))
    }

    @Test func aPausedRuleResumesFromTodayOnAndPausesKeepingItsNextDate() throws {
        try store.perform(.resumeRecurring(id: Self.rule))
        #expect(
            try written("kasse_recurring_expenses") == [
                Self.rule: ["active": .bool(true), "next_date": .text("2026-11-09")]
            ])

        try store.perform(.pauseRecurring(id: Self.rule))
        #expect(try written("kasse_recurring_expenses")[Self.rule]?["active"] == .bool(false))
        #expect(store.kasse.recurringExpense(Self.rule)?.nextDate == date("2026-11-09"))
        #expect(
            try Set(loggedTexts()) == [
                "Wiederholung „Miete“ (monatlich) fortgesetzt", "Wiederholung „Miete“ (monatlich) pausiert",
            ])
    }

    @Test func theTemplateIsTakenFromTheNewestLiveOccurrence() throws {
        try store.perform(.refreshRecurringTemplate(id: Self.rule))

        let template = try #require(store.kasse.recurringExpense(Self.rule)?.template)
        #expect((template.title, template.amountCents) == ("Kaltmiete", 50000))
        #expect(try written("kasse_recurring_expenses")[Self.rule]?.keys.sorted() == ["template"])
        #expect(try loggedTexts() == ["Wiederholung „Miete“ (monatlich): Vorlage aus der letzten Ausgabe übernommen"])

        try store.perform(.deleteExpense(id: Self.rent))
        try store.perform(.deleteExpense(id: Self.laterRent))
        #expect(
            throws: KasseSettingsError(
                "Es gibt keine Ausgabe dieser Wiederholung mehr, aus der die Vorlage übernommen werden könnte.")
        ) {
            try store.perform(.refreshRecurringTemplate(id: Self.rule))
        }
    }

    @Test func aDeletedRuleIsATombstoneAndItsExpensesNoLongerCountAsRecurring() throws {
        try store.perform(.deleteRecurring(id: Self.rule))

        #expect(store.kasse.recurringExpenses.isEmpty)
        #expect(store.kasse.expense(Self.rent)?.isRecurring == false)
        #expect(try written("kasse_recurring_expenses") == [Self.rule: ["deleted_at": .text(Self.nowText)]])
        let entry = try #require(try entries().first)
        #expect(entry["action"] == .text("recurring_deleted"))
        #expect(entry["expense_id"] == nil)
        #expect(
            KasseActivityDetails(json: entry["details"]?.text ?? "")
                == KasseActivityDetails(title: "Miete", amountCents: 60000, text: "Wiederholung von „Miete“ beendet."))
        #expect(try BudgetStore.open(database).kasse.expense(Self.rent)?.isRecurring == false)

        #expect(throws: KasseSettingsError("Wiederkehrende Ausgabe nicht gefunden.")) {
            try store.perform(.pauseRecurring(id: Self.rule))
        }
        try store.perform(.makeRecurring(expenseId: Self.rent, ruleId: Self.newRule, .yearly))
        #expect(store.kasse.expense(Self.rent)?.recurringExpenseId == Self.newRule)
    }

    @Test func previewsCountTheMissedOccurrencesAndThoseEnteredAlready() throws {
        try store.perform(
            .saveExpense(
                KasseExpenseInput(
                    id: "0190abcd-0000-7000-8000-000000000e30", title: "MIETE", date: date("2026-10-09"),
                    paidById: Self.ben, amount: 600, parts: [KasseSplitPart(participantId: Self.anna)])))

        let previews = store.kasse.recurringPreviews(of: Self.rent, today: date("2026-11-02"))

        #expect(
            previews == [
                KasseRecurringPreview(frequency: .weekly, nextDate: date("2026-08-16"), missed: 12, existing: 0),
                KasseRecurringPreview(frequency: .monthly, nextDate: date("2026-09-09"), missed: 2, existing: 1),
                KasseRecurringPreview(frequency: .yearly, nextDate: date("2027-08-09"), missed: 0, existing: 0),
            ])
    }
}

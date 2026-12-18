import Foundation
import Testing

@testable import AbakusCore

@MainActor
@Suite struct KasseSettingsTests {
    static let anna = "0190abcd-0000-7000-8000-000000000001"
    static let ben = "0190abcd-0000-7000-8000-000000000002"
    static let cleo = "0190abcd-0000-7000-8000-000000000003"
    static let food = "0190abcd-0000-7000-8000-0000000000c1"
    static let restaurant = "0190abcd-0000-7000-8000-0000000000c2"
    static let other = "0190abcd-0000-7000-8000-0000000000c3"
    static let cinema = "0190abcd-0000-7000-8000-0000000000c4"
    static let hotel = "0190abcd-0000-7000-8000-000000000e10"
    static let sport = "0190abcd-0000-7000-8000-0000000000c9"
    static let archived = "2026-10-01T08:00:00.123456Z"
    static let now = Date(timeIntervalSince1970: 1_793_620_800)
    static let nowText = "2026-11-02T12:00:00.000000Z"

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
        row("kasse_participants", Self.cleo, ["name": .text("Cleo"), "archived_at": .text(Self.archived)])
        for (id, name, position, archived) in [
            (Self.food, "Lebensmittel", 10, false), (Self.restaurant, "Restaurant", 20, false),
            (Self.other, "Sonstiges", 30, false), (Self.cinema, "Kino", 15, true),
        ] {
            row(
                "kasse_categories", id,
                [
                    "name": .text(name), "position": .integer(position),
                    "archived_at": archived ? .text(Self.archived) : .null, "deleted_at": .null,
                ])
        }
        row(
            "kasse_expenses", Self.hotel,
            [
                "title": .text("Hotel"), "date": .text("2026-11-01"), "paid_by_id": .text(Self.anna),
                "amount_cents": .integer(20000), "original_amount": .integer(20000), "fx_rate": .text("1.0"),
                "split_mode": .text("equal"),
            ])
        for person in [Self.anna, Self.ben] {
            row(
                "kasse_expense_shares", EntityID.kasseExpenseShare(expenseId: Self.hotel, participantId: person),
                [
                    "expense_id": .text(Self.hotel), "participant_id": .text(person), "weight": .integer(1),
                    "amount_cents": .integer(10000), "deleted_at": .null,
                ])
        }
        try database.receive(setup)
        try database.setIdentity(SyncIdentity(participantId: Self.anna, ownsBudget: false))
        store = try BudgetStore.open(database, today: { date("2026-11-02") }, now: { Self.now })
    }

    private func written(_ table: String) throws -> [String: [String: SyncValue]] {
        Dictionary(grouping: try database.outbox().filter { $0.table == table }, by: \.rowId).mapValues { messages in
            Dictionary(uniqueKeysWithValues: messages.map { ($0.column, $0.value) })
        }
    }

    private func loggedTexts() throws -> [String] {
        try written("kasse_activities").values.filter { $0["action"] == .text("settings_updated") }.map { entry in
            #expect(entry["actor_id"] == .text(Self.anna))
            #expect(entry["expense_id"] == nil)
            #expect(entry["inserted_at"] == .text(Self.nowText))
            return KasseActivityDetails(json: entry["details"]?.text ?? "").text ?? ""
        }
    }

    private func refused(_ message: String, _ command: KasseCommand) {
        #expect(throws: KasseSettingsError(message)) { try store.perform(command) }
    }

    @Test func whatTheDeviceHoldsIsWrittenAgainByNoChange() throws {
        #expect(store.kasse.groupName == "Kasse")
        #expect(store.kasse.participants.map(\.isArchived) == [false, false, true])

        try store.perform(.deleteExpense(id: Self.hotel))
        #expect(Set(try database.outbox().map(\.table)) == ["kasse_expenses", "kasse_activities"])
        #expect(try !database.save(database.kasse(), over: nil, now: Self.now))
    }

    @Test func theGroupIsRenamedInTheSettingsRowWithItsEntryAndOneClock() throws {
        try store.perform(.renameGroup("  WG   Zipfel "))

        #expect(store.kasse.groupName == "WG Zipfel")
        #expect(try written("kasse_settings") == [EntityID.kasseSettings: ["group_name": .text("WG Zipfel")]])
        #expect(try loggedTexts() == ["Gruppe umbenannt: „Kasse“ → „WG Zipfel“"])
        #expect(Set(try database.outbox().map(\.clock)).count == 1)
        #expect(try BudgetStore.open(database).kasse.groupName == "WG Zipfel")
    }

    @Test func aNameIsRefusedAsTheServerRefusesIt() throws {
        refused("Bitte einen Namen für die Gruppe angeben.", .renameGroup("   "))
        refused("Der Name ist zu lang (höchstens 60 Zeichen).", .renameGroup(String(repeating: "ä", count: 61)))
        refused("Bitte einen Namen für die Person angeben.", .renameParticipant(id: Self.ben, name: ""))
        refused("„cleo“ gibt es schon.", .renameParticipant(id: Self.ben, name: "cleo"))
        refused("Die Kategorie „kino“ gibt es schon.", .renameCategory(id: Self.food, name: "kino"))
        refused("Die Kategorie „Lebensmittel“ gibt es schon.", .addCategory(id: Self.sport, name: "Lebensmittel"))
        refused("Person nicht gefunden.", .archiveParticipant(id: Self.sport))
        refused("Kategorie nicht gefunden.", .moveCategory(id: Self.cinema, .up))

        try store.perform(.renameGroup("Kasse"))
        try store.perform(.renameParticipant(id: Self.ben, name: " Ben"))
        #expect(try database.outbox().isEmpty)
    }

    @Test func namesDifferInLettersBeyondASCIIAsTheServersColumnHasIt() throws {
        try store.perform(.renameParticipant(id: Self.ben, name: "Änne"))
        try store.perform(.renameParticipant(id: Self.cleo, name: "änne"))
        try store.perform(.renameParticipant(id: Self.cleo, name: "Cleo"))
        try store.perform(.renameParticipant(id: Self.cleo, name: "CLEO"))

        #expect(store.kasse.participants.map(\.name) == ["Anna", "CLEO", "Änne"])
        #expect(
            try Set(loggedTexts()) == [
                "Person „Ben“ umbenannt in „Änne“", "Person „Cleo“ umbenannt in „änne“",
                "Person „änne“ umbenannt in „Cleo“", "Person „Cleo“ umbenannt in „CLEO“",
            ])
    }

    @Test func aPersonIsArchivedOnlyWithABalanceOfZeroOnTheDevice() throws {
        refused(
            "Ben hat noch einen Saldo von \u{2212}100,00\u{a0}€. Bitte erst ausgleichen, dann archivieren.",
            .archiveParticipant(id: Self.ben))

        try store.perform(.deleteExpense(id: Self.hotel))
        try store.perform(.archiveParticipant(id: Self.ben))
        try store.perform(.reactivateParticipant(id: Self.cleo))

        #expect(store.kasse.participants.map(\.isArchived) == [false, true, false])
        let people = try written("kasse_participants")
        #expect(people == [Self.ben: ["archived_at": .text(Self.nowText)], Self.cleo: ["archived_at": .null]])
        #expect(try Set(loggedTexts()) == ["Person „Ben“ archiviert", "Person „Cleo“ reaktiviert"])
    }

    @Test func aNewCategoryGoesBeforeSonstigesAndOnlyChangedPositionsAreWritten() throws {
        try store.perform(.addCategory(id: Self.sport, name: " Sport "))

        #expect(store.kasse.categories.map(\.name) == ["Lebensmittel", "Kino", "Restaurant", "Sport", "Sonstiges"])
        #expect(
            try written("kasse_categories") == [
                Self.sport: ["name": .text("Sport"), "position": .integer(30)], Self.other: ["position": .integer(40)],
            ])
        #expect(try loggedTexts() == ["Kategorie „Sport“ hinzugefügt"])
    }

    @Test func aCategoryMovesBesideItsActiveNeighbourAndNotBeyondTheEdge() throws {
        try store.perform(.moveCategory(id: Self.food, .up))
        try store.perform(.moveCategory(id: Self.other, .down))
        #expect(try database.outbox().isEmpty)

        try store.perform(.moveCategory(id: Self.restaurant, .up))
        #expect(
            store.kasse.categories.filter { !$0.isArchived }.map(\.name) == ["Restaurant", "Lebensmittel", "Sonstiges"])
        #expect(
            try written("kasse_categories") == [
                Self.restaurant: ["position": .integer(10)], Self.food: ["position": .integer(20)],
            ])
        #expect(try loggedTexts() == ["Kategorie „Restaurant“ nach oben verschoben"])
    }

    @Test func aCategoryIsRenamedArchivedAndBroughtBack() throws {
        try store.perform(.renameCategory(id: Self.food, name: "Essen"))
        try store.perform(.archiveCategory(id: Self.restaurant))
        try store.perform(.reactivateCategory(id: Self.cinema))

        #expect(
            try written("kasse_categories") == [
                Self.food: ["name": .text("Essen")], Self.restaurant: ["archived_at": .text(Self.nowText)],
                Self.cinema: ["archived_at": .null],
            ])
        #expect(
            try Set(loggedTexts()) == [
                "Kategorie „Lebensmittel“ umbenannt in „Essen“", "Kategorie „Restaurant“ archiviert",
                "Kategorie „Kino“ reaktiviert",
            ])
    }
}

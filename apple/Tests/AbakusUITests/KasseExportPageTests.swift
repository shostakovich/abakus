import AbakusCore
import Foundation
import Testing

@testable import AbakusUI

@MainActor
@Suite struct KasseExportPageTests {
    private static let anna = "0190abcd-0000-7000-8000-000000000001"
    private static let today = DateWithoutTime(year: 2026, month: 10, day: 3)
    private static let now = Date(timeIntervalSince1970: 1_791_021_600.75)

    private static let kasse = Kasse(
        participants: [KasseParticipant(id: anna, name: "Anna")],
        expenses: [
            KasseExpense(
                id: "0190abcd-0000-7000-8000-000000000e10", title: "Markt",
                date: DateWithoutTime(year: 2026, month: 9, day: 1), amount: 30, paidById: anna,
                shares: [KasseShare(participantId: anna, amount: 30)]),
            KasseExpense(
                id: "0190abcd-0000-7000-8000-000000000e11", title: "Konzert",
                date: DateWithoutTime(year: 2026, month: 12, day: 4), amount: 50, paidById: anna,
                shares: [KasseShare(participantId: anna, amount: 50)]),
        ])

    /// A reader without a participant may export too: the export changes nothing.
    private let store = BudgetStore(budget: RegisterFixture().budget, kasse: kasse, today: { today })

    @Test func exportsEverythingUntilAPeriodIsChosen() {
        let model = KasseExportViewModel(store: store)

        #expect(model.period == .all)
        #expect(model.canExport)
        let item = model.item(.csv)
        #expect(item.filename == "kasse-ausgaben-2026-10-03.csv")
        #expect(item.contentType == .commaSeparatedText)
        #expect(item.file(at: Self.now).body.components(separatedBy: "\n").count == 4)
    }

    @Test func exportsThePeriodBetweenItsChosenEnds() {
        let model = KasseExportViewModel(store: store)
        model.limitsFrom = true
        model.from = DateWithoutTime(year: 2026, month: 9, day: 1)
        model.limitsTo = true
        model.to = DateWithoutTime(year: 2026, month: 9, day: 30)

        let item = model.item(.json)
        #expect(item.filename == "kasse-ausgaben-2026-09-01_2026-09-30.json")
        #expect(item.contentType == .json)
        let body = item.file(at: Self.now).body
        #expect(body.contains(#""exported_at": "2026-10-03T10:00:00Z""#))
        #expect(body.contains(#""from": "2026-09-01""#))
        #expect(body.contains("Markt"))
        #expect(!body.contains("Konzert"))

        model.limitsTo = false
        #expect(model.item(.csv).filename == "kasse-ausgaben-ab-2026-09-01.csv")
    }

    @Test func theOfferedDatesMoveOnWithTheDayAndAChosenOneStays() {
        var today = Self.today
        let model = KasseExportViewModel(
            store: BudgetStore(budget: RegisterFixture().budget, kasse: Self.kasse, today: { today }))
        model.from = DateWithoutTime(year: 2026, month: 9, day: 1)
        today = DateWithoutTime(year: 2026, month: 10, day: 4)
        model.shown()

        #expect(model.from == DateWithoutTime(year: 2026, month: 9, day: 1))
        #expect(model.to == today)
    }

    @Test func refusesAnEndBeforeTheStart() {
        let model = KasseExportViewModel(store: store)
        model.limitsTo = true
        model.to = DateWithoutTime(year: 2026, month: 9, day: 30)
        #expect(model.periodError == nil)

        model.limitsFrom = true
        model.from = DateWithoutTime(year: 2026, month: 10, day: 1)
        #expect(model.periodError == "„Bis“ liegt vor „Von“.")
        #expect(!model.canExport)
    }

    @Test func handsTheDialogsAFileOfItsFormat() async throws {
        let model = KasseExportViewModel(store: store)
        let csv = model.item(.csv)
        let json = model.item(.json)

        #expect(csv.exportedContentTypes() == [.commaSeparatedText])
        #expect(json.exportedContentTypes() == [.json])
        let data = try await csv.exported(as: .commaSeparatedText)
        #expect(String(decoding: data, as: UTF8.self).hasPrefix("\u{FEFF}ID;Datum;Titel;"))
        #expect(try await json.exported(as: .json).last == UInt8(ascii: "\n"))
    }

    @Test func showsWhySavingFailed() {
        let model = KasseExportViewModel(store: store)
        model.saved(.failure(CocoaError(.fileWriteNoPermission)))
        #expect(model.saveError != nil)

        model.saved(.success(URL(fileURLWithPath: "/tmp/kasse-ausgaben-2026-10-03.csv")))
        #expect(model.saveError == nil)
    }
}

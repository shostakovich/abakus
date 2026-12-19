import AbakusCore
import Foundation
import Testing

@testable import AbakusUI

@MainActor
@Suite struct KasseRatesTests {
    private static let anna = "0190abcd-0000-7000-8000-000000000001"
    private static let today = DateWithoutTime(year: 2026, month: 11, day: 6)

    private let store = BudgetStore(
        budget: RegisterFixture().budget,
        kasse: Kasse(
            participants: [KasseParticipant(id: anna, name: "Anna")],
            expenses: [
                KasseExpense(
                    id: "0190abcd-0000-7000-8000-000000000e12", title: "Tempel", date: today, amount: 32,
                    paidById: anna, originalAmount: 120_000, originalCurrency: "THB", fxRate: "37.5", fxSource: "ecb"),
                KasseExpense(id: "0190abcd-0000-7000-8000-000000000e10", title: "Hotel", date: today, amount: 200),
            ],
            manualRates: [
                KasseManualRate(currency: "CHF", date: DateWithoutTime(year: 2026, month: 10, day: 1), rate: "0.93")
            ]
        ),
        ecbRates: KasseECBRates([
            "USD": ["2026-11-04": "1.1650", "2026-11-05": "1.16"], "THB": ["2026-11-05": "38.123"],
        ]),
        identity: SyncIdentity(participantId: anna, ownsBudget: false), today: { today })

    @Test func showsTheManualRatesTheECBRatesOfTheDeviceAndTheRatesUsedLast() {
        let model = KasseRatesViewModel(store: store)

        #expect(model.manualRates.map(\.rateText) == ["0,93 CHF"])
        #expect(model.manualRates.map(\.dateText) == ["01.10.2026"])
        #expect(
            model.ecbSummary.hasPrefix("Auf diesem Gerät: 3 Kurse für 2 Währungen vom 04.11.2026 bis 05.11.2026."))
        #expect(model.latestECBRates.map(\.rateText) == ["38,123 THB", "1,16 USD"])
        #expect(model.usedRates.map { "\($0.title) \($0.rateText) \($0.sourceText)" } == ["Tempel 37,5 THB EZB"])
        #expect(model.currencies == ["CHF", "THB", "USD"])
    }

    @Test func savingARateListsItAndEmptiesTheForm() {
        let model = KasseRatesViewModel(store: store)
        model.currencyText = "usd"
        model.date = DateWithoutTime(year: 2026, month: 11, day: 1)
        model.rateText = "1,085"
        model.saveClicked()

        #expect(model.errors.isEmpty)
        #expect(model.notice == "Kurs für USD gespeichert.")
        #expect(model.manualRates.map(\.rateText) == ["0,93 CHF", "1,085 USD"])
        #expect(model.currencyText == "")
        #expect(model.rateText == "")
        #expect(store.kasse.rate(of: "USD", on: Self.today, today: Self.today, ecb: store.ecbRates)?.source == .manual)
    }

    @Test func theOfferedDateMovesOnWithTheDayAndAChosenOneStays() {
        var today = Self.today
        let model = KasseRatesViewModel(
            store: BudgetStore(budget: RegisterFixture().budget, kasse: store.kasse, today: { today }))
        today = DateWithoutTime(year: 2026, month: 11, day: 7)
        model.shown()
        #expect(model.date == today)

        model.date = DateWithoutTime(year: 2026, month: 11, day: 1)
        today = DateWithoutTime(year: 2026, month: 11, day: 8)
        model.shown()
        #expect(model.date == DateWithoutTime(year: 2026, month: 11, day: 1))
    }

    @Test func whatDoesNotReadOrTheKasseRefusesStandsAtItsField() {
        let model = KasseRatesViewModel(store: store)
        model.currencyText = "eur"
        model.rateText = "abc"
        model.saveClicked()

        #expect(
            model.errors == [
                .currency: "Für Euro braucht es keinen Kurs.",
                .rate:
                    "Ungültiger Wechselkurs „abc“ – bitte eine Zahl größer als 0 angeben (Einheiten der Währung pro 1 €).",
            ])
        model.rateText = ""
        #expect(model.errors[.rate] == nil)
        #expect(store.kasse.manualRates.count == 1)
    }

    @Test func deletingAsksFirstAndKeepsTheECBRates() throws {
        let model = KasseRatesViewModel(store: store)
        let chf = try #require(model.manualRates.first)
        model.deleteClicked(chf)
        #expect(model.deleteQuestion == "Manuellen Kurs für CHF ab 01.10.2026 löschen?")
        model.cancelDeletion()
        #expect(model.manualRates.count == 1)

        model.deleteClicked(chf)
        model.confirmDeletion()
        #expect(model.manualRates.isEmpty)
        #expect(model.notice == "Manueller Kurs für CHF gelöscht.")
        #expect(model.latestECBRates.count == 2)
    }
}

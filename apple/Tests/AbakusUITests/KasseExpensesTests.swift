import AbakusCore
import Foundation
import Testing

@testable import AbakusUI

@MainActor
@Suite struct KasseExpensesTests {
    private static let anna = "0190abcd-0000-7000-8000-000000000001"
    private static let ben = "0190abcd-0000-7000-8000-000000000002"
    private static let cleo = "0190abcd-0000-7000-8000-000000000003"
    private static let dora = "0190abcd-0000-7000-8000-000000000004"
    /// A Friday.
    private static let today = DateWithoutTime(year: 2026, month: 11, day: 6)

    private static func day(_ day: Int, month: Int = 11, year: Int = 2026) -> DateWithoutTime {
        DateWithoutTime(year: year, month: month, day: day)
    }

    private static func shares(_ amounts: [(String, Decimal)]) -> [KasseShare] {
        amounts.map { KasseShare(participantId: $0.0, amount: $0.1) }
    }

    private static let kasse = Kasse(
        participants: [
            KasseParticipant(id: anna, name: "Anna"), KasseParticipant(id: ben, name: "Ben"),
            KasseParticipant(id: cleo, name: "Cleo"),
            KasseParticipant(id: dora, name: "Dora", archivedAt: .distantPast),
        ],
        categories: [
            KasseCategory(id: "travel", name: "Reise", position: 1),
            KasseCategory(id: "food", name: "Lebensmittel", position: 0),
            KasseCategory(id: "old", name: "Kino", position: 2, archivedAt: .distantPast),
        ],
        expenses: [
            KasseExpense(
                id: "e1", title: "Wochenmarkt", date: day(4), amount: 30.01, categoryId: "food", paidById: anna,
                shares: shares([(anna, 15.01), (ben, 15)])),
            KasseExpense(
                id: "e2", title: "Hotel", date: day(28, month: 10), amount: 36, notes: "Zwei Nächte in Bangkok",
                categoryId: "travel", paidById: ben, originalAmount: 120_000, originalCurrency: "THB",
                shares: shares([(anna, 12), (ben, 12), (cleo, 12)])),
            KasseExpense(
                id: "e3", title: "Rückzahlung", date: day(2), amount: 10, paidById: ben, isReimbursement: true,
                shares: shares([(anna, 10)])),
            KasseExpense(
                id: "e4", title: "Streaming", date: day(1, month: 9), amount: 12, categoryId: "old", paidById: cleo,
                isRecurring: true, shares: shares([(ben, 6), (cleo, 6)])),
            KasseExpense(
                id: "e5", title: "Konzert", date: day(9), amount: 40, paidById: cleo,
                shares: shares([(anna, 10), (ben, 10), (cleo, 10), (dora, 10)])),
        ])

    private func model(
        _ kasse: Kasse = Self.kasse, as participantId: String? = anna
    ) -> KasseExpensesViewModel {
        KasseExpensesViewModel(
            store: BudgetStore(
                budget: RegisterFixture().budget, kasse: kasse,
                identity: SyncIdentity(participantId: participantId, ownsBudget: true), today: { Self.today }))
    }

    @Test func theExpensesStandUnderTheWebsPeriodHeadingsNewestFirst() {
        let sections = model().sections
        #expect(sections.map(\.title) == ["Bevorstehend", "Diese Woche", "Letzter Monat", "Früher in diesem Jahr"])
        #expect(
            sections.map { $0.rows.map(\.title) } == [
                ["Konzert"], ["Wochenmarkt", "Rückzahlung"], ["Hotel"], ["Streaming"],
            ])
    }

    @Test func aRowTellsWhoPaidForWhomAndWhatItChangesInTheReadersBalance() throws {
        let rows = Dictionary(uniqueKeysWithValues: model().sections.flatMap(\.rows).map { ($0.id, $0) })
        let market = try #require(rows["e1"])
        #expect(market.who == "Bezahlt von Anna für Anna, Ben")
        #expect(market.amountText == "30,01\u{a0}€")
        #expect(market.dateText == "04.11.2026")
        #expect(market.balanceText == "Dein Saldo: +15,00\u{a0}€")
        #expect(market.balanceTone == .positive)
        #expect(market.foreignAmountText == nil)
        #expect(!market.isRecurring)

        let hotel = try #require(rows["e2"])
        #expect(hotel.who == "Bezahlt von Ben für Anna, Ben, Cleo")
        #expect(hotel.foreignAmountText == "1.200,00\u{a0}THB")
        #expect(hotel.balanceText == "Dein Saldo: \u{2212}12,00\u{a0}€")
        #expect(hotel.balanceTone == .negative)

        #expect(rows["e3"]?.who == "Ben an Anna")
        #expect(rows["e3"]?.symbol == "banknote")
        #expect(rows["e4"]?.isRecurring == true)
        #expect(rows["e4"]?.balanceText == "Du bist nicht beteiligt")
        #expect(rows["e4"]?.balanceTone == nil)
        #expect(market.symbol == "cart")
        #expect(hotel.symbol == "airplane")
        #expect(rows["e5"]?.symbol == "tag")
        #expect(
            hotel.accessibilityLabel
                == "Hotel, Bezahlt von Ben für Anna, Ben, Cleo, 28.10.2026, 36,00\u{a0}€, 1.200,00\u{a0}THB, "
                + "Dein Saldo: \u{2212}12,00\u{a0}€")
        #expect(rows["e4"]?.accessibilityLabel.hasPrefix("Streaming, Wiederkehrend, ") == true)
    }

    @Test func everybodyIsAlleFromFourActivePeople() {
        var four = Self.kasse.participants
        four[3].archivedAt = nil
        let everybody = Kasse(participants: four, expenses: Self.kasse.expenses)
        #expect(model(everybody).sections.first?.rows.first?.who == "Bezahlt von Cleo für alle")
        #expect(model().sections.first?.rows.first?.who == "Bezahlt von Cleo für Anna, Ben, Cleo, Dora")
    }

    @Test func deinSaldoIsTheReadersBalanceWithTheWebsSentence() {
        let anna = model().balance
        #expect(anna?.amountText == "\u{2212}17,00\u{a0}€")
        #expect(anna?.tone == .negative)
        #expect(anna?.text == "Du schuldest noch Geld.")

        let ben = model(as: Self.ben).balance
        #expect(ben?.amountText == "+3,00\u{a0}€")
        #expect(ben?.tone == .positive)
        #expect(ben?.text == "Du bekommst noch Geld.")

        let even = model(Kasse(participants: Self.kasse.participants)).balance
        #expect(even?.amountText == "0,00\u{a0}€")
        #expect(even?.tone == .zero)
        #expect(even?.text == "Alles ausgeglichen.")

        #expect(model(as: nil).balance == nil)
    }

    @Test func theSearchAndTheFiltersNarrowTheList() {
        let model = model()
        model.search = "bangkok"
        #expect(model.sections.flatMap(\.rows).map(\.id) == ["e2"])
        #expect(model.isFiltering)

        model.search = ""
        model.categoryId = "old"
        #expect(model.sections.flatMap(\.rows).map(\.id) == ["e4"])

        model.categoryId = nil
        model.personId = Self.anna
        #expect(model.sections.flatMap(\.rows).map(\.id) == ["e5", "e1", "e3", "e2"])

        model.search = "nichts"
        #expect(model.sections.isEmpty)
        #expect(model.emptyTitle == "Keine Ausgaben gefunden.")

        model.resetFilter()
        #expect(!model.isFiltering)
        #expect(model.sections.flatMap(\.rows).count == 5)
        #expect(model.emptyTitle == "Noch keine Ausgaben.")
    }

    @Test func aCategoryOrPersonGoneMeanwhileFiltersNothing() {
        let model = model()
        model.categoryId = "merged"
        model.personId = "gone"

        #expect(model.categoryTitle == KasseExpensesViewModel.allCategories)
        #expect(model.personTitle == KasseExpensesViewModel.allPeople)
        #expect(!model.isFiltering)
        #expect(model.sections.flatMap(\.rows).count == 5)
    }

    @Test func theFiltersOfferWhatIsActiveAndWhatIsChosen() {
        let model = model()
        #expect(model.categoryChoices.map(\.name) == ["Lebensmittel", "Reise"])
        #expect(model.personChoices.map(\.name) == ["Anna", "Ben", "Cleo"])

        model.categoryId = "old"
        model.personId = Self.dora
        #expect(model.categoryChoices.map(\.name) == ["Lebensmittel", "Reise", "Kino"])
        #expect(model.personChoices.map(\.name) == ["Anna", "Ben", "Cleo", "Dora"])
        #expect(model.categoryTitle == "Kino")
        #expect(model.personTitle == "Dora")

        model.resetFilter()
        #expect(model.categoryTitle == KasseExpensesViewModel.allCategories)
        #expect(model.personTitle == KasseExpensesViewModel.allPeople)
    }
}

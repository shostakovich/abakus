import AbakusCore
import Foundation
import Testing

@testable import AbakusUI

@MainActor
@Suite struct KasseSettingsPagesTests {
    private static let anna = "0190abcd-0000-7000-8000-000000000001"
    private static let ben = "0190abcd-0000-7000-8000-000000000002"
    private static let cleo = "0190abcd-0000-7000-8000-000000000003"
    private static let today = DateWithoutTime(year: 2026, month: 11, day: 6)

    private static let kasse = Kasse(
        participants: [
            KasseParticipant(id: anna, name: "Anna"), KasseParticipant(id: ben, name: "Ben"),
            KasseParticipant(id: cleo, name: "Cleo", archivedAt: .distantPast),
        ],
        categories: [
            KasseCategory(id: "food", name: "Lebensmittel", position: 10),
            KasseCategory(id: "trip", name: "Reise", position: 20),
            KasseCategory(id: "other", name: "Sonstiges", position: 30),
            KasseCategory(id: "old", name: "Kino", position: 15, archivedAt: .distantPast),
        ],
        expenses: [
            KasseExpense(
                id: "0190abcd-0000-7000-8000-000000000e10", title: "Hotel", date: today, amount: 200,
                categoryId: "trip", paidById: anna,
                shares: [KasseShare(participantId: anna, amount: 100), KasseShare(participantId: ben, amount: 100)]),
            KasseExpense(
                id: "0190abcd-0000-7000-8000-000000000e11", title: "Markt", date: today, amount: 30,
                categoryId: "food", paidById: anna, shares: [KasseShare(participantId: anna, amount: 30)]),
        ])

    private let store = BudgetStore(
        budget: RegisterFixture().budget, kasse: kasse,
        identity: SyncIdentity(participantId: anna, ownsBudget: false), today: { today })

    @Test func theGroupIsNamedKasseUntilItIsRenamed() {
        let model = KasseGroupViewModel(store: store)
        #expect(model.nameText == "Kasse")

        model.nameText = " "
        model.saveClicked()
        #expect(model.error == "Bitte einen Namen für die Gruppe angeben.")

        model.nameText = "WG  Zipfel"
        #expect(model.error == nil)
        model.saveClicked()
        #expect(model.nameText == "WG Zipfel")
        #expect(model.notice == "Gespeichert.")
        #expect(store.kasse.groupName == "WG Zipfel")
        #expect(
            KasseActivityEntry(store.kasse.activities[0], names: [Self.anna: "Anna"]).text
                == "Anna: Gruppe umbenannt: „Kasse“ → „WG Zipfel“")
    }

    @Test func theParticipantsShowTheirExpensesAndBalanceAndTheReader() {
        let model = KasseParticipantsViewModel(store: store)

        #expect(model.active.map(\.name) == ["Anna", "Ben"])
        #expect(model.active.map(\.isReader) == [true, false])
        #expect(model.active.map(\.expensesText) == ["2 Ausgaben", "1 Ausgabe"])
        #expect(model.active.map(\.balanceText) == ["+100,00\u{a0}€", "\u{2212}100,00\u{a0}€"])
        #expect(model.active.map(\.balanceTone) == [.positive, .negative])
        #expect(model.archived.map(\.name) == ["Cleo"])
        #expect(model.archived.map(\.expensesText) == ["0 Ausgaben"])
    }

    @Test func aPersonWithABalanceIsNotArchivedAndOneWithoutComesBack() throws {
        let model = KasseParticipantsViewModel(store: store)
        model.archiveClicked(model.active[1])
        #expect(
            model.notice
                == KasseSettingsNotice(
                    text:
                        "Ben hat noch einen Saldo von \u{2212}100,00\u{a0}€. Bitte erst ausgleichen, dann archivieren.",
                    isError: true))

        model.reactivateClicked(model.archived[0])
        #expect(model.notice == KasseSettingsNotice(text: "„Cleo“ reaktiviert.", isError: false))
        #expect(model.archived.isEmpty)
    }

    @Test func aPersonIsRenamedByTheAlertAndATakenNameIsRefused() throws {
        let model = KasseParticipantsViewModel(store: store)
        model.renameClicked(model.active[1])
        #expect(model.isRenaming)
        #expect(model.renameText == "Ben")

        model.renameText = "cleo"
        model.isRenaming = false
        model.saveRename()
        #expect(model.notice == KasseSettingsNotice(text: "„cleo“ gibt es schon.", isError: true))

        model.renameClicked(model.active[1])
        model.renameText = "Benjamin"
        model.saveRename()
        #expect(model.active.map(\.name) == ["Anna", "Benjamin"])
        #expect(model.notice == KasseSettingsNotice(text: "Gespeichert.", isError: false))

        model.renameClicked(model.active[1])
        model.renameText = "Ben"
        model.cancelRenaming()
        model.saveRename()
        #expect(model.active.map(\.name) == ["Anna", "Benjamin"])
    }

    @Test func theCategoriesMoveWithinTheActiveOnes() throws {
        let model = KasseCategoriesViewModel(store: store)
        #expect(model.active.map(\.name) == ["Lebensmittel", "Reise", "Sonstiges"])
        #expect(model.active.map(\.expensesText) == ["1 Ausgabe", "1 Ausgabe", "0 Ausgaben"])
        #expect(model.active.map(\.symbol) == ["cart", "airplane", "receipt"])
        #expect(model.active.map(\.canMoveUp) == [false, true, true])
        #expect(model.active.map(\.canMoveDown) == [true, true, false])
        #expect(model.archived.map(\.name) == ["Kino"])

        model.moveClicked(model.active[1], .up)
        #expect(model.active.map(\.name) == ["Reise", "Lebensmittel", "Sonstiges"])
        #expect(model.notice == nil)
    }

    @Test func aNewCategoryGoesBeforeSonstigesAndEmptiesTheField() {
        let model = KasseCategoriesViewModel(store: store)
        model.newName = "  Sport "
        model.addClicked()
        #expect(model.active.map(\.name) == ["Lebensmittel", "Reise", "Sport", "Sonstiges"])
        #expect(model.notice == KasseSettingsNotice(text: "Kategorie „Sport“ hinzugefügt.", isError: false))
        #expect(model.newName == "")

        model.newName = "kino"
        model.addClicked()
        #expect(model.newNameError == "Die Kategorie „kino“ gibt es schon.")
        #expect(model.newName == "kino")
        model.newName = "Kinos"
        #expect(model.newNameError == nil)
    }

    @Test func aCategoryIsRenamedArchivedAndBroughtBack() throws {
        let model = KasseCategoriesViewModel(store: store)
        model.renameClicked(model.active[0])
        model.renameText = "Essen"
        model.saveRename()
        model.archiveClicked(model.active[1])
        #expect(model.notice == KasseSettingsNotice(text: "Kategorie „Reise“ archiviert.", isError: false))
        model.reactivateClicked(try #require(model.archived.first { $0.name == "Kino" }))
        #expect(model.notice == KasseSettingsNotice(text: "Kategorie „Kino“ reaktiviert.", isError: false))

        #expect(model.active.map(\.name) == ["Essen", "Kino", "Sonstiges"])
        #expect(model.archived.map(\.name) == ["Reise"])
    }

    @Test func onlyAParticipantChangesTheSettings() {
        let owner = BudgetStore(budget: RegisterFixture().budget, kasse: Self.kasse)
        #expect(!KasseGroupViewModel(store: owner).canChange)
        #expect(!KasseParticipantsViewModel(store: owner).canChange)
        #expect(!KasseCategoriesViewModel(store: owner).canChange)
        #expect(KasseCategoriesViewModel(store: store).canChange)
    }
}

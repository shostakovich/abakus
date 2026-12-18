import AbakusCore
import Foundation
import Testing

@testable import AbakusUI

@MainActor
@Suite struct KasseAreaTests {
    private let fixture = RegisterFixture()
    private let anna = SyncIdentity(participantId: "0190abcd-0000-7000-8000-000000000001", ownsBudget: true)
    private let kasse = Kasse(expenses: [
        KasseExpense(id: "a", title: "Bäcker", date: DateWithoutTime(year: 2026, month: 11, day: 2), amount: 4.5),
        KasseExpense(id: "b", title: "Hotel", date: DateWithoutTime(year: 2026, month: 11, day: 5), amount: 1200),
    ])

    private func app(_ identity: SyncIdentity?, defaults: MemorySettingsStorage? = nil) -> AppModel {
        AppModel(
            store: BudgetStore(budget: fixture.budget, kasse: kasse, identity: identity, today: { editDay }),
            defaults: defaults)
    }

    @Test func theAreasFollowWhoSignedTheDeviceIn() {
        #expect(app(nil).areas == [.finanzen])
        #expect(app(SyncIdentity(participantId: nil, ownsBudget: true)).areas == [.finanzen])
        #expect(app(anna).areas == [.finanzen, .kasse])
        let participant = app(SyncIdentity(participantId: anna.participantId, ownsBudget: false))
        #expect(participant.areas == [.kasse])
        #expect(participant.navigation.selection == .kasseExpenses)
    }

    @Test func anAreaTheDeviceNoLongerHoldsGivesWayToTheOtherOne() throws {
        let app = app(anna)
        let tabs = TouchNavigation(app: app)
        app.switchArea(to: .kasse)
        #expect(tabs.tab == .kasseExpenses)

        try app.store.identify(SyncIdentity(participantId: nil, ownsBudget: true))
        #expect(app.area == .finanzen)
        #expect(tabs.area == .finanzen)
        #expect(!app.holdsNoArea)

        let participant = self.app(SyncIdentity(participantId: anna.participantId, ownsBudget: false))
        try participant.store.identify(SyncIdentity(participantId: nil, ownsBudget: false))
        #expect(participant.areas.isEmpty)
        #expect(participant.holdsNoArea)
    }

    @Test func theKassesFormAndItsQuestionsCloseWhenTheDeviceLosesTheKasse() throws {
        let app = app(anna)
        app.switchArea(to: .kasse)
        app.kasse.expenseClicked("b")
        app.kasse.deleteClicked()
        #expect(app.presentedDialogs.count == 1)

        try app.store.identify(SyncIdentity(participantId: nil, ownsBudget: true))

        #expect(app.kasse.form == nil)
        #expect(app.presentedDialogs.isEmpty)
        #expect(!TouchNavigation(app: app).showsSheet)
    }

    @Test func signingOutClosesTheKassesForm() throws {
        let store = try BudgetStore.open(BudgetDatabase(), today: { editDay })
        try store.identify(anna)
        let app = AppModel(store: store, defaults: nil)
        app.switchArea(to: .kasse)
        app.kasse.addExpenseClicked()
        try #require(app.kasse.form).title = "Bäcker"

        try app.store.signOut()

        #expect(app.kasse.form == nil)
    }

    @Test func aDeviceWithTheKasseOnlyNeverOpensFinanzen() {
        let app = app(SyncIdentity(participantId: anna.participantId, ownsBudget: false))
        let tabs = TouchNavigation(app: app)

        app.goToBudget()
        app.goToAccounts()
        tabs.goToBudget()
        tabs.goToAccounts()
        tabs.select(.accounts)

        #expect(app.navigation.selection == .kasseExpenses)
        #expect(tabs.tab == .kasseExpenses)
        #expect(tabs.area == .kasse)
    }

    @Test func theMacSwitchesToTheKasseAndBackToWhereFinanzenWasLeft() {
        let app = app(anna)
        app.navigation.selection = .account(fixture.tagesgeld)

        app.switchArea(to: .kasse)
        #expect(app.navigation.selection == .kasseExpenses)
        #expect(app.area == .kasse)
        #expect(!app.showsRegister)
        #expect(app.selectionTitle == "Ausgaben")

        app.switchArea(to: .finanzen)
        #expect(app.navigation.selection == .account(fixture.tagesgeld))
    }

    @Test func theKasseComesBackOnThePageItWasLeftOn() {
        let app = app(anna)
        app.switchArea(to: .kasse)
        app.navigation.selection = .kasseBalances
        #expect(app.selectionTitle == "Salden")
        app.navigation.selection = .kasseActivity
        #expect(app.selectionTitle == "Aktivität")

        app.switchArea(to: .finanzen)
        app.switchArea(to: .kasse)
        #expect(app.navigation.selection == .kasseActivity)
        #expect(!app.showsRegister)
    }

    @Test func theMacOpensOnTheKasseWhereItWasLeft() {
        let defaults = MemorySettingsStorage()
        app(anna, defaults: defaults).switchArea(to: .kasse)
        #expect(app(anna, defaults: defaults).navigation.selection == .kasseExpenses)
        #expect(app(nil, defaults: defaults).navigation.selection != .kasseExpenses)
        let left = app(anna, defaults: defaults)
        left.navigation.selection = .kasseBalances
        #expect(app(anna, defaults: defaults).navigation.selection == .kasseBalances)
        let participant = SyncIdentity(participantId: anna.participantId, ownsBudget: false)
        #expect(app(participant, defaults: defaults).navigation.selection == .kasseBalances)
    }

    @Test func theDockHoldsTheShownAreasTabsAndTheSettings() {
        let app = app(anna)
        let tabs = TouchNavigation(app: app)
        #expect(tabs.tabs == [.budget, .accounts, .settings])
        tabs.select(.accounts)

        tabs.switchArea(to: .kasse)
        #expect(tabs.tab == .kasseExpenses)
        #expect(tabs.tabs == [.kasseExpenses, .kasseBalances, .kasseActivity, .settings])
        #expect(app.navigation.selection == .kasseExpenses)
        #expect(!tabs.canAddTransaction)
        tabs.select(.kasseBalances)
        #expect(app.navigation.selection == .kasseBalances)
        tabs.select(.kasseActivity)
        #expect(app.navigation.selection == .kasseActivity)
        tabs.select(.kasseBalances)

        tabs.select(.settings)
        #expect(tabs.area == .kasse)
        tabs.switchArea(to: .finanzen)
        #expect(tabs.tab == .accounts)
        tabs.goToBudget()
        #expect(tabs.area == .finanzen)
        #expect(tabs.tab == .budget)
        tabs.switchArea(to: .kasse)
        #expect(tabs.tab == .kasseBalances)
    }

    @Test func theTabsOpenOnTheKassePageLastShown() {
        let defaults = MemorySettingsStorage()
        TouchNavigation(app: app(anna, defaults: defaults)).select(.kasseActivity)
        let tabs = TouchNavigation(app: app(anna, defaults: defaults))
        #expect(tabs.tab == .kasseActivity)
        #expect(tabs.area == .kasse)
    }

    @Test func theTabsOpenInTheAreaLastShown() {
        let defaults = MemorySettingsStorage()
        do {
            let tabs = TouchNavigation(app: app(anna, defaults: defaults))
            tabs.switchArea(to: .kasse)
            tabs.select(.settings)
        }
        let tabs = TouchNavigation(app: app(anna, defaults: defaults))
        #expect(tabs.tab == .settings)
        #expect(tabs.area == .kasse)
        let owner = TouchNavigation(app: app(nil, defaults: defaults))
        #expect(owner.area == .finanzen)
    }
}

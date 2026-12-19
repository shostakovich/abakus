import Foundation

extension AppModel {
    public func goToBudget() {
        guard areas.contains(.finanzen) else { return }
        navigation.selection = .budget
    }

    /// View › "Zu den Konten": back from Budget to the register last shown.
    public func goToAccounts() {
        guard areas.contains(.finanzen), !navigation.selection.showsRegister else { return }
        navigation.selection = lastRegisterSelection.flatMap(stillShown) ?? Self.defaultSelection(in: store.budget)
    }

    /// An account deleted meanwhile shows no more.
    func stillShown(_ selection: SidebarSelection) -> SidebarSelection? {
        if case .account(let id) = selection, store.budget.account(withId: id) == nil { return nil }
        return selection
    }

    /// iPhone and iPad: a sheet of the budget or the register is up; the app's sheets wait until it is gone.
    public var showsScreenSheet: Bool {
        let registerSheet = register.isSchedulerVisible || register.reconciliation.statementForm != nil
        return register.editor != nil || budget.showsTouchCallout || (showsRegister && registerSheet)
    }

    /// The register's toolbar and Buchungen menu exist only while it shows an account.
    public var showsRegister: Bool { navigation.selection != .budget && register.accountKey != nil }

    /// The register's „…“ menu on iPhone and iPad offers "Konto bearbeiten" only for a single account.
    public var showsAccountProperties: Bool { register.account != nil }

    public func accountPropertiesClicked() {
        guard let account = register.account else { return }
        accounts.editAccountRequested(account.id)
    }
}

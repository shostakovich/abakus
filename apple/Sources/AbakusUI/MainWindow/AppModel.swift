import AbakusCore
import Foundation
import Observation

enum SaveErrorChoice: Hashable, Sendable {
    case retry, close
}

@MainActor
@Observable
public final class AppModel {
    public let store: BudgetStore
    public let navigation: NavigationState
    public let sidebar: SidebarViewModel
    public let register: RegisterViewModel
    public let budget: BudgetViewModel
    public let kasse: KasseExpensesViewModel
    public let kasseBalances: KasseBalancesViewModel
    public let kasseActivity: KasseActivityViewModel
    public let kasseSettings: KasseSettingsModels
    public let accounts: AccountsController
    public let dialogs = DialogStack()
    public internal(set) var payeeSettings: PayeeSettingsModel?
    public let sync: BudgetSync?
    public let syncSettings: SyncSettingsModel?
    @ObservationIgnored var lastUsedPayeeId: String?
    @ObservationIgnored let preferences: (any SettingsStorage)?
    @ObservationIgnored let settings: BudgetSettings?
    private var acknowledgedSaveFailures = 0
    @ObservationIgnored private let saveErrorId = UUID()
    @ObservationIgnored private var lastDate: DateWithoutTime
    @ObservationIgnored var lastRegisterSelection: SidebarSelection?
    @ObservationIgnored private var lastFinanzenSelection: SidebarSelection?
    @ObservationIgnored private var lastKasseSelection: SidebarSelection = .kasseExpenses

    public init(
        store: BudgetStore, selection: SidebarSelection? = nil,
        defaults: (any SettingsStorage)? = UserDefaults.standard, sync: BudgetSync? = nil, device: DeviceKind = .mac
    ) {
        self.store = store
        self.sync = sync
        syncSettings = sync.map { SyncSettingsModel(sync: $0, device: device) }
        let settings = defaults.map { BudgetSettings(storage: $0, store: store) }
        self.settings = settings
        let budgetSettings = BudgetViewSettings(budget: settings, app: defaults)
        let areas = AppArea.available(to: store.identity)
        let lastKasse = budgetSettings.lastKasseSelection
        let initial =
            selection
            ?? (areas.contains(.kasse) && (lastKasse != nil || !areas.contains(.finanzen))
                ? lastKasse ?? .kasseExpenses
                : budgetSettings.opensOnBudget ? .budget : Self.defaultSelection(in: store.budget))
        navigation = NavigationState(selection: initial)
        if initial.showsRegister { lastRegisterSelection = initial }
        if initial.area == .finanzen { lastFinanzenSelection = initial } else { lastKasseSelection = initial }
        sidebar = SidebarViewModel(store: store, navigation: navigation, defaults: defaults, budgetSettings: settings)
        register = RegisterViewModel(store: store, navigation: navigation, dialogs: dialogs)
        budget = BudgetViewModel(store: store, navigation: navigation, dialogs: dialogs, settings: budgetSettings)
        kasse = KasseExpensesViewModel(store: store, dialogs: dialogs)
        kasseBalances = KasseBalancesViewModel(store: store, expenses: kasse)
        kasseActivity = KasseActivityViewModel(store: store, expenses: kasse)
        kasseSettings = KasseSettingsModels(store: store)
        if let settings { register.restoreViewStates(from: RegisterViewStateStore(settings: settings)) }
        sidebar.sync = sync
        sidebar.device = device
        accounts = AccountsController(store: store, navigation: navigation, dialogs: dialogs)
        accounts.sidebar = sidebar
        lastDate = store.today()
        preferences = defaults
        register.autoFillSettings = AutoFillPreferences.load(from: defaults)
        register.isAppModalOpen = { [weak self] in self?.isAppModalOpen ?? false }
        budget.isAppModalOpen = { [weak self] in self?.isAppModalOpen ?? false }
        register.onEditPayees = { [weak self] name in self?.openPayeeSettings(payeeName: name) }
        register.onEditAccount = { [weak self] in self?.accountPropertiesClicked() }
        store.onReceive = { [weak self] in
            self?.register.endEditsOvertakenByChanges()
            self?.followAreas()
        }
        budget.callouts.onShowTransaction = { [weak self] id in self?.register.showTransaction(id) }
        kasse.onShowTransaction = { [weak self] id in self?.register.showTransaction(id) }
        budget.callouts.onShowInAccountView = { [weak self] filter in self?.register.showFilteredView(filter) }
        budget.onShowAllAccounts = { [weak self] filter in self?.register.showAllAccounts(in: filter) }
        register.isTouch = device != .mac
        navigation.onSelectionChange { [weak self] old, new in
            guard let self else { return }
            if old == .budget { budget.leave() }
            if new.showsRegister { lastRegisterSelection = new }
            if new.area == .finanzen { lastFinanzenSelection = new } else { lastKasseSelection = new }
            budgetSettings.shown(new)
        }
    }

    /// The areas this device holds, by who signed it in; with more than one a switch tops the sidebar or the screen.
    public var areas: [AppArea] { AppArea.available(to: store.identity) }

    public var area: AppArea { navigation.selection.area }

    /// Signed in but holding no area, as when the device's user was archived and does not own the budget.
    public var holdsNoArea: Bool { !showsSignIn && areas.isEmpty }

    /// An area the device no longer holds, as its user was archived, gives way to the first one it still holds.
    func followAreas() {
        if !areas.contains(.kasse) { kasse.close() }
        guard !areas.contains(area), let first = areas.first else { return }
        switchArea(to: first)
    }

    /// Each area comes back where it was left.
    public func switchArea(to area: AppArea) {
        guard area != self.area else { return }
        switch area {
        case .finanzen:
            navigation.selection = lastFinanzenSelection.flatMap(stillShown) ?? Self.defaultSelection(in: store.budget)
        case .kasse: navigation.selection = lastKasseSelection
        }
    }

    var isAppModalOpen: Bool {
        accounts.isPresenting || saveErrorDialog != nil || register.isClosedAccountsListShown || payeeSettings != nil
            || kasse.form != nil
    }

    /// An unsigned device has no budget: only the sign-in shows, and signing out returns to it.
    public var showsSignIn: Bool { sync?.status == .notSignedIn }

    public var selectionTitle: String {
        switch navigation.selection {
        case .budget: "Budget"
        case .allAccounts: Account.allAccountsName
        case .account(let id): store.budget.account(withId: id)?.name ?? ""
        case .kasseExpenses: KasseExpensesViewModel.title
        case .kasseBalances: KasseBalancesViewModel.title
        case .kasseActivity: KasseActivityViewModel.title
        }
    }

    /// Quitting waits while an open edit or the budget cannot be saved.
    public func commitBeforeQuit() -> Bool {
        guard budget.commitEdit() else { return false }
        register.editor?.commitForQuit()
        register.scheduler.editor?.commitForQuit()
        guard register.editor == nil && register.scheduler.editor == nil else { return false }
        if store.hasUnsavedChanges { store.retrySave() }
        return !store.hasUnsavedChanges
    }

    /// The system may end an app in the background; the sheets stay open for the return.
    public func enteredBackground() {
        budget.commitEdit()
        if store.hasUnsavedChanges { store.retrySave() }
        sync?.stop()
    }

    /// Every failed write shows an error dialog, here with a retry.
    public var saveErrorDialog: PresentedDialog? {
        guard store.saveFailures > acknowledgedSaveFailures, let error = store.lastSaveError else { return nil }
        let dialog = TaskDialog<SaveErrorChoice>(
            title: "Fehler", instruction: "Das Budget ließ sich nicht sichern.",
            content: "Etwas hindert Abakus am Sichern.<br/><br/>" + error,
            buttons: [.init(.retry, title: "Erneut versuchen", isDefault: true), .init(.close, title: "Schließen")],
            dismissal: .close)
        return PresentedDialog(dialog, id: saveErrorId) { [weak self] answer in
            guard let self else { return }
            acknowledgedSaveFailures = store.saveFailures
            if answer.choice == .retry { store.retrySave() }
        }
    }

    /// The save error covers every other dialog.
    package var presentedDialogs: [PresentedDialog] {
        dialogs.presented + [saveErrorDialog].compactMap(\.self)
    }

    public func dateChecked(today: DateWithoutTime) {
        let days = lastDate.days(until: today)
        lastDate = today
        guard days > 0 else { return }
        store.enterDueScheduledTransactions(today: today)
        register.endEditsOvertakenByChanges()
    }

    public func runDateTimer() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(5))
            dateChecked(today: store.today())
        }
    }

    public static func defaultSelection(in budget: Budget) -> SidebarSelection {
        budget.accounts(in: .budgetAccounts).first.map { .account($0.id) } ?? .allAccounts
    }
}

import AbakusCore
import AbakusUI
import AppKit
import SwiftUI

public enum MainWindowMetrics {
    public static let defaultSize = CGSize(width: 1020, height: 700)
    public static let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]

    /// The 800×550 minimum covers the whole window, title bar included.
    @MainActor public static var minimumContentSize: CGSize {
        let frame = NSRect(origin: .zero, size: CGSize(width: 800, height: 550))
        return NSWindow.contentRect(forFrameRect: frame, styleMask: styleMask).size
    }
}

public struct MainWindowContent: View {
    let model: AppModel
    @State private var columnVisibility = NavigationSplitViewVisibility.all

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        if model.showsSignIn, let syncSettings = model.syncSettings {
            SignInView(model: syncSettings)
        } else if model.holdsNoArea, let syncSettings = model.syncSettings {
            NoAreaView(model: syncSettings)
        } else {
            budgetWindow
        }
    }

    private var budgetWindow: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                model: model.sidebar, areas: model.areas, onSwitchArea: model.switchArea,
                onAddAccount: model.accounts.addAccountClicked,
                onEditAccount: model.accounts.editAccountRequested
            )
            // A column width only takes effect on the column's root view.
            .modifier(SidebarWidth(isFullView: model.sidebar.isFullView))
        } detail: {
            MainPanel(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The narrow mode replaces hiding the sidebar.
        .onChange(of: columnVisibility) { columnVisibility = .all }
        .tint(ThemeColor.accent)
        .overlayPreferenceValue(SidebarRowAnchorKey.self) { anchors in
            AccountEditLayer(controller: model.accounts, anchors: anchors)
        }
        .overlayPreferenceValue(BudgetPopupAnchorKey.self) { anchor in
            if model.navigation.selection == .budget {
                BudgetCalloutLayer(model: model.budget, anchor: anchor)
            }
        }
        .overlayPreferenceValue(BudgetAmountErrorAnchorKey.self) { anchor in
            if model.navigation.selection == .budget, let anchor, let error = model.budget.editor?.error {
                BudgetAmountErrorBubble(error: error, anchor: anchor)
            }
        }
        .sheet(item: Binding(get: { model.sheet }, set: { _ in })) { sheet in
            AppSheetView(model: model, sheet: sheet)
        }
        .background { DialogHost(dialogs: model.presentedDialogs) }
        .task { await model.runDateTimer() }
    }
}

struct MainPanel: View {
    let model: AppModel

    var body: some View {
        if model.navigation.selection == .budget {
            BudgetView(model: model.budget)
        } else if model.navigation.selection == .kasseExpenses {
            KasseExpensesView(model: model.kasse)
        } else if model.navigation.selection == .kasseBalances {
            KasseBalancesView(model: model.kasseBalances)
        } else if model.navigation.selection == .kasseActivity {
            KasseActivityView(model: model.kasseActivity)
        } else if model.showsRegister {
            RegisterView(model: model.register)
        } else {
            RegisterPlaceholder(title: model.selectionTitle)
        }
    }
}

struct AppSheetView: View {
    let model: AppModel
    let sheet: AppSheet

    var body: some View {
        switch sheet {
        case .addCategory(let request): AddCategorySheet(request: request)
        case .payeeSettings(let payees): PayeeSettingsSheet(model: payees)
        case .statement(let form): StatementSheet(model: model.register, form: form)
        case .addAccount(let form): AddAccountSheet(controller: model.accounts, form: form)
        case .closedAccounts: ClosedAccountsSheet(register: model.register)
        case .scheduled(let editor): ScheduledTransactionSheet(scheduler: model.register.scheduler, editor: editor)
        case .kasseExpense(let form): KasseExpenseSheet(model: model.kasse, form: form)
        }
    }
}

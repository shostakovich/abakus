import AbakusCore
import AbakusUI
import SwiftUI

/// The shown area's entries, with a switch of the areas on top while there are two.
public struct SidebarView: View {
    let model: SidebarViewModel
    var areas: [AppArea] = [.finanzen]
    var onSwitchArea: (AppArea) -> Void = { _ in }
    var onAddAccount: () -> Void = {}
    var onEditAccount: (String) -> Void = { _ in }
    @Environment(\.colorScheme) private var colorScheme

    public init(
        model: SidebarViewModel, areas: [AppArea] = [.finanzen], onSwitchArea: @escaping (AppArea) -> Void = { _ in },
        onAddAccount: @escaping () -> Void = {}, onEditAccount: @escaping (String) -> Void = { _ in }
    ) {
        self.model = model
        self.areas = areas
        self.onSwitchArea = onSwitchArea
        self.onAddAccount = onAddAccount
        self.onEditAccount = onEditAccount
    }

    private var area: AppArea { model.navigation.selection.area }

    /// Where a popover stands while its sidebar row or header is not laid out: below the toolbar.
    static func fallbackAnchor(in proxy: GeometryProxy) -> CGRect {
        CGRect(x: 0, y: proxy.safeAreaInsets.top, width: 150, height: 0)
    }

    public var body: some View {
        ScrollViewReader { proxy in
            List(selection: selection) {
                switch area {
                case .finanzen: finanzen
                case .kasse: kasse
                }
            }
            .onChange(of: model.revealRequest) { _, request in
                if let request { proxy.scrollTo(request.selection) }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            if areas.count > 1 { areaSwitch }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SidebarFooter(model: model, onAddAccount: area == .finanzen ? onAddAccount : nil)
        }
        .environment(\.sidebarColors, colors)
        .environment(\.colorScheme, .dark)
        .background(colors.background)
        .toolbar(removing: .sidebarToggle)
    }

    private var areaSwitch: some View {
        Picker(AppArea.switchTitle, selection: Binding(get: { area }, set: { onSwitchArea($0) })) {
            ForEach(areas, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var kasse: some View {
        kasseEntry(KasseExpensesViewModel.title, "receipt", .kasseExpenses)
        kasseEntry(KasseBalancesViewModel.title, KasseSymbol.balance, .kasseBalances)
        kasseEntry(KasseActivityViewModel.title, KasseSymbol.activity, .kasseActivity)
    }

    private func kasseEntry(_ title: String, _ symbol: String, _ selection: SidebarSelection) -> some View {
        Label {
            Text(title).lineLimit(1).foregroundStyle(colors.content)
        } icon: {
            SidebarIcon(systemName: symbol)
        }
        .tag(selection)
    }

    @ViewBuilder
    private var finanzen: some View {
        sections
        ForEach(model.groupPanels) { panel in
            Section(isExpanded: expansion(of: panel.group)) {
                ForEach(panel.rows) { row in
                    SidebarAccountRowView(row: row, showsBalance: model.isFullView)
                        .tag(SidebarSelection.account(row.id))
                        .id(SidebarSelection.account(row.id))
                        .onSecondaryClick { _ in
                            onEditAccount(row.id)
                            return []
                        }
                        .anchorPreference(key: SidebarRowAnchorKey.self, value: .bounds) { [row.id: $0] }
                }
                .onMove { model.moveAccount(in: panel.group, from: $0, to: $1) }
            } header: {
                SidebarGroupHeader(panel: panel, showsTotal: model.isFullView)
            }
        }
    }

    @ViewBuilder
    private var sections: some View {
        let titles = model.sectionTitles
        Label {
            Text(titles.budget).lineLimit(1).foregroundStyle(colors.content)
        } icon: {
            SidebarIcon(systemName: "chart.pie.fill")
        }
        .tag(SidebarSelection.budget)
        .id(SidebarSelection.budget)
        Label {
            Text(titles.allAccounts).lineLimit(1).foregroundStyle(colors.content)
        } icon: {
            SidebarIcon(systemName: "building.columns.fill")
        }
        .tag(SidebarSelection.allAccounts)
    }

    private var colors: SidebarColors { SidebarColors(colorScheme) }

    private var selection: Binding<SidebarSelection?> {
        Binding {
            model.navigation.selection
        } set: { selection in
            if let selection { model.select(selection) }
        }
    }

    private func expansion(of group: SidebarGroup) -> Binding<Bool> {
        Binding {
            !model.collapsedGroups.contains(group)
        } set: { expanded in
            model.setGroup(group, expanded: expanded)
        }
    }
}

/// The narrow mode is a width of its own; the wide one stays resizable.
struct SidebarWidth: ViewModifier {
    let isFullView: Bool

    func body(content: Content) -> some View {
        content.navigationSplitViewColumnWidth(
            min: isFullView ? 220 : 150, ideal: isFullView ? 260 : 150, max: isFullView ? 400 : 150)
    }
}

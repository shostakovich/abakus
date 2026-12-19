#if os(iOS)
    import AbakusUI
    import SwiftUI

    /// The Kasse's Ausgaben: "Dein Saldo" on top, then the expenses under period headings as phone cards, which open
    /// the expense; the search stays in view under the title, the filters are a menu in the bar.
    struct KasseExpensesScreen: View {
        @Bindable var model: KasseExpensesViewModel

        var body: some View {
            let sections = model.sections
            List {
                if let balance = model.balance {
                    Section { KasseBalanceView(balance: balance) }
                }
                ForEach(sections) { section in
                    Section {
                        ForEach(section.rows) { row in
                            Button {
                                model.expenseClicked(row.id)
                            } label: {
                                KasseExpenseCard(row: row)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text(section.title)
                    }
                }
                if sections.isEmpty {
                    emptyState
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .readableListWidth()
            .searchable(
                text: $model.search, placement: .navigationBarDrawer(displayMode: .always),
                prompt: KasseExpensesViewModel.searchPrompt
            )
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { filterMenu }
            }
            .navigationTitle(KasseExpensesViewModel.title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollsUnderDock()
        }

        private var filterMenu: some View {
            let isFiltered = model.categoryId != nil || model.personId != nil
            return Menu {
                KasseFilterPickers(model: model).pickerStyle(.menu)
                if model.isFiltering {
                    Button(KasseExpensesViewModel.resetFilterTitle, systemImage: "xmark", action: model.resetFilter)
                }
            } label: {
                Label("Filter", systemImage: "line.3.horizontal.decrease")
                    .symbolVariant(isFiltered ? .circle.fill : .none)
            }
            .accessibilityValue(isFiltered ? "\(model.categoryTitle), \(model.personTitle)" : "")
        }

        private var emptyState: some View {
            ContentUnavailableView {
                Label(model.emptyTitle, systemImage: "receipt")
            } actions: {
                if model.isFiltering {
                    Button(KasseExpensesViewModel.resetFilterTitle, action: model.resetFilter)
                }
            }
        }
    }

    /// An expense as a phone card: title and amount, who paid for whom with the original amount, then the date and
    /// the reader's balance.
    private struct KasseExpenseCard: View {
        let row: KasseExpenseRow

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: row.symbol)
                    .foregroundStyle(ThemeColor.accent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        KasseRowTitle(row: row)
                        Spacer(minLength: 8)
                        Text(row.amountText).fontWeight(.semibold).monospacedDigit()
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.who).lineLimit(1)
                        Spacer(minLength: 8)
                        if let foreign = row.foreignAmountText {
                            Text(foreign).monospacedDigit()
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(ThemeColor.secondaryText)
                    HStack(spacing: 0) {
                        Text(row.dateText).monospacedDigit()
                        Text(" · ")
                        KasseRowBalance(row: row)
                    }
                    .lineLimit(1)
                    .font(.subheadline)
                    .foregroundStyle(ThemeColor.secondaryText)
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.accessibilityLabel)
        }
    }
#endif

import AbakusUI
import SwiftUI

/// The Kasse's Ausgaben: "Dein Saldo", the search with its filters, then the expenses under period headings; "+" in
/// the toolbar adds an expense and a double click opens one.
struct KasseExpensesView: View {
    @Bindable var model: KasseExpensesViewModel
    @State private var selection: String?

    var body: some View {
        let sections = model.sections
        VStack(spacing: 0) {
            header
            Divider()
            if sections.isEmpty {
                emptyState
            } else {
                List(selection: $selection) {
                    ForEach(sections) { section in
                        Section(section.title) {
                            ForEach(section.rows) { KasseExpenseLine(row: $0).tag($0.id) }
                        }
                    }
                }
                .contextMenu(forSelectionType: String.self) { _ in
                } primaryAction: { ids in
                    if let id = ids.first { model.expenseClicked(id) }
                }
            }
        }
        .navigationTitle(KasseExpensesViewModel.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(KasseExpenseForm.newTitle, systemImage: "plus", action: model.addExpenseClicked)
                    .disabled(!model.canAddExpense)
                    .help(KasseExpenseForm.newTitle)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let balance = model.balance {
                KasseBalanceView(balance: balance).frame(maxWidth: 320)
            }
            HStack(spacing: 8) {
                KasseSearchField(text: $model.search, prompt: KasseExpensesViewModel.searchPrompt)
                    .frame(minWidth: 180, maxWidth: 360)
                KasseFilterPickers(model: model)
                    .labelsHidden()
                    .fixedSize()
                if model.isFiltering {
                    Button(KasseExpensesViewModel.resetFilterTitle, action: model.resetFilter)
                        .buttonStyle(.link)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(model.emptyTitle, systemImage: "receipt")
        } actions: {
            if model.isFiltering {
                Button(KasseExpensesViewModel.resetFilterTitle, action: model.resetFilter)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// One expense: its symbol, the title, who paid for whom and the reader's balance, then the amounts and the date.
private struct KasseExpenseLine: View {
    let row: KasseExpenseRow

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: row.symbol)
                .font(.title3)
                .foregroundStyle(ThemeColor.accent)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                KasseRowTitle(row: row)
                Text(row.who).lineLimit(1)
                    .foregroundStyle(ThemeColor.secondaryText)
                KasseRowBalance(row: row)
                    .foregroundStyle(ThemeColor.secondaryText)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.amountText).fontWeight(.semibold)
                if let foreign = row.foreignAmountText {
                    Text(foreign).foregroundStyle(ThemeColor.secondaryText)
                }
                Text(row.dateText).foregroundStyle(ThemeColor.secondaryText)
            }
            .monospacedDigit()
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
    }
}

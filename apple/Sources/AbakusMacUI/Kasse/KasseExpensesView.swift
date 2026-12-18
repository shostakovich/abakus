import AbakusUI
import SwiftUI

/// The Kasse's Ausgaben: one line per expense with its date, title and amount.
struct KasseExpensesView: View {
    let model: KasseExpensesViewModel

    var body: some View {
        let rows = model.rows
        Group {
            if rows.isEmpty {
                ContentUnavailableView(KasseExpensesViewModel.emptyTitle, systemImage: "receipt")
            } else {
                List(rows) { row in
                    HStack(spacing: 16) {
                        Text(row.dateText).monospacedDigit().foregroundStyle(ThemeColor.secondaryText)
                        Text(row.title).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(row.amountText).monospacedDigit()
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.accessibilityLabel)
                }
            }
        }
        .navigationTitle(KasseExpensesViewModel.title)
    }
}

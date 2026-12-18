#if os(iOS)
    import AbakusUI
    import SwiftUI

    /// The Kasse's Ausgaben as two-line rows: title and amount, then the date.
    struct KasseExpensesScreen: View {
        let model: KasseExpensesViewModel

        var body: some View {
            let rows = model.rows
            List(rows) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.title).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(row.amountText).monospacedDigit()
                    }
                    Text(row.dateText)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(ThemeColor.secondaryText)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.accessibilityLabel)
            }
            .listStyle(.plain)
            .overlay {
                if rows.isEmpty {
                    ContentUnavailableView(KasseExpensesViewModel.emptyTitle, systemImage: "receipt")
                }
            }
            .readableListWidth()
            .navigationTitle(KasseExpensesViewModel.title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollsUnderDock()
        }
    }
#endif

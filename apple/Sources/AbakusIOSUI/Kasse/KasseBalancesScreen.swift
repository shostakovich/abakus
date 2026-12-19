#if os(iOS)
    import AbakusUI
    import SwiftUI

    /// The Kasse's Salden: each person's balance as a bar to either side of zero, then the suggested reimbursements,
    /// each with "Als erstattet markieren", which opens it filled.
    struct KasseBalancesScreen: View {
        let model: KasseBalancesViewModel

        var body: some View {
            let reimbursements = model.reimbursements
            List {
                Section {
                    ForEach(model.rows) { KasseBalanceLine(row: $0) }
                } header: {
                    Text(KasseBalancesViewModel.chartTitle)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        KasseBalanceLegend()
                        Text(KasseBalancesViewModel.chartSubtitle)
                    }
                }
                Section {
                    if reimbursements.isEmpty {
                        Label(KasseBalancesViewModel.settledTitle, systemImage: KasseSymbol.balance)
                            .foregroundStyle(ThemeColor.secondaryText)
                    }
                    ForEach(reimbursements) { reimbursement in
                        KasseReimbursementCard(reimbursement: reimbursement, canSettle: model.canSettle) {
                            model.settleClicked(reimbursement)
                        }
                    }
                } header: {
                    Text(KasseBalancesViewModel.reimbursementsTitle)
                } footer: {
                    Text(KasseBalancesViewModel.reimbursementsHint)
                }
            }
            .listStyle(.insetGrouped)
            .readableListWidth()
            .navigationTitle(KasseBalancesViewModel.title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollsUnderDock()
        }
    }

    /// A person's name and balance above their bar.
    private struct KasseBalanceLine: View {
        let row: KasseBalanceRow

        var body: some View {
            VStack(spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    KasseBalanceName(row: row)
                    Spacer(minLength: 8)
                    KasseBalanceAmount(row: row)
                }
                KasseBalanceBar(row: row)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.accessibilityLabel)
        }
    }

    /// "Ben schuldet Anna" with the amount, then "Als erstattet markieren".
    private struct KasseReimbursementCard: View {
        let reimbursement: KasseReimbursementRow
        let canSettle: Bool
        let onSettle: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(reimbursement.title)
                    Spacer(minLength: 8)
                    Text(reimbursement.amountText).fontWeight(.semibold).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                Button(KasseBalancesViewModel.settleTitle, action: onSettle)
                    .buttonStyle(.bordered)
                    .disabled(!canSettle)
            }
            .padding(.vertical, 4)
        }
    }
#endif

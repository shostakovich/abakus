import AbakusUI
import SwiftUI

/// The Kasse's Salden: each person's balance as a bar to either side of zero, then the suggested reimbursements, each
/// with "Als erstattet markieren", which opens it filled.
struct KasseBalancesView: View {
    let model: KasseBalancesViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                balances
                reimbursements
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(KasseBalancesViewModel.title)
    }

    private var balances: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading(KasseBalancesViewModel.chartTitle, KasseBalancesViewModel.chartSubtitle)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                ForEach(model.rows) { row in
                    GridRow {
                        KasseBalanceName(row: row).frame(maxWidth: 160, alignment: .leading)
                        KasseBalanceBar(row: row)
                        KasseBalanceAmount(row: row).gridColumnAlignment(.trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.accessibilityLabel)
                }
            }
            KasseBalanceLegend()
        }
    }

    private var reimbursements: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading(KasseBalancesViewModel.reimbursementsTitle, KasseBalancesViewModel.reimbursementsHint)
            let reimbursements = model.reimbursements
            if reimbursements.isEmpty {
                Label(KasseBalancesViewModel.settledTitle, systemImage: KasseSymbol.balance)
                    .foregroundStyle(ThemeColor.secondaryText)
            } else {
                VStack(spacing: 0) {
                    ForEach(reimbursements) { reimbursement in
                        if reimbursement.id > 0 { Divider() }
                        line(reimbursement)
                    }
                }
            }
        }
    }

    private func line(_ reimbursement: KasseReimbursementRow) -> some View {
        HStack(spacing: 12) {
            Text(reimbursement.title).lineLimit(1)
            Spacer(minLength: 8)
            Text(reimbursement.amountText).fontWeight(.semibold).monospacedDigit()
            Button(KasseBalancesViewModel.settleTitle) { model.settleClicked(reimbursement) }
                .disabled(!model.canSettle)
        }
        .padding(.vertical, 8)
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(detail)
                .foregroundStyle(ThemeColor.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

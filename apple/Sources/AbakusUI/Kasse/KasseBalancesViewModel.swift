import AbakusCore
import Foundation
import Observation

/// A person's balance: how much more or less they paid than their share.
public struct KasseBalanceRow: Identifiable, Hashable, Sendable {
    public var id: String
    /// "Dora (archiviert)" for an archived person.
    public var name: String
    public var amountText: String
    public var tone: KasseTone
    /// The bar's length in percent of half the chart, at least 1 so that a cent still shows.
    public var width: Int
    public var isReader: Bool

    public var accessibilityLabel: String { "\(name): \(amountText)" }
}

/// A suggested reimbursement: "Ben schuldet Anna" and the amount.
public struct KasseReimbursementRow: Identifiable, Hashable, Sendable {
    public var id: Int
    public var reimbursement: KasseReimbursement
    public var title: String
    public var amountText: String
}

/// The Kasse's Salden as on the web: each person's balance as a bar to either side of zero, and the reimbursements that
/// settle everything, each of which opens its reimbursement filled.
@MainActor
@Observable
public final class KasseBalancesViewModel {
    nonisolated public static let title = "Salden"
    nonisolated public static let chartTitle = "Saldo pro Person"
    nonisolated public static let chartSubtitle =
        "So viel hat jede Person mehr oder weniger bezahlt, als ihr Anteil war."
    nonisolated public static let paidMore = "mehr bezahlt"
    nonisolated public static let paidLess = "weniger bezahlt"
    nonisolated public static let reimbursementsTitle = "Vorgeschlagene Rückzahlungen"
    nonisolated public static let reimbursementsHint =
        "Mit diesen Zahlungen ist alles ausgeglichen. Nach dem Überweisen „Als erstattet markieren“ – dann wird die Rückzahlung eingetragen."
    nonisolated public static let settleTitle = "Als erstattet markieren"
    nonisolated public static let settledTitle = "Alles ausgeglichen – niemand muss etwas zurückzahlen."

    @ObservationIgnored private let store: BudgetStore
    @ObservationIgnored private let expenses: KasseExpensesViewModel
    /// The Kasse keeps euros, whatever the budget's currency.
    @ObservationIgnored private let formatter = BudgetFormatter()

    public init(store: BudgetStore, expenses: KasseExpensesViewModel) {
        self.store = store
        self.expenses = expenses
    }

    /// Everybody by name, an archived person only while their balance is not zero.
    public var rows: [KasseBalanceRow] {
        let balances = store.kasse.balances
        let reader = store.identity?.participantId
        let shown = store.kasse.participants.compactMap { person -> (KasseParticipant, Int)? in
            let cents = balances[person.id] ?? 0
            return person.isArchived && cents == 0 ? nil : (person, cents)
        }
        let largest = shown.map { abs($0.1) }.max() ?? 0
        return shown.map { person, cents in
            let amount = SyncFormat.amount(cents: cents)
            return KasseBalanceRow(
                id: person.id, name: person.isArchived ? "\(person.name) (archiviert)" : person.name,
                amountText: formatter.signedCurrency(amount), tone: KasseTone(amount),
                width: Self.width(cents, largest: largest), isReader: person.id == reader)
        }
    }

    public var reimbursements: [KasseReimbursementRow] {
        let kasse = store.kasse
        func name(_ id: String) -> String { kasse.participant(id)?.name ?? "" }
        return kasse.settlement.enumerated().map { index, reimbursement in
            KasseReimbursementRow(
                id: index, reimbursement: reimbursement,
                title: "\(name(reimbursement.fromId)) schuldet \(name(reimbursement.toId))",
                amountText: formatter.currency(SyncFormat.amount(cents: reimbursement.cents)))
        }
    }

    /// Only a participant enters the reimbursement, as the activity log names them.
    public var canSettle: Bool { expenses.canAddExpense }

    public func settleClicked(_ row: KasseReimbursementRow) {
        expenses.reimbursementClicked(row.reimbursement)
    }

    private static func width(_ cents: Int, largest: Int) -> Int {
        guard cents != 0 else { return 0 }
        return max(1, (abs(cents) * 100 + largest / 2) / largest)
    }
}

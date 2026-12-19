/// A payment that settles part of the balances: `fromId` owes `toId` the cents.
public struct KasseReimbursement: Hashable, Sendable {
    public var fromId: String
    public var toId: String
    public var cents: Int

    public init(fromId: String, toId: String, cents: Int) {
        self.fromId = fromId
        self.toId = toId
        self.cents = cents
    }
}

/// Balances and their settlement as `Abakus.Kasse.Ledger` computes them, in cents.
public enum KasseLedger {
    /// The reimbursements that bring every balance to 0, greedily: the largest debtor pays the largest creditor; ties go to
    /// the smaller id.
    public static func settle(_ balances: [String: Int]) -> [KasseReimbursement] {
        var open = balances.filter { $0.value != 0 }
        var reimbursements: [KasseReimbursement] = []
        while let creditor = open.filter({ $0.value > 0 }).min(by: { (-$0.value, $0.key) < (-$1.value, $1.key) }),
            let debtor = open.filter({ $0.value < 0 }).min(by: { ($0.value, $0.key) < ($1.value, $1.key) })
        {
            let cents = min(creditor.value, -debtor.value)
            open[creditor.key] = creditor.value - cents
            open[debtor.key] = debtor.value + cents
            open = open.filter { $0.value != 0 }
            reimbursements.append(KasseReimbursement(fromId: debtor.key, toId: creditor.key, cents: cents))
        }
        return reimbursements
    }
}

extension Kasse {
    /// The balance in cents of everybody who paid or shares an expense, by participant id; positive means the others
    /// owe them. An expense without a share counts for nobody, as on the server.
    public var balances: [String: Int] {
        var balances: [String: Int] = [:]
        for expense in expenses where !expense.shares.isEmpty {
            let people = [expense.paidById].compactMap(\.self) + expense.shares.map(\.participantId)
            for id in Set(people) {
                balances[id, default: 0] += SyncFormat.cents(expense.change(for: id))
            }
        }
        return balances
    }

    /// The reimbursements that settle all balances.
    public var settlement: [KasseReimbursement] {
        KasseLedger.settle(balances)
    }
}

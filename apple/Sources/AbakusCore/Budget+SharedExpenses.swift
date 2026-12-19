import Foundation

extension Budget {
    /// The shared-expenses account of a transfer that is new since `before`: money between the budget owner and the
    /// group is a reimbursement, entered in the Kasse, which leads its transfer (ADR 0020).
    func newTransferWithSharedExpenses(since before: Budget) -> Account? {
        let shared = Set(accounts.filter(\.sharedExpenses).map(\.id))
        guard !shared.isEmpty else { return nil }
        let old = before.transfers(with: shared)
        guard let new = transfers(with: shared).first(where: { !old.contains($0) }) else { return nil }
        return account(withId: shared.contains(new.accountId) ? new.accountId : new.targetId)
    }

    private struct SharedTransfer: Hashable {
        var id: String
        var accountId: String
        var targetId: String
    }

    private func transfers(with shared: Set<String>) -> Set<SharedTransfer> {
        let targets = Dictionary(payees.compactMap { payee in payee.transferAccountId.map { (payee.id, $0) } }) {
            first, _ in first
        }
        var found: Set<SharedTransfer> = []
        func add(_ id: String, in accountId: String, to payeeId: String?) {
            guard let target = payeeId.flatMap({ targets[$0] }), shared.contains(target) || shared.contains(accountId)
            else { return }
            found.insert(SharedTransfer(id: id, accountId: accountId, targetId: target))
        }
        for transaction in transactions {
            add(transaction.id, in: transaction.accountId, to: transaction.payeeId)
            for part in transaction.subtransactions { add(part.id, in: transaction.accountId, to: part.payeeId) }
        }
        for scheduled in scheduledTransactions {
            add(scheduled.id, in: scheduled.accountId, to: scheduled.payeeId)
            for part in scheduled.subtransactions { add(part.id, in: scheduled.accountId, to: part.payeeId) }
        }
        return found
    }
}

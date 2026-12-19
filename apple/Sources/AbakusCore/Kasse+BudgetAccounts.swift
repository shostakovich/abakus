import Foundation

/// The budget owner's choice of the budget account a reimbursement is booked against (`kasse_reimbursement_accounts`,
/// a row of theirs named after the expense): the server books the reimbursement as a transfer between the
/// shared-expenses account and it.
public enum KasseBudgetAccount: Hashable, Sendable {
    /// "Noch offen": a row without an account, or a deleted one.
    case open
    case account(String)

    public var accountId: String? {
        if case .account(let id) = self { return id }
        return nil
    }
}

extension Kasse {
    static func budgetAccounts(_ rows: [String: SyncRow]) -> [String: KasseBudgetAccount] {
        var accounts: [String: KasseBudgetAccount] = [:]
        for row in rows.values {
            guard let expenseId = row.text("expense_id") else { continue }
            accounts[expenseId] = row.isDeleted ? .open : row.text("account_id").map { .account($0) } ?? .open
        }
        return accounts
    }

    /// "Noch offen" is a row too, so it also reaches a reimbursement booked before it had one.
    var budgetAccountRows: [String: SyncRow] {
        Dictionary(
            uniqueKeysWithValues: budgetAccounts.map { expenseId, choice in
                (
                    EntityID.kasseReimbursementAccount(expenseId: expenseId),
                    ["expense_id": .text(expenseId), "account_id": .of(choice.accountId), "deleted_at": .null]
                )
            })
    }
}

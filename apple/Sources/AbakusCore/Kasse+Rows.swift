import Foundation

extension Kasse {
    /// The rows a device writes: the settings once named, the participants, the live categories, the live expenses
    /// with their live shares, the live manual rates, the live recurring expenses, the activity entries and the
    /// budget owner's chosen accounts of reimbursements.
    public var syncedRows: SyncRows {
        var expenses: [String: SyncRow] = [:]
        var shares: [String: SyncRow] = [:]
        for expense in self.expenses {
            expenses[expense.id] = expense.row
            for share in expense.shares {
                shares[EntityID.kasseExpenseShare(expenseId: expense.id, participantId: share.participantId)] =
                    share.row(of: expense.id)
            }
        }
        return [
            "kasse_settings": storedGroupName.map { [EntityID.kasseSettings: ["group_name": .text($0)]] } ?? [:],
            "kasse_participants": Dictionary(participants.map { ($0.id, $0.row) }) { first, _ in first },
            "kasse_categories": Dictionary(categories.map { ($0.id, $0.row) }) { first, _ in first },
            "kasse_expenses": expenses, "kasse_expense_shares": shares,
            "kasse_manual_rates": Dictionary(manualRates.map { ($0.id, $0.row) }) { first, _ in first },
            "kasse_recurring_expenses": Dictionary(recurringExpenses.map { ($0.id, $0.row) }) { first, _ in first },
            "kasse_activities": Dictionary(uniqueKeysWithValues: activities.map { ($0.id, $0.row) }),
            "kasse_reimbursement_accounts": budgetAccountRows,
        ]
    }
}

extension KasseParticipant {
    var row: SyncRow {
        ["name": .text(name), "archived_at": .moment(archivedAt)]
    }
}

extension KasseCategory {
    var row: SyncRow {
        ["name": .text(name), "position": .integer(position), "archived_at": .moment(archivedAt), "deleted_at": .null]
    }
}

extension KasseExpense {
    /// The fields of an expense's money, which a change writes with every share of it (ADR 0034).
    static let moneyColumns = [
        "paid_by_id", "reimbursement", "amount_cents", "original_amount", "original_currency", "fx_rate", "fx_source",
        "split_mode",
    ]

    var row: SyncRow {
        [
            "title": .text(title), "date": .date(date), "category_id": .of(categoryId), "paid_by_id": .of(paidById),
            "notes": .text(notes), "reimbursement": .bool(isReimbursement), "split_mode": .text(splitMode.rawValue),
            "amount_cents": .cents(amount), "original_amount": .integer(originalAmount),
            "original_currency": .text(originalCurrency), "fx_rate": .of(fxRate), "fx_source": .of(fxSource),
            "recurring_expense_id": .of(recurringExpenseId), "deleted_at": .null,
        ]
    }
}

extension KasseShare {
    /// The fields of a share that its expense's money block writes.
    static let moneyColumns = ["weight", "amount_cents", "deleted_at"]

    func row(of expenseId: String) -> SyncRow {
        [
            "expense_id": .text(expenseId), "participant_id": .text(participantId), "weight": .integer(weight),
            "amount_cents": .cents(amount), "deleted_at": .null,
        ]
    }
}

extension KasseActivity {
    var row: SyncRow {
        [
            "actor_id": .of(actorId), "action": .text(action), "expense_id": .of(expenseId), "details": .text(details),
            "inserted_at": .moment(insertedAt),
        ]
    }
}

enum KasseDiff {
    /// A change of an expense's money writes all of it: the money fields and every share row of the expense, the
    /// deleted ones included (ADR 0034). `storedShares` gives the share rows the device holds of an expense, by id.
    static func completingMoneyBlocks(
        _ changes: [BudgetChange], old: SyncRows, new: SyncRows, storedShares: (String) throws -> [String: SyncRow]
    ) rethrows -> [BudgetChange] {
        let oldShares = old["kasse_expense_shares"] ?? [:]
        let newShares = new["kasse_expense_shares"] ?? [:]
        let blocks = changes.compactMap { change -> String? in
            switch change.table {
            case "kasse_expenses" where KasseExpense.moneyColumns.contains(change.column): change.rowId
            case "kasse_expense_shares":
                (newShares[change.rowId] ?? oldShares[change.rowId])?.text("expense_id")
            default: nil
            }
        }
        var completed = changes
        var written = Set(changes.map { RowKey(table: $0.table, id: $0.rowId).column($0.column) })
        func write(_ table: String, _ id: String, _ column: String, _ value: SyncValue) {
            guard written.insert(RowKey(table: table, id: id).column(column)).inserted else { return }
            completed.append(BudgetChange(table: table, rowId: id, column: column, value: value))
        }
        for expenseId in Set(blocks).sorted() {
            guard let expense = new["kasse_expenses"]?[expenseId] else { continue }
            for column in KasseExpense.moneyColumns {
                write("kasse_expenses", expenseId, column, expense[column] ?? .null)
            }
            let shares = try storedShares(expenseId)
                .merging(oldShares.filter { $0.value.text("expense_id") == expenseId }) { $1 }
                .merging(newShares.filter { $0.value.text("expense_id") == expenseId }) { $1 }
            for (shareId, share) in shares.sorted(by: { $0.key < $1.key }) {
                for column in KasseShare.moneyColumns {
                    write("kasse_expense_shares", shareId, column, share[column] ?? .null)
                }
            }
        }
        return completed
    }
}

extension RowKey {
    fileprivate func column(_ column: String) -> String { "\(table)/\(id)/\(column)" }
}

import AbakusCore
import Foundation
import Testing

/// A reimbursement is entered in the Kasse, which leads its transfer; the register makes no transfer with the
/// shared-expenses account.
@Suite struct SharedExpensesTransferTests {
    private let shared = "SHARED"

    private func linked() throws -> TestBudget {
        var test = TestBudget()
        try test.budget.apply(
            .addAccount(
                NewAccount(
                    id: shared, name: "Gemeinsam", kind: .cash, startingBalance: 0, startDate: date("2026-10-01"))
            ))
        let index = try #require(test.budget.accounts.firstIndex { $0.id == shared })
        test.budget.accounts[index].sharedExpenses = true
        return test
    }

    private var refusal: BudgetError { .transferWithSharedExpenses("Gemeinsam") }

    @Test func aTransferWithTheSharedExpensesAccountIsRefusedEitherWay() throws {
        var test = try linked()
        #expect(throws: refusal) { try test.add(test.girokonto, -50, payee: "Transfer : Gemeinsam") }
        #expect(throws: refusal) { try test.transfer(from: test.girokonto, to: shared, 50, id: "IN") }
        #expect(test.budget.transactions(inAccount: shared).isEmpty)
    }

    @Test func aTransactionDoesNotBecomeOneNorASplitLine() throws {
        var test = try linked()
        let id = try test.add(test.girokonto, -50)
        var edited = try #require(test.budget.transaction(withId: id))
        #expect(throws: refusal) {
            try test.budget.apply(.updateTransaction(edited, payeeName: "Transfer : Gemeinsam"))
        }
        edited.subtransactions = [
            Subtransaction(id: "A", transactionId: id, amount: -20, categoryId: test.groceries),
            Subtransaction(id: "B", transactionId: id, amount: -30).transferring(to: shared),
        ]
        #expect(throws: refusal) { try test.budget.apply(.updateTransaction(edited, payeeName: "REWE")) }
        #expect(test.budget.transaction(withId: id)?.subtransactions.isEmpty == true)
    }

    @Test func aScheduledTransferWithItIsRefused() throws {
        var test = try linked()
        let scheduled = Transaction(id: "S1", accountId: test.girokonto, date: date("2026-10-20"), amount: -50)
            .transferring(to: shared)
        #expect(throws: refusal) {
            try test.budget.apply(
                .saveScheduledTransaction(
                    ScheduledSave(transaction: scheduled, repeats: .every(1, .month), payeeName: nil, isNew: true)))
        }
    }

    @Test func theKassesTransferKeepsChangingInWhatTheRegisterMayChange() throws {
        var test = TestBudget()
        try test.budget.apply(
            .addAccount(
                NewAccount(
                    id: shared, name: "Gemeinsam", kind: .cash, startingBalance: 0, startDate: date("2026-10-01"))
            ))
        let id = try test.transfer(from: shared, to: test.girokonto, -50)
        let index = try #require(test.budget.accounts.firstIndex { $0.id == shared })
        test.budget.accounts[index].sharedExpenses = true
        let led = try #require(test.budget.transactions.firstIndex { $0.id == id })
        test.budget.transactions[led].ledBy = .kasse
        var counterpart = try #require(test.budget.transaction(withId: EntityID.transferCounterpart(of: id)))
        counterpart.memo = "Zurück von Ben"
        counterpart.categoryId = nil
        try test.budget.apply(.updateTransaction(counterpart))
        #expect(test.budget.transaction(withId: counterpart.id)?.memo == "Zurück von Ben")
    }
}

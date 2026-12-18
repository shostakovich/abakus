import AbakusCore
import Foundation
import Testing

@testable import AbakusUI

/// The budget link in the budget owner's app: "Konto im Budget" in the reimbursement form, "Im Budget" of a saved
/// expense, and no transfer with the shared-expenses account in the register.
@MainActor
@Suite struct KasseBudgetLinkTests {
    private static let anna = "0190abcd-0000-7000-8000-000000000001"
    private static let ben = "0190abcd-0000-7000-8000-000000000002"
    private static let cleo = "0190abcd-0000-7000-8000-000000000003"
    private static let market = "0190abcd-0000-7000-8000-000000000e10"
    private static let payback = "0190abcd-0000-7000-8000-000000000e11"
    private static let shared = "SHARED"
    private static let today = DateWithoutTime(year: 2026, month: 11, day: 6)

    private static let kasse = Kasse(
        participants: [
            KasseParticipant(id: anna, name: "Anna"), KasseParticipant(id: ben, name: "Ben"),
            KasseParticipant(id: cleo, name: "Cleo"),
        ],
        expenses: [
            KasseExpense(
                id: market, title: "Markt", date: today, amount: 30, paidById: anna,
                shares: [KasseShare(participantId: anna, amount: 15), KasseShare(participantId: ben, amount: 15)]),
            KasseExpense(
                id: payback, title: "Rückzahlung", date: today, amount: 50, paidById: ben, isReimbursement: true,
                shares: [KasseShare(participantId: anna, amount: 50, weight: 0)]),
        ])

    /// The Kasse's transactions as the sync brings them: the expense's share and the reimbursement's transfer.
    private static var budget: Budget {
        var fixture = RegisterFixture()
        try! fixture.budget.apply(
            .addAccount(
                NewAccount(id: shared, name: "Gemeinsam", kind: .cash, startingBalance: 0, startDate: day("2014-04-29"))
            ))
        fixture.add(shared, 15, category: fixture.groceries, id: "SHARE")
        fixture.add(shared, -50, id: "PAYBACK", target: fixture.giro)
        for (id, expense) in [("SHARE", market), ("PAYBACK", payback)] {
            let index = fixture.budget.transactions.firstIndex { $0.id == id }!
            fixture.budget.transactions[index].ledBy = .kasse
            fixture.budget.transactions[index].kasseExpenseId = expense
        }
        let index = fixture.budget.accounts.firstIndex { $0.id == shared }!
        fixture.budget.accounts[index].sharedExpenses = true
        return fixture.budget
    }

    private func store(ownsBudget: Bool = true) -> BudgetStore {
        BudgetStore(
            budget: Self.budget, kasse: Self.kasse,
            identity: SyncIdentity(participantId: Self.anna, ownsBudget: ownsBudget), today: { Self.today })
    }

    @Test func aReimbursementTheBudgetOwnerPaysOffersTheOpenBudgetAccountsButTheSharedOne() throws {
        let store = store()
        let model = KasseExpensesViewModel(store: store)
        model.addExpenseClicked()
        let form = try #require(model.form)
        #expect(!form.showsBudgetAccount)

        form.isReimbursement = true
        form.amountText = "50,00"
        #expect(form.showsBudgetAccount)
        #expect(form.budgetAccountChoices.map(\.name) == ["Giro", "Tagesgeld", "Karte"])
        #expect(form.budgetAccountId == nil)

        form.budgetAccountId = "GIRO"
        model.formConfirmed()

        #expect(model.form == nil)
        let saved = try #require(store.kasse.expenses.first { $0.isReimbursement && $0.paidById == Self.anna })
        #expect(store.kasse.budgetAccounts[saved.id] == .account("GIRO"))
        #expect(store.kasse.balance(of: Self.anna) == 15)
    }

    @Test func itIsOfferedOnlyForTheBudgetOwnersOwnReimbursements() throws {
        let model = KasseExpensesViewModel(store: store())
        model.addExpenseClicked()
        let form = try #require(model.form)
        form.isReimbursement = true
        form.paidById = Self.ben
        form.toggle(Self.cleo)
        #expect(!form.showsBudgetAccount)
        form.toggle(Self.anna)
        #expect(form.showsBudgetAccount)

        let participant = KasseExpensesViewModel(store: store(ownsBudget: false))
        participant.expenseClicked(Self.payback)
        #expect(try #require(participant.form).showsBudgetAccount == false)
    }

    @Test func aSavedReimbursementShowsTheAccountItIsBookedAgainstAndKeepsItUnlessChanged() throws {
        let store = store()
        let model = KasseExpensesViewModel(store: store)
        model.expenseClicked(Self.payback)
        let form = try #require(model.form)
        #expect(form.budgetAccountId == "GIRO")

        form.notes = "Bar"
        model.formConfirmed()
        #expect(store.kasse.budgetAccounts[Self.payback] == nil)

        model.expenseClicked(Self.payback)
        model.form?.budgetAccountId = nil
        model.formConfirmed()
        #expect(store.kasse.budgetAccounts[Self.payback] == .open)
        #expect(
            store.kasse.syncedRows["kasse_reimbursement_accounts"]?[
                EntityID.kasseReimbursementAccount(expenseId: Self.payback)]
                == ["expense_id": .text(Self.payback), "account_id": .null, "deleted_at": .null])

        model.expenseClicked(Self.payback)
        #expect(model.form?.budgetAccountId == nil)
    }

    @Test func imBudgetShowsTheAmountAndTheCategoryOrTheAccount() throws {
        let model = KasseExpensesViewModel(store: store())
        model.expenseClicked(Self.market)
        #expect(
            model.formBooking
                == KasseBooking(
                    transactionId: "SHARE", amountText: "15,00\u{a0}€", label: "Kategorie", value: "Groceries"))

        model.formCancelled()
        model.expenseClicked(Self.payback)
        #expect(
            model.formBooking
                == KasseBooking(
                    transactionId: "PAYBACK", amountText: "\u{2212}50,00\u{a0}€", label: "Konto", value: "Giro"))

        model.formCancelled()
        model.addExpenseClicked()
        #expect(model.formBooking == nil)
    }

    @Test func imRegisterAnsehenClosesTheFormAndShowsTheTransaction() throws {
        let app = AppModel(store: store(), selection: .kasseExpenses, defaults: nil)
        app.kasse.expenseClicked(Self.market)
        app.kasse.showBookingClicked()

        #expect(app.kasse.form == nil)
        #expect(app.navigation.selection == .account(Self.shared))
    }

    @Test func theRegisterOffersNoTransferWithTheSharedExpensesAccount() {
        let catalog = DropDownCatalog(budget: Self.budget, formatter: BudgetFormatter(), today: Self.today)
        let transfers = catalog.payeeItems(excludingAccount: "GIRO").filter {
            if case .transfer = $0.kind { true } else { false }
        }
        #expect(transfers.map(\.label) == ["Tagesgeld", "Karte", "Depot"])
    }
}

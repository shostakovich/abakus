import AbakusCore
import Foundation
import Observation

/// How an amount reads: the reader gets money, owes it, or is even.
public enum KasseTone: Hashable, Sendable {
    case positive, negative, zero

    init(_ amount: Decimal) {
        let cents = Amount.round(amount)
        self = cents > 0 ? .positive : cents < 0 ? .negative : .zero
    }
}

/// "Dein Saldo": the reader's Kasse balance with the web's sentence.
public struct KasseBalanceSummary: Hashable, Sendable {
    public var amountText: String
    public var tone: KasseTone

    public var text: String {
        switch tone {
        case .positive: "Du bekommst noch Geld."
        case .negative: "Du schuldest noch Geld."
        case .zero: "Alles ausgeglichen."
        }
    }
}

public struct KasseExpenseRow: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var symbol: String
    public var isRecurring: Bool
    /// Who paid for whom: "Bezahlt von Anna für Anna, Ben", a reimbursement "Ben an Anna".
    public var who: String
    public var dateText: String
    public var amountText: String
    /// The original amount of a foreign expense, "1.200,00 THB".
    public var foreignAmountText: String?
    /// What the expense changes in the reader's balance, "+15,00 €"; nil while the reader is not involved.
    public var balanceAmountText: String?
    public var balanceTone: KasseTone?

    /// "Dein Saldo: +15,00 €", or "Du bist nicht beteiligt".
    public var balanceText: String {
        balanceAmountText.map { "\(KasseExpensesViewModel.balanceTitle): \($0)" } ?? KasseExpensesViewModel.notInvolved
    }

    /// What VoiceOver reads for the row.
    public var accessibilityLabel: String {
        ([title] + (isRecurring ? [KasseExpensesViewModel.recurring] : []) + [who, dateText, amountText]
            + [foreignAmountText, balanceText].compactMap { $0 })
            .joined(separator: ", ")
    }
}

public struct KasseExpenseSection: Identifiable, Hashable, Sendable {
    public var id: KasseHeading
    public var rows: [KasseExpenseRow]

    public var title: String { id.title }
}

public struct KasseChoice: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
}

/// "Im Budget": the budget owner's transaction of a saved expense, which the Kasse leads.
public struct KasseBooking: Hashable, Sendable {
    public var transactionId: String
    public var amountText: String
    /// "Kategorie", or "Konto" for a reimbursement.
    public var label: String
    /// The budget category, or the account of a reimbursement's transfer; "Noch offen" without one.
    public var value: String
}

enum KasseDeleteChoice: Hashable, Sendable {
    case cancel, delete
}

enum KasseRecurringChoice: Hashable, Sendable {
    case cancel
    case frequency(KasseFrequency)
}

/// The Kasse's Ausgaben as on the web: the reader's balance, the search with its filters, and the group's expenses
/// newest first under period headings; "+" adds an expense and an expense opens for changing and deleting.
@MainActor
@Observable
public final class KasseExpensesViewModel {
    nonisolated public static let title = "Ausgaben"
    nonisolated public static let emptyTitle = "Noch keine Ausgaben."
    nonisolated public static let noMatchTitle = "Keine Ausgaben gefunden."
    nonisolated public static let balanceTitle = "Dein Saldo"
    nonisolated public static let searchPrompt = "Nach einer Ausgabe suchen …"
    nonisolated public static let categoryLabel = "Kategorie"
    nonisolated public static let personLabel = "Person"
    nonisolated public static let allCategories = "Alle Kategorien"
    nonisolated public static let allPeople = "Alle Personen"
    nonisolated public static let resetFilterTitle = "Filter zurücksetzen"
    nonisolated public static let recurring = "Wiederkehrend"
    nonisolated public static let notInvolved = "Du bist nicht beteiligt"
    /// From this many active people a split among all of them reads "alle".
    private static let everybodyFrom = 4

    nonisolated public static let deleteQuestion = "Diese Ausgabe wirklich löschen?"
    nonisolated public static let deleteDetail =
        "Sie verschwindet aus Liste und Salden; im Aktivitätsprotokoll bleibt sie sichtbar."
    nonisolated public static let makeRecurringTitle = "Als wiederkehrend einrichten"
    nonisolated public static let bookingTitle = "Im Budget"
    nonisolated public static let bookingAmountLabel = "Betrag"
    nonisolated public static let showInRegisterTitle = "Im Register ansehen"
    nonisolated public static let recurringNote =
        "Diese Ausgabe wird automatisch wiederholt. Verwalten lässt sie sich unter Einstellungen › "
        + "Wiederkehrende Ausgaben."

    @ObservationIgnored private let store: BudgetStore
    @ObservationIgnored private let dialogs: DialogStack
    public var search = ""
    public var categoryId: String?
    public var personId: String?
    /// The expense being added or changed.
    public private(set) var form: KasseExpenseForm? {
        didSet { if let form, form !== oldValue { offerBudgetAccounts(in: form) } }
    }
    /// Opens the register at a transaction.
    @ObservationIgnored public var onShowTransaction: (String) -> Void = { _ in }

    public init(store: BudgetStore, dialogs: DialogStack = DialogStack()) {
        self.store = store
        self.dialogs = dialogs
    }

    /// Only a participant enters expenses, as the activity log names them.
    public var canAddExpense: Bool { reader != nil }

    public func addExpenseClicked() {
        guard form == nil, canAddExpense else { return }
        form = KasseExpenseForm(
            new: EntityID.createUID(), kasse: kasse, payer: reader, today: store.today(), rates: lookUpRate)
    }

    /// "Als erstattet markieren": a reimbursement of the settlement, filled for checking before it is saved.
    public func reimbursementClicked(_ reimbursement: KasseReimbursement) {
        guard form == nil, canAddExpense else { return }
        form = KasseExpenseForm(
            reimbursement: EntityID.createUID(), settling: reimbursement, kasse: kasse, today: store.today(),
            rates: lookUpRate)
    }

    public func expenseClicked(_ id: String) {
        guard form == nil, canAddExpense, let expense = kasse.expense(id) else { return }
        form = KasseExpenseForm(editing: expense, kasse: kasse, rates: lookUpRate)
    }

    /// The history of the expense the form shows, newest first; it grows as syncs bring entries.
    public var formHistory: [KasseActivityEntry] {
        guard let form, !form.isNew else { return [] }
        return kasse.history(of: form.expenseId)
    }

    public func formCancelled() {
        form = nil
    }

    /// The form and its questions go once the device no longer holds the Kasse.
    func close() {
        form = nil
        dialogs.dismiss(ownedBy: self)
    }

    /// Errors stand at their fields; an expense deleted meanwhile closes the form with a message.
    public func formConfirmed() {
        guard let form, canAddExpense else { return }
        do {
            try store.perform(
                .saveExpense(
                    form.input(over: kasse.expense(form.expenseId)).get(), budgetAccount: form.budgetAccountChoice))
            self.form = nil
        } catch {
            refused(error, in: form)
        }
    }

    private func refused(_ error: any Error, in form: KasseExpenseForm) {
        switch error {
        case let error as KasseExpenseError:
            if let message = error.messages[.expense] {
                self.form = nil
                dialogs.show(.message("Die Ausgabe ließ sich nicht sichern.", message), owner: self)
            } else {
                form.errors = error.messages
            }
        case let error as KasseSettingsError:
            dialogs.show(
                .message("Die Ausgabe ließ sich nicht als wiederkehrend einrichten.", error.message), owner: self)
        default:
            form.errors = [.expense: error.localizedDescription]
        }
    }

    /// Whether the saved expense the form shows belongs to a recurring expense that is not deleted.
    public var isFormRecurring: Bool {
        form.flatMap { kasse.expense($0.expenseId) }?.isRecurring ?? false
    }

    /// "Als wiederkehrend einrichten": asks how often, with each frequency's next date and the occurrences missed
    /// meanwhile, then saves the form and makes the expense as shown the first occurrence. The server enters the
    /// others once the device has synced (ADR 0033).
    public func makeRecurringClicked() {
        guard let form, !form.isNew, !isFormRecurring, canAddExpense else { return }
        var saved = kasse
        let input: KasseExpenseInput
        do {
            input = try form.input(over: kasse.expense(form.expenseId)).get()
            try saved.saveExpense(input, stamp: KasseEntryStamp(activityId: "", actorId: nil, at: Date()))
        } catch {
            refused(error, in: form)
            return
        }
        guard let expense = saved.expense(form.expenseId) else { return }
        let previews = saved.recurringPreviews(of: expense.id, today: store.today())
        dialogs.ask(Self.recurringDialog(expense, previews: previews), owner: self) { [weak self] answer in
            guard let self, case .frequency(let frequency) = answer.choice, self.form === form, canAddExpense
            else { return }
            do {
                try store.perform(.saveExpense(input, budgetAccount: form.budgetAccountChoice))
                try store.perform(.makeRecurring(expenseId: expense.id, ruleId: EntityID.createUID(), frequency))
                self.form = nil
            } catch {
                refused(error, in: form)
            }
        }
    }

    static func recurringDialog(_ expense: KasseExpense, previews: [KasseRecurringPreview])
        -> TaskDialog<KasseRecurringChoice>
    {
        let formatter = BudgetFormatter()
        let title = expense.title.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        return TaskDialog(
            instruction: "„\(title)“ als wiederkehrend einrichten",
            content: "Die Ausgabe vom \(formatter.dateLong(expense.date)) dient als Vorlage und ist der erste Termin. "
                + "Weitere Termine werden automatisch mit denselben Angaben eingetragen.",
            commandLinks: previews.map { preview in
                .init(
                    .frequency(preview.frequency), title: preview.frequency.label,
                    detail: (["Nächster Termin \(formatter.dateLong(preview.nextDate))", note(preview)])
                        .filter { !$0.isEmpty }.joined(separator: "; "),
                    isDefault: preview.frequency == .monthly)
            },
            buttons: [.init(.cancel, title: "Abbrechen")], dismissal: .cancel)
    }

    /// What the server enters or skips of the occurrences missed up to today once the device has synced, as the
    /// web's `RecurringNewLive.note/1` tells it; "" when nothing.
    static func note(_ preview: KasseRecurringPreview) -> String {
        [entered(preview), skipped(preview)].compactMap { $0 }.joined(separator: "; ")
    }

    private static func entered(_ preview: KasseRecurringPreview) -> String? {
        let entered =
            "mit der nächsten Synchronisierung eingetragen"
            + (preview.missed > Kasse.maxPerRun
                ? " – die ersten \(Kasse.maxPerRun) Termine sofort, der Rest in den Stunden danach" : "")
        if preview.missed > Kasse.maxMissed { return "mehr als \(Kasse.maxMissed) verpasste Termine werden \(entered)" }
        return switch preview.missed - preview.existing {
        case 1: "1 verpasster Termin wird \(entered)"
        case let new where new > 1: "\(new) verpasste Termine werden \(entered)"
        default: nil
        }
    }

    private static func skipped(_ preview: KasseRecurringPreview) -> String? {
        let atLeast = preview.missed > Kasse.maxMissed ? "mindestens " : ""
        return switch preview.existing {
        case 0: nil
        case 1: "\(atLeast)1 bereits als Ausgabe vorhandener Termin wird übersprungen"
        default: "\(atLeast)\(preview.existing) bereits als Ausgabe vorhandene Termine werden übersprungen"
        }
    }

    /// For the budget owner while the budget link is on: the open budget accounts but the shared-expenses account,
    /// and the one booked so far, also when it was closed since.
    private func offerBudgetAccounts(in form: KasseExpenseForm) {
        let budget = store.budget
        guard store.identity?.ownsBudget == true, let reader, budget.accounts.contains(where: \.sharedExpenses)
        else { return }
        let booked: String? =
            switch kasse.budgetAccounts[form.expenseId] {
            case .account(let id): id
            case .open: nil
            case nil: linkedTransaction(of: form.expenseId).flatMap(budget.transferAccountId(of:))
            }
        var accounts = budget.accounts(in: .budgetAccounts).filter { !$0.sharedExpenses }
        if let booked, !accounts.contains(where: { $0.id == booked }), let account = budget.account(withId: booked) {
            accounts.append(account)
        }
        form.offerBudgetAccounts(
            accounts.map { KasseChoice(id: $0.id, name: $0.name) }, to: reader, booked: booked)
    }

    private func linkedTransaction(of expenseId: String) -> Transaction? {
        store.budget.transactions.first { $0.kasseExpenseId == expenseId }
    }

    /// "Im Budget" of the saved expense the form shows, once the sync brought its transaction.
    public var formBooking: KasseBooking? {
        guard let form, !form.isNew, let expense = kasse.expense(form.expenseId),
            let transaction = linkedTransaction(of: expense.id)
        else { return nil }
        let budget = store.budget
        let value: String
        if expense.isReimbursement {
            value =
                budget.transferAccountId(of: transaction).flatMap(budget.account(withId:))?.name
                ?? KasseExpenseForm.budgetAccountOpen
        } else {
            value = transaction.categoryId.flatMap(budget.category(withId:))?.name ?? "Nicht kategorisiert"
        }
        return KasseBooking(
            transactionId: transaction.id, amountText: BudgetFormatter().currency(transaction.amount),
            label: expense.isReimbursement ? "Konto" : "Kategorie", value: value)
    }

    /// "Im Register ansehen" closes the form and shows the transaction.
    public func showBookingClicked() {
        guard let booking = formBooking else { return }
        form = nil
        onShowTransaction(booking.transactionId)
    }

    public func deleteClicked() {
        guard let form, !form.isNew, canAddExpense else { return }
        dialogs.ask(
            TaskDialog<KasseDeleteChoice>(
                instruction: Self.deleteQuestion, content: Self.deleteDetail,
                buttons: [
                    .init(.cancel, title: "Abbrechen"),
                    .init(.delete, title: KasseExpenseForm.deleteTitle, isDefault: true),
                ],
                dismissal: .cancel), owner: self
        ) { [weak self] answer in
            guard let self, answer.choice == .delete, self.form === form, canAddExpense else { return }
            try? store.perform(.deleteExpense(id: form.expenseId))
            self.form = nil
        }
    }

    private var kasse: Kasse { store.kasse }

    /// From the rates the device holds as they are when the form asks.
    private var lookUpRate: KasseRateLookup {
        { [store] currency, date in
            store.kasse.rate(of: currency, on: date, today: store.today(), ecb: store.ecbRates)
        }
    }
    private var reader: String? { store.identity?.participantId }
    /// The Kasse keeps euros, whatever the budget's currency.
    private var formatter: BudgetFormatter { BudgetFormatter() }
    /// A category or person gone meanwhile, as merged away, filters nothing.
    private var filter: KasseFilter {
        KasseFilter(
            text: search,
            categoryId: categoryId.flatMap { id in kasse.categories.contains { $0.id == id } ? id : nil },
            personId: personId.flatMap { id in kasse.participants.contains { $0.id == id } ? id : nil })
    }

    public var isFiltering: Bool { !filter.isEmpty }

    public var emptyTitle: String { isFiltering ? Self.noMatchTitle : Self.emptyTitle }

    public func resetFilter() {
        search = ""
        categoryId = nil
        personId = nil
    }

    public var balance: KasseBalanceSummary? {
        guard let reader else { return nil }
        let balance = kasse.balance(of: reader)
        return KasseBalanceSummary(amountText: formatter.signedCurrency(balance), tone: KasseTone(balance))
    }

    public var sections: [KasseExpenseSection] {
        let today = store.today()
        let filter = filter
        let names = Dictionary(kasse.participants.map { ($0.id, $0.name) }) { first, _ in first }
        let active = Set(kasse.participants.filter { !$0.isArchived }.map(\.id))
        var sections: [KasseExpenseSection] = []
        for expense in kasse.expenses where filter.matches(expense) {
            let heading = KasseHeading(expenseOn: expense.date, today: today)
            let row = row(of: expense, names: names, active: active)
            if sections.last?.id == heading {
                sections[sections.count - 1].rows.append(row)
            } else {
                sections.append(KasseExpenseSection(id: heading, rows: [row]))
            }
        }
        return sections
    }

    /// Archived ones only while chosen, as on the web.
    public var categoryChoices: [KasseChoice] {
        kasse.categories.filter { !$0.isArchived || $0.id == categoryId }.map { KasseChoice(id: $0.id, name: $0.name) }
    }

    public var personChoices: [KasseChoice] {
        kasse.participants.filter { !$0.isArchived || $0.id == personId }.map { KasseChoice(id: $0.id, name: $0.name) }
    }

    public var categoryTitle: String {
        categoryChoices.first { $0.id == categoryId }?.name ?? Self.allCategories
    }

    public var personTitle: String {
        personChoices.first { $0.id == personId }?.name ?? Self.allPeople
    }

    private func row(of expense: KasseExpense, names: [String: String], active: Set<String>) -> KasseExpenseRow {
        let isInvolved = reader.map(expense.involves) ?? false
        let change = reader.map(expense.change) ?? 0
        return KasseExpenseRow(
            id: expense.id, title: expense.title,
            symbol: expense.isReimbursement
                ? KasseSymbol.reimbursement
                : KasseSymbol.of(category: kasse.categories.first { $0.id == expense.categoryId }?.name),
            isRecurring: expense.isRecurring, who: who(expense, names: names, active: active),
            dateText: formatter.dateLong(expense.date), amountText: formatter.currency(expense.amount),
            foreignAmountText: expense.isForeign
                ? formatter.money(minorUnits: expense.originalAmount, currency: expense.originalCurrency) : nil,
            balanceAmountText: isInvolved ? formatter.signedCurrency(change) : nil,
            balanceTone: isInvolved ? KasseTone(change) : nil)
    }

    private func who(_ expense: KasseExpense, names: [String: String], active: Set<String>) -> String {
        let payer = expense.paidById.flatMap { names[$0] } ?? ""
        let ids = expense.shares.map(\.participantId)
        if expense.isReimbursement {
            return "\(payer) an \(ids.first.flatMap { names[$0] } ?? "")"
        }
        let whom =
            active.count >= Self.everybodyFrom && Set(ids) == active
            ? "alle" : ids.map { names[$0] ?? "" }.joined(separator: ", ")
        return "Bezahlt von \(payer) für \(whom)"
    }
}

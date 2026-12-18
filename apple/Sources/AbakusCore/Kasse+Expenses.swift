import Foundation

/// An expense as entered, its shares to follow, as `Abakus.Kasse.Expenses.input/1` has it.
public struct KasseExpenseInput: Hashable, Sendable {
    public var id: String
    public var title: String
    public var date: DateWithoutTime
    public var categoryId: String?
    public var notes: String
    public var paidById: String?
    public var isReimbursement: Bool
    /// In euros.
    public var amount: Decimal
    /// Minor units of a foreign currency; nil for euros.
    public var originalAmount: Int?
    public var originalCurrency: String
    public var fxRate: String?
    public var fxSource: String?
    public var splitMode: KasseSplitMode
    public var parts: [KasseSplitPart]

    /// A new expense in euros, split equally.
    public init(
        id: String, title: String = "", date: DateWithoutTime, categoryId: String? = nil, notes: String = "",
        paidById: String? = nil, amount: Decimal = 0, parts: [KasseSplitPart] = []
    ) {
        self.id = id
        self.title = title
        self.date = date
        self.categoryId = categoryId
        self.notes = notes
        self.paidById = paidById
        isReimbursement = false
        self.amount = amount
        originalAmount = nil
        originalCurrency = "EUR"
        fxRate = nil
        fxSource = nil
        splitMode = .equal
        self.parts = parts
    }

    /// The input of a saved expense, with its money as it is.
    public init(_ expense: KasseExpense) {
        self.init(
            id: expense.id, title: expense.title, date: expense.date, categoryId: expense.categoryId,
            notes: expense.notes, paidById: expense.paidById, amount: expense.amount,
            parts: expense.shares.map { KasseSplitPart(participantId: $0.participantId, weight: $0.weight) })
        isReimbursement = expense.isReimbursement
        if expense.isForeign {
            originalAmount = expense.originalAmount
            originalCurrency = expense.originalCurrency
            fxRate = expense.fxRate
            fxSource = expense.fxSource
        }
        splitMode = expense.splitMode
    }
}

/// What a form shows at its fields when the Kasse refuses an expense.
public enum KasseExpenseField: Hashable, Sendable {
    case title, date, notes, paidBy, category, currency, amount, rate, parts, expense
}

public struct KasseExpenseError: Error, Hashable, Sendable, LocalizedError {
    public var messages: [KasseExpenseField: String]

    public init(messages: [KasseExpenseField: String]) {
        self.messages = messages
    }

    public var errorDescription: String? {
        [.expense, .title, .date, .currency, .amount, .rate, .paidBy, .parts, .category, .notes]
            .compactMap { messages[$0] }.first
    }

    public static func on(_ field: KasseExpenseField, _ message: String) -> KasseExpenseError {
        KasseExpenseError(messages: [field: message])
    }
}

/// Who writes an activity entry, when, and its id.
public struct KasseEntryStamp: Hashable, Sendable {
    public var activityId: String
    public var actorId: String?
    public var at: Date

    public init(activityId: String, actorId: String?, at: Date) {
        self.activityId = activityId
        self.actorId = actorId
        self.at = at
    }
}

extension Kasse {
    static let maxTitle = 200
    static let maxNotes = 2000
    static let deletedMessage = "Diese Ausgabe wurde inzwischen gelöscht."

    /// Saves `input` as a new expense, or over the live expense with its id, with its activity entry; an expense
    /// saved unchanged writes nothing. Shares stay while the split does (ADR 0034). A `budgetAccount` is the budget
    /// owner's choice for a reimbursement, saved even when the expense is not.
    public mutating func saveExpense(
        _ input: KasseExpenseInput, budgetAccount: KasseBudgetAccount? = nil, stamp: KasseEntryStamp
    ) throws(KasseExpenseError) {
        let old = expense(input.id)
        if deletedExpenseIds.contains(input.id) { throw .on(.expense, Self.deletedMessage) }
        var (new, messages) = checked(input)
        if [.currency, .amount, .rate, .parts].allSatisfy({ messages[$0] == nil }) {
            do {
                new.shares = try shares(of: new, parts: input.parts, over: old)
            } catch {
                messages.merge(error.messages) { first, _ in first }
            }
        }
        guard messages.isEmpty else { throw KasseExpenseError(messages: messages) }
        if let budgetAccount { budgetAccounts[input.id] = budgetAccount }
        guard let old else {
            expenses.append(new)
            expenses.sort(by: Self.newestFirst)
            log(stamp, "expense_created", new, KasseActivityDetails(title: new.title, amountCents: cents(new)))
            return
        }
        let changes = KasseChanges.expense(from: old, to: new, names: names, categories: categoryNames)
        guard !changes.isEmpty else { return }
        expenses.removeAll { $0.id == old.id }
        expenses.append(new)
        expenses.sort(by: Self.newestFirst)
        log(
            stamp, "expense_updated", new,
            KasseActivityDetails(title: new.title, amountCents: cents(new), changes: changes))
    }

    /// Deletes a live expense as a tombstone, with its activity entry.
    public mutating func deleteExpense(_ id: String, stamp: KasseEntryStamp) throws(KasseExpenseError) {
        guard let old = expense(id) else { throw .on(.expense, Self.deletedMessage) }
        expenses.removeAll { $0.id == id }
        deletedExpenseIds.insert(id)
        log(stamp, "expense_deleted", old, KasseActivityDetails(title: old.title, amountCents: cents(old)))
    }

    private var names: [String: String] {
        Dictionary(participants.map { ($0.id, $0.name) }) { first, _ in first }
    }

    private var categoryNames: [String: String] {
        Dictionary(categories.map { ($0.id, $0.name) }) { first, _ in first }
    }

    private func cents(_ expense: KasseExpense) -> Int { SyncFormat.cents(expense.amount) }

    private mutating func log(
        _ stamp: KasseEntryStamp, _ action: String, _ expense: KasseExpense, _ details: KasseActivityDetails
    ) {
        record(stamp, action, expenseId: expense.id, details)
    }

    /// `Abakus.Kasse.Expenses.Expense.changeset/2` with the references the server checks: the expense without its
    /// shares, and what keeps it from being saved.
    private func checked(_ input: KasseExpenseInput) -> (KasseExpense, [KasseExpenseField: String]) {
        var messages: [KasseExpenseField: String] = [:]
        let title = input.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let notes = input.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty {
            messages[.title] = "Bitte einen Titel angeben."
        } else if title.unicodeScalars.count > Self.maxTitle {
            messages[.title] = "Der Titel ist zu lang (höchstens \(Self.maxTitle) Zeichen)."
        }
        if notes.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars.count > Self.maxNotes {
            messages[.notes] = "Die Notiz ist zu lang (höchstens \(Self.maxNotes) Zeichen)."
        }
        let known = Set(participants.map(\.id))
        if let paidById = input.paidById {
            if !known.contains(paidById) { messages[.paidBy] = "Unbekannte Person in der Ausgabe." }
        } else {
            messages[.paidBy] = "Bitte angeben, wer bezahlt hat."
        }
        if input.parts.contains(where: { !known.contains($0.participantId) }) {
            messages[.parts] = "Unbekannte Person in der Ausgabe."
        } else if input.isReimbursement, let message = recipientProblem(input) {
            messages[.parts] = message
        }
        if let categoryId = input.categoryId, !categories.contains(where: { $0.id == categoryId }) {
            messages[.category] = "Unbekannte Kategorie."
        }
        if let ruleId = expense(input.id)?.recurringExpenseId,
            expenses.contains(where: {
                $0.id != input.id && $0.recurringExpenseId == ruleId && $0.date == input.date
            })
        {
            messages[.date] = "Für diesen Termin gibt es schon eine Ausgabe dieser Wiederholung."
        }
        let euros = input.originalAmount == nil || KasseCurrency.isEuro(input.originalCurrency)
        var cents = SyncFormat.cents(input.amount)
        var fxRate = input.fxRate
        if !euros {
            switch converted(input, over: expense(input.id)) {
            case .success(let conversion): (cents, fxRate) = conversion
            case .failure(let error): messages.merge(error.messages) { first, _ in first }
            }
        }
        if [.currency, .amount, .rate].allSatisfy({ messages[$0] == nil }) {
            if cents <= 0 {
                messages[.amount] = "Der Betrag muss größer als 0 sein."
            } else if cents > KasseSplit.maxCents {
                messages[.amount] = "Der Betrag ist zu groß."
            }
        }
        let expense = KasseExpense(
            id: input.id, title: title, date: input.date, amount: SyncFormat.amount(cents: cents), notes: notes,
            categoryId: input.categoryId, paidById: input.paidById, isReimbursement: input.isReimbursement,
            originalAmount: euros ? cents : input.originalAmount,
            originalCurrency: euros ? "EUR" : KasseCurrency.normalized(input.originalCurrency),
            fxRate: euros ? "1.0" : fxRate, fxSource: euros ? nil : input.fxSource,
            splitMode: input.isReimbursement ? .equal : input.splitMode,
            recurringExpenseId: expense(input.id)?.recurringExpenseId,
            isRecurring: expense(input.id)?.isRecurring ?? false)
        return (expense, messages)
    }

    /// `Expense.convert_foreign/2`: the euro cents of a foreign amount at its rate. Money saved as it was keeps its
    /// cents and its rate's text, so that an unchanged rate writes no money block (ADR 0034).
    private func converted(_ input: KasseExpenseInput, over old: KasseExpense?)
        -> Result<(cents: Int, fxRate: String?), KasseExpenseError>
    {
        let code = KasseCurrency.normalized(input.originalCurrency)
        let minor = input.originalAmount ?? 0
        let rate = input.fxRate.flatMap(Double.init)
        guard KasseCurrency.isValid(code) else { return .failure(.on(.currency, "Ungültige Währung „\(code)“.")) }
        guard minor > 0 else { return .failure(.on(.amount, "Bitte den Betrag in \(code) angeben.")) }
        guard let rate, rate > 0 else { return .failure(.on(.rate, "Bitte einen Wechselkurs für \(code) angeben.")) }
        if let old, old.isForeign, old.originalCurrency == code, old.originalAmount == minor,
            old.fxRate.flatMap(Double.init) == rate
        {
            return .success((SyncFormat.cents(old.amount), old.fxRate))
        }
        switch KasseCurrency.euroCents(minor: minor, currency: code, rate: rate) {
        case .success(let cents) where cents > 0: return .success((cents, input.fxRate))
        case .success:
            return .failure(.on(.amount, "Umgerechnet ergibt der Betrag 0 € – bitte Betrag und Kurs prüfen."))
        case .failure(let failure): return .failure(.on(.amount, failure.message))
        }
    }

    private func recipientProblem(_ input: KasseExpenseInput) -> String? {
        guard input.parts.count == 1 else { return "Eine Rückzahlung geht an genau eine Person." }
        return input.parts[0].participantId == input.paidById
            ? "Bei einer Rückzahlung müssen Zahler und Empfänger verschieden sein." : nil
    }

    private func shares(of expense: KasseExpense, parts: [KasseSplitPart], over old: KasseExpense?)
        throws(KasseExpenseError) -> [KasseShare]
    {
        let parts = expense.splitMode == .equal ? parts.map { KasseSplitPart(participantId: $0.participantId) } : parts
        let result = KasseSplit.split(
            expense.splitMode, totalCents: SyncFormat.cents(expense.amount), parts: parts,
            rotation: KasseSplit.rotation(of: expense.id), original: expense.originalAmount,
            currency: expense.originalCurrency)
        switch result {
        case .success(let shares):
            if let old, Self.splitInputs(old) == Self.splitInputs(expense, parts: parts) { return old.shares }
            return shares
        case .failure(let failure): throw .on(.parts, failure.message)
        }
    }

    private static func splitInputs(_ expense: KasseExpense, parts: [KasseSplitPart]? = nil) -> SplitInputs {
        let parts = parts ?? expense.shares.map { KasseSplitPart(participantId: $0.participantId, weight: $0.weight) }
        return SplitInputs(
            mode: expense.splitMode, cents: SyncFormat.cents(expense.amount),
            parts: parts.sorted { ($0.participantId, $0.weight) < ($1.participantId, $1.weight) })
    }

    private struct SplitInputs: Equatable {
        var mode: KasseSplitMode
        var cents: Int
        var parts: [KasseSplitPart]
    }
}

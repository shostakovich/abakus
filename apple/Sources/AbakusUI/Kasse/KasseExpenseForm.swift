import AbakusCore
import Foundation
import Observation

/// A person the expense may be for, with their weight as typed and their share as the split would give it.
public struct KasseFormPerson: Identifiable, Hashable, Sendable {
    public var id: String
    /// "Cleo (archiviert)" for an archived person.
    public var name: String
    public var isSelected: Bool
    public var weightText: String
    /// "15,01 €" while selected and the split reads.
    public var shareText: String?
}

/// The line under the people: "Summe 100 %.", "Noch 5,00 € offen.", red while it is off.
public struct KasseSplitSum: Hashable, Sendable {
    public var text: String
    public var isError: Bool
}

/// The web's expense form (`Abakus.Kasse.Expenses.Form`): title, date, category (suggested from earlier expenses),
/// who paid, the amount in euros, whether it is a reimbursement, the note, and for whom with the four split modes,
/// each person's weight and share and the sum as one types. Each edit follows what it implies, as on the web. A
/// saved expense in another currency keeps its money and shows it read-only.
@MainActor
@Observable
public final class KasseExpenseForm: Identifiable {
    nonisolated public static let newTitle = "Ausgabe hinzufügen"
    nonisolated public static let editTitle = "Ausgabe bearbeiten"
    nonisolated public static let createTitle = "Anlegen"
    nonisolated public static let saveTitle = "Speichern"
    nonisolated public static let deleteTitle = "Löschen"
    nonisolated public static let titlePrompt = "z. B. Einkauf Wochenmarkt"
    nonisolated public static let noCategory = "Keine Kategorie"
    nonisolated public static let suggestedHint = "Vorschlag anhand früherer Ausgaben"
    nonisolated public static let reimbursementLabel = "Das ist eine Rückzahlung"
    nonisolated public static let notesLabel = "Notiz"
    nonisolated public static let splitModeLabel = "Aufteilung"
    nonisolated public static let splitHint =
        "Nach Anteilen: z. B. 2 : 1. Nach Prozent: zusammen 100 %. Nach Beträgen: zusammen der Gesamtbetrag."
    nonisolated public static let selectAllTitle = "Alle auswählen"
    nonisolated public static let selectNoneTitle = "Keine auswählen"
    nonisolated public static let historyTitle = "Verlauf"
    nonisolated public static let moneyHint =
        "Betrag und Aufteilung dieser Ausgabe lassen sich bisher nur im Web ändern."

    public let id = UUID()
    public let expenseId: String
    public let isNew: Bool
    public var title: String {
        didSet {
            errors[.title] = nil
            if title != oldValue { suggestCategory() }
        }
    }
    public var date: DateWithoutTime
    public var categoryId: String? {
        didSet {
            errors[.category] = nil
            if !isSuggesting { isCategorySuggested = false }
        }
    }
    /// The category was suggested, not chosen.
    public private(set) var isCategorySuggested = false
    public var paidById: String? { didSet { errors[.paidBy] = nil } }
    public var amountText: String {
        didSet {
            errors[.amount] = nil
            errors[.parts] = nil
        }
    }
    public var isReimbursement: Bool {
        didSet {
            errors[.parts] = nil
            if isReimbursement && !oldValue { startReimbursement() }
        }
    }
    public var notes: String { didSet { errors[.notes] = nil } }
    public var splitMode: KasseSplitMode {
        didSet {
            errors[.parts] = nil
            if splitMode != oldValue { fillDefaults() }
        }
    }
    /// An expense in euros; one in another currency keeps its money as saved.
    public let canChangeMoney: Bool
    public let categoryChoices: [KasseChoice]
    public let payerChoices: [KasseChoice]
    /// The money of an expense whose money stays: "200,00 € (1.200,00 THB) · Bezahlt von Anna", then its split.
    public let moneySummary: [String]
    public internal(set) var errors: [KasseExpenseField: String] = [:]
    private var rows: [Row] { didSet { errors[.parts] = nil } }
    private let suggestions: KasseSuggestions
    private var isSuggesting = false
    /// The split as saved and the shares it gave, so a preview of the same split shows them.
    private let saved: (inputs: KasseSplitInputs, shares: [String: Decimal])?
    private let blank: KasseExpenseInput
    /// What a saved expense's form held when it opened, so a save overlays only what was changed here.
    private var opened: Entries?
    private let formatter = BudgetFormatter()

    private struct Row: Hashable {
        var id: String
        var name: String
        var label: String
        var isSelected: Bool
        var weightText = ""
    }

    private struct Entries: Equatable {
        var title: String
        var date: DateWithoutTime
        var categoryId: String?
        var notes: String
        var paidById: String?
        var amountText: String
        var isReimbursement: Bool
        var splitMode: KasseSplitMode
        var rows: [Row]
    }

    init(new id: String, kasse: Kasse, payer: String?, today: DateWithoutTime) {
        expenseId = id
        isNew = true
        title = ""
        date = today
        categoryId = nil
        paidById = payer
        amountText = ""
        isReimbursement = false
        notes = ""
        splitMode = .equal
        rows = kasse.participants.filter { !$0.isArchived || $0.id == payer }.map {
            Row(id: $0.id, name: $0.name, label: Self.label($0), isSelected: !$0.isArchived)
        }
        canChangeMoney = true
        categoryChoices = Self.categories(of: kasse, keeping: nil)
        payerChoices = Self.people(of: kasse, keeping: [payer].compactMap(\.self))
        moneySummary = []
        suggestions = kasse.categorySuggestions
        saved = nil
        blank = KasseExpenseInput(id: id, date: today, paidById: payer)
    }

    /// `Form.new_reimbursement/2`: the suggested reimbursement paid back today, to its one recipient.
    init(reimbursement id: String, settling reimbursement: KasseReimbursement, kasse: Kasse, today: DateWithoutTime) {
        let people = [reimbursement.fromId, reimbursement.toId]
        expenseId = id
        isNew = true
        title = "Rückzahlung"
        date = today
        categoryId = nil
        paidById = reimbursement.fromId
        amountText =
            reimbursement.cents > 0
            ? BudgetFormatter().currencyNoSymbol(SyncFormat.amount(cents: reimbursement.cents)) : ""
        isReimbursement = true
        notes = ""
        splitMode = .equal
        rows = kasse.participants.filter { !$0.isArchived || people.contains($0.id) }.map {
            Row(id: $0.id, name: $0.name, label: Self.label($0), isSelected: $0.id == reimbursement.toId)
        }
        canChangeMoney = true
        categoryChoices = Self.categories(of: kasse, keeping: nil)
        payerChoices = Self.people(of: kasse, keeping: [reimbursement.fromId])
        moneySummary = []
        suggestions = kasse.categorySuggestions
        saved = nil
        blank = KasseExpenseInput(id: id, date: today, paidById: reimbursement.fromId)
    }

    init(editing expense: KasseExpense, kasse: Kasse) {
        expenseId = expense.id
        isNew = false
        title = expense.title
        date = expense.date
        categoryId = expense.categoryId
        paidById = expense.paidById
        amountText = BudgetFormatter().currencyNoSymbol(expense.amount)
        isReimbursement = expense.isReimbursement
        notes = expense.notes
        splitMode = expense.splitMode
        let shares = Dictionary(expense.shares.map { ($0.participantId, $0) }) { first, _ in first }
        rows = kasse.participants
            .filter { !$0.isArchived || shares[$0.id] != nil || $0.id == expense.paidById }
            .map { person in
                Row(
                    id: person.id, name: person.name, label: Self.label(person), isSelected: shares[person.id] != nil,
                    weightText: shares[person.id].map { expense.splitMode.weightText($0.weight) } ?? "")
            }
        canChangeMoney = !expense.isForeign
        categoryChoices = Self.categories(of: kasse, keeping: expense.categoryId)
        payerChoices = Self.people(of: kasse, keeping: [expense.paidById].compactMap(\.self))
        moneySummary = canChangeMoney ? [] : Self.summary(of: expense, in: kasse)
        suggestions = kasse.categorySuggestions
        saved = (
            KasseSplitInputs(expense),
            Dictionary(expense.shares.map { ($0.participantId, $0.amount) }) { first, _ in first }
        )
        blank = KasseExpenseInput(expense)
        opened = entries
    }

    private var entries: Entries {
        Entries(
            title: title, date: date, categoryId: categoryId, notes: notes, paidById: paidById,
            amountText: amountText, isReimbursement: isReimbursement, splitMode: splitMode, rows: rows)
    }

    public var sheetTitle: String { isNew ? Self.newTitle : Self.editTitle }

    public var confirmTitle: String { isNew ? Self.createTitle : Self.saveTitle }

    public var payerLabel: String { isReimbursement ? "Zurückgezahlt von" : "Bezahlt von" }

    public var forWhomTitle: String { isReimbursement ? "An wen?" : "Für wen?" }

    public var forWhomHint: String {
        isReimbursement ? "Wähle genau eine Person, die das Geld bekommen hat." : "Wähle, für wen bezahlt wurde."
    }

    /// Each person's weight shows in every mode but an equal split.
    public var showsWeights: Bool { !isReimbursement && splitMode != .equal }

    /// What the weights are: "Anteile", "%" or "€".
    public var weightUnit: String {
        switch splitMode {
        case .shares: "Anteile"
        case .percent: "%"
        case .equal, .amount: "€"
        }
    }

    public var people: [KasseFormPerson] {
        let shares = preview.shares
        return rows.map { row in
            KasseFormPerson(
                id: row.id, name: row.label, isSelected: row.isSelected, weightText: row.weightText,
                shareText: row.isSelected ? shares[row.id].map(formatter.currency) : nil)
        }
    }

    /// Only for a split by percent or amounts; none for a reimbursement.
    public var splitSum: KasseSplitSum? {
        isReimbursement ? nil : preview.sum
    }

    public var areAllSelected: Bool { rows.allSatisfy(\.isSelected) }

    public var selectAllButtonTitle: String { areAllSelected ? Self.selectNoneTitle : Self.selectAllTitle }

    /// A reimbursement goes to one person: ticking one unticks the other.
    public func toggle(_ personId: String) {
        guard let index = rows.firstIndex(where: { $0.id == personId }) else { return }
        let isSelected = !rows[index].isSelected
        if isReimbursement && isSelected {
            select(only: personId)
        } else {
            rows[index].isSelected = isSelected
            if [.percent, .amount].contains(mode) { fillDefaults() }
        }
    }

    public func setWeight(_ text: String, of personId: String) {
        guard let index = rows.firstIndex(where: { $0.id == personId }) else { return }
        rows[index].weightText = text
    }

    public func selectAllClicked() {
        let selectsAll = !areAllSelected
        for index in rows.indices { rows[index].isSelected = selectsAll }
        if [.percent, .amount].contains(mode) { fillDefaults() }
    }

    /// What the form saves over `current`, the expense as the device holds it now: only the fields changed here, so
    /// what a sync brought meanwhile stays; or the field messages that keep it from saving.
    func input(over current: KasseExpense?) -> Result<KasseExpenseInput, KasseExpenseError> {
        let now = entries
        func changed<Value: Equatable>(_ field: KeyPath<Entries, Value>) -> Bool {
            opened.map { $0[keyPath: field] != now[keyPath: field] } ?? true
        }
        var input = current.map(KasseExpenseInput.init) ?? blank
        if changed(\.title) { input.title = title }
        if changed(\.date) { input.date = date }
        if changed(\.categoryId) { input.categoryId = categoryId }
        if changed(\.notes) { input.notes = notes }
        let changesMoney =
            changed(\.paidById) || changed(\.amountText) || changed(\.isReimbursement) || changed(\.splitMode)
            || changed(\.rows)
        guard canChangeMoney && changesMoney else { return .success(input) }
        var messages: [KasseExpenseField: String] = [:]
        let amount = KasseMoney.parse(amountText)
        if case .failure(let failure) = amount { messages[.amount] = failure.message }
        if case .success(let cents) = amount, cents <= 0 { messages[.amount] = "Der Betrag muss größer als 0 sein." }
        let parts = enteredParts
        if case .failure(let failure) = parts { messages[.parts] = failure.message }
        guard messages.isEmpty, case .success(let cents) = amount, case .success(let parts) = parts else {
            return .failure(KasseExpenseError(messages: messages))
        }
        input.paidById = paidById
        input.isReimbursement = isReimbursement
        input.amount = SyncFormat.amount(cents: cents)
        input.originalAmount = nil
        input.originalCurrency = "EUR"
        input.fxRate = nil
        input.fxSource = nil
        input.splitMode = mode
        input.parts = parts
        return .success(input)
    }

    /// A reimbursement splits equally.
    private var mode: KasseSplitMode { isReimbursement ? .equal : splitMode }

    private var selectedRows: [Row] { rows.filter(\.isSelected) }

    private var enteredParts: Result<[KasseSplitPart], KasseSplit.Failure> {
        let selected = selectedRows
        if isReimbursement {
            guard selected.count == 1 else {
                return .failure(
                    .init(
                        message:
                            "Eine Rückzahlung geht an genau eine Person – bitte genau einen Empfänger ankreuzen."))
            }
            return .success([KasseSplitPart(participantId: selected[0].id, weight: 0)])
        }
        guard !selected.isEmpty else {
            return .failure(.init(message: "Bitte mindestens eine Person ankreuzen, für die bezahlt wurde."))
        }
        var parts: [KasseSplitPart] = []
        for row in selected {
            switch mode.weight(from: Self.weightOrDefault(mode, row.weightText)) {
            case .success(let weight) where weight < 0:
                return .failure(.init(message: "\(row.name): Negative Werte sind nicht erlaubt."))
            case .success(let weight):
                parts.append(KasseSplitPart(participantId: row.id, weight: weight))
            case .failure(let failure):
                let message = failure.message.hasPrefix(row.name) ? failure.message : "\(row.name): \(failure.message)"
                return .failure(.init(message: message))
            }
        }
        return .success(parts)
    }

    /// `Form.preview/1`: the shares of the amount as entered, ties by the expense's id or as saved while the split
    /// is, and the sum of percentages or amounts.
    private var preview: (shares: [String: Decimal], sum: KasseSplitSum?) {
        guard case .success(let total) = KasseMoney.parse(amountText), total > 0 else { return ([:], nil) }
        let selected = selectedRows.sorted { $0.id < $1.id }
        guard !selected.isEmpty else { return ([:], nil) }
        let mode = mode
        let weights = selected.compactMap { row in
            mode == .equal ? 1 : try? mode.weight(from: Self.weightOrDefault(mode, row.weightText)).get()
        }
        guard weights.count == selected.count, weights.allSatisfy({ $0 >= 0 }) else {
            return ([:], KasseSplitSum(text: "Bitte nur gültige Zahlen eingeben.", isError: true))
        }
        let ids = selected.map(\.id)
        let inputs = KasseSplitInputs(
            mode: mode, cents: total, weights: Dictionary(uniqueKeysWithValues: zip(ids, weights)))
        let sum = Self.sum(mode, weights: weights, total: total)
        guard sum?.isError != true, weights.reduce(0, +) > 0 else { return ([:], sum) }
        if let saved, saved.inputs == inputs { return (saved.shares, sum) }
        let cents = KasseSplit.allocate(total, weights: weights, rotation: KasseSplit.rotation(of: expenseId))
        return (Dictionary(uniqueKeysWithValues: zip(ids, cents.map { SyncFormat.amount(cents: $0) })), sum)
    }

    private static func sum(_ mode: KasseSplitMode, weights: [Int], total: Int) -> KasseSplitSum? {
        let sum = weights.reduce(0, +)
        let formatter = BudgetFormatter()
        func euros(_ cents: Int) -> String { formatter.currency(SyncFormat.amount(cents: cents)) }
        switch mode {
        case .percent:
            let missing = 10_000 - sum
            guard missing != 0 else { return KasseSplitSum(text: "Summe 100 %.", isError: false) }
            let rest =
                missing > 0
                ? "es fehlen \(KasseMoney.percentText(missing))" : "\(KasseMoney.percentText(-missing)) zu viel"
            return KasseSplitSum(text: "Summe \(KasseMoney.percentText(sum)) % – \(rest) %.", isError: true)
        case .amount:
            if sum == total { return KasseSplitSum(text: "Passt: \(euros(sum)).", isError: false) }
            return total > sum
                ? KasseSplitSum(text: "Noch \(euros(total - sum)) offen.", isError: true)
                : KasseSplitSum(text: "\(euros(sum - total)) zu viel.", isError: true)
        case .equal, .shares:
            return nil
        }
    }

    private static func weightOrDefault(_ mode: KasseSplitMode, _ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.isEmpty else { return text }
        return mode == .shares ? "1" : "0"
    }

    /// Even weights for the selected people: one share each, an even 100 %, or the amount in even parts.
    private func fillDefaults() {
        let selected = selectedRows.map(\.id).sorted()
        let ones = Array(repeating: 1, count: selected.count)
        let weights: [String]
        switch mode {
        case .shares:
            weights = ones.map { _ in "1" }
        case .percent:
            weights = KasseSplit.allocate(10_000, weights: ones, rotation: 0).map(KasseMoney.percentText)
        case .amount:
            if case .success(let total) = KasseMoney.parse(amountText), total > 0 {
                weights = KasseSplit.allocate(total, weights: ones, rotation: 0).map { mode.weightText($0) }
            } else {
                weights = ones.map { _ in "" }
            }
        case .equal:
            weights = ones.map { _ in "" }
        }
        let defaults = Dictionary(uniqueKeysWithValues: zip(selected, weights))
        for index in rows.indices { rows[index].weightText = defaults[rows[index].id] ?? "" }
    }

    /// The title "Rückzahlung" if none is given, and the first person besides the payer as the recipient.
    private func startReimbursement() {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = "Rückzahlung" }
        select(only: selectedRows.map(\.id).sorted().first { $0 != paidById })
    }

    private func select(only personId: String?) {
        for index in rows.indices { rows[index].isSelected = rows[index].id == personId }
    }

    /// A new title suggests a category while none was chosen.
    private func suggestCategory() {
        guard categoryId == nil || isCategorySuggested else { return }
        let suggested = suggestions.suggest(title)
        isSuggesting = true
        categoryId = suggested
        isSuggesting = false
        isCategorySuggested = suggested != nil
    }

    private static func label(_ person: KasseParticipant) -> String {
        person.isArchived ? "\(person.name) (archiviert)" : person.name
    }

    private static func categories(of kasse: Kasse, keeping current: String?) -> [KasseChoice] {
        kasse.categories.filter { !$0.isArchived || $0.id == current }
            .map { KasseChoice(id: $0.id, name: $0.isArchived ? "\($0.name) (archiviert)" : $0.name) }
    }

    private static func people(of kasse: Kasse, keeping current: [String]) -> [KasseChoice] {
        kasse.participants.filter { !$0.isArchived || current.contains($0.id) }
            .map { KasseChoice(id: $0.id, name: label($0)) }
    }

    private static func summary(of expense: KasseExpense, in kasse: Kasse) -> [String] {
        let formatter = BudgetFormatter()
        let name = { (id: String?) in id.flatMap { kasse.participant($0)?.name } ?? "" }
        var amount = formatter.currency(expense.amount)
        if expense.isForeign {
            amount += " (\(formatter.money(minorUnits: expense.originalAmount, currency: expense.originalCurrency)))"
        }
        let payer = expense.isReimbursement ? "Zurückgezahlt von" : "Bezahlt von"
        let split = expense.shares.map { "\(name($0.participantId)) \(formatter.currency($0.amount))" }
            .joined(separator: ", ")
        return [
            "\(amount) · \(payer) \(name(expense.paidById))",
            expense.isReimbursement ? "An \(split)" : "\(expense.splitMode.label): \(split)",
        ]
    }
}

/// What a split's shares follow from but the expense's id, as `Expense.split_inputs/1` has it.
struct KasseSplitInputs: Equatable {
    var mode: KasseSplitMode
    var cents: Int
    var weights: [String: Int]

    init(mode: KasseSplitMode, cents: Int, weights: [String: Int]) {
        self.mode = mode
        self.cents = cents
        self.weights = weights
    }

    init(_ expense: KasseExpense) {
        self.init(
            mode: expense.splitMode, cents: SyncFormat.cents(expense.amount),
            weights: Dictionary(expense.shares.map { ($0.participantId, $0.weight) }) { first, _ in first })
    }
}

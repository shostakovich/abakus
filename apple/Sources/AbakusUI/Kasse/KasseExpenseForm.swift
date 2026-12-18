import AbakusCore
import Foundation
import Observation

/// A person the expense may be for, with their share as the split would give it.
public struct KasseFormPerson: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var isSelected: Bool
    /// "15,01 €" while selected and the amount reads.
    public var shareText: String?
}

/// The web's expense form for an expense in euros split equally: title, date, category, who paid, the amount and for
/// whom. A saved expense the apps cannot split yet (a reimbursement, another split mode, another currency) keeps its
/// money and shows it read-only.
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
    nonisolated public static let forWhomTitle = "Für wen?"
    nonisolated public static let forWhomHint = "Wähle, für wen bezahlt wurde."
    nonisolated public static let selectAllTitle = "Alle auswählen"
    nonisolated public static let selectNoneTitle = "Keine auswählen"
    nonisolated public static let moneyHint =
        "Betrag und Aufteilung dieser Ausgabe lassen sich bisher nur im Web ändern."

    public let id = UUID()
    public let expenseId: String
    public let isNew: Bool
    public var title: String { didSet { errors[.title] = nil } }
    public var date: DateWithoutTime
    public var categoryId: String? { didSet { errors[.category] = nil } }
    public var paidById: String? { didSet { errors[.paidBy] = nil } }
    public var amountText: String { didSet { errors[.amount] = nil } }
    public private(set) var selectedIds: Set<String> { didSet { errors[.parts] = nil } }
    /// A new expense, or one in euros split equally; any other keeps its money as saved.
    public let canChangeMoney: Bool
    public let categoryChoices: [KasseChoice]
    public let payerChoices: [KasseChoice]
    /// The money of an expense whose money stays: "200,00 € · Bezahlt von Anna", then its split.
    public let moneySummary: [String]
    public internal(set) var errors: [KasseExpenseField: String] = [:]
    private let candidates: [KasseChoice]
    private let blank: KasseExpenseInput
    /// What a saved expense's form held when it opened, so a save overlays only what was changed here.
    private var opened: Entries?
    private let formatter = BudgetFormatter()

    private struct Entries: Equatable {
        var title: String
        var date: DateWithoutTime
        var categoryId: String?
        var paidById: String?
        var amountText: String
        var selectedIds: Set<String>
    }

    init(new id: String, kasse: Kasse, payer: String?, today: DateWithoutTime) {
        expenseId = id
        isNew = true
        title = ""
        date = today
        categoryId = nil
        paidById = payer
        amountText = ""
        let active = kasse.participants.filter { !$0.isArchived }
        selectedIds = Set(active.map(\.id))
        canChangeMoney = true
        candidates = active.map { KasseChoice(id: $0.id, name: $0.name) }
        categoryChoices = Self.categories(of: kasse, keeping: nil)
        payerChoices = Self.people(of: kasse, keeping: [payer].compactMap(\.self))
        moneySummary = []
        blank = KasseExpenseInput(id: id, date: today, paidById: payer)
    }

    init(editing expense: KasseExpense, kasse: Kasse) {
        expenseId = expense.id
        isNew = false
        title = expense.title
        date = expense.date
        categoryId = expense.categoryId
        paidById = expense.paidById
        amountText = BudgetFormatter().currencySimple(expense.amount)
        let shared = expense.shares.map(\.participantId)
        selectedIds = Set(shared)
        canChangeMoney = expense.splitMode == .equal && !expense.isForeign && !expense.isReimbursement
        candidates = kasse.participants
            .filter { !$0.isArchived || shared.contains($0.id) }
            .map { KasseChoice(id: $0.id, name: Self.label($0)) }
        categoryChoices = Self.categories(of: kasse, keeping: expense.categoryId)
        payerChoices = Self.people(of: kasse, keeping: [expense.paidById].compactMap(\.self))
        moneySummary = canChangeMoney ? [] : Self.summary(of: expense, in: kasse)
        blank = KasseExpenseInput(expense)
        opened = entries
    }

    private var entries: Entries {
        Entries(
            title: title, date: date, categoryId: categoryId, paidById: paidById, amountText: amountText,
            selectedIds: selectedIds)
    }

    public var sheetTitle: String { isNew ? Self.newTitle : Self.editTitle }

    public var confirmTitle: String { isNew ? Self.createTitle : Self.saveTitle }

    public var people: [KasseFormPerson] {
        let shares = previewShares
        return candidates.map { person in
            let isSelected = selectedIds.contains(person.id)
            return KasseFormPerson(
                id: person.id, name: person.name, isSelected: isSelected,
                shareText: isSelected ? shares[person.id].map(formatter.currency) : nil)
        }
    }

    public var areAllSelected: Bool { candidates.allSatisfy { selectedIds.contains($0.id) } }

    public var selectAllButtonTitle: String { areAllSelected ? Self.selectNoneTitle : Self.selectAllTitle }

    public func toggle(_ personId: String) {
        if selectedIds.contains(personId) {
            selectedIds.remove(personId)
        } else {
            selectedIds.insert(personId)
        }
    }

    public func selectAllClicked() {
        selectedIds = areAllSelected ? [] : Set(candidates.map(\.id))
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
        let changesMoney = changed(\.paidById) || changed(\.amountText) || changed(\.selectedIds)
        guard canChangeMoney && changesMoney else { return .success(input) }
        guard let amount = enteredAmount else {
            let blank = amountText.trimmingCharacters(in: .whitespaces).isEmpty
            return .failure(.on(.amount, blank ? "Bitte einen Betrag eingeben." : "Ungültiger Betrag."))
        }
        input.paidById = paidById
        input.isReimbursement = false
        input.amount = amount
        input.originalAmount = nil
        input.originalCurrency = "EUR"
        input.fxRate = nil
        input.fxSource = nil
        input.splitMode = .equal
        input.parts = enteredParts
        return .success(input)
    }

    private var enteredAmount: Decimal? {
        let text = amountText.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : formatter.parseBalance(text)
    }

    private var enteredParts: [KasseSplitPart] {
        candidates.filter { selectedIds.contains($0.id) }.map { KasseSplitPart(participantId: $0.id) }
    }

    private var previewShares: [String: Decimal] {
        guard canChangeMoney, let amount = enteredAmount else { return [:] }
        return KasseSplit.equalShares(of: amount, among: enteredParts.map(\.participantId), expenseId: expenseId)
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

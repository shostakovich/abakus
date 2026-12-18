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

/// Looks up the rate of a currency on a day from the rates the device holds (`Kasse.rate(of:on:today:ecb:)`).
public typealias KasseRateLookup = @MainActor (String, DateWithoutTime) -> KasseRate?

/// The web's expense form (`Abakus.Kasse.Expenses.Form`): title, date, category (suggested from earlier expenses),
/// who paid, the currency, the amount with a foreign one's rate and its value in euros, whether it is a
/// reimbursement, the note, and for whom with the four split modes, each person's weight and share and the sum as one
/// types. Each edit follows what it implies, as on the web: a new currency or date looks its rate up, a typed rate is
/// manual.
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
    nonisolated public static let currencyLabel = "Währung"
    nonisolated public static let otherCurrencyTitle = "Andere …"
    nonisolated public static let otherCurrencyPrompt = "ISO-Code, z. B. THB"
    nonisolated public static let rateLabel = "Wechselkurs"
    nonisolated public static let ratePrompt = "automatisch"
    nonisolated public static let loadRateTitle = "EZB-Kurs laden"
    nonisolated public static let euroAmountLabel = "Umgerechnet in Euro"
    nonisolated public static let budgetAccountLabel = "Konto im Budget"
    nonisolated public static let budgetAccountOpen = "Noch offen"
    nonisolated public static let budgetAccountHint = "Das Konto, von dem das Geld ging oder auf das es kam."
    /// The currencies the form offers, as on the web; another code is typed as "Andere …", tagged "".
    nonisolated public static let commonCurrencies = [
        "EUR", "USD", "GBP", "CHF", "DKK", "SEK", "NOK", "PLN", "CZK", "HUF", "TRY", "JPY", "CAD", "AUD",
    ]

    nonisolated public static func currencyTitle(_ code: String) -> String {
        switch code {
        case "EUR": "EUR – Euro"
        case "": otherCurrencyTitle
        default: code
        }
    }

    public let id = UUID()
    public let expenseId: String
    public let isNew: Bool
    public var title: String {
        didSet {
            errors[.title] = nil
            if title != oldValue { suggestCategory() }
        }
    }
    public var date: DateWithoutTime {
        didSet {
            errors[.date] = nil
            if date != oldValue && rateSource != .manual { lookUpRate() }
        }
    }
    public var categoryId: String? {
        didSet {
            errors[.category] = nil
            if !isSuggesting { isCategorySuggested = false }
        }
    }
    /// The category was suggested, not chosen.
    public private(set) var isCategorySuggested = false
    public var paidById: String? { didSet { errors[.paidBy] = nil } }
    /// One of `commonCurrencies`, or "" for the code typed as `currencyOther`.
    public var currency: String {
        didSet { currencyChanged(from: Self.code(oldValue, currencyOther)) }
    }
    public var currencyOther: String {
        didSet { currencyChanged(from: Self.code(currency, oldValue)) }
    }
    /// A foreign currency's rate as typed: units per 1 €.
    public var rateText: String {
        didSet {
            errors[.rate] = nil
            guard !isPuttingRate, rateText != oldValue else { return }
            rateSource = .manual
            rateHintText = "Von Hand eingetragener Kurs."
        }
    }
    /// Where the rate came from; a typed one is manual.
    public private(set) var rateSource: KasseRate.Source?
    private var rateHintText: String?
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
    public let categoryChoices: [KasseChoice]
    public let payerChoices: [KasseChoice]
    /// The account the budget owner books a reimbursement against; nil while it is open.
    public var budgetAccountId: String?
    /// The accounts the budget owner can choose, none for anybody else or while the budget link is off.
    public private(set) var budgetAccountChoices: [KasseChoice] = []
    private var budgetOwner: String?
    private var openedBudgetAccountId: String?
    public internal(set) var errors: [KasseExpenseField: String] = [:]
    private var rows: [Row] { didSet { errors[.parts] = nil } }
    private let suggestions: KasseSuggestions
    private let rates: KasseRateLookup
    private var isSuggesting = false
    private var isPuttingRate = false
    /// The split as saved and the shares it gave, so a preview of the same split shows them.
    private let saved: (inputs: KasseSplitInputs, shares: [String: Decimal])?
    private let blank: KasseExpenseInput
    /// What a saved expense's form held when it opened, so a save overlays only what was changed here.
    private var opened: Entries?
    private var initial: Entries?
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
        var currencyCode: String
        var amountText: String
        var rateText: String
        var isReimbursement: Bool
        var splitMode: KasseSplitMode
        var rows: [Row]
    }

    init(new id: String, kasse: Kasse, payer: String?, today: DateWithoutTime, rates: @escaping KasseRateLookup) {
        expenseId = id
        isNew = true
        title = ""
        date = today
        categoryId = nil
        paidById = payer
        currency = "EUR"
        currencyOther = ""
        rateText = ""
        amountText = ""
        isReimbursement = false
        notes = ""
        splitMode = .equal
        rows = kasse.participants.filter { !$0.isArchived || $0.id == payer }.map {
            Row(id: $0.id, name: $0.name, label: Self.label($0), isSelected: !$0.isArchived)
        }
        categoryChoices = Self.categories(of: kasse, keeping: nil)
        payerChoices = Self.people(of: kasse, keeping: [payer].compactMap(\.self))
        suggestions = kasse.categorySuggestions
        self.rates = rates
        saved = nil
        blank = KasseExpenseInput(id: id, date: today, paidById: payer)
        initial = entries
    }

    /// `Form.new_reimbursement/2`: the suggested reimbursement paid back today, to its one recipient.
    init(
        reimbursement id: String, settling reimbursement: KasseReimbursement, kasse: Kasse, today: DateWithoutTime,
        rates: @escaping KasseRateLookup
    ) {
        let people = [reimbursement.fromId, reimbursement.toId]
        expenseId = id
        isNew = true
        title = "Rückzahlung"
        date = today
        categoryId = nil
        paidById = reimbursement.fromId
        currency = "EUR"
        currencyOther = ""
        rateText = ""
        amountText =
            reimbursement.cents > 0
            ? BudgetFormatter().currencyNoSymbol(SyncFormat.amount(cents: reimbursement.cents)) : ""
        isReimbursement = true
        notes = ""
        splitMode = .equal
        rows = kasse.participants.filter { !$0.isArchived || people.contains($0.id) }.map {
            Row(id: $0.id, name: $0.name, label: Self.label($0), isSelected: $0.id == reimbursement.toId)
        }
        categoryChoices = Self.categories(of: kasse, keeping: nil)
        payerChoices = Self.people(of: kasse, keeping: [reimbursement.fromId])
        suggestions = kasse.categorySuggestions
        self.rates = rates
        saved = nil
        blank = KasseExpenseInput(id: id, date: today, paidById: reimbursement.fromId)
        initial = entries
    }

    init(editing expense: KasseExpense, kasse: Kasse, rates: @escaping KasseRateLookup) {
        let code = expense.isForeign ? KasseCurrency.normalized(expense.originalCurrency) : "EUR"
        expenseId = expense.id
        isNew = false
        title = expense.title
        date = expense.date
        categoryId = expense.categoryId
        paidById = expense.paidById
        currency = Self.commonCurrencies.contains(code) ? code : ""
        currencyOther = Self.commonCurrencies.contains(code) ? "" : code
        rateText = expense.isForeign ? KasseMoney.rateText(expense.fxRate.flatMap(Double.init) ?? 0) : ""
        rateSource = expense.isForeign ? expense.fxSource.flatMap(KasseRate.Source.init) : nil
        amountText =
            expense.isForeign
            ? BudgetFormatter().amount(minorUnits: expense.originalAmount, currency: code)
            : BudgetFormatter().currencyNoSymbol(expense.amount)
        isReimbursement = expense.isReimbursement
        notes = expense.notes
        splitMode = expense.splitMode
        let shares = Dictionary(expense.shares.map { ($0.participantId, $0) }) { first, _ in first }
        rows = kasse.participants
            .filter { !$0.isArchived || shares[$0.id] != nil || $0.id == expense.paidById }
            .map { person in
                Row(
                    id: person.id, name: person.name, label: Self.label(person), isSelected: shares[person.id] != nil,
                    weightText: shares[person.id].map { expense.splitMode.weightText($0.weight, currency: code) } ?? ""
                )
            }
        categoryChoices = Self.categories(of: kasse, keeping: expense.categoryId)
        payerChoices = Self.people(of: kasse, keeping: [expense.paidById].compactMap(\.self))
        suggestions = kasse.categorySuggestions
        self.rates = rates
        saved = (
            KasseSplitInputs(expense),
            Dictionary(expense.shares.map { ($0.participantId, $0.amount) }) { first, _ in first }
        )
        blank = KasseExpenseInput(expense)
        opened = entries
        initial = entries
    }

    private var entries: Entries {
        Entries(
            title: title, date: date, categoryId: categoryId, notes: notes, paidById: paidById,
            currencyCode: currencyCode, amountText: amountText, rateText: rateText, isReimbursement: isReimbursement,
            splitMode: splitMode, rows: rows)
    }

    /// `BudgetLink.reimbursement_accounts/1` and the account booked so far, for the budget owner `reader`.
    func offerBudgetAccounts(_ choices: [KasseChoice], to reader: String, booked: String?) {
        budgetAccountChoices = choices
        budgetOwner = reader
        budgetAccountId = booked
        openedBudgetAccountId = booked
    }

    /// "Konto im Budget" shows for a reimbursement the budget owner pays or receives.
    public var showsBudgetAccount: Bool {
        guard let budgetOwner, isReimbursement, !budgetAccountChoices.isEmpty else { return false }
        return paidById == budgetOwner || selectedRows.contains { $0.id == budgetOwner }
    }

    /// What the save writes of the budget account: nil unless it shows and was changed here.
    var budgetAccountChoice: KasseBudgetAccount? {
        guard showsBudgetAccount, budgetAccountId != openedBudgetAccountId else { return nil }
        return budgetAccountId.map(KasseBudgetAccount.account) ?? .open
    }

    /// Something was entered here, so a swipe does not close the sheet.
    public var hasChanges: Bool { entries != initial || budgetAccountId != openedBudgetAccountId }

    public var sheetTitle: String { isNew ? Self.newTitle : Self.editTitle }

    public var confirmTitle: String { isNew ? Self.createTitle : Self.saveTitle }

    public var payerLabel: String { isReimbursement ? "Zurückgezahlt von" : "Bezahlt von" }

    public var forWhomTitle: String { isReimbursement ? "An wen?" : "Für wen?" }

    public var forWhomHint: String {
        isReimbursement ? "Wähle genau eine Person, die das Geld bekommen hat." : "Wähle, für wen bezahlt wurde."
    }

    /// Each person's weight shows in every mode but an equal split.
    public var showsWeights: Bool { !isReimbursement && splitMode != .equal }

    /// What the weights are: "Anteile", "%" or the currency's unit.
    public var weightUnit: String {
        switch splitMode {
        case .shares: "Anteile"
        case .percent: "%"
        case .equal, .amount: unit
        }
    }

    /// The code chosen or typed as another, in capitals.
    public var currencyCode: String { Self.code(currency, currencyOther) }

    private static func code(_ chosen: String, _ other: String) -> String {
        KasseCurrency.normalized(chosen.isEmpty ? other : chosen)
    }

    /// Another currency than euros: the amount is in it and converts at the rate.
    public var isForeign: Bool { !KasseCurrency.isEuro(currencyCode) }

    /// "€", or a foreign currency's code.
    public var unit: String { isForeign ? currencyCode : "€" }

    public var showsCurrencyOther: Bool { currency.isEmpty }

    /// "EZB-Kurs vom 01.11.2026.", or what to do without one.
    public var rateHint: String {
        if let rateHintText { return rateHintText }
        switch rateSource {
        case .manual: return "Von Hand eingetragener Kurs."
        case .ecb: return "EZB-Kurs."
        case .fixed, nil: return "Leer lassen für den EZB-Kurs."
        }
    }

    /// "EZB-Kurs laden" while the rate is none or not the ECB's.
    public var showsLoadRate: Bool { isForeign && rateSource != .ecb }

    /// The amount converted at the rate, "31,48 €", or "–" while it does not read.
    public var euroAmountText: String {
        euroCents.map { formatter.currency(SyncFormat.amount(cents: $0)) } ?? "–"
    }

    public func loadRateClicked() {
        lookUpRate()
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
            changed(\.paidById) || changed(\.currencyCode) || changed(\.amountText) || changed(\.rateText)
            || changed(\.isReimbursement) || changed(\.splitMode) || changed(\.rows)
        guard changesMoney else { return .success(input) }
        let code = currencyCode
        var messages: [KasseExpenseField: String] = [:]
        if code.isEmpty {
            messages[.currency] = "Bitte eine Währung angeben."
        } else if !KasseCurrency.isValid(code) {
            messages[.currency] = "Ungültige Währung „\(code)“ – bitte einen dreistelligen ISO-Code wie USD angeben."
        }
        let amount = KasseMoney.parse(amountText, decimals: KasseCurrency.decimals(code))
        if case .failure(let failure) = amount { messages[.amount] = failure.message }
        if case .success(let minor) = amount, minor <= 0 { messages[.amount] = "Der Betrag muss größer als 0 sein." }
        let typedRate = isForeign && !rateText.trimmingCharacters(in: .whitespaces).isEmpty
        let rate = typedRate ? KasseMoney.parseRate(rateText) : nil
        if case .failure(let failure) = rate { messages[.rate] = failure.message }
        let parts = enteredParts
        if case .failure(let failure) = parts { messages[.parts] = failure.message }
        guard messages.isEmpty, case .success(let minor) = amount, case .success(let parts) = parts else {
            return .failure(KasseExpenseError(messages: messages))
        }
        input.paidById = paidById
        input.isReimbursement = isReimbursement
        input.splitMode = mode
        input.parts = parts
        guard isForeign else {
            input.amount = SyncFormat.amount(cents: minor)
            input.originalAmount = nil
            input.originalCurrency = "EUR"
            input.fxRate = nil
            input.fxSource = nil
            return .success(input)
        }
        guard let resolved = resolvedRate(typed: try? rate?.get(), on: input.date, over: current) else {
            return .failure(
                .on(
                    .rate,
                    "Für \(code) ist am \(formatter.dateLong(input.date)) kein Wechselkurs verfügbar. "
                        + "Kurs bitte von Hand eintragen."))
        }
        input.amount = SyncFormat.amount(cents: euroCents ?? 0)
        input.originalAmount = minor
        input.originalCurrency = code
        input.fxRate = KasseMoney.decimalText(resolved.rate)
        input.fxSource = resolved.source.rawValue
        return .success(input)
    }

    /// `Expenses.resolve_rate/5`: a typed rate that is not the ECB's is manual, an ECB rate stays as saved, any other
    /// is the rate of the day, put into the form.
    private func resolvedRate(typed: Double?, on day: DateWithoutTime, over current: KasseExpense?)
        -> (rate: Double, source: KasseRate.Source)?
    {
        if let typed, rateSource != .ecb { return (typed, .manual) }
        if let typed, let current, current.fxSource == KasseRate.Source.ecb.rawValue,
            current.originalCurrency == currencyCode, current.date == day, current.fxRate.flatMap(Double.init) == typed
        {
            return (typed, .ecb)
        }
        let found = rates(currencyCode, day)
        putRate(found)
        return found.map { ($0.rate, $0.source) }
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
            switch mode.weight(from: Self.weightOrDefault(mode, row.weightText), currency: weightCurrency) {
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
        guard let total = euroCents, total > 0 else { return ([:], nil) }
        let selected = selectedRows.sorted { $0.id < $1.id }
        guard !selected.isEmpty else { return ([:], nil) }
        let mode = mode
        let currency = weightCurrency
        let weights = selected.compactMap { row in
            mode == .equal
                ? 1 : try? mode.weight(from: Self.weightOrDefault(mode, row.weightText), currency: currency).get()
        }
        guard weights.count == selected.count, weights.allSatisfy({ $0 >= 0 }) else {
            return ([:], KasseSplitSum(text: "Bitte nur gültige Zahlen eingeben.", isError: true))
        }
        let ids = selected.map(\.id)
        let inputs = KasseSplitInputs(
            mode: mode, cents: total, weights: Dictionary(uniqueKeysWithValues: zip(ids, weights)))
        let sum = Self.sum(mode, weights: weights, total: isForeign ? originalMinor ?? 0 : total, currency: currency)
        guard sum?.isError != true, weights.reduce(0, +) > 0 else { return ([:], sum) }
        if let saved, saved.inputs == inputs { return (saved.shares, sum) }
        let cents = KasseSplit.allocate(total, weights: weights, rotation: KasseSplit.rotation(of: expenseId))
        return (Dictionary(uniqueKeysWithValues: zip(ids, cents.map { SyncFormat.amount(cents: $0) })), sum)
    }

    /// `total` is in minor units of `currency`, as the amounts of an `amount` split are.
    private static func sum(_ mode: KasseSplitMode, weights: [Int], total: Int, currency: String) -> KasseSplitSum? {
        let sum = weights.reduce(0, +)
        let formatter = BudgetFormatter()
        func euros(_ minor: Int) -> String {
            KasseCurrency.isEuro(currency)
                ? formatter.currency(SyncFormat.amount(cents: minor))
                : formatter.money(minorUnits: minor, currency: currency)
        }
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

    /// The currency the amount and an `amount` split's weights are in.
    private var weightCurrency: String { isForeign ? currencyCode : "EUR" }

    /// The amount as typed, in minor units of its currency.
    private var originalMinor: Int? {
        try? KasseMoney.parse(amountText, decimals: KasseCurrency.decimals(weightCurrency)).get()
    }

    /// `Form.eur_total/2`: the amount in euro cents, a foreign one at the rate as typed.
    private var euroCents: Int? {
        guard let minor = originalMinor else { return nil }
        guard isForeign else { return minor }
        guard case .success(let rate) = KasseMoney.parseRate(rateText) else { return nil }
        return try? KasseCurrency.euroCents(minor: minor, currency: currencyCode, rate: rate).get()
    }

    /// `Form.follow_rate/2` and `rate_lookup?/1`: a new currency drops the rate and looks its own up.
    private func currencyChanged(from old: String) {
        errors[.currency] = nil
        errors[.rate] = nil
        guard currencyCode != old else { return }
        setRate("", source: nil, hint: nil)
        lookUpRate()
    }

    private func lookUpRate() {
        let code = currencyCode
        guard KasseCurrency.isValid(code), code != "EUR" else { return }
        putRate(rates(code, date))
    }

    /// `Form.put_rate/2`.
    private func putRate(_ found: KasseRate?) {
        guard let found else {
            setRate("", source: nil, hint: "Kein Kurs verfügbar. Kurs bitte von Hand eintragen.")
            return
        }
        let kind = found.source == .manual ? "Manueller Kurs" : "EZB-Kurs"
        setRate(
            KasseMoney.rateText(found.rate), source: found.source,
            hint: "\(kind) vom \(formatter.dateLong(found.date)).")
    }

    private func setRate(_ text: String, source: KasseRate.Source?, hint: String?) {
        isPuttingRate = true
        rateText = text
        isPuttingRate = false
        rateSource = source
        rateHintText = hint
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
            if let total = originalMinor, total > 0 {
                weights = KasseSplit.allocate(total, weights: ones, rotation: 0).map {
                    mode.weightText($0, currency: weightCurrency)
                }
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

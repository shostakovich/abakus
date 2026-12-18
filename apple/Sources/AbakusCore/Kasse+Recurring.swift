import Foundation

/// How often a recurring expense repeats, as `Abakus.Kasse.Dates` counts its occurrences: always from the anchor,
/// so monthly from 31 January gives 28 February, then 31 March again.
public enum KasseFrequency: String, CaseIterable, Hashable, Sendable {
    case weekly, monthly, yearly

    /// "monatlich", as the activity log writes it.
    public var adverb: String {
        switch self {
        case .weekly: "wöchentlich"
        case .monthly: "monatlich"
        case .yearly: "jährlich"
        }
    }

    /// "Monatlich".
    public var label: String { adverb.prefix(1).uppercased() + adverb.dropFirst() }

    /// The `n`-th occurrence after `anchor`, 0 being the anchor; months and years end at the month's last day.
    public func occurrence(_ n: Int, from anchor: DateWithoutTime) -> DateWithoutTime {
        switch self {
        case .weekly: anchor.addingDays(7 * n)
        case .monthly: anchor.addingMonths(n)
        case .yearly: anchor.addingMonths(12 * n)
        }
    }

    /// The first occurrence after `day`; the anchor itself when `day` lies before it.
    public func nextOccurrence(from anchor: DateWithoutTime, after day: DateWithoutTime) -> DateWithoutTime {
        guard day >= anchor else { return anchor }
        let months = (day.year - anchor.year) * 12 + day.month - anchor.month
        let estimate =
            switch self {
            case .weekly: anchor.days(until: day) / 7
            case .monthly: months
            case .yearly: months / 12
            }
        var n = max(estimate - 1, 0)
        while occurrence(n, from: anchor) <= day { n += 1 }
        return occurrence(n, from: anchor)
    }
}

/// A recurring expense's template: the expense as entered without its date, one value that wins whole.
public struct KasseRecurringTemplate: Hashable, Sendable {
    public var title: String
    public var categoryId: String?
    public var paidById: String?
    public var notes: String
    public var isReimbursement: Bool
    public var splitMode: KasseSplitMode
    public var amountCents: Int
    public var originalAmount: Int
    public var originalCurrency: String
    public var fxRate: String?
    public var fxSource: String?
    public var parts: [KasseSplitPart]

    /// `Abakus.Kasse.Expenses.input/1` without the date.
    public init(_ expense: KasseExpense) {
        title = expense.title
        categoryId = expense.categoryId
        paidById = expense.paidById
        notes = expense.notes
        isReimbursement = expense.isReimbursement
        splitMode = expense.splitMode
        amountCents = SyncFormat.cents(expense.amount)
        originalAmount = expense.originalAmount
        originalCurrency = expense.originalCurrency
        fxRate = expense.fxRate
        fxSource = expense.fxSource
        parts = expense.shares.map { KasseSplitPart(participantId: $0.participantId, weight: $0.weight) }
    }

    /// Reads the template as stored; what does not read stays empty.
    init(json: String) {
        let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        title = object["title"] as? String ?? ""
        categoryId = object["category_id"] as? String
        paidById = object["paid_by_id"] as? String
        notes = object["notes"] as? String ?? ""
        isReimbursement = object["reimbursement"] as? Bool ?? false
        splitMode = (object["split_mode"] as? String).flatMap(KasseSplitMode.init(rawValue:)) ?? .equal
        amountCents = (object["amount_cents"] as? NSNumber)?.intValue ?? 0
        originalAmount = (object["original_amount"] as? NSNumber)?.intValue ?? amountCents
        originalCurrency = object["original_currency"] as? String ?? "EUR"
        fxRate = object["fx_rate"] as? String
        fxSource = object["fx_source"] as? String
        parts = (object["parts"] as? [[String: Any]] ?? []).compactMap { part in
            (part["participant_id"] as? String).map {
                KasseSplitPart(participantId: $0, weight: (part["weight"] as? NSNumber)?.intValue ?? 0)
            }
        }
    }

    /// The text of a JSON object, its keys sorted.
    var json: String {
        let object: [String: Any] = [
            "title": title, "category_id": categoryId ?? NSNull(), "paid_by_id": paidById ?? NSNull(), "notes": notes,
            "reimbursement": isReimbursement, "split_mode": splitMode.rawValue, "amount_cents": amountCents,
            "original_amount": originalAmount, "original_currency": originalCurrency, "fx_rate": fxRate ?? NSNull(),
            "fx_source": fxSource ?? NSNull(),
            "parts": parts.map { ["participant_id": $0.participantId, "weight": $0.weight] as [String: Any] },
        ]
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    public var isForeign: Bool { !KasseCurrency.isEuro(originalCurrency) }
}

/// A rule that repeats an expense; the server enters its occurrences (ADR 0033).
public struct KasseRecurringExpense: Hashable, Identifiable, Sendable {
    public var id: String
    public var frequency: KasseFrequency
    public var startDate: DateWithoutTime
    /// The next occurrence due.
    public var nextDate: DateWithoutTime
    public var isActive: Bool
    public var createdById: String?
    /// The template as stored, written again only when it changes.
    public private(set) var templateText: String
    public private(set) var template: KasseRecurringTemplate

    public init(
        id: String, template: KasseRecurringTemplate, frequency: KasseFrequency, startDate: DateWithoutTime,
        nextDate: DateWithoutTime, isActive: Bool = true, createdById: String? = nil
    ) {
        self.init(
            id: id, templateText: template.json, frequency: frequency, startDate: startDate, nextDate: nextDate,
            isActive: isActive, createdById: createdById)
    }

    init(
        id: String, templateText: String, frequency: KasseFrequency, startDate: DateWithoutTime,
        nextDate: DateWithoutTime, isActive: Bool, createdById: String?
    ) {
        self.id = id
        self.templateText = templateText
        template = KasseRecurringTemplate(json: templateText)
        self.frequency = frequency
        self.startDate = startDate
        self.nextDate = nextDate
        self.isActive = isActive
        self.createdById = createdById
    }

    init?(id: String, row: SyncRow) {
        guard let frequency: KasseFrequency = row.enumValue("frequency"), let startDate = row.date("start_date"),
            let nextDate = row.date("next_date")
        else { return nil }
        self.init(
            id: id, templateText: row.text("template") ?? "{}", frequency: frequency, startDate: startDate,
            nextDate: nextDate, isActive: row.bool("active") ?? true, createdById: row.text("created_by_id"))
    }

    mutating func replaceTemplate(_ template: KasseRecurringTemplate) {
        templateText = template.json
        self.template = template
    }

    var row: SyncRow {
        [
            "template": .text(templateText), "frequency": .text(frequency.rawValue), "start_date": .date(startDate),
            "next_date": .date(nextDate), "active": .bool(isActive), "created_by_id": .of(createdById),
            "deleted_at": .null,
        ]
    }

    /// "Wiederholung „Miete“ (monatlich)", as the activity log names it.
    var label: String { "Wiederholung „\(template.title)“ (\(frequency.adverb))" }
}

/// What making an expense recurring would bring for one frequency: the next date after the expense, the
/// occurrences missed up to today (counting stops after `Kasse.maxMissed`) and how many of them already exist.
public struct KasseRecurringPreview: Hashable, Sendable {
    public var frequency: KasseFrequency
    public var nextDate: DateWithoutTime
    public var missed: Int
    public var existing: Int

    public init(frequency: KasseFrequency, nextDate: DateWithoutTime, missed: Int, existing: Int) {
        self.frequency = frequency
        self.nextDate = nextDate
        self.missed = missed
        self.existing = existing
    }
}

/// The recurring expenses as `Abakus.Kasse.Recurring` sets them up, pauses, resumes, refreshes and deletes them, each
/// with the server's activity entry. Only the server enters their occurrences (ADR 0033).
extension Kasse {
    /// How many occurrences of a rule the server enters at most in one run.
    public static let maxPerRun = 400
    /// Up to where previews count missed occurrences (they stop at one more).
    public static let maxMissed = 1000
    static let ruleNotFound = "Wiederkehrende Ausgabe nicht gefunden."

    static func byDueDate(_ lhs: KasseRecurringExpense, _ rhs: KasseRecurringExpense) -> Bool {
        (lhs.isActive ? 0 : 1, lhs.nextDate, lhs.id) < (rhs.isActive ? 0 : 1, rhs.nextDate, rhs.id)
    }

    public func recurringExpense(_ id: String) -> KasseRecurringExpense? {
        recurringExpenses.first { $0.id == id }
    }

    /// Makes a live expense the template and first occurrence of a rule, which starts on its date; the server enters
    /// the occurrences due since once the device has synced.
    public mutating func makeRecurring(
        expenseId: String, ruleId: String, frequency: KasseFrequency, stamp: KasseEntryStamp
    ) throws(KasseSettingsError) {
        guard let index = expenses.firstIndex(where: { $0.id == expenseId }) else {
            throw KasseSettingsError("Ausgabe nicht gefunden.")
        }
        let expense = expenses[index]
        if expense.isRecurring {
            throw KasseSettingsError("Diese Ausgabe gehört schon zu einer wiederkehrenden Ausgabe.")
        }
        recurringExpenses.append(
            KasseRecurringExpense(
                id: ruleId, template: KasseRecurringTemplate(expense), frequency: frequency, startDate: expense.date,
                nextDate: frequency.nextOccurrence(from: expense.date, after: expense.date),
                createdById: stamp.actorId))
        recurringExpenses.sort(by: Self.byDueDate)
        expenses[index].recurringExpenseId = ruleId
        expenses[index].isRecurring = true
        record(
            stamp, "recurring_created", expenseId: expenseId,
            KasseActivityDetails(
                title: expense.title, amountCents: SyncFormat.cents(expense.amount),
                text: "„\(expense.title)“ wiederholt sich jetzt \(frequency.adverb)."))
    }

    /// Pauses a rule; it keeps its next date. Logged even when it was paused, as on the server.
    public mutating func pauseRecurring(id: String, stamp: KasseEntryStamp) throws(KasseSettingsError) {
        try setActive(id, false, today: nil, stamp: stamp)
    }

    /// Resumes a rule. The occurrences missed while it was paused are skipped: the next one is the first from today
    /// on.
    public mutating func resumeRecurring(id: String, today: DateWithoutTime, stamp: KasseEntryStamp)
        throws(KasseSettingsError)
    {
        try setActive(id, true, today: today, stamp: stamp)
    }

    private mutating func setActive(_ id: String, _ active: Bool, today: DateWithoutTime?, stamp: KasseEntryStamp)
        throws(KasseSettingsError)
    {
        let index = try ruleIndex(id)
        let rule = recurringExpenses[index]
        if active, !rule.isActive, let today, rule.nextDate < today {
            recurringExpenses[index].nextDate = rule.frequency.nextOccurrence(
                from: rule.startDate, after: today.addingDays(-1))
        }
        recurringExpenses[index].isActive = active
        recurringExpenses.sort(by: Self.byDueDate)
        logSettings(stamp, "\(rule.label) \(active ? "fortgesetzt" : "pausiert")")
    }

    /// Takes the template from the newest live occurrence.
    public mutating func refreshRecurringTemplate(id: String, stamp: KasseEntryStamp) throws(KasseSettingsError) {
        let index = try ruleIndex(id)
        let rule = recurringExpenses[index]
        guard
            let latest = expenses.filter({ $0.recurringExpenseId == id }).max(by: {
                ($0.date, $0.id) < ($1.date, $1.id)
            })
        else {
            throw KasseSettingsError(
                "Es gibt keine Ausgabe dieser Wiederholung mehr, aus der die Vorlage übernommen werden könnte.")
        }
        recurringExpenses[index].replaceTemplate(KasseRecurringTemplate(latest))
        logSettings(stamp, "\(rule.label): Vorlage aus der letzten Ausgabe übernommen")
    }

    /// Deletes a rule as a tombstone; its expenses stay and no longer count as recurring.
    public mutating func deleteRecurring(id: String, stamp: KasseEntryStamp) throws(KasseSettingsError) {
        let rule = recurringExpenses[try ruleIndex(id)]
        recurringExpenses.removeAll { $0.id == id }
        for index in expenses.indices where expenses[index].recurringExpenseId == id {
            expenses[index].isRecurring = false
        }
        record(
            stamp, "recurring_deleted", expenseId: nil,
            KasseActivityDetails(
                title: rule.template.title, amountCents: rule.template.amountCents,
                text: "Wiederholung von „\(rule.template.title)“ beendet."))
    }

    private func ruleIndex(_ id: String) throws(KasseSettingsError) -> Int {
        guard let index = recurringExpenses.firstIndex(where: { $0.id == id }) else {
            throw KasseSettingsError(Self.ruleNotFound)
        }
        return index
    }

    /// `Abakus.Kasse.Recurring.previews/3` from the expenses this device holds; none for an expense it does not hold.
    public func recurringPreviews(of expenseId: String, today: DateWithoutTime) -> [KasseRecurringPreview] {
        guard let expense = expense(expenseId) else { return [] }
        let existing = expense.date < today ? datesLike(expense, from: expense.date.addingDays(1), to: today) : []
        return KasseFrequency.allCases.map { frequency in
            let next = frequency.nextOccurrence(from: expense.date, after: expense.date)
            var (date, missed, skipped) = (next, 0, 0)
            while date <= today && missed <= Self.maxMissed {
                if existing.contains(date) { skipped += 1 }
                missed += 1
                date = frequency.nextOccurrence(from: expense.date, after: date)
            }
            return KasseRecurringPreview(frequency: frequency, nextDate: next, missed: missed, existing: skipped)
        }
    }

    /// The dates of live expenses the server would take for an occurrence already entered: the same title
    /// regardless of case, payer and amount (of a foreign one the original amount and currency).
    private func datesLike(_ expense: KasseExpense, from: DateWithoutTime, to: DateWithoutTime) -> Set<DateWithoutTime>
    {
        guard expense.paidById != nil else { return [] }
        let title = expense.title.caseFolded
        return Set(
            expenses.filter { other in
                other.date >= from && other.date <= to && other.paidById == expense.paidById
                    && other.title.caseFolded == title && sameAmount(other, expense)
            }.map(\.date))
    }

    private func sameAmount(_ lhs: KasseExpense, _ rhs: KasseExpense) -> Bool {
        rhs.isForeign
            ? lhs.originalCurrency == rhs.originalCurrency && lhs.originalAmount == rhs.originalAmount
            : !lhs.isForeign && lhs.amount == rhs.amount
    }

    mutating func changeRecurring(_ command: KasseCommand, today: DateWithoutTime, stamp: KasseEntryStamp)
        throws(KasseSettingsError)
    {
        switch command {
        case .makeRecurring(let expenseId, let ruleId, let frequency):
            try makeRecurring(expenseId: expenseId, ruleId: ruleId, frequency: frequency, stamp: stamp)
        case .pauseRecurring(let id): try pauseRecurring(id: id, stamp: stamp)
        case .resumeRecurring(let id): try resumeRecurring(id: id, today: today, stamp: stamp)
        case .refreshRecurringTemplate(let id): try refreshRecurringTemplate(id: id, stamp: stamp)
        case .deleteRecurring(let id): try deleteRecurring(id: id, stamp: stamp)
        default: return
        }
    }
}

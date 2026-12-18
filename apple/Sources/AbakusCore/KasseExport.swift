import Foundation

/// The days an export covers, both ends inclusive, either open.
public struct KasseExportPeriod: Hashable, Sendable {
    public var from: DateWithoutTime?
    public var to: DateWithoutTime?

    public static let all = KasseExportPeriod(from: nil, to: nil)

    public init(from: DateWithoutTime?, to: DateWithoutTime?) {
        self.from = from
        self.to = to
    }

    public static let endBeforeStart = "„Bis“ liegt vor „Von“."

    /// As `Abakus.Kasse.Exports.period/1` takes one: an end before the start is refused.
    public var isValid: Bool {
        guard let from, let to else { return true }
        return from <= to
    }

    func contains(_ date: DateWithoutTime) -> Bool {
        (from.map { $0 <= date } ?? true) && (to.map { date <= $0 } ?? true)
    }

    /// "kasse-ausgaben-2026-10-03.csv", "…-ab-2026-12-01.json", "…-bis-2026-08-31.csv" or
    /// "…-2026-09-01_2026-09-30.csv", with the date of `today` for an open period.
    public func filename(_ format: KasseExportFormat, today: DateWithoutTime) -> String {
        let suffix =
            switch (from, to) {
            case (nil, nil): today.description
            case (let from?, nil): "ab-\(from)"
            case (nil, let to?): "bis-\(to)"
            case (let from?, let to?): "\(from)_\(to)"
            }
        return "kasse-ausgaben-\(suffix).\(format.rawValue)"
    }
}

public enum KasseExportFormat: String, CaseIterable, Hashable, Sendable {
    case csv, json

    /// The label of its button, as on the web.
    public var label: String {
        switch self {
        case .csv: "CSV (Excel, Numbers)"
        case .json: "JSON"
        }
    }
}

/// A file of the expenses as the web's Export downloads it.
public struct KasseExportFile: Hashable, Sendable {
    public var filename: String
    public var format: KasseExportFormat
    public var body: String

    public var data: Data { Data(body.utf8) }
}

/// `Abakus.Kasse.Exports`, made on the device: the live expenses of a period, oldest first, as a CSV for German Excel
/// or a JSON file of everything. An expense's `created_at` and `updated_at`, which the device does not hold, are the
/// moments of its first and newest activity entry, null without one.
extension Kasse {
    private static let byteOrderMark = "\u{FEFF}"
    private static let csvHeader = [
        "ID", "Datum", "Titel", "Kategorie", "Bezahlt von", "Betrag (EUR)", "Originalbetrag", "Währung", "Kurs", "Art",
        "Aufteilung", "Notiz",
    ]

    /// `now` is the moment of the JSON's `exported_at`, `today` the date of an open period's file name.
    public func export(
        _ format: KasseExportFormat, period: KasseExportPeriod, now: Date, today: DateWithoutTime
    ) -> KasseExportFile {
        let body =
            switch format {
            case .csv: expensesCSV(period)
            case .json: expensesJSON(period, now: now)
            }
        return KasseExportFile(filename: period.filename(format, today: today), format: format, body: body)
    }

    private func exported(_ period: KasseExportPeriod) -> [KasseExpense] {
        expenses.filter { period.contains($0.date) }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }

    // MARK: CSV

    private func expensesCSV(_ period: KasseExportPeriod) -> String {
        let expenses = exported(period)
        let people = involved(in: expenses)
        let header = Self.csvHeader + people.map { "Anteil \($0.name)" }
        let rows = expenses.map { expense in csvRow(expense) + people.map { Self.shareCell($0.id, of: expense) } }
        return Self.byteOrderMark + ([header] + rows).map { Self.csvLine($0) }.joined()
    }

    private func csvRow(_ expense: KasseExpense) -> [String] {
        [
            expense.id,
            Self.germanDate(expense.date),
            Self.cell(expense.title),
            Self.cell(categoryName(expense)),
            Self.cell(payerName(expense)),
            KasseMoney.minorText(SyncFormat.cents(expense.amount), decimals: 2),
            KasseMoney.minorText(expense.originalAmount, decimals: KasseCurrency.decimals(expense.originalCurrency)),
            expense.originalCurrency,
            expense.isForeign ? KasseMoney.rateText(expense.fxRate.flatMap(Double.init) ?? 0) : "",
            expense.kind,
            expense.splitMode.label,
            Self.cell(expense.notes),
        ]
    }

    /// Empty without a share, "0,00" for a share of nothing.
    private static func shareCell(_ participantId: String, of expense: KasseExpense) -> String {
        guard let share = expense.shares.first(where: { $0.participantId == participantId }) else { return "" }
        return KasseMoney.minorText(SyncFormat.cents(share.amount), decimals: 2)
    }

    /// Those who paid or bear a share of the expenses, in the participants' order.
    private func involved(in expenses: [KasseExpense]) -> [KasseParticipant] {
        let ids = Set(expenses.flatMap { [$0.paidById].compactMap(\.self) + $0.shares.map(\.participantId) })
        return participants.filter { ids.contains($0.id) }
    }

    /// `Abakus.Kasse.Exports.cell/1`: a text a spreadsheet would take for a formula gets a quote first.
    static func cell(_ text: String) -> String {
        guard let first = text.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first) else { return text }
        return "'" + text
    }

    private static func csvLine(_ fields: [String]) -> String {
        fields.map(csvField).joined(separator: ";") + "\n"
    }

    private static func csvField(_ field: String) -> String {
        guard field.unicodeScalars.contains(where: { ";\"\n\r".unicodeScalars.contains($0) }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func germanDate(_ date: DateWithoutTime) -> String {
        String(format: "%02d.%02d.%04d", date.day, date.month, date.year)
    }

    // MARK: JSON

    private func expensesJSON(_ period: KasseExportPeriod, now: Date) -> String {
        let names = Dictionary(participants.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let moments = Dictionary(grouping: activities.filter { $0.expenseId != nil }, by: { $0.expenseId ?? "" })
            .mapValues { $0.map(\.insertedAt) }
        let dates = [("from", period.from), ("to", period.to)].compactMap { key, date in
            date.map { (key, OrderedJSON.string($0.description)) }
        }
        let document: [(String, OrderedJSON)] =
            [("group", .string(groupName)), ("exported_at", .string(Self.timestamp(now)))] + dates + [
                ("currency", .string("EUR")),
                (
                    "participants",
                    .list(
                        participants.map {
                            .object([
                                ("id", .string($0.id)), ("name", .string($0.name)), ("archived", .bool($0.isArchived)),
                            ])
                        })
                ),
                (
                    "expenses",
                    .list(exported(period).map { jsonExpense($0, names: names, moments: moments[$0.id] ?? []) })
                ),
            ]
        return OrderedJSON.object(document).formatted
    }

    /// `moments` are those of the expense's activity entries.
    private func jsonExpense(_ expense: KasseExpense, names: [String: String], moments: [Date]) -> OrderedJSON {
        .object([
            ("id", .string(expense.id)),
            ("date", .string(expense.date.description)),
            ("title", .string(expense.title)),
            ("category_id", .nullable(expense.categoryId)),
            ("category", .string(categoryName(expense))),
            ("paid_by", .nullable(expense.paidById)),
            ("paid_by_name", .string(payerName(expense))),
            ("amount_cents", .integer(SyncFormat.cents(expense.amount))),
            ("is_reimbursement", .bool(expense.isReimbursement)),
            ("split_mode", .string(expense.splitMode.rawValue)),
            ("original_amount_minor", .integer(expense.originalAmount)),
            ("original_currency", .string(expense.originalCurrency)),
            ("fx_rate", expense.fxRate.flatMap(Double.init).map { .number(KasseMoney.floatText($0)) } ?? .null),
            ("fx_source", .string(Self.sourceName(expense.fxSource))),
            ("notes", .string(expense.notes)),
            ("recurring_id", .nullable(expense.isRecurring ? expense.recurringExpenseId : nil)),
            (
                "shares",
                .list(
                    expense.shares.map { share in
                        .object([
                            ("participant_id", .string(share.participantId)),
                            ("name", .string(names[share.participantId] ?? "")),
                            ("weight", .integer(share.weight)),
                            ("amount_cents", .integer(SyncFormat.cents(share.amount))),
                        ])
                    })
            ),
            ("created_at", .nullable(moments.min().map(Self.timestamp))),
            ("updated_at", .nullable(moments.max().map(Self.timestamp))),
        ])
    }

    /// The values of the file format, as people's scripts read them.
    private static func sourceName(_ source: String?) -> String {
        switch source {
        case "ecb": "ezb"
        case "manual": "manuell"
        default: ""
        }
    }

    /// ISO 8601 in UTC to the second, cut as `DateTime.truncate/2` cuts.
    private static func timestamp(_ moment: Date) -> String {
        wholeSeconds.string(from: Date(timeIntervalSince1970: moment.timeIntervalSince1970.rounded(.down)))
    }

    nonisolated(unsafe) private static let wholeSeconds: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()

    // MARK: Names

    private func categoryName(_ expense: KasseExpense) -> String {
        expense.categoryId.flatMap { id in categories.first { $0.id == id }?.name } ?? ""
    }

    private func payerName(_ expense: KasseExpense) -> String {
        expense.paidById.flatMap { participant($0)?.name } ?? ""
    }
}

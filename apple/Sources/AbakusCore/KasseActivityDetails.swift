import Foundation

/// The details of an activity entry as `Abakus.Kasse.Activities.Details` stores them: the text of a JSON object
/// with `title`, `amount_cents`, `changes` and `text` in that order, without the empty ones.
public struct KasseActivityDetails: Hashable, Sendable {
    public struct Change: Hashable, Sendable {
        public var field: String
        public var old: String
        public var new: String
    }

    public var title: String?
    public var amountCents: Int?
    public var changes: [Change] = []
    public var text: String?

    public init(title: String? = nil, amountCents: Int? = nil, changes: [Change] = [], text: String? = nil) {
        self.title = title
        self.amountCents = amountCents
        self.changes = changes
        self.text = text
    }

    /// Reads the details as stored; what does not read stays empty.
    public init(json: String) {
        let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        let changes = object["changes"] as? [[String: Any]] ?? []
        self.init(
            title: object["title"] as? String, amountCents: (object["amount_cents"] as? NSNumber)?.intValue,
            changes: changes.map {
                Change(
                    field: $0["field"] as? String ?? "", old: $0["old"] as? String ?? "",
                    new: $0["new"] as? String ?? "")
            },
            text: object["text"] as? String)
    }

    public var json: String {
        var pairs: [String] = []
        if let title { pairs.append(Self.pair("title", Self.quoted(title))) }
        if let amountCents { pairs.append(Self.pair("amount_cents", String(amountCents))) }
        if !changes.isEmpty {
            let list = changes.map { change in
                "{"
                    + [
                        Self.pair("field", Self.quoted(change.field)), Self.pair("old", Self.quoted(change.old)),
                        Self.pair("new", Self.quoted(change.new)),
                    ].joined(separator: ",") + "}"
            }
            pairs.append(Self.pair("changes", "[" + list.joined(separator: ",") + "]"))
        }
        if let text { pairs.append(Self.pair("text", Self.quoted(text))) }
        return "{" + pairs.joined(separator: ",") + "}"
    }

    private static func pair(_ key: String, _ value: String) -> String {
        quoted(key) + ":" + value
    }

    private static func quoted(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return (try? encoder.encode(text)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }
}

/// What an update changed in an expense, as `Abakus.Kasse.Activities.Changes` tells it: German field labels with the
/// old and new value as shown; fields that look the same are no changes.
enum KasseChanges {
    static func expense(
        from old: KasseExpense, to new: KasseExpense, names: [String: String], categories: [String: String]
    ) -> [KasseActivityDetails.Change] {
        let oldSplit = splitSummary(old, names: names)
        let newSplit = splitSummary(new, names: names)
        let formatter = BudgetFormatter()
        var fields: [(String, String, String)] = [
            ("Art", kind(old), kind(new)), ("Titel", old.title, new.title),
            ("Betrag", plain(SyncFormat.cents(old.amount)), plain(SyncFormat.cents(new.amount))),
            ("Originalbetrag", original(old), original(new)),
            ("Datum", formatter.dateLong(old.date), formatter.dateLong(new.date)),
        ]
        if old.categoryId != new.categoryId {
            fields.append(
                (
                    "Kategorie", old.categoryId.flatMap { categories[$0] } ?? "–",
                    new.categoryId.flatMap { categories[$0] } ?? "–"
                ))
        }
        fields += [
            ("Bezahlt von", old.paidById.flatMap { names[$0] } ?? "", new.paidById.flatMap { names[$0] } ?? ""),
            ("Notiz", old.notes, new.notes), ("Kurs", rateSummary(old), rateSummary(new)),
            ("Aufteilung", oldSplit, newSplit),
        ]
        if oldSplit == newSplit {
            fields.append(
                (weightsLabel(new.splitMode), weightSummary(old, names: names), weightSummary(new, names: names)))
        }
        return fields.filter { $0.1 != $0.2 }.map { KasseActivityDetails.Change(field: $0.0, old: $0.1, new: $0.2) }
    }

    /// `Abakus.Money.plain/2`: minor units with a plain space before the unit, "30,00 €", "1.200,00 THB".
    static func plain(_ minor: Int, currency: String = "EUR") -> String {
        let formatter = BudgetFormatter()
        guard !KasseCurrency.isEuro(currency) else {
            return formatter.currencyNoSymbol(SyncFormat.amount(cents: minor)) + " €"
        }
        return formatter.money(minorUnits: minor, currency: currency)
            .replacingOccurrences(of: BudgetFormatter.unitSpace, with: " ")
    }

    private static func kind(_ expense: KasseExpense) -> String {
        expense.isReimbursement ? "Rückzahlung" : "Ausgabe"
    }

    private static func original(_ expense: KasseExpense) -> String {
        plain(expense.originalAmount, currency: expense.originalCurrency)
    }

    private static func rateSummary(_ expense: KasseExpense) -> String {
        guard expense.isForeign else { return "–" }
        let summary = "1 € = \(rate(expense.fxRate ?? "")) \(KasseCurrency.normalized(expense.originalCurrency))"
        switch expense.fxSource {
        case "ecb": return summary + " (EZB)"
        case "manual": return summary + " (manuell)"
        default: return summary
        }
    }

    /// `Abakus.Money.format_rate/1`: every digit, a decimal comma, no trailing zeros.
    private static func rate(_ text: String) -> String {
        let parts = text.split(separator: ".", maxSplits: 1)
        let fraction = parts.count > 1 ? String(parts[1].reversed().drop { $0 == "0" }.reversed()) : ""
        return fraction.isEmpty ? String(parts.first ?? "") : "\(parts[0]),\(fraction)"
    }

    private static func splitSummary(_ expense: KasseExpense, names: [String: String]) -> String {
        expense.splitMode.label + ": "
            + summarize(expense, names: names) { plain(SyncFormat.cents($0.amount)) }
    }

    private static func weightsLabel(_ mode: KasseSplitMode) -> String {
        switch mode {
        case .shares: "Anteile"
        case .percent: "Prozente"
        case .amount: "Beträge"
        case .equal: "Gewichte"
        }
    }

    private static func weightSummary(_ expense: KasseExpense, names: [String: String]) -> String {
        summarize(expense, names: names) { share in
            switch expense.splitMode {
            case .percent:
                BudgetFormatter().currencySimple(SyncFormat.amount(cents: share.weight)) + " %"
            case .amount: plain(share.weight, currency: expense.originalCurrency)
            case .equal, .shares: String(share.weight)
            }
        }
    }

    private static func summarize(
        _ expense: KasseExpense, names: [String: String], value: (KasseShare) -> String
    ) -> String {
        expense.shares.map { "\(names[$0.participantId] ?? "") \(value($0))" }.joined(separator: ", ")
    }
}

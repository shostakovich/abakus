import AbakusCore
import Foundation

/// An entry of the Kasse's activity log as the web's `activity_entry` shows it: who did what, the changed fields as
/// old → new, and when.
public struct KasseActivityEntry: Identifiable, Hashable, Sendable {
    public struct Change: Hashable, Sendable {
        public var field: String
        /// "–" for an empty value.
        public var old: String
        public var new: String
    }

    nonisolated public static let emptyTitle = "Noch keine Einträge."
    nonisolated public static let automatic = "Automatisch"

    public var id: String
    public var expenseId: String?
    /// "Anna hat „Hotel“ angelegt (200,00 €).", or "Anna: Kategorie „Reise“ angelegt".
    public var text: String
    public var changes: [Change]
    /// "14.10.2026, 18:05" in local time.
    public var timeText: String

    public init(_ activity: KasseActivity, names: [String: String], timeZone: TimeZone = .current) {
        let details = KasseActivityDetails(json: activity.details)
        let actor = activity.actorId.flatMap { names[$0] } ?? Self.automatic
        id = activity.id
        expenseId = activity.expenseId
        if let verb = Self.verb(activity.action) {
            let amount =
                ["expense_created", "expense_deleted"].contains(activity.action)
                ? details.amountCents.map { " (\(BudgetFormatter().currency(SyncFormat.amount(cents: $0))))" } : nil
            text = "\(actor) hat „\(details.title ?? "")“ \(verb)\(amount ?? "")."
        } else {
            text = "\(actor): \(details.text ?? activity.action)"
        }
        changes = details.changes.map { Change(field: $0.field, old: Self.blank($0.old), new: Self.blank($0.new)) }
        timeText = Self.time(activity.insertedAt, in: timeZone)
    }

    /// What VoiceOver reads for the entry.
    public var accessibilityLabel: String {
        ([text] + changes.map { "\($0.field): \($0.old) → \($0.new)" } + [timeText]).joined(separator: ", ")
    }

    private static func verb(_ action: String) -> String? {
        switch action {
        case "expense_created": "angelegt"
        case "expense_updated": "geändert"
        case "expense_deleted": "gelöscht"
        default: nil
        }
    }

    private static func blank(_ value: String) -> String {
        value.isEmpty ? "–" : value
    }

    private static func time(_ moment: Date, in timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: moment)
        return String(
            format: "%02d.%02d.%04d, %02d:%02d", parts.day ?? 0, parts.month ?? 0, parts.year ?? 0, parts.hour ?? 0,
            parts.minute ?? 0)
    }
}

extension Kasse {
    /// The history of an expense, newest first, as the web's expense page shows it.
    public func history(of expenseId: String, timeZone: TimeZone = .current) -> [KasseActivityEntry] {
        let names = Dictionary(participants.map { ($0.id, $0.name) }) { first, _ in first }
        return activities.filter { $0.expenseId == expenseId }.map {
            KasseActivityEntry($0, names: names, timeZone: timeZone)
        }
    }
}

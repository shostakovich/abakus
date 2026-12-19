import AbakusCore
import Foundation
import Observation

/// A recurring expense as Wiederkehrende Ausgaben lists it: "Miete", "Monatlich seit 09.08.2026", "Zahlt Ben",
/// "Nächster Termin 09.11.2026" or paused, and the template's amount.
public struct KasseRecurringRow: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var symbol: String
    public var frequencyText: String
    /// "Zahlt Ben"; nil for a payer the device does not know.
    public var payerText: String?
    /// "Nächster Termin 09.11.2026" while active.
    public var nextText: String?
    public var isActive: Bool
    /// "600,00 €", a foreign one's original amount "1.200,00 THB".
    public var amountText: String

    /// What VoiceOver reads for the row.
    public var accessibilityLabel: String {
        [title, amountText, frequencyText, payerText, nextText ?? KasseRecurringViewModel.pausedBadge]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// Einstellungen › Wiederkehrende Ausgaben as on the web: the rules with how often, since when, who pays and the next
/// date; paused and resumed, the template taken from the newest occurrence, and deleted, offline too. The server
/// enters the due occurrences (ADR 0033), so they show after the next sync.
@MainActor
@Observable
public final class KasseRecurringViewModel {
    nonisolated public static let title = "Wiederkehrende Ausgaben"
    nonisolated public static let symbol = "repeat"
    nonisolated public static let intro =
        "Eine wiederkehrende Ausgabe legst du bei einer bestehenden Ausgabe über „Als wiederkehrend einrichten“ an. "
        + "Fällige Termine werden automatisch als Ausgaben eingetragen – auch verpasste – und erscheinen hier nach der "
        + "nächsten Synchronisierung. Gibt es an einem Termin schon eine Ausgabe mit gleichem Titel, Betrag und "
        + "Zahler, wird er übersprungen. Pausierte Termine werden beim Fortsetzen nicht nachgeholt."
    nonisolated public static let emptyTitle = "Noch keine wiederkehrenden Ausgaben."
    nonisolated public static let pausedBadge = "pausiert"
    nonisolated public static let pauseTitle = "Pausieren"
    nonisolated public static let resumeTitle = "Fortsetzen"
    nonisolated public static let refreshTitle = "Vorlage aktualisieren"
    nonisolated public static let deleteTitle = "Löschen"
    nonisolated public static let deleteDetail = "Bereits eingetragene Ausgaben bleiben erhalten."

    @ObservationIgnored private let store: BudgetStore
    private let formatter = BudgetFormatter()
    public private(set) var notice: KasseSettingsNotice?
    /// The rule whose deletion waits for its confirmation.
    public private(set) var pendingDeletion: KasseRecurringRow?

    public init(store: BudgetStore) {
        self.store = store
    }

    /// Only a participant changes the Kasse, as the activity log names them.
    public var canChange: Bool { store.identity?.participantId != nil }

    public var rows: [KasseRecurringRow] {
        let kasse = store.kasse
        return kasse.recurringExpenses.map { rule in
            let template = rule.template
            return KasseRecurringRow(
                id: rule.id, title: template.title,
                symbol: template.isReimbursement
                    ? KasseSymbol.reimbursement
                    : KasseSymbol.of(category: kasse.categories.first { $0.id == template.categoryId }?.name),
                frequencyText: "\(rule.frequency.label) seit \(formatter.dateLong(rule.startDate))",
                payerText: template.paidById.flatMap(kasse.participant).map { "Zahlt \($0.name)" },
                nextText: rule.isActive ? "Nächster Termin \(formatter.dateLong(rule.nextDate))" : nil,
                isActive: rule.isActive,
                amountText: template.isForeign
                    ? formatter.money(minorUnits: template.originalAmount, currency: template.originalCurrency)
                    : formatter.currency(SyncFormat.amount(cents: template.amountCents)))
        }
    }

    public func pauseClicked(_ row: KasseRecurringRow) {
        perform(.pauseRecurring(id: row.id), notice: "Pausiert.")
    }

    public func resumeClicked(_ row: KasseRecurringRow) {
        perform(
            .resumeRecurring(id: row.id),
            notice: "Fortgesetzt. Fällige Termine erscheinen nach der nächsten Synchronisierung.")
    }

    public func refreshClicked(_ row: KasseRecurringRow) {
        perform(.refreshRecurringTemplate(id: row.id), notice: "Vorlage aus der letzten Ausgabe übernommen.")
    }

    public func deleteClicked(_ row: KasseRecurringRow) {
        pendingDeletion = row
    }

    /// "Wiederholung von „Miete“ löschen?"
    public var deleteQuestion: String {
        pendingDeletion.map { "Wiederholung von „\($0.title)“ löschen?" } ?? ""
    }

    public func confirmDeletion() {
        guard let row = pendingDeletion else { return }
        pendingDeletion = nil
        perform(
            .deleteRecurring(id: row.id), notice: "Wiederholung gelöscht. Bereits angelegte Ausgaben bleiben erhalten.")
    }

    public func cancelDeletion() {
        pendingDeletion = nil
    }

    private func perform(_ command: KasseCommand, notice text: String) {
        do {
            try store.perform(command)
            notice = KasseSettingsNotice(text: text, isError: false)
        } catch {
            notice = KasseSettingsNotice(text: error.localizedDescription, isError: true)
        }
    }
}

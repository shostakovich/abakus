import AbakusCore
import Foundation
import Observation

/// A person as Teilnehmer lists them: "Ben", "3 Ausgaben", "−12,00 €".
public struct KasseParticipantRow: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var isReader: Bool
    public var expensesText: String
    public var balanceText: String
    public var balanceTone: KasseTone

    public var initial: String { name.first.map { String($0).uppercased() } ?? "" }
}

/// What a settings page tells after a change: the web's flash, red when the Kasse refused it.
public struct KasseSettingsNotice: Hashable, Sendable {
    public var text: String
    public var isError: Bool
}

/// Einstellungen › Teilnehmer as on the web: the people with their number of expenses and balance, renamed, archived
/// (only with a balance of 0 on this device) and brought back offline too. Adding a person, who gets an invitation by
/// mail, stays on the web.
@MainActor
@Observable
public final class KasseParticipantsViewModel {
    nonisolated public static let title = "Teilnehmer"
    nonisolated public static let symbol = "person.2"
    nonisolated public static let intro =
        "Personen umbenennen oder archivieren. Archivierte Personen stehen bei neuen Ausgaben nicht mehr zur Wahl; "
        + "ihre alten Ausgaben bleiben erhalten."
    nonisolated public static let inviteHint =
        "Personen hinzufügen geht im Web: Wer neu ist, bekommt dort eine Einladung per Mail."
    nonisolated public static let archivedTitle = "Archiviert"
    nonisolated public static let readerBadge = "das bist du"
    nonisolated public static let renameTitle = "Person umbenennen"

    @ObservationIgnored private let store: BudgetStore
    private let formatter = BudgetFormatter()
    public private(set) var notice: KasseSettingsNotice?
    /// The person whose new name is being typed.
    public private(set) var renaming: KasseParticipantRow?
    /// Whether the new name's alert shows; it closes before its button acts.
    public var isRenaming = false
    public var renameText = ""

    public init(store: BudgetStore) {
        self.store = store
    }

    public var canChange: Bool { store.identity?.participantId != nil }

    public var active: [KasseParticipantRow] { rows(archived: false) }

    public var archived: [KasseParticipantRow] { rows(archived: true) }

    private func rows(archived: Bool) -> [KasseParticipantRow] {
        let kasse = store.kasse
        return kasse.participants.filter { $0.isArchived == archived }.map { person in
            let balance = kasse.balance(of: person.id)
            return KasseParticipantRow(
                id: person.id, name: person.name, isReader: person.id == store.identity?.participantId,
                expensesText: KasseSettingsText.expenses(kasse.expenses.count { $0.involves(person.id) }),
                balanceText: formatter.signedCurrency(balance), balanceTone: KasseTone(balance))
        }
    }

    public func renameClicked(_ row: KasseParticipantRow) {
        renaming = row
        renameText = row.name
        isRenaming = true
    }

    public func cancelRenaming() {
        isRenaming = false
        renaming = nil
    }

    public func saveRename() {
        guard let row = renaming else { return }
        isRenaming = false
        renaming = nil
        perform(.renameParticipant(id: row.id, name: renameText), notice: "Gespeichert.")
    }

    public func archiveClicked(_ row: KasseParticipantRow) {
        perform(.archiveParticipant(id: row.id), notice: "„\(row.name)“ archiviert.")
    }

    public func reactivateClicked(_ row: KasseParticipantRow) {
        perform(.reactivateParticipant(id: row.id), notice: "„\(row.name)“ reaktiviert.")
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

enum KasseSettingsText {
    /// "1 Ausgabe", "3 Ausgaben", as the web's `expense_count/1`.
    static func expenses(_ count: Int) -> String {
        count == 1 ? "1 Ausgabe" : "\(count) Ausgaben"
    }
}

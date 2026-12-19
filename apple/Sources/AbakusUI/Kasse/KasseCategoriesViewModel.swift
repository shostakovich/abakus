import AbakusCore
import Foundation
import Observation

/// A category as Kategorien lists it: its symbol, "Lebensmittel", "12 Ausgaben".
public struct KasseCategoryRow: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var symbol: String
    public var expensesText: String
    public var canMoveUp = false
    public var canMoveDown = false
}

/// Einstellungen › Kategorien as on the web: the categories in their order with their number of expenses, renamed,
/// moved up and down, archived, brought back and added before "Sonstiges", offline too.
@MainActor
@Observable
public final class KasseCategoriesViewModel {
    nonisolated public static let title = "Kategorien"
    nonisolated public static let symbol = "tag"
    nonisolated public static let intro =
        "Umbenennen, sortieren oder archivieren. Archivierte Kategorien stehen bei neuen Ausgaben nicht mehr zur Wahl."
    nonisolated public static let newTitle = "Kategorie hinzufügen"
    nonisolated public static let nameLabel = "Name"
    nonisolated public static let addTitle = "Hinzufügen"
    nonisolated public static let archivedTitle = "Archiviert"
    nonisolated public static let renameTitle = "Kategorie umbenennen"

    @ObservationIgnored private let store: BudgetStore
    public var newName = "" { didSet { newNameError = nil } }
    public private(set) var newNameError: String?
    public private(set) var notice: KasseSettingsNotice?
    /// The category whose new name is being typed.
    public private(set) var renaming: KasseCategoryRow?
    /// Whether the new name's alert shows; it closes before its button acts.
    public var isRenaming = false
    public var renameText = ""

    public init(store: BudgetStore) {
        self.store = store
    }

    public var canChange: Bool { store.identity?.participantId != nil }

    public var active: [KasseCategoryRow] {
        let rows = rows(archived: false)
        return rows.enumerated().map { index, row in
            var row = row
            row.canMoveUp = index > 0
            row.canMoveDown = index < rows.count - 1
            return row
        }
    }

    public var archived: [KasseCategoryRow] { rows(archived: true) }

    private func rows(archived: Bool) -> [KasseCategoryRow] {
        let kasse = store.kasse
        return kasse.categories.filter { $0.isArchived == archived }.map { category in
            KasseCategoryRow(
                id: category.id, name: category.name, symbol: KasseSymbol.of(category: category.name),
                expensesText: KasseSettingsText.expenses(kasse.expenses.count { $0.categoryId == category.id }))
        }
    }

    public func addClicked() {
        let id = EntityID.createUID()
        do {
            try store.perform(.addCategory(id: id, name: newName))
            let name = store.kasse.category(id)?.name ?? newName
            notice = KasseSettingsNotice(text: "Kategorie „\(name)“ hinzugefügt.", isError: false)
            newName = ""
        } catch {
            notice = nil
            newNameError = error.localizedDescription
        }
    }

    public func renameClicked(_ row: KasseCategoryRow) {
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
        perform(.renameCategory(id: row.id, name: renameText), notice: "Gespeichert.")
    }

    public func moveClicked(_ row: KasseCategoryRow, _ move: KasseCategoryMove) {
        perform(.moveCategory(id: row.id, move), notice: nil)
    }

    public func archiveClicked(_ row: KasseCategoryRow) {
        perform(.archiveCategory(id: row.id), notice: "Kategorie „\(row.name)“ archiviert.")
    }

    public func reactivateClicked(_ row: KasseCategoryRow) {
        perform(.reactivateCategory(id: row.id), notice: "Kategorie „\(row.name)“ reaktiviert.")
    }

    private func perform(_ command: KasseCommand, notice text: String?) {
        do {
            try store.perform(command)
            notice = text.map { KasseSettingsNotice(text: $0, isError: false) }
        } catch {
            notice = KasseSettingsNotice(text: error.localizedDescription, isError: true)
        }
    }
}

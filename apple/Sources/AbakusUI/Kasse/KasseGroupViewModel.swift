import AbakusCore
import Foundation
import Observation

/// The Kasse's pages of Einstellungen that the apps hold, in the web's order.
@MainActor
public struct KasseSettingsModels {
    public let group: KasseGroupViewModel
    public let participants: KasseParticipantsViewModel
    public let categories: KasseCategoriesViewModel
    public let recurring: KasseRecurringViewModel
    public let rates: KasseRatesViewModel
    public let export: KasseExportViewModel

    public init(store: BudgetStore) {
        group = KasseGroupViewModel(store: store)
        participants = KasseParticipantsViewModel(store: store)
        categories = KasseCategoriesViewModel(store: store)
        recurring = KasseRecurringViewModel(store: store)
        rates = KasseRatesViewModel(store: store)
        export = KasseExportViewModel(store: store)
    }
}

/// Einstellungen › Gruppe as on the web: the group's name, renamed offline too.
@MainActor
@Observable
public final class KasseGroupViewModel {
    nonisolated public static let title = "Gruppe"
    nonisolated public static let symbol = "house"
    nonisolated public static let nameLabel = "Name der Gruppe"
    nonisolated public static let saveTitle = "Speichern"

    @ObservationIgnored private let store: BudgetStore
    public var nameText: String { didSet { error = nil } }
    public private(set) var error: String?
    /// "Gespeichert." after a save.
    public private(set) var notice: String?

    public init(store: BudgetStore) {
        self.store = store
        nameText = store.kasse.groupName
    }

    /// Only a participant changes the Kasse, as the activity log names them.
    public var canChange: Bool { store.identity?.participantId != nil }

    /// The page shows the name as the device holds it now.
    public func shown() {
        nameText = store.kasse.groupName
        error = nil
        notice = nil
    }

    public func saveClicked() {
        do {
            try store.perform(.renameGroup(nameText))
            nameText = store.kasse.groupName
            notice = "Gespeichert."
        } catch {
            notice = nil
            self.error = error.localizedDescription
        }
    }
}

import AbakusCore
import Foundation
import Observation

public struct KasseActivitySection: Identifiable, Hashable, Sendable {
    public var id: KasseHeading
    public var entries: [KasseActivityEntry]

    public var title: String { id.title }
}

/// The Kasse's Aktivität as on the web: who created, changed or deleted what, with the changes, newest first under
/// period headings by the local day; an entry about an expense that still lives opens it.
@MainActor
@Observable
public final class KasseActivityViewModel {
    nonisolated public static let title = "Aktivität"
    nonisolated public static let subtitle = "Wer hat wann was angelegt, geändert oder gelöscht."
    nonisolated public static let emptyTitle = "Noch keine Aktivität."

    @ObservationIgnored private let store: BudgetStore
    @ObservationIgnored private let expenses: KasseExpensesViewModel
    /// The host's time zone as it is when read, unless one is given.
    @ObservationIgnored private let fixedTimeZone: TimeZone?

    public init(store: BudgetStore, expenses: KasseExpensesViewModel, timeZone: TimeZone? = nil) {
        self.store = store
        self.expenses = expenses
        fixedTimeZone = timeZone
    }

    public var isEmpty: Bool { store.kasse.activities.isEmpty }

    public var sections: [KasseActivitySection] {
        let kasse = store.kasse
        let today = store.today()
        let timeZone = fixedTimeZone ?? .current
        let names = Dictionary(kasse.participants.map { ($0.id, $0.name) }) { first, _ in first }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var sections: [KasseActivitySection] = []
        for activity in kasse.activities {
            let day = DateWithoutTime.today(calendar: calendar, now: activity.insertedAt)
            let heading = KasseHeading(activityOn: day, today: today)
            let entry = KasseActivityEntry(activity, names: names, timeZone: timeZone)
            if sections.last?.id == heading {
                sections[sections.count - 1].entries.append(entry)
            } else {
                sections.append(KasseActivitySection(id: heading, entries: [entry]))
            }
        }
        return sections
    }

    public func opensExpense(_ entry: KasseActivityEntry) -> Bool {
        expenses.canAddExpense && entry.expenseId.flatMap(store.kasse.expense) != nil
    }

    public func entryClicked(_ entry: KasseActivityEntry) {
        guard opensExpense(entry), let id = entry.expenseId else { return }
        expenses.expenseClicked(id)
    }
}

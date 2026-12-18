import Foundation
import Observation

@MainActor
public protocol BudgetStoring: AnyObject {
    var budget: Budget { get }
    var today: () -> DateWithoutTime { get }
    func perform(_ command: BudgetCommand) throws
}

public enum KasseCommand: Hashable, Sendable {
    /// A new expense, or a live one changed, with the budget owner's choice of a reimbursement's budget account; nil
    /// keeps it.
    case saveExpense(KasseExpenseInput, budgetAccount: KasseBudgetAccount? = nil)
    case deleteExpense(id: String)
    /// A manual rate from a day on, replacing one of that day; nil for a rate that did not read.
    case putManualRate(currency: String, date: DateWithoutTime, rate: Double?)
    case deleteManualRate(currency: String, date: DateWithoutTime)
    case renameGroup(String)
    case renameParticipant(id: String, name: String)
    case archiveParticipant(id: String)
    case reactivateParticipant(id: String)
    /// A new category, by the id the caller gives it.
    case addCategory(id: String, name: String)
    case renameCategory(id: String, name: String)
    case moveCategory(id: String, KasseCategoryMove)
    case archiveCategory(id: String)
    case reactivateCategory(id: String)
    /// A live expense becomes the first occurrence of a new rule, by the id the caller gives it.
    case makeRecurring(expenseId: String, ruleId: String, KasseFrequency)
    case pauseRecurring(id: String)
    case resumeRecurring(id: String)
    case refreshRecurringTemplate(id: String)
    case deleteRecurring(id: String)
}

@MainActor
@Observable
public final class BudgetStore: BudgetStoring {
    public private(set) var budget: Budget
    /// Beside the budget, from the same database and saved with it.
    public private(set) var kasse: Kasse
    /// The ECB rates the Kasse converts with, which arrive beside the messages.
    public private(set) var ecbRates: KasseECBRates
    /// Who the signed-in device is; nil before a token answer named it, as for a store without sync.
    public private(set) var identity: SyncIdentity?
    public private(set) var saveFailures = 0
    public private(set) var hasUnsavedChanges = false
    public private(set) var lastSaveError: String?
    @ObservationIgnored public let database: BudgetDatabase?
    @ObservationIgnored private var savedBudget: Budget?
    @ObservationIgnored private var savedKasse: Kasse?
    @ObservationIgnored public let today: () -> DateWithoutTime
    @ObservationIgnored private let now: () -> Date
    /// An opened budget enters due schedules only once it has pulled what other writers entered.
    @ObservationIgnored private var awaitsPull = false

    public init(
        budget: Budget, kasse: Kasse = Kasse(), ecbRates: KasseECBRates = KasseECBRates(),
        identity: SyncIdentity? = nil,
        database: BudgetDatabase? = nil, today: @escaping () -> DateWithoutTime = { .today() },
        now: @escaping () -> Date = { Date() }
    ) {
        self.budget = budget
        self.kasse = kasse
        self.ecbRates = ecbRates
        self.identity = identity
        self.database = database
        self.today = today
        self.now = now
    }

    public static func open(
        _ database: BudgetDatabase, today: @escaping () -> DateWithoutTime = { .today() },
        now: @escaping () -> Date = { Date() }
    ) throws -> BudgetStore {
        if try database.deviceId == BudgetDatabase.unsignedDevice && database.isEmpty {
            return BudgetStore(budget: emptyBudget, database: database, today: today, now: now)
        }
        let loaded = try database.budget()
        let loadedKasse = try database.kasse()
        let store = BudgetStore(
            budget: loaded, kasse: loadedKasse, ecbRates: try database.ecbRates(), identity: try database.identity,
            database: database, today: today, now: now)
        store.savedBudget = loaded
        store.savedKasse = loadedKasse
        store.awaitsPull = true
        return store
    }

    static var emptyBudget: Budget {
        Budget(budgetName: "", categoryGroups: [DefaultCategories.internalGroup()])
    }

    public func enterDueScheduledTransactions(today day: DateWithoutTime? = nil) {
        let day = day ?? today()
        guard !awaitsPull,
            budget.scheduledTransactions.contains(where: { $0.nextDate <= day && budget.entersWhenDue($0) })
        else { return }
        let taken = (try? database?.transactionIds()) ?? []
        try? perform(.enterDueScheduledTransactions(today: day, taken: taken))
    }

    func pulled() {
        awaitsPull = false
        enterDueScheduledTransactions()
    }

    public var databaseURL: URL? { database?.url }

    public var openNotice: String? { database?.openNotice }

    /// Runs after a save that made messages, so they go out.
    @ObservationIgnored public var onChange: () -> Void = {}
    /// Runs after received messages or an adopted snapshot changed the budget, or the device learnt who it is now.
    @ObservationIgnored public var onReceive: () -> Void = {}

    public func perform(_ command: BudgetCommand) throws {
        let updated = try budget.applying(withStoredIds(command))
        guard updated != budget else { return }
        budget = updated
        save()
    }

    /// The Kasse's change with its activity entry, written by the device's participant.
    public func perform(_ command: KasseCommand) throws {
        var updated = kasse
        let moment = now()
        let stamp = KasseEntryStamp(
            activityId: EntityID.createUID(now: moment), actorId: identity?.participantId, at: moment)
        switch command {
        case .saveExpense(let input, let budgetAccount):
            try updated.saveExpense(input, budgetAccount: budgetAccount, stamp: stamp)
        case .deleteExpense(let id): try updated.deleteExpense(id, stamp: stamp)
        case .putManualRate(let currency, let date, let rate):
            try updated.putManualRate(currency: currency, date: date, rate: rate, stamp: stamp)
        case .deleteManualRate(let currency, let date):
            try updated.deleteManualRate(currency: currency, date: date, stamp: stamp)
        case .renameGroup(let name): try updated.renameGroup(name, stamp: stamp)
        case .renameParticipant(let id, let name): try updated.renameParticipant(id: id, to: name, stamp: stamp)
        case .archiveParticipant(let id): try updated.archiveParticipant(id: id, stamp: stamp)
        case .reactivateParticipant(let id): try updated.reactivateParticipant(id: id, stamp: stamp)
        case .addCategory(let id, let name): try updated.addCategory(id: id, name: name, stamp: stamp)
        case .renameCategory(let id, let name): try updated.renameCategory(id: id, to: name, stamp: stamp)
        case .moveCategory(let id, let move): try updated.moveCategory(id: id, move, stamp: stamp)
        case .archiveCategory(let id): try updated.archiveCategory(id: id, stamp: stamp)
        case .reactivateCategory(let id): try updated.reactivateCategory(id: id, stamp: stamp)
        case .makeRecurring(let expenseId, let ruleId, let frequency):
            try updated.makeRecurring(expenseId: expenseId, ruleId: ruleId, frequency: frequency, stamp: stamp)
        case .pauseRecurring(let id): try updated.pauseRecurring(id: id, stamp: stamp)
        case .resumeRecurring(let id): try updated.resumeRecurring(id: id, today: today(), stamp: stamp)
        case .refreshRecurringTemplate(let id): try updated.refreshRecurringTemplate(id: id, stamp: stamp)
        case .deleteRecurring(let id): try updated.deleteRecurring(id: id, stamp: stamp)
        }
        guard updated != kasse else { return }
        kasse = updated
        save()
    }

    private func withStoredIds(_ command: BudgetCommand) -> BudgetCommand {
        guard case .enterScheduledTransactions(var entry) = command, let database else { return command }
        entry.taken = (try? database.transactionIds()) ?? []
        return .enterScheduledTransactions(entry)
    }

    /// Unsaved changes are saved first, so the reload loses none.
    public func receive(_ messages: [SyncMessage]) throws {
        guard let database else { return }
        if hasUnsavedChanges { try write() }
        try database.receive(messages)
        try reload(from: database)
    }

    public func adopt(
        _ snapshot: SyncSnapshot, deviceId: String, serverURL: URL, identity: SyncIdentity,
        pending: [SyncMessage] = []
    ) throws {
        guard let database else { return }
        let settings = LocalBudgetSettings(budgetName: serverURL.host() ?? serverURL.absoluteString)
        try database.adopt(
            snapshot, deviceId: deviceId, serverURL: serverURL, identity: identity, settings: settings,
            pending: pending)
        self.identity = identity
        ecbRates = KasseECBRates()
        try reload(from: database)
        pulled()
    }

    /// The ECB rates that came with a sync's answer.
    public func receiveECBRates(_ rates: [String: [String: String]]) throws {
        guard !rates.isEmpty else { return }
        try database?.storeECBRates(rates)
        ecbRates.merge(rates)
    }

    /// A fresh snapshot of the server this device is signed in to replaces its rows; unsent changes stay unsent.
    public func reload(_ snapshot: SyncSnapshot) throws {
        guard let database, let serverURL = try database.serverURL else { return }
        if hasUnsavedChanges { try write() }
        try database.adopt(
            snapshot, deviceId: try database.deviceId, serverURL: serverURL, identity: identity,
            settings: try database.localSettings(), pending: try database.outbox())
        ecbRates = KasseECBRates()
        try reload(from: database)
        pulled()
    }

    /// Who the device is decides what it may hold and show: a change loads a fresh snapshot with the next sync, as
    /// after an archive or a return, and the screens follow.
    public func identify(_ identity: SyncIdentity) throws {
        guard identity != self.identity else { return }
        try database?.setIdentity(identity)
        try database?.markSnapshotDue()
        self.identity = identity
        onReceive()
    }

    public func signOut() throws {
        guard let database else { return }
        try database.reset()
        savedBudget = nil
        savedKasse = nil
        awaitsPull = false
        budget = Self.emptyBudget
        kasse = Kasse()
        ecbRates = KasseECBRates()
        identity = nil
        hasUnsavedChanges = false
        lastSaveError = nil
        onReceive()
    }

    private func reload(from database: BudgetDatabase) throws {
        let received = try database.budget()
        let receivedKasse = try database.kasse()
        savedBudget = received
        savedKasse = receivedKasse
        guard received != budget || receivedKasse != kasse else { return }
        budget = received
        kasse = receivedKasse
        onReceive()
    }

    private func save() {
        do {
            try write()
        } catch {
            hasUnsavedChanges = true
            lastSaveError = error.localizedDescription
            saveFailures += 1
        }
    }

    private func write() throws {
        guard let database else { return }
        try? database.backUpOncePerDay(today: today())
        let changed = try database.save(budget, over: savedBudget, now: now())
        savedBudget = budget
        let changedKasse = try kasse != savedKasse && database.save(kasse, over: savedKasse, now: now())
        savedKasse = kasse
        hasUnsavedChanges = false
        lastSaveError = nil
        if changed || changedKasse { onChange() }
    }

    public func retrySave() {
        save()
    }
}

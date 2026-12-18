import Foundation
import Observation

@MainActor
public protocol BudgetStoring: AnyObject {
    var budget: Budget { get }
    var today: () -> DateWithoutTime { get }
    func perform(_ command: BudgetCommand) throws
}

@MainActor
@Observable
public final class BudgetStore: BudgetStoring {
    public private(set) var budget: Budget
    /// Beside the budget, from the same database; no command changes it yet.
    public private(set) var kasse: Kasse
    /// Who the signed-in device is; nil before a token answer named it, as for a store without sync.
    public private(set) var identity: SyncIdentity?
    public private(set) var saveFailures = 0
    public private(set) var hasUnsavedChanges = false
    public private(set) var lastSaveError: String?
    @ObservationIgnored public let database: BudgetDatabase?
    @ObservationIgnored private var savedBudget: Budget?
    @ObservationIgnored public let today: () -> DateWithoutTime
    @ObservationIgnored private let now: () -> Date
    /// An opened budget enters due schedules only once it has pulled what other writers entered.
    @ObservationIgnored private var awaitsPull = false

    public init(
        budget: Budget, kasse: Kasse = Kasse(), identity: SyncIdentity? = nil, database: BudgetDatabase? = nil,
        today: @escaping () -> DateWithoutTime = { .today() }, now: @escaping () -> Date = { Date() }
    ) {
        self.budget = budget
        self.kasse = kasse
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
        let store = BudgetStore(
            budget: loaded, kasse: try database.kasse(), identity: try database.identity, database: database,
            today: today, now: now)
        store.savedBudget = loaded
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
    /// Runs after received messages or an adopted snapshot changed the budget.
    @ObservationIgnored public var onReceive: () -> Void = {}

    public func perform(_ command: BudgetCommand) throws {
        let updated = try budget.applying(withStoredIds(command))
        guard updated != budget else { return }
        budget = updated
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
        try reload(from: database)
        pulled()
    }

    /// A fresh snapshot of the server this device is signed in to replaces its rows; unsent changes stay unsent.
    public func reload(_ snapshot: SyncSnapshot) throws {
        guard let database, let serverURL = try database.serverURL else { return }
        if hasUnsavedChanges { try write() }
        try database.adopt(
            snapshot, deviceId: try database.deviceId, serverURL: serverURL, identity: identity,
            settings: try database.localSettings(), pending: try database.outbox())
        try reload(from: database)
        pulled()
    }

    public func identify(_ identity: SyncIdentity) throws {
        try database?.setIdentity(identity)
        self.identity = identity
    }

    public func signOut() throws {
        guard let database else { return }
        try database.reset()
        savedBudget = nil
        awaitsPull = false
        budget = Self.emptyBudget
        kasse = Kasse()
        identity = nil
        hasUnsavedChanges = false
        lastSaveError = nil
        onReceive()
    }

    private func reload(from database: BudgetDatabase) throws {
        let received = try database.budget()
        let receivedKasse = try database.kasse()
        savedBudget = received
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
        hasUnsavedChanges = false
        lastSaveError = nil
        if changed { onChange() }
    }

    public func retrySave() {
        save()
    }
}

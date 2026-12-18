import Foundation
import Testing

@testable import AbakusCore

private final class FailingTokenStore: TokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: SyncTokens?
    private var _fails = false

    var fails: Bool {
        get { lock.withLock { _fails } }
        set { lock.withLock { _fails = newValue } }
    }

    func load() -> SyncTokens? { lock.withLock { tokens } }

    func save(_ tokens: SyncTokens?) throws {
        if fails { throw KeychainError(status: errSecNotAvailable) }
        lock.withLock { self.tokens = tokens }
    }
}

private var hasKeychain: Bool {
    #if os(iOS)
        false
    #else
        ProcessInfo.processInfo.environment["CI"] == nil
    #endif
}

@MainActor
@Suite struct BudgetSyncTests {
    let server = FakeAbakus()
    let tokens = MemoryTokenStore()
    let december = date("2026-12-01")
    let serverBudget = TestBudget(startingBalances: (400, 0, 0))

    init() {
        server.snapshot = SyncSnapshot(of: serverBudget.budget, cursor: 7)
    }

    private func opened(_ database: BudgetDatabase? = nil) throws -> (BudgetStore, BudgetSync) {
        let store = try BudgetStore.open(database ?? BudgetDatabase(), today: { october23 })
        let made = BudgetSync(store: store, tokens: tokens, transport: server, deviceName: "MacBook", sleep: { _ in })
        return (store, try #require(made))
    }

    private func local(_ database: BudgetDatabase) throws -> BudgetDatabase {
        try database.save(Budget(budgetName: "Lokal"), over: nil, now: Date())
        return database
    }

    private func confirm(_ url: URL) throws -> URL {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let state = try #require(items.first { $0.name == "state" }?.value)
        return URL(string: "local.abakus:/oauth/callback?code=CODE&state=\(state)&iss=https://abakus.test")!
    }

    private func signedIn(_ database: BudgetDatabase? = nil) async throws -> (BudgetStore, BudgetSync) {
        let (store, sync) = try opened(database)
        await sync.signIn(to: FakeAbakus.url) { try confirm($0) }
        try #require(sync.isSignedIn)
        return (store, sync)
    }

    private func restartedSync(_ store: BudgetStore) -> BudgetSync? {
        BudgetSync(store: store, tokens: tokens, transport: server, deviceName: "MacBook", sleep: { _ in })
    }

    private func readyToAssign(_ store: BudgetStore) -> Decimal? {
        store.budget.budgetSheet(today: october23, including: [december]).month(december)?.readyToAssign
    }

    private var grocery: String { serverBudget.groceries }

    @Test func theFirstSignInReplacesTheLocalBudgetAndKeepsItAsABackup() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AbakusTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("budget.sqlite")
        do {
            let (store, sync) = try await signedIn(local(BudgetDatabase(url: url)))

            #expect(store.budget.accounts.map(\.name) == ["Girokonto", "Tagesgeld", "Depot"])
            #expect(store.budget.budgetName == "abakus.test")
            let backup = try BudgetDatabase(url: url.appendingPathExtension("before-sign-in")).budget()
            #expect(backup.budgetName == "Lokal")
            let database = try #require(store.database)
            #expect(try database.deviceId == "mac-1")
            #expect(try database.cursor == 7)
            #expect(try database.outbox().isEmpty)
            #expect(sync.status == .inStep)
            #expect(tokens.load()?.deviceId == "mac-1")
        }
    }

    @Test func signingInAsksWithPKCEAndTheMacsName() async throws {
        let (_, sync) = try opened()
        var asked: URL?
        await sync.signIn(to: FakeAbakus.url) {
            asked = $0
            return try confirm($0)
        }
        let items = try #require(asked.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems)
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, _ in first }
        #expect(asked?.path() == "/oauth/authorize")
        #expect(query["client_id"] == "abakus-apple")
        #expect(query["redirect_uri"] == "local.abakus:/oauth/callback")
        #expect(query["code_challenge_method"] == "S256")
        #expect(query["code_challenge"]?.count == 43)
        #expect(query["device_name"] == "MacBook")
    }

    @Test func installingAgainKeepsTheBudgetAndSendsItsUnsentChanges() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AbakusTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let (oldContainer, newContainer) = (folder.appending(path: "A"), folder.appending(path: "B"))
        let location = "Library/Application Support/Abakus/budget.sqlite"
        do {
            let (store, sync) = try await signedIn(BudgetDatabase(url: oldContainer.appending(path: location)))
            server.offline = true
            try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))
            try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 60))
            #expect(sync.pendingChanges == 2)
        }

        try FileManager.default.moveItem(at: oldContainer, to: newContainer)
        server.offline = false
        let database = newContainer.appending(path: location)
        let store = try BudgetStore.open(BudgetDatabase(url: database), today: { october23 })
        let sync = try #require(restartedSync(store))

        #expect(
            KeychainTokenStore.account(forDatabaseAt: database, inContainer: newContainer)
                == KeychainTokenStore.account(
                    forDatabaseAt: oldContainer.appending(path: location), inContainer: oldContainer))
        #expect(sync.isSignedIn)
        #expect(readyToAssign(store) == 340)
        #expect(sync.pendingChanges == 2)
        #expect(await sync.syncOnce() == .synced(quiet: false))
        #expect(sync.pendingChanges == 0)
        #expect(server.messages(from: "mac-1").filter { $0.table == "assignments" && $0.column == "amount" }.count == 2)
    }

    private static let anna = "0190abcd-0000-7000-8000-000000000001"

    private func expense(_ id: String, _ title: String, _ date: String, cents: Int) -> SyncSnapshot.Row {
        SyncSnapshot.Row(
            id: id,
            fields: [
                "title": .text(title), "date": .text(date), "paid_by_id": .text(Self.anna),
                "amount_cents": .integer(cents), "split_mode": .text("equal"),
            ])
    }

    @Test func anAppUpdatedWhileSignedInHasTheKassesRowsAndStillSendsItsUnsentChanges() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AbakusTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("budget.sqlite")
        do {
            let (store, sync) = try await signedIn(BudgetDatabase(url: url))
            try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))
            #expect(sync.pendingChanges == 1)
        }
        try SQLite(path: url.path).execute(version4Schema)
        server.identity = SyncIdentity(participantId: Self.anna, ownsBudget: true)
        server.snapshot.tables["kasse_participants"] = [
            SyncSnapshot.Row(id: Self.anna, fields: ["name": .text("Anna")])
        ]
        server.snapshot.tables["kasse_expenses"] = [expense("e1", "Wochenmarkt", "2026-11-02", cents: 3001)]

        let store = try BudgetStore.open(BudgetDatabase(url: url), today: { october23 })
        let sync = try #require(restartedSync(store))
        #expect(sync.isSignedIn)
        #expect(store.kasse.expenses.isEmpty)
        #expect(store.identity == nil)

        #expect(await sync.syncOnce() == .synced(quiet: false))

        #expect(store.kasse.expenses.map(\.title) == ["Wochenmarkt"])
        #expect(store.identity == SyncIdentity(participantId: Self.anna, ownsBudget: true))
        #expect(readyToAssign(store) == 350)
        #expect(sync.pendingChanges == 0)
        #expect(server.messages(from: "mac-1").contains { $0.table == "assignments" && $0.value == .integer(5000) })
        #expect(try store.database?.isSnapshotDue == false)
    }

    @Test func aSignedInDeviceLoadsTheECBRatesOfTheLastTwelveMonthsThenTheNewerOnes() async throws {
        server.identity = SyncIdentity(participantId: Self.anna, ownsBudget: true)
        server.ecbRates = ["USD": ["2026-11-02": "1.16"], "THB": ["2026-11-02": "38.123"]]
        let (store, sync) = try await signedIn()

        #expect(await sync.syncOnce() == .synced(quiet: true))
        #expect(try ecbRatesAfter(server.requests.last) == .some(nil))
        #expect(store.ecbRates.count == 2)

        server.ecbRates["USD"]?["2026-11-03"] = "1.17"
        #expect(await sync.syncOnce() == .synced(quiet: true))
        #expect(try ecbRatesAfter(server.requests.last) == "2026-11-02")
        #expect(store.ecbRates.lastDate == date("2026-11-03"))
        #expect(try BudgetStore.open(#require(store.database)).ecbRates == store.ecbRates)

        await sync.signOut()
        #expect(store.ecbRates.isEmpty)
        #expect(try #require(store.database).ecbRates().isEmpty)
    }

    @Test func anAppUpdatedWhileSignedInLoadsTheECBRatesWithItsNextSync() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AbakusTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("budget.sqlite")
        server.identity = SyncIdentity(participantId: Self.anna, ownsBudget: true)
        do { _ = try await signedIn(BudgetDatabase(url: url)) }
        try SQLite(path: url.path).execute(version5Schema)
        server.ecbRates = ["USD": ["2026-11-02": "1.16"]]

        let store = try BudgetStore.open(BudgetDatabase(url: url), today: { october23 })
        let sync = try #require(restartedSync(store))
        #expect(store.ecbRates.isEmpty)
        #expect(await sync.syncOnce() == .synced(quiet: true))

        #expect(store.ecbRates.lastDate == date("2026-11-02"))
    }

    /// The last day of ECB rates a sync request named: nil for none, `.some(nil)` for "holds none".
    private func ecbRatesAfter(_ request: URLRequest?) throws -> String?? {
        let body = try #require(request?.httpBody)
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        guard let value = object["ecb_rates_after"] else { return nil }
        return .some(value as? String)
    }

    @Test func signingInAndRefreshingRecordWhoTheDeviceIs() async throws {
        server.identity = SyncIdentity(participantId: Self.anna, ownsBudget: true)
        let (store, sync) = try await signedIn()
        #expect(store.identity == SyncIdentity(participantId: Self.anna, ownsBudget: true))
        #expect(try store.database?.identity == store.identity)

        server.identity = SyncIdentity(participantId: nil, ownsBudget: true)
        server.expireAccessTokens()
        #expect(await sync.syncOnce() == .synced(quiet: true))

        #expect(store.identity == SyncIdentity(participantId: nil, ownsBudget: true))
        #expect(try BudgetStore.open(#require(store.database)).identity == store.identity)
        #expect(try store.database?.isSnapshotDue == true)
        #expect(await sync.syncOnce() == .synced(quiet: true))
        #expect(try store.database?.isSnapshotDue == false)
    }

    @Test func anArchivedParticipantsDeviceDropsTheKasseAndGetsItBackWhenBroughtBackAlsoThroughARefresh() async throws {
        let participant = SyncIdentity(participantId: Self.anna, ownsBudget: false)
        let kasse = [
            "kasse_participants": [SyncSnapshot.Row(id: Self.anna, fields: ["name": .text("Anna")])],
            "kasse_expenses": [expense("e1", "Wochenmarkt", "2026-11-02", cents: 3001)],
        ]
        server.identity = participant
        server.snapshot.tables.merge(kasse) { $1 }
        let (store, sync) = try await signedIn()
        #expect(store.kasse.expenses.map(\.title) == ["Wochenmarkt"])

        server.identity = SyncIdentity(participantId: nil, ownsBudget: false)
        for table in kasse.keys { server.snapshot.tables[table] = [] }
        #expect(await sync.syncOnce() == .synced(quiet: false))
        #expect(store.identity == server.identity)
        #expect(try store.database?.isSnapshotDue == true)
        #expect(await sync.syncOnce() == .synced(quiet: true))
        #expect(store.kasse.expenses.isEmpty)
        #expect(try store.database?.isSnapshotDue == false)

        server.identity = participant
        server.snapshot.tables.merge(kasse) { $1 }
        server.expireAccessTokens()
        #expect(await sync.syncOnce() == .synced(quiet: true))
        #expect(store.identity == participant)
        #expect(await sync.syncOnce() == .synced(quiet: true))
        #expect(store.kasse.expenses.map(\.title) == ["Wochenmarkt"])
    }

    @Test func whatOthersChangeInTheKasseArrivesWithTheNextSync() async throws {
        let (store, sync) = try await signedIn()
        let ben = "0190abcd-0000-7000-8000-000000000002"
        let rows: [(table: String, id: String, fields: SyncRow)] = [
            ("kasse_participants", Self.anna, ["name": .text("Anna")]),
            ("kasse_participants", ben, ["name": .text("Ben")]),
            ("kasse_recurring_expenses", "r1", ["frequency": .text("monthly")]),
            ("kasse_expenses", "e2", expense("e2", "Hotel", "2026-11-03", cents: 20000).fields),
            ("kasse_expenses", "e2", ["recurring_expense_id": .text("r1")]),
            (
                "kasse_expense_shares", "s1",
                ["expense_id": .text("e2"), "participant_id": .text(Self.anna), "amount_cents": .integer(8000)]
            ),
            (
                "kasse_expense_shares", "s2",
                ["expense_id": .text("e2"), "participant_id": .text(ben), "amount_cents": .integer(12000)]
            ),
            (
                "kasse_expense_shares", "s3",
                [
                    "expense_id": .text("e2"), "participant_id": .text("gone"), "amount_cents": .integer(100),
                    "deleted_at": .text("2026-11-03T09:00:00.000000Z"),
                ]
            ),
        ]
        server.write(
            rows.flatMap { row in
                row.fields.map { column, value in
                    SyncMessage(
                        table: row.table, rowId: row.id, column: column, value: value,
                        clock: "2026-11-03T10:00:00.000Z-0000-web")
                }
            })
        var received = false
        store.onReceive = { received = true }

        #expect(await sync.syncOnce() == .synced(quiet: false))

        let hotel = try #require(store.kasse.expenses.first)
        #expect([hotel.id, hotel.title, hotel.date.description] == ["e2", "Hotel", "2026-11-03"])
        #expect(hotel.amount == 200)
        #expect(
            hotel.shares == [
                KasseShare(participantId: Self.anna, amount: 80), KasseShare(participantId: ben, amount: 120),
            ])
        #expect(hotel.isRecurring)
        #expect(store.kasse.participants.map(\.name) == ["Anna", "Ben"])
        #expect(store.kasse.balance(of: Self.anna) == 120)
        #expect(store.kasse.balance(of: ben) == -120)
        #expect(received)
    }

    @Test func theContainerAndTheDatabaseMayNameTheirFolderThroughASymlink() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AbakusTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let resolved = folder.resolvingSymlinksInPath().path
        let (linked, real) =
            resolved.hasPrefix("/private/")
            ? (String(resolved.dropFirst("/private".count)), resolved) : (resolved, "/private" + resolved)
        let database = "Library/budget.sqlite"
        #expect(
            KeychainTokenStore.account(
                forDatabaseAt: URL(fileURLWithPath: real + "/" + database), inContainer: URL(fileURLWithPath: linked))
                == database)
        #expect(
            KeychainTokenStore.account(
                forDatabaseAt: URL(fileURLWithPath: linked + "/" + database), inContainer: URL(fileURLWithPath: real))
                == database)
    }

    @Test func aDatabaseOutsideTheContainerKeepsItsFullPathAsKeychainAccount() {
        let account = KeychainTokenStore.account(
            forDatabaseAt: URL(fileURLWithPath: "/tmp/budget.sqlite"), inContainer: URL(fileURLWithPath: "/Users/x"))
        #expect(account == "/tmp/budget.sqlite")
    }

    @Test func aCancelledSignInKeepsTheLocalBudget() async throws {
        let (store, sync) = try opened(local(BudgetDatabase()))
        await sync.signIn(to: FakeAbakus.url) { _ in throw SignInError.cancelled }
        #expect(store.budget.budgetName == "Lokal")
        #expect(sync.status == .notSignedIn)
        #expect(sync.signInError == nil)
    }

    @Test func anOfflineAssignmentGoesOutLater() async throws {
        let (store, sync) = try await signedIn()
        #expect(readyToAssign(store) == 400)
        server.offline = true

        try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))
        #expect(readyToAssign(store) == 350)
        #expect(await sync.syncOnce() == .failed)
        #expect(sync.status == .offline)
        #expect(sync.pendingChanges == 1)

        server.offline = false
        #expect(await sync.syncOnce() == .synced(quiet: false))
        let sent = server.messages(from: "mac-1")
        #expect(sent.contains { $0.table == "assignments" && $0.column == "amount" && $0.value == .integer(5000) })
        #expect(sync.pendingChanges == 0)
        #expect(sync.status == .inStep)
        #expect(try store.database?.outbox().isEmpty == true)
    }

    @Test func anExpenseEnteredOfflineChangesTheBalanceAtOnceAndGoesOutWithTheNextSync() async throws {
        let ben = "0190abcd-0000-7000-8000-000000000002"
        server.identity = SyncIdentity(participantId: Self.anna, ownsBudget: false)
        server.snapshot.tables["kasse_participants"] = [
            SyncSnapshot.Row(id: Self.anna, fields: ["name": .text("Anna")]),
            SyncSnapshot.Row(id: ben, fields: ["name": .text("Ben")]),
        ]
        let (store, sync) = try await signedIn()
        server.offline = true
        let id = EntityID.createUID()

        try store.perform(
            .saveExpense(
                KasseExpenseInput(
                    id: id, title: "Wochenmarkt", date: october23, paidById: Self.anna, amount: decimal("30.01"),
                    parts: [KasseSplitPart(participantId: Self.anna), KasseSplitPart(participantId: ben)])))

        #expect(store.kasse.expenses.map(\.title) == ["Wochenmarkt"])
        #expect([15, decimal("15.01")].contains(store.kasse.balance(of: Self.anna)))
        #expect(await sync.syncOnce() == .failed)
        #expect(sync.pendingChanges == 1)

        server.offline = false
        #expect(await sync.syncOnce() == .synced(quiet: false))
        let shares = server.messages(from: "mac-1").filter {
            $0.table == "kasse_expense_shares" && $0.column == "amount_cents"
        }
        #expect(shares.count == 2)
        #expect(
            shares.compactMap { if case .integer(let cents) = $0.value { cents } else { nil } }.reduce(0, +) == 3001)
        #expect(
            server.messages(from: "mac-1").contains {
                $0.table == "kasse_activities" && $0.column == "actor_id" && $0.value == .text(Self.anna)
            })
        #expect(sync.pendingChanges == 0)
    }

    @Test func aWaitingRequestReturnsAChangeFromAnotherDevice() async throws {
        let (store, sync) = try await signedIn()
        let account = store.budget.accounts[0].id
        server.waits = true

        let waiting = Task { await sync.syncOnce() }
        try await Task.sleep(for: .milliseconds(30))
        server.write([
            SyncMessage(
                table: "accounts", rowId: account, column: "name", value: .text("Gemeinschaftskonto"),
                clock: "2026-10-23T10:00:00.000Z-0000-web")
        ])

        #expect(await waiting.value == .synced(quiet: false))
        #expect(store.budget.account(withId: account)?.name == "Gemeinschaftskonto")
        #expect(try store.database?.cursor == 8)
    }

    @Test func aFullAnswerIsFollowedByTheRest() async throws {
        let (store, sync) = try await signedIn()
        let accounts = store.budget.accounts.map(\.id)
        server.pageSize = 2
        server.write(
            accounts.map {
                SyncMessage(
                    table: "accounts", rowId: $0, column: "closed", value: .bool(true),
                    clock: "2026-10-23T10:00:00.000Z-0000-web")
            })

        #expect(await sync.syncOnce() == .synced(quiet: false))
        #expect(store.budget.accounts.filter { $0.closed }.count == 2)
        #expect(await sync.syncOnce() == .synced(quiet: false))

        #expect(store.budget.accounts.allSatisfy { $0.closed })
        #expect(try store.database?.cursor == 10)
    }

    @Test func tokensAboutToRunOutAreRefreshedFirst() async throws {
        var wall = Date()
        let store = try BudgetStore.open(BudgetDatabase(), today: { october23 })
        let made = BudgetSync(
            store: store, tokens: tokens, transport: server, deviceName: "MacBook", now: { wall }, sleep: { _ in })
        let sync = try #require(made)
        await sync.signIn(to: FakeAbakus.url) { try confirm($0) }
        wall = wall.addingTimeInterval(3_550)

        #expect(await sync.syncOnce() == .synced(quiet: true))

        #expect(tokens.load()?.refreshToken == "refresh-2")
        #expect(server.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer access-2")
    }

    @Test func aCommandInterruptsTheWaitingRequestAndGoesOut() async throws {
        let (store, sync) = try await signedIn()
        server.waits = true
        sync.start()
        try await Task.sleep(for: .milliseconds(30))

        try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))

        try await eventually { !server.messages(from: "mac-1").isEmpty }
        sync.stop()
        #expect(server.messages(from: "mac-1").contains { $0.table == "assignments" })
    }

    @Test func aRefusedTokenSignsTheMacOutAndKeepsItsUnsentChanges() async throws {
        let (store, sync) = try await signedIn()
        try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))
        server.refusesTokens = true

        #expect(await sync.syncOnce() == .signedOut)

        #expect(sync.status == .signedOutRemotely)
        #expect(!sync.isSignedIn)
        #expect(tokens.load() == nil)
        #expect(try store.database?.pendingChanges == 1)
        #expect(readyToAssign(store) == 350)
    }

    @Test func signingInAgainSendsTheUnsentChangesAsTheNewDevice() async throws {
        let (store, sync) = try await signedIn()
        try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))
        server.refusesTokens = true
        await sync.syncOnce()
        server.refusesTokens = false
        server.deviceId = "mac-2"

        await sync.signIn(to: FakeAbakus.url) { try confirm($0) }
        #expect(readyToAssign(store) == 350)
        #expect(await sync.syncOnce() == .synced(quiet: false))

        #expect(server.messages(from: "mac-2").contains { $0.table == "assignments" && $0.clock.hasSuffix("-mac-2") })
    }

    @Test func anExpiredAccessTokenIsRefreshed() async throws {
        let (store, sync) = try await signedIn()
        server.expireAccessTokens()
        try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))

        #expect(await sync.syncOnce() == .synced(quiet: false))
        #expect(tokens.load()?.refreshToken == "refresh-2")
        #expect(!server.messages(from: "mac-1").isEmpty)
    }

    @Test func aKeychainFailureKeepsTheRotatedTokensInMemory() async throws {
        let keychain = FailingTokenStore()
        let store = try BudgetStore.open(BudgetDatabase(), today: { october23 })
        let made = BudgetSync(store: store, tokens: keychain, transport: server, deviceName: "MacBook", sleep: { _ in })
        let sync = try #require(made)
        await sync.signIn(to: FakeAbakus.url) { try confirm($0) }
        keychain.fails = true
        server.expireAccessTokens()
        try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))
        await sync.syncOnce()
        keychain.fails = false

        #expect(await sync.syncOnce() == .synced(quiet: false))
        #expect(sync.isSignedIn)
        #expect(server.messages(from: "mac-1").contains { $0.table == "assignments" })
    }

    @Test(.enabled(if: hasKeychain, "CI runners and the iOS simulator's test runner have no keychain"))
    func theKeychainKeepsTheLatestTokens() throws {
        let keychain = KeychainTokenStore(account: "AbakusTests-\(UUID().uuidString)")
        defer { try? keychain.save(nil) }
        let first = SyncTokens(accessToken: "a1", refreshToken: "r1", expiresAt: Date(), deviceId: "mac-1")
        var second = first
        second.refreshToken = "r2"

        try keychain.save(first)
        try keychain.save(second)
        #expect(keychain.load() == second)
        try keychain.save(nil)
        #expect(keychain.load() == nil)
    }

    @Test func signingOutDuringARefreshKeepsTheMacSignedOut() async throws {
        let (store, sync) = try await signedIn()
        server.expireAccessTokens()
        server.holdsRefreshes = true
        try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))
        let syncing = Task { await sync.syncOnce() }
        try await eventually { server.refreshRequested }

        await sync.signOut()
        server.holdsRefreshes = false
        _ = await syncing.value

        #expect(!sync.isSignedIn)
        #expect(tokens.load() == nil)
        #expect(sync.status == .notSignedIn)
    }

    @Test func stoppingDuringARefreshKeepsTheRotatedTokens() async throws {
        let (store, sync) = try await signedIn()
        server.expireAccessTokens()
        server.holdsRefreshes = true
        try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))
        sync.start()
        try await eventually { server.refreshRequested }

        sync.stop()
        sync.start()
        server.holdsRefreshes = false

        try await eventually { server.messages(from: "mac-1").contains { $0.table == "assignments" } }
        sync.stop()
        #expect(sync.isSignedIn)
        #expect(tokens.load()?.refreshToken != "refresh-1")
    }

    @Test func aCommandDuringARefreshGoesOutWithoutWaiting() async throws {
        let (store, sync) = try await signedIn()
        server.waits = true
        server.expireAccessTokens()
        server.holdsRefreshes = true
        let syncing = Task { await sync.syncOnce() }
        try await eventually { server.refreshRequested }

        try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))
        server.holdsRefreshes = false

        try await eventually { server.messages(from: "mac-1").contains { $0.table == "assignments" } }
        sync.syncNow()
        _ = await syncing.value
    }

    @Test func aClockErrorAsksToCorrectTheTime() async throws {
        let (store, sync) = try await signedIn()
        server.clockAhead = true
        try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))

        #expect(await sync.syncOnce() == .failed)
        #expect(sync.status == .error(.clockAhead("Die Uhr geht vor.")))
        #expect(sync.pendingChanges == 1)
    }

    @Test func aCorrectedClockLetsTheRefusedChangesGoOut() async throws {
        var wall = Date().addingTimeInterval(86_400)
        let database = try BudgetDatabase()
        let store = try BudgetStore.open(database, today: { october23 }, now: { wall })
        let made = BudgetSync(
            store: store, tokens: tokens, transport: server, deviceName: "MacBook", now: { wall }, sleep: { _ in })
        let sync = try #require(made)
        await sync.signIn(to: FakeAbakus.url) { try confirm($0) }
        try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))
        #expect(await sync.syncOnce() == .failed)
        #expect(sync.status == .error(.clockAhead("Die Uhr geht vor.")))

        wall = Date()
        #expect(await sync.syncOnce() == .synced(quiet: false))

        #expect(server.messages(from: "mac-1").contains { $0.table == "assignments" })
        #expect(try database.outbox().isEmpty)
        #expect(try database.nextClock(now: wall).millis <= Int64(wall.timeIntervalSince1970 * 1000) + 1)
        #expect(sync.status == .inStep)
    }

    @Test func aRefusedPushStillPullsAndKeepsTheOutbox() async throws {
        let (store, sync) = try await signedIn()
        let account = store.budget.accounts[0].id
        try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))
        server.refusesPushes = true
        server.write([
            SyncMessage(
                table: "accounts", rowId: account, column: "name", value: .text("Gemeinschaftskonto"),
                clock: "2026-10-23T10:00:00.000Z-0000-web")
        ])

        #expect(await sync.syncOnce() == .failed)

        #expect(store.budget.account(withId: account)?.name == "Gemeinschaftskonto")
        #expect(sync.pendingChanges == 1)
        #expect(sync.status == .error(.failed("foreign clock")))
    }

    @Test func aRefusedVersionAsksToUpdateTheApp() async throws {
        let (_, sync) = try await signedIn()
        server.speaksProtocol = false

        #expect(await sync.syncOnce() == .failed)
        #expect(sync.status == .error(.unsupportedProtocol("Bitte aktualisieren.")))
    }

    @Test func signingOutCountsTheUnsentChangesAndLeavesNoBudget() async throws {
        let (store, sync) = try await signedIn()
        server.offline = true
        for amount: Decimal in [10, 20, 30] {
            try store.perform(.setAssigned(month: december, categoryId: grocery, amount: amount))
        }
        #expect(sync.pendingChanges == 3)
        server.offline = false

        await sync.signOut()

        #expect(store.budget.accounts.isEmpty && store.budget.transactions.isEmpty)
        #expect(try store.database?.isEmpty == true)
        #expect(sync.status == .notSignedIn)
        #expect(tokens.load() == nil)
        #expect(try store.database?.deviceId == BudgetDatabase.unsignedDevice)
        #expect(try store.database?.serverURL == FakeAbakus.url)
        #expect(server.requests.contains { $0.url?.path() == "/oauth/revoke" })
    }

    @Test func signingOutLeavesNoCopyOfTheServersBudget() async throws {
        var budget = serverBudget.budget
        budget.accounts[0].name = "Geheimkonto"
        server.snapshot = SyncSnapshot(of: budget, cursor: 7)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AbakusTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("budget.sqlite")
        let (store, sync) = try await signedIn(BudgetDatabase(url: url))
        let dailyBackup = url.appendingPathExtension("bak")
        try store.perform(.setAssigned(month: december, categoryId: grocery, amount: 50))
        server.refusesTokens = true
        await sync.syncOnce()
        server.refusesTokens = false
        await sync.signIn(to: FakeAbakus.url) { try confirm($0) }

        await sync.signOut()

        let beforeSignIn = url.appendingPathExtension("before-sign-in")
        for file in [url, dailyBackup, beforeSignIn]
        where FileManager.default.fileExists(atPath: file.path) {
            let data = try Data(contentsOf: file)
            #expect(data.range(of: Data("Geheimkonto".utf8)) == nil, "\(file.lastPathComponent)")
        }
    }

    @Test func signingOutKeepsTheBudgetFromBeforeTheFirstSignIn() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AbakusTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("budget.sqlite")
        let (_, sync) = try await signedIn(local(BudgetDatabase(url: url)))

        await sync.signOut()

        let backup = try BudgetDatabase(url: url.appendingPathExtension("before-sign-in")).budget()
        #expect(backup.budgetName == "Lokal")
    }

    @Test func aSignedOutDeviceStaysSignedOutAfterARestart() async throws {
        let database = try BudgetDatabase()
        let (_, sync) = try await signedIn(database)
        server.refusesTokens = true
        await sync.syncOnce()

        let restarted = BudgetSync(
            store: BudgetStore(budget: Budget(budgetName: ""), database: database), tokens: tokens,
            transport: server, deviceName: "MacBook")
        #expect(restarted?.status == .signedOutRemotely)
    }

    @Test func aSignedInMacEntersDueSchedulesOnlyAfterItsFirstPull() async throws {
        var budget = serverBudget
        let schedule = Transaction(id: "S1", accountId: budget.girokonto, date: date("2026-10-30"), amount: -9)
        try budget.budget.apply(
            .saveScheduledTransaction(
                ScheduledSave(transaction: schedule, repeats: .monthly, payeeName: "Netflix", isNew: true)))
        server.snapshot = SyncSnapshot(of: budget.budget, cursor: 7)
        let database = try BudgetDatabase()
        _ = try await signedIn(database)
        let occurrence = EntityID.enteredTransaction(scheduledId: "S1", date: date("2026-10-30"))
        let clock = "2026-10-31T10:00:00.000Z-0000-server"
        let fields: [(String, SyncValue)] = [
            ("account_id", .text(budget.girokonto)), ("date", .text("2026-10-30")), ("amount", .integer(-900)),
            ("approved", .bool(true)), ("memo", .text("Vom Web")), ("scheduled_transaction_id", .text("S1")),
            ("scheduled_date", .text("2026-10-30")),
        ]
        server.write(
            fields.map { SyncMessage(table: "transactions", rowId: occurrence, column: $0, value: $1, clock: clock) }
                + [
                    SyncMessage(
                        table: "scheduled_transactions", rowId: "S1", column: "next_date", value: .text("2026-11-30"),
                        clock: clock)
                ], from: "server")

        let store = try BudgetStore.open(database, today: { date("2026-11-05") })
        #expect(try database.outbox().isEmpty)
        #expect(store.budget.transaction(withId: occurrence) == nil)
        let restarted = try #require(restartedSync(store))
        #expect(await restarted.syncOnce() == .synced(quiet: false))

        #expect(store.budget.transaction(withId: occurrence)?.memo == "Vom Web")
        #expect(store.budget.transaction(withId: occurrence)?.approved == true)
        #expect(try database.outbox().isEmpty)
    }

    @Test func dueSchedulesAreEnteredAfterAPull() async throws {
        var budget = serverBudget
        let schedule = Transaction(id: "S1", accountId: budget.girokonto, date: date("2026-10-30"), amount: -9)
        try budget.budget.apply(
            .saveScheduledTransaction(
                ScheduledSave(transaction: schedule, repeats: .monthly, payeeName: "Netflix", isNew: true)))
        server.snapshot = SyncSnapshot(of: budget.budget, cursor: 7)
        let database = try BudgetDatabase()
        _ = try await signedIn(database)

        let store = try BudgetStore.open(database, today: { date("2026-11-05") })
        let restarted = try #require(restartedSync(store))
        await restarted.syncOnce()

        let occurrence = EntityID.enteredTransaction(scheduledId: "S1", date: date("2026-10-30"))
        #expect(store.budget.transaction(withId: occurrence) != nil)
        #expect(try database.outbox().contains { $0.rowId == occurrence })
    }

    @Test func aSyncedBudgetInventsNoReadyToAssign() throws {
        var rows = serverBudget.budget.syncedRows
        let internalGroup = try #require(serverBudget.budget.categoryGroups.first { $0.isInternal })
        rows["category_groups"]?[internalGroup.id] = nil
        for category in internalGroup.categories { rows["categories"]?[category.id] = nil }

        let loaded = Budget(syncedRows: rows, local: LocalBudgetSettings(budgetName: ""))

        #expect(!loaded.categoryGroups.contains { $0.isInternal })
        #expect(loaded.readyToAssignCategoryId == "")
        let server = Budget(syncedRows: serverBudget.budget.syncedRows, local: LocalBudgetSettings(budgetName: ""))
        #expect(server.readyToAssignCategoryId == serverBudget.budget.readyToAssignCategoryId)
    }

    @Test func tokensOfAnotherDatabaseAreDropped() throws {
        try tokens.save(SyncTokens(accessToken: "a", refreshToken: "r", expiresAt: Date(), deviceId: "mac-1"))

        let (_, sync) = try opened()

        #expect(!sync.isSignedIn)
        #expect(sync.status == .notSignedIn)
        #expect(tokens.load() == nil)
    }

    @Test func theSnapshotsClocksDecideWhichLaterMessagesWin() throws {
        let database = try BudgetDatabase()
        let row = SyncSnapshot.Row(
            id: "giro", fields: ["name": .text("Giro"), "kind": .text("checking")],
            clocks: ["name": "2026-11-02T10:00:00.000Z-0000-server"])
        try database.adopt(
            SyncSnapshot(cursor: 3, tables: ["accounts": [row]]), deviceId: "mac-1", serverURL: FakeAbakus.url,
            identity: nil, settings: LocalBudgetSettings(budgetName: ""))

        try database.receive([
            SyncMessage(
                table: "accounts", rowId: "giro", column: "name", value: .text("Älter"),
                clock: "2026-11-01T10:00:00.000Z-0000-web"),
            SyncMessage(
                table: "accounts", rowId: "giro", column: "closed", value: .bool(true),
                clock: "2026-11-01T10:00:00.000Z-0000-web"),
        ])

        let account = try database.budget().account(withId: "giro")
        #expect(account?.name == "Giro")
        #expect(account?.closed == true)
        #expect(
            try database.nextClock(now: Date(timeIntervalSince1970: 0)).description
                == "2026-11-02T10:00:00.000Z-0001-mac-1")
    }

    @Test func columnsTheAppsDoNotKnowAreIgnored() throws {
        let database = try BudgetDatabase()
        let clock = "2026-11-02T10:00:00.000Z-0000-server"
        let row = SyncSnapshot.Row(
            id: "giro", fields: ["name": .text("Giro"), "kind": .text("checking"), "note": .text("Alt")],
            clocks: ["name": clock, "note": clock])
        try database.adopt(
            SyncSnapshot(cursor: 3, tables: ["accounts": [row]]), deviceId: "mac-1", serverURL: FakeAbakus.url,
            identity: nil, settings: LocalBudgetSettings(budgetName: ""))
        let before = try database.rows()

        try database.receive(
            [
                ("accounts", "giro", "note"), ("category_groups", "G", "hidden"), ("category_groups", "G", "note"),
                ("categories", "C", "hidden"), ("categories", "C", "note"),
            ].map { table, id, column in
                SyncMessage(
                    table: table, rowId: id, column: column, value: .text("Neu"),
                    clock: "2026-11-03T10:00:00.000Z-0000-web")
            })

        #expect(try database.rows() == before)
        #expect(try database.fieldClocks().keys.sorted() == ["accounts/giro/name"])
    }

    @Test func serverAddressesNeedAScheme() {
        #expect(
            BudgetSync.serverURL(from: " https://abakus.example.org/ ")?.absoluteString
                == "https://abakus.example.org")
        #expect(BudgetSync.serverURL(from: "abakus.example.org") == nil)
        #expect(BudgetSync.serverURL(from: "ftp://abakus.example.org") == nil)
    }

    @Test func plainHTTPIsOnlyForThisMac() {
        #expect(BudgetSync.serverURL(from: "http://abakus.example.org") == nil)
        #expect(BudgetSync.serverURL(from: "http://localhost:4000")?.absoluteString == "http://localhost:4000")
        #expect(BudgetSync.serverURL(from: "http://127.0.0.1:4000") != nil)
        #expect(BudgetSync.serverURL(from: "http://[::1]:4000") != nil)
    }

    @Test func anInsecureConnectionIsNoOfflineServer() async throws {
        let (_, sync) = try opened()
        server.failure = .serverCertificateUntrusted
        await sync.signIn(to: FakeAbakus.url) { try confirm($0) }
        #expect(sync.signInError?.contains("sicher") == true)

        server.failure = nil
        await sync.signIn(to: FakeAbakus.url) { try confirm($0) }
        server.failure = .appTransportSecurityRequiresSecureConnection
        #expect(await sync.syncOnce() == .failed)
        guard case .error(let problem) = sync.status else {
            Issue.record("\(sync.status) is no error")
            return
        }
        #expect(problem.message.contains("https://"))
    }

    private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}

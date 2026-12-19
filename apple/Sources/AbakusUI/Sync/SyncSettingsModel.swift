import AbakusCore
import Foundation
import Observation

@MainActor
@Observable
public final class SyncSettingsModel {
    public let sync: BudgetSync
    public let device: DeviceKind
    public var serverAddress: String
    public private(set) var addressError: String?
    /// The unsent changes signing out would lose, while the owner is asked.
    public private(set) var signOutWarning: Int?
    @ObservationIgnored private let authorize: BudgetSync.Authorize

    public init(
        sync: BudgetSync, device: DeviceKind = .mac, authorize: @escaping BudgetSync.Authorize = WebSignIn.authorize
    ) {
        self.sync = sync
        self.device = device
        self.authorize = authorize
        serverAddress = sync.serverURL?.absoluteString ?? ""
    }

    public var canEditAddress: Bool { !sync.isSignedIn && !sync.isSigningIn }
    public var showsSignIn: Bool { !sync.isSignedIn }
    public var canSignIn: Bool { !sync.isSigningIn && !serverAddress.trimmingCharacters(in: .whitespaces).isEmpty }
    public var showsSignOut: Bool { sync.isSignedIn || sync.status == .signedOutRemotely }

    public var statusText: String {
        switch sync.status {
        case .notSignedIn:
            "Melde \(device.accusative) bei Abakus an, um zu synchronisieren."
        case .signedOutRemotely:
            "\(device.sentenceSubject) wurde in Abakus abgemeldet. Melde \(device.pronounAccusative) wieder an, um "
                + "weiter zu synchronisieren; bis dahin bleiben \(holdings) und \(unsent) auf \(device.dative)."
        case .inStep, .offline, .error:
            cloudStatus.tooltip
        }
    }

    public var cloudStatus: CloudSyncStatus {
        CloudSyncStatus(sync.status, pendingChanges: sync.pendingChanges, lastSync: sync.lastSync, on: device)
    }

    /// What the device holds by who signed it in; an unnamed device is the budget owner's.
    private var holdings: String {
        switch (sync.identity?.ownsBudget ?? true, sync.identity?.participantId != nil) {
        case (true, true): "das Budget und die Kasse"
        case (true, false): "das Budget"
        case (false, true): "die Kasse"
        case (false, false): "die Daten"
        }
    }

    private var unsent: String {
        sync.pendingChanges == 0 ? "keine ungesendeten Änderungen" : CloudSyncStatus.changes(sync.pendingChanges)
    }

    public var signOutWarningText: String {
        let count = signOutWarning ?? 0
        let (sent, lost) = count == 1 ? ("wurde", "geht") : ("wurden", "gehen")
        return "\(CloudSyncStatus.changes(count)) \(sent) noch nicht an Abakus gesendet und \(lost) beim Abmelden "
            + "verloren. Dann löscht Abakus \(holdings) auf \(device.dative)."
    }

    public func signInClicked() async {
        guard let url = BudgetSync.serverURL(from: serverAddress) else {
            addressError = "Gib die Adresse von Abakus mit https:// an, etwa https://abakus.example.org."
            return
        }
        addressError = nil
        serverAddress = url.absoluteString
        await sync.signIn(to: url, authorize: authorize)
        if sync.isSignedIn { sync.start() }
    }

    public func signOutClicked() async {
        let pending = sync.pendingChanges
        guard pending == 0 else {
            signOutWarning = pending
            return
        }
        await sync.signOut()
    }

    public func confirmSignOut() async {
        signOutWarning = nil
        await sync.signOut()
    }

    public func cancelSignOut() {
        signOutWarning = nil
    }
}

public enum SignInText {
    public static let title = "Abakus"
    public static let message = "Budget und Kasse liegen auf deinem Abakus-Server. Melde dich an, um sie hier zu sehen."
    public static let addressPrompt = "https://abakus.example.org"
    public static let signIn = "Anmelden"
}

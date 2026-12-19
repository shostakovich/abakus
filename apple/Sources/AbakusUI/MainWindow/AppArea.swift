import AbakusCore

/// The web's areas: Finanzen holds the budget and the accounts, the Kasse the group's shared expenses.
public enum AppArea: String, CaseIterable, Hashable, Sendable {
    case finanzen, kasse

    public var title: String {
        switch self {
        case .finanzen: "Finanzen"
        case .kasse: "Kasse"
        }
    }

    public var symbolName: String {
        switch self {
        case .finanzen: "wallet.bifold"
        case .kasse: "receipt"
        }
    }

    public static let switchTitle = "Bereich wechseln"

    /// The budget owner's devices hold Finanzen, a participant's the Kasse; an unnamed device is the owner's.
    public static func available(to identity: SyncIdentity?) -> [AppArea] {
        allCases.filter { area in
            switch area {
            case .finanzen: identity?.ownsBudget ?? true
            case .kasse: identity?.participantId != nil
            }
        }
    }
}

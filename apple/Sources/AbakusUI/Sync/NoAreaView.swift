import SwiftUI

public enum NoAreaText {
    public static let title = "Keine Kasse mehr"
    public static let message =
        "Du bist in der Kasse archiviert, und das Budget führt jemand anderes. Holt dich jemand in die Kasse zurück, "
        + "zeigt Abakus sie hier wieder."
    public static let signOut = "Abmelden"
}

/// A signed-in device that holds no area: what happened, and the way out; it keeps syncing to learn of a return.
public struct NoAreaView: View {
    let model: SyncSettingsModel

    public init(model: SyncSettingsModel) {
        self.model = model
    }

    public var body: some View {
        ContentUnavailableView {
            Label(NoAreaText.title, systemImage: "receipt")
        } description: {
            Text(NoAreaText.message)
        } actions: {
            Button(NoAreaText.signOut) { Task { await model.confirmSignOut() } }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ThemeColor.windowBackground)
        .tint(ThemeColor.accent)
    }
}

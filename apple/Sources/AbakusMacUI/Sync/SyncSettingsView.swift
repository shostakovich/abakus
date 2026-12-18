import AbakusCore
import AbakusUI
import SwiftUI

public struct SettingsView: View {
    let model: SyncSettingsModel?
    /// The Kasse's rates, on a device that holds the Kasse.
    let rates: KasseRatesViewModel?

    public init(model: SyncSettingsModel?, rates: KasseRatesViewModel? = nil) {
        self.model = model
        self.rates = rates
    }

    public var body: some View {
        TabView {
            Tab("Sync", systemImage: "arrow.triangle.2.circlepath.icloud") {
                if let model {
                    SyncSettingsView(model: model)
                } else {
                    Text("Dieses Budget lässt sich nicht synchronisieren.").padding()
                }
            }
            if let rates {
                Tab(KasseRatesViewModel.title, systemImage: "dollarsign.arrow.circlepath") {
                    KasseRatesView(model: rates).frame(height: 560)
                }
            }
        }
        .frame(width: 480)
    }
}

struct SyncSettingsView: View {
    @Bindable var model: SyncSettingsModel

    var body: some View {
        Form {
            Section {
                TextField("Serveradresse", text: $model.serverAddress, prompt: Text("https://abakus.example.org"))
                    .disabled(!model.canEditAddress)
                    .onSubmit(signIn)
                if let error = model.addressError {
                    Text(error).foregroundStyle(ThemeColor.negative).font(.callout)
                }
            }
            Section {
                Label {
                    Text(model.statusText).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: model.cloudStatus.symbolName)
                }
                if let error = model.sync.signInError {
                    Text(error).foregroundStyle(ThemeColor.negative).font(.callout)
                }
                HStack {
                    Spacer()
                    if model.showsSignOut {
                        Button("Abmelden …") { Task { await model.signOutClicked() } }
                    }
                    if model.showsSignIn {
                        Button("Anmelden", action: signIn)
                            .keyboardShortcut(.defaultAction)
                            .disabled(!model.canSignIn)
                    }
                    if model.sync.isSigningIn { ProgressView().controlSize(.small) }
                }
            }
        }
        .formStyle(.grouped)
        .alert(
            "Von Abakus abmelden?",
            isPresented: Binding(
                get: { model.signOutWarning != nil }, set: { if !$0 { model.cancelSignOut() } })
        ) {
            Button("Abmelden", role: .destructive) { Task { await model.confirmSignOut() } }
            Button("Abbrechen", role: .cancel) { model.cancelSignOut() }
        } message: {
            Text(model.signOutWarningText)
        }
    }

    private func signIn() {
        Task { await model.signInClicked() }
    }
}

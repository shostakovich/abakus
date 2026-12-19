import AbakusCore
import AbakusUI
import SwiftUI

public struct SettingsView: View {
    let model: SyncSettingsModel?
    /// The Kasse's pages, on a device that holds the Kasse.
    let kasse: KasseSettingsModels?

    public init(model: SyncSettingsModel?, kasse: KasseSettingsModels? = nil) {
        self.model = model
        self.kasse = kasse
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
            if let kasse {
                Tab(KasseGroupViewModel.title, systemImage: KasseGroupViewModel.symbol) {
                    KasseGroupView(model: kasse.group)
                }
                Tab(KasseParticipantsViewModel.title, systemImage: KasseParticipantsViewModel.symbol) {
                    KasseParticipantsView(model: kasse.participants).frame(height: 480)
                }
                Tab(KasseCategoriesViewModel.title, systemImage: KasseCategoriesViewModel.symbol) {
                    KasseCategoriesView(model: kasse.categories).frame(height: 560)
                }
                Tab(KasseRecurringViewModel.title, systemImage: KasseRecurringViewModel.symbol) {
                    KasseRecurringView(model: kasse.recurring).frame(height: 480)
                }
                Tab(KasseRatesViewModel.title, systemImage: "dollarsign.arrow.circlepath") {
                    KasseRatesView(model: kasse.rates).frame(height: 560)
                }
                Tab(KasseExportViewModel.title, systemImage: KasseExportViewModel.symbol) {
                    KasseExportView(model: kasse.export)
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

import AbakusCore
import AbakusUI
import SwiftUI

/// Einstellungen › Wechselkurse on the Mac: the manual rates with their form, the ECB rates this Mac holds, and the
/// rates the newest foreign expenses used.
struct KasseRatesView: View {
    @Bindable var model: KasseRatesViewModel
    private let locale = BudgetFormatter().dateLocale

    var body: some View {
        Form {
            Section {
                Text(KasseRatesViewModel.intro).formFootnote()
            }
            Section {
                if model.manualRates.isEmpty {
                    Text(KasseRatesViewModel.noManualRates).foregroundStyle(.secondary)
                }
                ForEach(model.manualRates) { rate in
                    HStack {
                        Text(verbatim: rate.currency).frame(width: 48, alignment: .leading)
                        Text(verbatim: "ab \(rate.dateText)").foregroundStyle(.secondary)
                        Spacer()
                        Text(verbatim: "1 € = \(rate.rateText)").monospacedDigit()
                        Button(rate.deleteLabel, systemImage: "trash") { model.deleteClicked(rate) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .disabled(!model.canChange)
                    }
                }
                if let message = model.errors[.rateList] { error(message) }
            } header: {
                Text(KasseRatesViewModel.manualTitle)
            } footer: {
                Text(KasseRatesViewModel.manualHint).formFootnote()
            }
            if model.canChange { manualRateForm }
            Section(KasseRatesViewModel.ecbTitle) {
                Text(model.ecbSummary).formFootnote()
                ForEach(model.latestECBRates) { rate in
                    LabeledContent(rate.currency) {
                        Text(verbatim: "1 € = \(rate.rateText)").monospacedDigit()
                    }
                }
            }
            if !model.usedRates.isEmpty {
                Section {
                    ForEach(model.usedRates) { used in
                        LabeledContent {
                            Text(verbatim: "1 € = \(used.rateText)").monospacedDigit()
                        } label: {
                            Text(verbatim: used.title)
                            Text(verbatim: "\(used.dateText) · \(used.sourceText)")
                        }
                    }
                } header: {
                    Text(KasseRatesViewModel.usedTitle)
                } footer: {
                    Text(KasseRatesViewModel.usedHint).formFootnote()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: model.shown)
        .alert(
            model.deleteQuestion,
            isPresented: Binding(get: { model.pendingDeletion != nil }, set: { if !$0 { model.cancelDeletion() } })
        ) {
            Button("Löschen", role: .destructive, action: model.confirmDeletion)
            Button("Abbrechen", role: .cancel, action: model.cancelDeletion)
        } message: {
            Text(KasseRatesViewModel.deleteDetail)
        }
    }

    private var manualRateForm: some View {
        Section {
            TextField(KasseRatesViewModel.currencyLabel, text: $model.currencyText, prompt: Text(verbatim: "USD"))
                .textInputSuggestions {
                    ForEach(model.currencies, id: \.self) { Text(verbatim: $0).textInputCompletion($0) }
                }
            if let message = model.errors[.currency] { error(message) }
            DatePicker(
                KasseRatesViewModel.dateLabel,
                selection: Binding(
                    get: { model.date.date(in: locale.calendar) },
                    set: { model.date = DateWithoutTime($0, in: locale.calendar) }),
                displayedComponents: .date
            )
            .environment(\.locale, Locale(identifier: locale.identifier))
            TextField(KasseRatesViewModel.rateLabel, text: $model.rateText, prompt: Text(verbatim: "1,0850"))
                .monospacedDigit()
            if let message = model.errors[.rate] { error(message) }
            HStack {
                Text(model.notice ?? KasseRatesViewModel.rateHint).formFootnote()
                Spacer()
                Button(KasseRatesViewModel.saveTitle, action: model.saveClicked)
            }
        }
    }

    private func error(_ message: String) -> some View {
        Text(message).formFootnote().foregroundStyle(ThemeColor.negative)
    }
}

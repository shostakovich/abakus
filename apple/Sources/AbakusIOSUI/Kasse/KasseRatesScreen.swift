#if os(iOS)
    import AbakusCore
    import AbakusUI
    import SwiftUI

    /// Einstellungen › Wechselkurse on the iPhone and the iPad: the manual rates, deleted by swiping, with their form,
    /// the ECB rates the device holds, and the rates the newest foreign expenses used.
    struct KasseRatesScreen: View {
        @Bindable var model: KasseRatesViewModel
        private let locale = BudgetFormatter().dateLocale

        var body: some View {
            Form {
                Section {
                    if model.manualRates.isEmpty {
                        Text(KasseRatesViewModel.noManualRates).foregroundStyle(ThemeColor.secondaryText)
                    }
                    ForEach(model.manualRates) { rate in
                        LabeledContent {
                            Text(verbatim: "1 € = \(rate.rateText)").monospacedDigit()
                        } label: {
                            Text(verbatim: rate.currency)
                            Text(verbatim: "ab \(rate.dateText)")
                        }
                        .swipeActions {
                            if model.canChange {
                                Button(rate.deleteLabel, systemImage: "trash", role: .destructive) {
                                    model.deleteClicked(rate)
                                }
                            }
                        }
                    }
                    if let message = model.errors[.rateList] { error(message) }
                } header: {
                    Text(KasseRatesViewModel.manualTitle)
                } footer: {
                    Text(KasseRatesViewModel.manualHint)
                }
                if model.canChange { manualRateForm }
                Section {
                    ForEach(model.latestECBRates) { rate in
                        LabeledContent(rate.currency) {
                            Text(verbatim: "1 € = \(rate.rateText)").monospacedDigit()
                        }
                    }
                } header: {
                    Text(KasseRatesViewModel.ecbTitle)
                } footer: {
                    Text(model.ecbSummary)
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
                        Text(KasseRatesViewModel.usedHint)
                    }
                }
                Section {
                } footer: {
                    Text(KasseRatesViewModel.intro)
                }
            }
            .readableListWidth()
            .navigationTitle(KasseRatesViewModel.title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollsUnderDock()
            .onAppear(perform: model.shown)
            .alert(
                model.deleteQuestion,
                isPresented: Binding(
                    get: { model.pendingDeletion != nil }, set: { if !$0 { model.cancelDeletion() } })
            ) {
                Button("Löschen", role: .destructive, action: model.confirmDeletion)
                Button("Abbrechen", role: .cancel, action: model.cancelDeletion)
            } message: {
                Text(KasseRatesViewModel.deleteDetail)
            }
        }

        private var manualRateForm: some View {
            Section {
                TextField(
                    KasseRatesViewModel.currencyLabel, text: $model.currencyText, prompt: Text(verbatim: "USD")
                )
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                if let message = model.errors[.currency] { error(message) }
                DatePicker(
                    KasseRatesViewModel.dateLabel,
                    selection: Binding(
                        get: { model.date.date(in: locale.calendar) },
                        set: { model.date = DateWithoutTime($0, in: locale.calendar) }),
                    displayedComponents: .date
                )
                .environment(\.locale, Locale(identifier: locale.identifier))
                .environment(\.calendar, locale.calendar)
                LabeledContent(KasseRatesViewModel.rateLabel) {
                    TextField(KasseRatesViewModel.rateLabel, text: $model.rateText, prompt: Text(verbatim: "1,0850"))
                        .amountKeyboard(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                }
                if let message = model.errors[.rate] { error(message) }
                Button(KasseRatesViewModel.saveTitle, action: model.saveClicked)
            } footer: {
                Text(model.notice ?? KasseRatesViewModel.rateHint)
            }
        }

        private func error(_ message: String) -> some View {
            Text(message).font(.footnote).foregroundStyle(ThemeColor.negative)
        }
    }
#endif

#if os(iOS)
    import AbakusCore
    import AbakusUI
    import SwiftUI

    /// Einstellungen › Export on the iPhone and the iPad: the period, then a row per format that hands the file to the
    /// share sheet, which also saves it to Files.
    struct KasseExportScreen: View {
        @Bindable var model: KasseExportViewModel
        private let locale = BudgetFormatter().dateLocale

        var body: some View {
            Form {
                Section {
                    Toggle(KasseExportViewModel.limitsFromLabel, isOn: $model.limitsFrom)
                    if model.limitsFrom { datePicker(KasseExportViewModel.fromLabel, $model.from) }
                    Toggle(KasseExportViewModel.limitsToLabel, isOn: $model.limitsTo)
                    if model.limitsTo { datePicker(KasseExportViewModel.toLabel, $model.to) }
                    if let error = model.periodError { KasseSettingsMessage(text: error, isError: true) }
                } header: {
                    Text(KasseExportViewModel.intro)
                } footer: {
                    Text(KasseExportViewModel.periodHint)
                }
                Section {
                    ForEach(KasseExportFormat.allCases, id: \.self) { format in
                        let item = model.item(format)
                        ShareLink(item: item, preview: SharePreview(item.filename)) {
                            Label(format.label, systemImage: KasseExportViewModel.symbol)
                        }
                    }
                    .disabled(!model.canExport)
                } header: {
                    Text(KasseExportViewModel.expensesTitle)
                } footer: {
                    Text(KasseExportViewModel.expensesHint)
                }
            }
            .readableListWidth()
            .navigationTitle(KasseExportViewModel.title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollsUnderDock()
            .onAppear(perform: model.shown)
        }

        private func datePicker(_ label: String, _ date: Binding<DateWithoutTime>) -> some View {
            DatePicker(
                label,
                selection: Binding(
                    get: { date.wrappedValue.date(in: locale.calendar) },
                    set: { date.wrappedValue = DateWithoutTime($0, in: locale.calendar) }),
                displayedComponents: .date
            )
            .environment(\.locale, Locale(identifier: locale.identifier))
            .environment(\.calendar, locale.calendar)
        }
    }
#endif

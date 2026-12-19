import AbakusCore
import AbakusUI
import SwiftUI

/// Einstellungen › Export on the Mac: the period, then a button per format that saves the file where the save panel
/// says.
struct KasseExportView: View {
    @Bindable var model: KasseExportViewModel
    @State private var saving: KasseExportItem?
    private let locale = BudgetFormatter().dateLocale

    var body: some View {
        Form {
            Section {
                Text(KasseExportViewModel.intro).formFootnote()
            }
            Section {
                Toggle(KasseExportViewModel.limitsFromLabel, isOn: $model.limitsFrom)
                if model.limitsFrom { datePicker(KasseExportViewModel.fromLabel, $model.from) }
                Toggle(KasseExportViewModel.limitsToLabel, isOn: $model.limitsTo)
                if model.limitsTo { datePicker(KasseExportViewModel.toLabel, $model.to) }
                Text(model.periodError ?? KasseExportViewModel.periodHint).formFootnote()
                    .foregroundStyle(model.periodError == nil ? .secondary : ThemeColor.negative)
            }
            Section(KasseExportViewModel.expensesTitle) {
                Text(KasseExportViewModel.expensesHint).formFootnote()
                HStack {
                    if let error = model.saveError { KasseSettingsMessage(text: error, isError: true) }
                    Spacer()
                    ForEach(KasseExportFormat.allCases, id: \.self) { format in
                        Button("\(format.label) …") { saving = model.item(format) }
                    }
                }
                .disabled(!model.canExport)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: model.shown)
        .fileExporter(
            isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } }), item: saving,
            contentTypes: saving.map { [$0.contentType] } ?? [], defaultFilename: saving?.filename,
            onCompletion: model.saved)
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
    }
}

import AbakusCore
import AbakusUI
import SwiftUI

/// The expense form as the Mac's form sheet: the web's fields in its order, each error under its field, "Löschen"
/// on the left of the footer for a saved expense.
struct KasseExpenseSheet: View {
    let model: KasseExpensesViewModel
    @Bindable var form: KasseExpenseForm
    @FocusState private var isTitleFocused: Bool
    private let locale = BudgetFormatter().dateLocale

    var body: some View {
        FormSheet(
            title: form.sheetTitle,
            destructive: form.isNew
                ? nil : FormSheetAction(title: KasseExpenseForm.deleteTitle, action: model.deleteClicked),
            confirmTitle: form.confirmTitle, onConfirm: model.formConfirmed, onCancel: model.formCancelled
        ) {
            Section {
                FormSheetRow("Titel") {
                    TextField("Titel", text: $form.title, prompt: Text(KasseExpenseForm.titlePrompt))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .focused($isTitleFocused)
                } footnote: {
                    error(.title)
                }
                FormSheetRow("Datum") { dateField }
                FormSheetRow("Kategorie") {
                    Picker("Kategorie", selection: $form.categoryId) {
                        Text(KasseExpenseForm.noCategory).tag(String?.none)
                        ForEach(form.categoryChoices) { Text(verbatim: $0.name).tag(String?.some($0.id)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                } footnote: {
                    error(.category)
                }
                if form.canChangeMoney {
                    moneyRows
                } else {
                    FormSheetRow("Betrag") {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(form.moneySummary, id: \.self) { Text(verbatim: $0) }
                        }
                    } footnote: {
                        Text(KasseExpenseForm.moneyHint).formFootnote()
                    }
                }
            }
            if form.canChangeMoney { forWhom }
        }
        .defaultFocus($isTitleFocused, form.isNew)
    }

    @ViewBuilder
    private var moneyRows: some View {
        FormSheetRow("Bezahlt von") {
            Picker("Bezahlt von", selection: $form.paidById) {
                ForEach(form.payerChoices) { Text(verbatim: $0.name).tag(String?.some($0.id)) }
            }
            .labelsHidden()
            .fixedSize()
        } footnote: {
            error(.paidBy)
        }
        FormSheetRow("Betrag") {
            HStack(spacing: 6) {
                TextField("Betrag", text: $form.amountText, prompt: Text("0,00"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                Text(verbatim: "€")
            }
        } footnote: {
            error(.amount)
        }
    }

    private var forWhom: some View {
        Section {
            ForEach(form.people) { person in
                Toggle(isOn: Binding(get: { person.isSelected }, set: { _ in form.toggle(person.id) })) {
                    HStack {
                        Text(verbatim: person.name)
                        Spacer(minLength: 8)
                        if let share = person.shareText {
                            Text(verbatim: share).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
                .toggleStyle(.checkbox)
            }
            if let message = form.errors[.parts] {
                Text(message).formFootnote().foregroundStyle(ThemeColor.negative)
            }
        } header: {
            HStack {
                Text(KasseExpenseForm.forWhomTitle)
                Spacer()
                Button(form.selectAllButtonTitle, action: form.selectAllClicked).buttonStyle(.link)
            }
        } footer: {
            Text(KasseExpenseForm.forWhomHint).formFootnote()
        }
    }

    private var dateField: some View {
        let calendar = locale.calendar
        return HStack(spacing: 8) {
            DatePicker(
                "Datum",
                selection: Binding(
                    get: { form.date.date(in: calendar) }, set: { form.date = DateWithoutTime($0, in: calendar) }),
                displayedComponents: .date
            )
            .labelsHidden()
            .datePickerStyle(.field)
            .environment(\.locale, Locale(identifier: locale.identifier))
            CalendarPopoverButton(date: $form.date, locale: locale)
        }
    }

    @ViewBuilder
    private func error(_ field: KasseExpenseField) -> some View {
        if let message = form.errors[field] {
            Text(message).formFootnote().foregroundStyle(ThemeColor.negative)
        }
    }
}

import AbakusCore
import AbakusUI
import SwiftUI

/// The expense form as the Mac's form sheet: the web's fields in its order, each error under its field, "Für wen?"
/// as checkboxes with each weight and share, "Im Budget" and the history of a saved expense with "Als wiederkehrend
/// einrichten", and "Löschen" on the left of the footer.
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
            confirmTitle: form.confirmTitle, scrolls: true, onConfirm: model.formConfirmed,
            onCancel: model.formCancelled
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
                FormSheetRow("Datum") {
                    dateField
                } footnote: {
                    error(.date)
                }
                FormSheetRow("Kategorie") {
                    Picker("Kategorie", selection: $form.categoryId) {
                        Text(KasseExpenseForm.noCategory).tag(String?.none)
                        ForEach(form.categoryChoices) { Text(verbatim: $0.name).tag(String?.some($0.id)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                } footnote: {
                    if form.errors[.category] == nil && form.isCategorySuggested {
                        Text(KasseExpenseForm.suggestedHint).formFootnote()
                    }
                    error(.category)
                }
                moneyRows
                FormSheetRow(KasseExpenseForm.notesLabel) {
                    TextField(KasseExpenseForm.notesLabel, text: $form.notes, axis: .vertical)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...4)
                } footnote: {
                    error(.notes)
                }
            }
            forWhom
            if let booking = model.formBooking { bookingSection(booking) }
            if !form.isNew { history }
        }
        .defaultFocus($isTitleFocused, form.isNew)
    }

    @ViewBuilder
    private var moneyRows: some View {
        FormSheetRow(form.payerLabel) {
            Picker(form.payerLabel, selection: $form.paidById) {
                ForEach(form.payerChoices) { Text(verbatim: $0.name).tag(String?.some($0.id)) }
            }
            .labelsHidden()
            .fixedSize()
        } footnote: {
            error(.paidBy)
        }
        FormSheetRow(KasseExpenseForm.currencyLabel) {
            HStack(spacing: 8) {
                Picker(KasseExpenseForm.currencyLabel, selection: $form.currency) {
                    ForEach(KasseExpenseForm.commonCurrencies + [""], id: \.self) {
                        Text(verbatim: KasseExpenseForm.currencyTitle($0)).tag($0)
                    }
                }
                .labelsHidden()
                .fixedSize()
                if form.showsCurrencyOther {
                    TextField(
                        KasseExpenseForm.otherCurrencyTitle, text: $form.currencyOther,
                        prompt: Text(KasseExpenseForm.otherCurrencyPrompt)
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                }
            }
        } footnote: {
            error(.currency)
        }
        FormSheetRow("Betrag") {
            HStack(spacing: 6) {
                TextField("Betrag", text: $form.amountText, prompt: Text("0,00"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                Text(verbatim: form.unit)
            }
        } footnote: {
            error(.amount)
        }
        if form.isForeign { rateRows }
        FormSheetRow("") {
            Toggle(KasseExpenseForm.reimbursementLabel, isOn: $form.isReimbursement).toggleStyle(.checkbox)
        }
        if form.showsBudgetAccount {
            FormSheetRow(KasseExpenseForm.budgetAccountLabel) {
                Picker(KasseExpenseForm.budgetAccountLabel, selection: $form.budgetAccountId) {
                    Text(KasseExpenseForm.budgetAccountOpen).tag(String?.none)
                    ForEach(form.budgetAccountChoices) { Text(verbatim: $0.name).tag(String?.some($0.id)) }
                }
                .labelsHidden()
                .fixedSize()
            } footnote: {
                Text(KasseExpenseForm.budgetAccountHint).formFootnote()
            }
        }
    }

    @ViewBuilder
    private var rateRows: some View {
        FormSheetRow(KasseExpenseForm.rateLabel) {
            HStack(spacing: 6) {
                Text(verbatim: "1 € =")
                TextField(
                    KasseExpenseForm.rateLabel, text: $form.rateText, prompt: Text(KasseExpenseForm.ratePrompt)
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                Text(verbatim: form.unit)
            }
        } footnote: {
            HStack(alignment: .firstTextBaseline) {
                Text(form.rateHint).formFootnote()
                Spacer(minLength: 8)
                if form.showsLoadRate {
                    Button(KasseExpenseForm.loadRateTitle, action: form.loadRateClicked).buttonStyle(.link)
                        .font(.footnote)
                }
            }
            error(.rate)
        }
        FormSheetRow(KasseExpenseForm.euroAmountLabel) {
            Text(verbatim: form.euroAmountText).monospacedDigit().fontWeight(.semibold)
        }
    }

    private var forWhom: some View {
        Section {
            ForEach(form.people) { person in
                HStack(spacing: 8) {
                    Toggle(isOn: Binding(get: { person.isSelected }, set: { _ in form.toggle(person.id) })) {
                        Text(verbatim: person.name)
                    }
                    .toggleStyle(.checkbox)
                    Spacer(minLength: 8)
                    if form.showsWeights {
                        HStack(spacing: 4) {
                            TextField(
                                "Wert für \(person.name)",
                                text: Binding(get: { person.weightText }, set: { form.setWeight($0, of: person.id) })
                            )
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(width: 80)
                            Text(verbatim: form.weightUnit).foregroundStyle(.secondary).frame(
                                width: 52, alignment: .leading)
                        }
                    }
                    Text(verbatim: person.shareText ?? "")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 80, alignment: .trailing)
                }
            }
            if let message = form.errors[.parts] {
                Text(message).formFootnote().foregroundStyle(ThemeColor.negative)
            }
            if let sum = form.splitSum {
                Text(verbatim: sum.text).formFootnote()
                    .foregroundStyle(sum.isError ? ThemeColor.negative : .secondary)
            }
            if !form.isReimbursement {
                Picker(KasseExpenseForm.splitModeLabel, selection: $form.splitMode) {
                    ForEach(KasseSplitMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
        } header: {
            HStack {
                Text(form.forWhomTitle)
                Spacer()
                if !form.isReimbursement {
                    Button(form.selectAllButtonTitle, action: form.selectAllClicked).buttonStyle(.link)
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(form.forWhomHint).formFootnote()
                if !form.isReimbursement { Text(KasseExpenseForm.splitHint).formFootnote() }
            }
        }
    }

    private func bookingSection(_ booking: KasseBooking) -> some View {
        Section(KasseExpensesViewModel.bookingTitle) {
            LabeledContent(KasseExpensesViewModel.bookingAmountLabel) {
                Text(verbatim: booking.amountText).monospacedDigit()
            }
            LabeledContent(booking.label) { Text(verbatim: booking.value) }
            Button(
                KasseExpensesViewModel.showInRegisterTitle, systemImage: "list.bullet.rectangle",
                action: model.showBookingClicked)
        }
    }

    private var history: some View {
        Section(KasseExpenseForm.historyTitle) {
            if model.isFormRecurring {
                Text(KasseExpensesViewModel.recurringNote).formFootnote()
            } else {
                Button(
                    KasseExpensesViewModel.makeRecurringTitle, systemImage: KasseRecurringViewModel.symbol,
                    action: model.makeRecurringClicked)
            }
            let entries = model.formHistory
            if entries.isEmpty {
                Text(KasseActivityEntry.emptyTitle).foregroundStyle(.secondary)
            }
            ForEach(entries) { KasseActivityEntryView(entry: $0) }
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

#if os(iOS)
    import AbakusCore
    import AbakusUI
    import SwiftUI

    /// The expense form as a sheet of grouped rows: the web's fields in its order, "Für wen?" with each person's
    /// weight and share and the split below, the history of a saved expense, and "Löschen" as a block of its own.
    /// Errors stand in red under their field.
    struct KasseExpenseSheet: View {
        let model: KasseExpensesViewModel
        @Bindable var form: KasseExpenseForm
        @FocusState private var isTitleFocused: Bool
        private let locale = BudgetFormatter().dateLocale

        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        TextField("Titel", text: $form.title, prompt: Text(KasseExpenseForm.titlePrompt))
                            .focused($isTitleFocused)
                        error(.title)
                        DatePicker("Datum", selection: date, displayedComponents: .date)
                            .environment(\.locale, Locale(identifier: locale.identifier))
                            .environment(\.calendar, locale.calendar)
                        Picker("Kategorie", selection: $form.categoryId) {
                            Text(KasseExpenseForm.noCategory).tag(String?.none)
                            ForEach(form.categoryChoices) { Text(verbatim: $0.name).tag(String?.some($0.id)) }
                        }
                        if form.errors[.category] == nil && form.isCategorySuggested {
                            Text(KasseExpenseForm.suggestedHint).font(.footnote)
                                .foregroundStyle(ThemeColor.secondaryText)
                        }
                        error(.category)
                    }
                    if form.canChangeMoney {
                        money
                    } else {
                        Section {
                            ForEach(form.moneySummary, id: \.self) { Text(verbatim: $0) }
                        } footer: {
                            Text(KasseExpenseForm.moneyHint)
                        }
                    }
                    Section {
                        TextField(KasseExpenseForm.notesLabel, text: $form.notes, axis: .vertical)
                            .lineLimit(2...6)
                        error(.notes)
                    }
                    if form.canChangeMoney {
                        forWhom
                        if !form.isReimbursement { splitMode }
                    }
                    if !form.isNew {
                        history
                        Section {
                            Button(KasseExpenseForm.deleteTitle, role: .destructive, action: model.deleteClicked)
                        }
                    }
                }
                .navigationTitle(form.sheetTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Abbrechen", systemImage: "xmark", role: .close, action: model.formCancelled)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(form.confirmTitle, systemImage: "checkmark", role: .confirm, action: model.formConfirmed)
                    }
                }
                .defaultFocus($isTitleFocused, form.isNew)
            }
        }

        private var money: some View {
            Section {
                Picker(form.payerLabel, selection: $form.paidById) {
                    ForEach(form.payerChoices) { Text(verbatim: $0.name).tag(String?.some($0.id)) }
                }
                error(.paidBy)
                LabeledContent("Betrag") {
                    HStack(spacing: 4) {
                        TextField("Betrag", text: $form.amountText, prompt: Text("0,00"))
                            .amountKeyboard(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                        Text(verbatim: "€").foregroundStyle(ThemeColor.secondaryText)
                    }
                }
                error(.amount)
                Toggle(KasseExpenseForm.reimbursementLabel, isOn: $form.isReimbursement)
            }
        }

        private var forWhom: some View {
            Section {
                ForEach(form.people) { person in
                    HStack(spacing: 12) {
                        Button {
                            form.toggle(person.id)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: person.isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(
                                        person.isSelected ? ThemeColor.accent : ThemeColor.secondaryText)
                                Text(verbatim: person.name).foregroundStyle(ThemeColor.text)
                                Spacer(minLength: 8)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(person.isSelected ? .isSelected : [])
                        if form.showsWeights { weightField(person) }
                        if let share = person.shareText {
                            Text(verbatim: share).monospacedDigit().foregroundStyle(ThemeColor.secondaryText)
                        }
                    }
                }
                error(.parts)
                if let sum = form.splitSum {
                    Text(verbatim: sum.text).font(.footnote)
                        .foregroundStyle(sum.isError ? ThemeColor.negative : ThemeColor.secondaryText)
                }
            } header: {
                HStack {
                    Text(form.forWhomTitle)
                    Spacer()
                    if !form.isReimbursement {
                        Button(form.selectAllButtonTitle, action: form.selectAllClicked)
                            .font(.footnote)
                            .textCase(nil)
                    }
                }
            } footer: {
                Text(form.forWhomHint)
            }
        }

        private func weightField(_ person: KasseFormPerson) -> some View {
            HStack(spacing: 4) {
                TextField(
                    "Wert für \(person.name)",
                    text: Binding(get: { person.weightText }, set: { form.setWeight($0, of: person.id) }),
                    prompt: Text(verbatim: "0")
                )
                .amountKeyboard(form.splitMode == .shares ? .numberPad : .decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 72)
                Text(verbatim: form.weightUnit).font(.footnote).foregroundStyle(ThemeColor.secondaryText)
            }
        }

        private var splitMode: some View {
            Section {
                Picker(KasseExpenseForm.splitModeLabel, selection: $form.splitMode) {
                    ForEach(KasseSplitMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            } footer: {
                Text(KasseExpenseForm.splitHint)
            }
        }

        private var history: some View {
            Section(KasseExpenseForm.historyTitle) {
                let entries = model.formHistory
                if entries.isEmpty {
                    Text(KasseActivityEntry.emptyTitle).foregroundStyle(ThemeColor.secondaryText)
                }
                ForEach(entries) { KasseActivityEntryView(entry: $0) }
            }
        }

        private var date: Binding<Date> {
            let calendar = locale.calendar
            return Binding(
                get: { form.date.date(in: calendar) }, set: { form.date = DateWithoutTime($0, in: calendar) })
        }

        @ViewBuilder
        private func error(_ field: KasseExpenseField) -> some View {
            if let message = form.errors[field] {
                Text(message).font(.footnote).foregroundStyle(ThemeColor.negative)
            }
        }
    }
#endif

#if os(iOS)
    import AbakusCore
    import AbakusUI
    import SwiftUI

    /// The expense form as a sheet of grouped rows: the web's fields in its order, "Für wen?" with each person's
    /// share, and "Löschen" as a block of its own for a saved expense. Errors stand in red under their field.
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
                        error(.category)
                    }
                    if form.canChangeMoney {
                        money
                        forWhom
                    } else {
                        Section {
                            ForEach(form.moneySummary, id: \.self) { Text(verbatim: $0) }
                        } footer: {
                            Text(KasseExpenseForm.moneyHint)
                        }
                    }
                    if !form.isNew {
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
                Picker("Bezahlt von", selection: $form.paidById) {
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
            }
        }

        private var forWhom: some View {
            Section {
                ForEach(form.people) { person in
                    Button {
                        form.toggle(person.id)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: person.isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(person.isSelected ? ThemeColor.accent : ThemeColor.secondaryText)
                            Text(verbatim: person.name).foregroundStyle(ThemeColor.text)
                            Spacer(minLength: 8)
                            if let share = person.shareText {
                                Text(verbatim: share).monospacedDigit().foregroundStyle(ThemeColor.secondaryText)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(person.isSelected ? .isSelected : [])
                }
                error(.parts)
            } header: {
                HStack {
                    Text(KasseExpenseForm.forWhomTitle)
                    Spacer()
                    Button(form.selectAllButtonTitle, action: form.selectAllClicked)
                        .font(.footnote)
                        .textCase(nil)
                }
            } footer: {
                Text(KasseExpenseForm.forWhomHint)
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

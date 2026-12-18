import AbakusCore
import AbakusUI
import SwiftUI

/// Einstellungen › Gruppe on the Mac: the group's name.
struct KasseGroupView: View {
    @Bindable var model: KasseGroupViewModel

    var body: some View {
        Form {
            Section {
                TextField(KasseGroupViewModel.nameLabel, text: $model.nameText)
                    .disabled(!model.canChange)
                    .onSubmit(model.saveClicked)
                if let error = model.error { KasseSettingsMessage(text: error, isError: true) }
                HStack {
                    if let notice = model.notice { KasseSettingsMessage(text: notice, isError: false) }
                    Spacer()
                    Button(KasseGroupViewModel.saveTitle, action: model.saveClicked)
                        .disabled(!model.canChange)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: model.shown)
    }
}

/// Einstellungen › Teilnehmer on the Mac: the people with their expenses and balance, each renamed or archived by its
/// buttons, then the archived ones to bring back.
struct KasseParticipantsView: View {
    @Bindable var model: KasseParticipantsViewModel

    var body: some View {
        Form {
            Section {
                ForEach(model.active) { row in
                    LabeledContent {
                        Button("Umbenennen", systemImage: "pencil") { model.renameClicked(row) }
                        Button("Archivieren", systemImage: "archivebox") { model.archiveClicked(row) }
                    } label: {
                        HStack(spacing: 6) {
                            Text(verbatim: row.name)
                            if row.isReader {
                                Text(KasseParticipantsViewModel.readerBadge).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Text(
                            "\(row.expensesText) · Saldo \(Text(row.balanceText).foregroundStyle(row.balanceTone.listColor))"
                        )
                        .monospacedDigit()
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(!model.canChange)
                if let notice = model.notice { KasseSettingsMessage(notice) }
            } footer: {
                Text(KasseParticipantsViewModel.intro).formFootnote()
            }
            if !model.archived.isEmpty {
                Section(KasseParticipantsViewModel.archivedTitle) {
                    ForEach(model.archived) { row in
                        LabeledContent {
                            Button("Zurückholen") { model.reactivateClicked(row) }.disabled(!model.canChange)
                        } label: {
                            Text(verbatim: row.name)
                            Text(verbatim: row.expensesText)
                        }
                    }
                }
            }
            Section {
                Text(KasseParticipantsViewModel.inviteHint).formFootnote()
            }
        }
        .formStyle(.grouped)
        .kasseRenameAlert(
            KasseParticipantsViewModel.renameTitle, isPresented: $model.isRenaming, text: $model.renameText,
            save: model.saveRename, cancel: model.cancelRenaming)
    }
}

/// Einstellungen › Kategorien on the Mac: the categories in their order, each moved, renamed or archived by its
/// buttons, the form that adds one, and the archived ones to bring back.
struct KasseCategoriesView: View {
    @Bindable var model: KasseCategoriesViewModel

    var body: some View {
        Form {
            Section {
                ForEach(model.active) { row in
                    LabeledContent {
                        Button("Nach oben", systemImage: "chevron.up") { model.moveClicked(row, .up) }
                            .disabled(!row.canMoveUp)
                        Button("Nach unten", systemImage: "chevron.down") { model.moveClicked(row, .down) }
                            .disabled(!row.canMoveDown)
                        Button("Umbenennen", systemImage: "pencil") { model.renameClicked(row) }
                        Button("Archivieren", systemImage: "archivebox") { model.archiveClicked(row) }
                    } label: {
                        Label {
                            Text(verbatim: row.name)
                            Text(verbatim: row.expensesText)
                        } icon: {
                            Image(systemName: row.symbol)
                        }
                        .labelStyle(.titleAndIcon)
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(!model.canChange)
                if let notice = model.notice { KasseSettingsMessage(notice) }
            } footer: {
                Text(KasseCategoriesViewModel.intro).formFootnote()
            }
            if model.canChange {
                Section(KasseCategoriesViewModel.newTitle) {
                    TextField(KasseCategoriesViewModel.nameLabel, text: $model.newName)
                        .onSubmit(model.addClicked)
                    if let error = model.newNameError { KasseSettingsMessage(text: error, isError: true) }
                    HStack {
                        Spacer()
                        Button(KasseCategoriesViewModel.addTitle, systemImage: "plus", action: model.addClicked)
                    }
                }
            }
            if !model.archived.isEmpty {
                Section(KasseCategoriesViewModel.archivedTitle) {
                    ForEach(model.archived) { row in
                        LabeledContent {
                            Button("Zurückholen") { model.reactivateClicked(row) }.disabled(!model.canChange)
                        } label: {
                            Label {
                                Text(verbatim: row.name)
                                Text(verbatim: row.expensesText)
                            } icon: {
                                Image(systemName: row.symbol)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .kasseRenameAlert(
            KasseCategoriesViewModel.renameTitle, isPresented: $model.isRenaming, text: $model.renameText,
            save: model.saveRename, cancel: model.cancelRenaming)
    }
}

/// Einstellungen › Wiederkehrende Ausgaben on the Mac: the rules, each paused or resumed, its template refreshed or
/// deleted by its buttons.
struct KasseRecurringView: View {
    @Bindable var model: KasseRecurringViewModel

    var body: some View {
        Form {
            Section {
                if model.rows.isEmpty {
                    Text(KasseRecurringViewModel.emptyTitle).foregroundStyle(.secondary)
                }
                ForEach(model.rows) { row in
                    LabeledContent {
                        if row.isActive {
                            Button(KasseRecurringViewModel.pauseTitle, systemImage: "pause") { model.pauseClicked(row) }
                        } else {
                            Button(KasseRecurringViewModel.resumeTitle, systemImage: "play") {
                                model.resumeClicked(row)
                            }
                        }
                        Button(KasseRecurringViewModel.refreshTitle, systemImage: "arrow.clockwise") {
                            model.refreshClicked(row)
                        }
                        Button(KasseRecurringViewModel.deleteTitle, systemImage: "trash") { model.deleteClicked(row) }
                    } label: {
                        Label {
                            Text(verbatim: "\(row.title) · \(row.amountText)")
                            Text(
                                verbatim: ([row.frequencyText] + [row.payerText].compactMap { $0 }).joined(
                                    separator: " · "))
                            Text(verbatim: row.nextText ?? KasseRecurringViewModel.pausedBadge)
                        } icon: {
                            Image(systemName: row.symbol)
                        }
                        .labelStyle(.titleAndIcon)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(row.accessibilityLabel)
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(!model.canChange)
                if let notice = model.notice { KasseSettingsMessage(notice) }
            } footer: {
                Text(KasseRecurringViewModel.intro).formFootnote()
            }
        }
        .formStyle(.grouped)
        .alert(
            model.deleteQuestion,
            isPresented: Binding(get: { model.pendingDeletion != nil }, set: { if !$0 { model.cancelDeletion() } })
        ) {
            Button(KasseRecurringViewModel.deleteTitle, role: .destructive, action: model.confirmDeletion)
            Button("Abbrechen", role: .cancel, action: model.cancelDeletion)
        } message: {
            Text(KasseRecurringViewModel.deleteDetail)
        }
    }
}

/// A settings page's flash: the web's sentence, red when the Kasse refused the change.
struct KasseSettingsMessage: View {
    let text: String
    let isError: Bool

    init(text: String, isError: Bool) {
        self.text = text
        self.isError = isError
    }

    init(_ notice: KasseSettingsNotice) {
        self.init(text: notice.text, isError: notice.isError)
    }

    var body: some View {
        Text(verbatim: text).formFootnote().foregroundStyle(isError ? ThemeColor.negative : .secondary)
    }
}

extension View {
    /// The new name of a person or a category, typed into an alert.
    func kasseRenameAlert(
        _ title: String, isPresented: Binding<Bool>, text: Binding<String>, save: @escaping () -> Void,
        cancel: @escaping () -> Void
    ) -> some View {
        alert(title, isPresented: isPresented) {
            TextField("Name", text: text)
            Button("Abbrechen", role: .cancel, action: cancel)
            Button("Speichern", action: save)
        }
    }
}

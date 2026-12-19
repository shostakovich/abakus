#if os(iOS)
    import AbakusCore
    import AbakusUI
    import SwiftUI

    /// Einstellungen › Gruppe on the iPhone and the iPad: the group's name.
    struct KasseGroupScreen: View {
        @Bindable var model: KasseGroupViewModel

        var body: some View {
            Form {
                Section {
                    TextField(KasseGroupViewModel.nameLabel, text: $model.nameText)
                        .submitLabel(.done)
                        .onSubmit(model.saveClicked)
                        .disabled(!model.canChange)
                    if let error = model.error { KasseSettingsMessage(text: error, isError: true) }
                } header: {
                    Text(KasseGroupViewModel.nameLabel)
                } footer: {
                    if let notice = model.notice { Text(notice) }
                }
                if model.canChange {
                    Section {
                        Button(KasseGroupViewModel.saveTitle, action: model.saveClicked)
                    }
                }
            }
            .readableListWidth()
            .navigationTitle(KasseGroupViewModel.title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollsUnderDock()
            .onAppear(perform: model.shown)
        }
    }

    /// Einstellungen › Teilnehmer on the iPhone and the iPad: the people, renamed and archived by swiping or their
    /// context menu, then the archived ones to bring back.
    struct KasseParticipantsScreen: View {
        @Bindable var model: KasseParticipantsViewModel

        var body: some View {
            Form {
                Section {
                    ForEach(model.active) { row in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(verbatim: row.name)
                                if row.isReader {
                                    Text(KasseParticipantsViewModel.readerBadge)
                                        .font(.caption).foregroundStyle(ThemeColor.secondaryText)
                                }
                            }
                            Text(
                                "\(row.expensesText) · Saldo \(Text(row.balanceText).foregroundStyle(row.balanceTone.listColor))"
                            )
                            .font(.subheadline).foregroundStyle(ThemeColor.secondaryText).monospacedDigit()
                        }
                        .swipeActions {
                            if model.canChange { actions(row) }
                        }
                        .contextMenu {
                            if model.canChange { actions(row) }
                        }
                    }
                    if let notice = model.notice { KasseSettingsMessage(notice) }
                } footer: {
                    Text(KasseParticipantsViewModel.intro)
                }
                if !model.archived.isEmpty {
                    Section(KasseParticipantsViewModel.archivedTitle) {
                        ForEach(model.archived) { row in
                            LabeledContent {
                                if model.canChange {
                                    Button("Zurückholen") { model.reactivateClicked(row) }.buttonStyle(.borderless)
                                }
                            } label: {
                                Text(verbatim: row.name)
                                Text(verbatim: row.expensesText)
                            }
                        }
                    }
                }
                Section {
                } footer: {
                    Text(KasseParticipantsViewModel.inviteHint)
                }
            }
            .readableListWidth()
            .navigationTitle(KasseParticipantsViewModel.title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollsUnderDock()
            .kasseRenameAlert(
                KasseParticipantsViewModel.renameTitle, isPresented: $model.isRenaming, text: $model.renameText,
                save: model.saveRename, cancel: model.cancelRenaming)
        }

        @ViewBuilder
        private func actions(_ row: KasseParticipantRow) -> some View {
            Button("Umbenennen", systemImage: "pencil") { model.renameClicked(row) }
            Button("Archivieren", systemImage: "archivebox") { model.archiveClicked(row) }
        }
    }

    /// Einstellungen › Kategorien on the iPhone and the iPad: the categories in their order, moved by a swipe from the
    /// leading edge, renamed and archived by one from the trailing edge or their context menu; the field that adds
    /// one, and the archived ones to bring back.
    struct KasseCategoriesScreen: View {
        @Bindable var model: KasseCategoriesViewModel

        var body: some View {
            Form {
                Section {
                    ForEach(model.active) { row in
                        label(row)
                            .swipeActions(edge: .leading) {
                                if model.canChange { moves(row) }
                            }
                            .swipeActions {
                                if model.canChange { changes(row) }
                            }
                            .contextMenu {
                                if model.canChange {
                                    moves(row)
                                    changes(row)
                                }
                            }
                    }
                    if let notice = model.notice { KasseSettingsMessage(notice) }
                } footer: {
                    Text(KasseCategoriesViewModel.intro)
                }
                if model.canChange {
                    Section(KasseCategoriesViewModel.newTitle) {
                        TextField(KasseCategoriesViewModel.nameLabel, text: $model.newName)
                            .submitLabel(.done)
                            .onSubmit(model.addClicked)
                        if let error = model.newNameError { KasseSettingsMessage(text: error, isError: true) }
                        Button(KasseCategoriesViewModel.addTitle, systemImage: "plus", action: model.addClicked)
                    }
                }
                if !model.archived.isEmpty {
                    Section(KasseCategoriesViewModel.archivedTitle) {
                        ForEach(model.archived) { row in
                            LabeledContent {
                                if model.canChange {
                                    Button("Zurückholen") { model.reactivateClicked(row) }.buttonStyle(.borderless)
                                }
                            } label: {
                                label(row)
                            }
                        }
                    }
                }
            }
            .readableListWidth()
            .navigationTitle(KasseCategoriesViewModel.title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollsUnderDock()
            .kasseRenameAlert(
                KasseCategoriesViewModel.renameTitle, isPresented: $model.isRenaming, text: $model.renameText,
                save: model.saveRename, cancel: model.cancelRenaming)
        }

        private func label(_ row: KasseCategoryRow) -> some View {
            Label {
                Text(verbatim: row.name)
                Text(verbatim: row.expensesText)
            } icon: {
                Image(systemName: row.symbol).foregroundStyle(ThemeColor.accent)
            }
        }

        @ViewBuilder
        private func moves(_ row: KasseCategoryRow) -> some View {
            if row.canMoveUp {
                Button("Nach oben", systemImage: "chevron.up") { model.moveClicked(row, .up) }
            }
            if row.canMoveDown {
                Button("Nach unten", systemImage: "chevron.down") { model.moveClicked(row, .down) }
            }
        }

        @ViewBuilder
        private func changes(_ row: KasseCategoryRow) -> some View {
            Button("Umbenennen", systemImage: "pencil") { model.renameClicked(row) }
            Button("Archivieren", systemImage: "archivebox") { model.archiveClicked(row) }
        }
    }

    /// Einstellungen › Wiederkehrende Ausgaben on the iPhone and the iPad: the rules, paused or resumed by a swipe from
    /// the leading edge, the template refreshed and deleted by one from the trailing edge, all in the context menu.
    struct KasseRecurringScreen: View {
        @Bindable var model: KasseRecurringViewModel

        var body: some View {
            Form {
                Section {
                    if model.rows.isEmpty {
                        Text(KasseRecurringViewModel.emptyTitle).foregroundStyle(ThemeColor.secondaryText)
                    }
                    ForEach(model.rows) { row in
                        label(row)
                            .swipeActions(edge: .leading) {
                                if model.canChange { activity(row) }
                            }
                            .swipeActions {
                                if model.canChange { changes(row) }
                            }
                            .contextMenu {
                                if model.canChange {
                                    activity(row)
                                    changes(row)
                                }
                            }
                    }
                    if let notice = model.notice { KasseSettingsMessage(notice) }
                } footer: {
                    Text(KasseRecurringViewModel.intro)
                }
            }
            .readableListWidth()
            .navigationTitle(KasseRecurringViewModel.title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollsUnderDock()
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

        private func label(_ row: KasseRecurringRow) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: row.symbol).foregroundStyle(ThemeColor.accent)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: row.title)
                        Spacer(minLength: 8)
                        Text(verbatim: row.amountText).monospacedDigit().fontWeight(.semibold)
                    }
                    Text(verbatim: ([row.frequencyText] + [row.payerText].compactMap { $0 }).joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(ThemeColor.secondaryText)
                    Text(verbatim: row.nextText ?? KasseRecurringViewModel.pausedBadge)
                        .font(.subheadline).foregroundStyle(ThemeColor.secondaryText)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.accessibilityLabel)
        }

        @ViewBuilder
        private func activity(_ row: KasseRecurringRow) -> some View {
            if row.isActive {
                Button(KasseRecurringViewModel.pauseTitle, systemImage: "pause") { model.pauseClicked(row) }
            } else {
                Button(KasseRecurringViewModel.resumeTitle, systemImage: "play") { model.resumeClicked(row) }
            }
        }

        @ViewBuilder
        private func changes(_ row: KasseRecurringRow) -> some View {
            Button(KasseRecurringViewModel.refreshTitle, systemImage: "arrow.clockwise") { model.refreshClicked(row) }
            Button(KasseRecurringViewModel.deleteTitle, systemImage: "trash", role: .destructive) {
                model.deleteClicked(row)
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
            Text(verbatim: text).font(.footnote)
                .foregroundStyle(isError ? ThemeColor.negative : ThemeColor.secondaryText)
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
#endif

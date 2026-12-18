#if os(iOS)
    import AbakusUI
    import SwiftUI

    /// The Kasse's Aktivität: who created, changed or deleted what, newest first under period headings; an entry
    /// opens its expense while it lives.
    struct KasseActivityScreen: View {
        let model: KasseActivityViewModel

        var body: some View {
            let sections = model.sections
            List {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.entries) { entry in
                            if model.opensExpense(entry) {
                                Button {
                                    model.entryClicked(entry)
                                } label: {
                                    KasseActivityEntryView(entry: entry).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            } else {
                                KasseActivityEntryView(entry: entry)
                            }
                        }
                    } header: {
                        Text(section.title)
                    }
                }
                if sections.isEmpty {
                    ContentUnavailableView(KasseActivityViewModel.emptyTitle, systemImage: KasseSymbol.activity)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .readableListWidth()
            .navigationTitle(KasseActivityViewModel.title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollsUnderDock()
        }
    }
#endif

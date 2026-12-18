import AbakusUI
import SwiftUI

/// The Kasse's Aktivität: who created, changed or deleted what, newest first under period headings; a double click
/// opens an entry's expense while it lives.
struct KasseActivityView: View {
    let model: KasseActivityViewModel
    @State private var selection: String?

    var body: some View {
        let sections = model.sections
        VStack(alignment: .leading, spacing: 0) {
            Text(KasseActivityViewModel.subtitle)
                .foregroundStyle(ThemeColor.secondaryText)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            Divider()
            if sections.isEmpty {
                ContentUnavailableView(KasseActivityViewModel.emptyTitle, systemImage: KasseSymbol.activity)
                    .frame(maxHeight: .infinity)
            } else {
                List(selection: $selection) {
                    ForEach(sections) { section in
                        Section(section.title) {
                            ForEach(section.entries) { KasseActivityEntryView(entry: $0).padding(.vertical, 2) }
                        }
                    }
                }
                .contextMenu(forSelectionType: String.self) { _ in
                } primaryAction: { ids in
                    let entry = sections.lazy.flatMap(\.entries).first { ids.contains($0.id) }
                    if let entry { model.entryClicked(entry) }
                }
            }
        }
        .navigationTitle(KasseActivityViewModel.title)
    }
}

#if os(iOS)
    import AbakusUI
    import SwiftUI

    /// With two areas, every tab root leads its navigation bar with the shown area's symbol, a menu of the areas, as
    /// the web's top bar does on phones.
    struct AreaSwitch: ViewModifier {
        let navigation: TouchNavigation

        func body(content: Content) -> some View {
            content.toolbar {
                if navigation.areas.count > 1 {
                    ToolbarItem(placement: .topBarLeading) { AreaMenu(navigation: navigation) }
                }
            }
        }
    }

    private struct AreaMenu: View {
        let navigation: TouchNavigation

        var body: some View {
            Menu {
                Picker(
                    AppArea.switchTitle,
                    selection: Binding(get: { navigation.area }, set: { navigation.switchArea(to: $0) })
                ) {
                    ForEach(navigation.areas, id: \.self) { area in
                        Label(area.title, systemImage: area.symbolName).tag(area)
                    }
                }
            } label: {
                Label(navigation.area.title, systemImage: navigation.area.symbolName)
            }
            .accessibilityLabel(AppArea.switchTitle)
            .accessibilityValue(navigation.area.title)
        }
    }
#endif

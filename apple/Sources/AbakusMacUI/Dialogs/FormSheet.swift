import AbakusCore
import AbakusUI
import SwiftUI

/// A sheet with a grouped form: Return answers the confirm button, Escape the Cancel button.
struct FormSheet<Content: View>: View {
    static var width: CGFloat { 500 }
    static var fieldWidth: CGFloat { 220 }
    static var minScrollingHeight: CGFloat { 240 }
    static var idealScrollingHeight: CGFloat { 560 }

    let title: String
    var message: Text?
    var note: String?
    var destructive: FormSheetAction?
    let confirmTitle: String
    var canConfirm = true
    /// A form that can outgrow the window scrolls between title and buttons.
    var scrolls = false
    let onConfirm: () -> Void
    let onCancel: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                if let message {
                    message.foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            Form { content }
                .formStyle(.grouped)
                .scrollDisabled(!scrolls)
                .frame(
                    minHeight: scrolls ? Self.minScrollingHeight : nil,
                    idealHeight: scrolls ? Self.idealScrollingHeight : nil)
            if let note {
                Text(note).formFootnote()
                    .padding(.horizontal, 30)
                    .padding(.top, -8)
                    .padding(.bottom, 12)
            }
            HStack(spacing: 12) {
                if let destructive {
                    Button(destructive.title, role: .destructive, action: destructive.action)
                        .buttonStyle(.borderless)
                        .foregroundStyle(ThemeColor.negative)
                }
                Spacer(minLength: 0)
                Button("Abbrechen", action: onCancel).keyboardShortcut(.cancelAction)
                Button(confirmTitle, action: onConfirm).keyboardShortcut(.defaultAction).disabled(!canConfirm)
            }
            .buttonBorderShape(.capsule)
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: Self.width)
        .interactiveDismissDisabled()
    }
}

struct FormSheetAction {
    let title: String
    let action: () -> Void
}

/// A labelled row whose control and footnotes share one width across the form.
struct FormSheetRow<Control: View, Footnote: View>: View {
    let label: String
    @ViewBuilder let control: Control
    @ViewBuilder let footnote: Footnote

    var body: some View {
        LabeledContent {
            VStack(alignment: .leading, spacing: 6) {
                control
                footnote
            }
            .frame(width: FormSheet<EmptyView>.fieldWidth, alignment: .leading)
        } label: {
            Text(label)
        }
    }
}

extension FormSheetRow where Footnote == EmptyView {
    init(_ label: String, @ViewBuilder control: () -> Control) {
        self.init(label: label, control: control, footnote: { EmptyView() })
    }
}

extension FormSheetRow {
    init(_ label: String, @ViewBuilder control: () -> Control, @ViewBuilder footnote: () -> Footnote) {
        self.init(label: label, control: control, footnote: footnote)
    }
}

extension Text {
    func formFootnote() -> some View {
        font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The calendar button beside a date: a graphical date picker in a popover.
struct CalendarPopoverButton: View {
    @Binding var date: DateWithoutTime
    let locale: FormatLocale
    @State private var isOpen = false

    var body: some View {
        let calendar = locale.calendar
        Button {
            isOpen.toggle()
        } label: {
            Image(systemName: "calendar").accessibilityLabel("Datum wählen")
        }
        .buttonStyle(.borderless)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            DatePicker(
                "",
                selection: Binding(get: { date.date(in: calendar) }, set: { date = DateWithoutTime($0, in: calendar) }),
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .labelsHidden()
            .environment(\.locale, calendar.locale ?? .current)
            .environment(\.calendar, calendar)
            .padding(12)
        }
    }
}

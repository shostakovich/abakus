import AbakusCore
import SwiftUI

extension KasseTone {
    /// A balance by its sign: green when the reader gets money, red when they owe it.
    public var color: Color {
        switch self {
        case .positive: ThemeColor.positive
        case .negative: ThemeColor.negative
        case .zero: ThemeColor.text
        }
    }

    /// In a list only what needs attention: red below zero, zero muted, the rest plain.
    public var listColor: Color {
        switch self {
        case .positive: ThemeColor.text
        case .negative: ThemeColor.negative
        case .zero: ThemeColor.secondaryText
        }
    }
}

/// "Dein Saldo" with the reader's balance and the web's sentence.
public struct KasseBalanceView: View {
    let balance: KasseBalanceSummary

    public init(balance: KasseBalanceSummary) {
        self.balance = balance
    }

    public var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(KasseExpensesViewModel.balanceTitle)
                    .font(.subheadline)
                    .foregroundStyle(ThemeColor.secondaryText)
                Text(balance.amountText)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(balance.tone.color)
                Text(balance.text)
                    .font(.subheadline)
                    .foregroundStyle(ThemeColor.secondaryText)
            }
            Spacer(minLength: 8)
            Image(systemName: KasseSymbol.balance)
                .font(.title)
                .foregroundStyle(ThemeColor.accent)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(KasseExpensesViewModel.balanceTitle): \(balance.amountText). \(balance.text)")
    }
}

/// The filters by category and person, each a picker with "Alle …" first.
public struct KasseFilterPickers: View {
    @Bindable var model: KasseExpensesViewModel

    public init(model: KasseExpensesViewModel) {
        self.model = model
    }

    public var body: some View {
        Picker(KasseExpensesViewModel.categoryLabel, selection: $model.categoryId) {
            Text(KasseExpensesViewModel.allCategories).tag(String?.none)
            ForEach(model.categoryChoices) { Text($0.name).tag(Optional($0.id)) }
        }
        Picker(KasseExpensesViewModel.personLabel, selection: $model.personId) {
            Text(KasseExpensesViewModel.allPeople).tag(String?.none)
            ForEach(model.personChoices) { Text($0.name).tag(Optional($0.id)) }
        }
    }
}

/// "Dein Saldo: +15,00 €" with the amount in its list colour, or "Du bist nicht beteiligt".
public struct KasseRowBalance: View {
    let row: KasseExpenseRow

    public init(row: KasseExpenseRow) {
        self.row = row
    }

    public var body: some View {
        if let amount = row.balanceAmountText, let tone = row.balanceTone {
            Text(
                "\(KasseExpensesViewModel.balanceTitle): \(Text(amount).monospacedDigit().foregroundStyle(tone.listColor))"
            )
        } else {
            Text(KasseExpensesViewModel.notInvolved)
        }
    }
}

/// The title with the mark of a recurring expense.
public struct KasseRowTitle: View {
    let row: KasseExpenseRow

    public init(row: KasseExpenseRow) {
        self.row = row
    }

    public var body: some View {
        HStack(spacing: 4) {
            Text(row.title).lineLimit(1)
            if row.isRecurring {
                Image(systemName: "repeat")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ThemeColor.secondaryText)
                    .help(KasseExpensesViewModel.recurring)
            }
        }
    }
}

/// An entry of the activity log: who did what, each change as old → new with the old value struck through, and when.
public struct KasseActivityEntryView: View {
    let entry: KasseActivityEntry

    public init(entry: KasseActivityEntry) {
        self.entry = entry
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: entry.text).fixedSize(horizontal: false, vertical: true)
            ForEach(entry.changes, id: \.self) { change in
                Text(
                    "\(change.field): \(Text(change.old).strikethrough()) → \(Text(change.new).foregroundStyle(ThemeColor.text))"
                )
                .font(.callout)
                .foregroundStyle(ThemeColor.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            }
            Text(verbatim: entry.timeText)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(ThemeColor.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.accessibilityLabel)
    }
}

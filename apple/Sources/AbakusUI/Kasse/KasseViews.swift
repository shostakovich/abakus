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

/// A balance as a bar to either side of a line at zero: right and green for more paid, left and red for less.
public struct KasseBalanceBar: View {
    let row: KasseBalanceRow

    public init(row: KasseBalanceRow) {
        self.row = row
    }

    public var body: some View {
        GeometryReader { proxy in
            let half = proxy.size.width / 2
            let length = half * CGFloat(row.width) / 100
            ZStack(alignment: .leading) {
                if row.width > 0 {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(row.tone.color.opacity(0.25))
                        .strokeBorder(row.tone.color, lineWidth: 1)
                        .frame(width: length)
                        .offset(x: row.tone == .positive ? half : half - length)
                }
                Rectangle()
                    .fill(ThemeColor.secondaryText.opacity(0.5))
                    .frame(width: 1)
                    .padding(.vertical, -2)
                    .offset(x: half - 0.5)
            }
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}

/// The colours of the balance bars: "mehr bezahlt" and "weniger bezahlt".
public struct KasseBalanceLegend: View {
    public init() {}

    public var body: some View {
        HStack(spacing: 16) {
            item(KasseBalancesViewModel.paidMore, ThemeColor.positive)
            item(KasseBalancesViewModel.paidLess, ThemeColor.negative)
        }
        .font(.caption)
        .foregroundStyle(ThemeColor.secondaryText)
        .accessibilityHidden(true)
    }

    private func item(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color.opacity(0.25))
                .strokeBorder(color, lineWidth: 1)
                .frame(width: 12, height: 12)
            Text(title)
        }
    }
}

/// A person's name, bold for the reader.
public struct KasseBalanceName: View {
    let row: KasseBalanceRow

    public init(row: KasseBalanceRow) {
        self.row = row
    }

    public var body: some View {
        Text(row.name).fontWeight(row.isReader ? .semibold : .regular).lineLimit(1)
    }
}

/// A balance in its colour.
public struct KasseBalanceAmount: View {
    let row: KasseBalanceRow

    public init(row: KasseBalanceRow) {
        self.row = row
    }

    public var body: some View {
        Text(row.amountText).monospacedDigit().foregroundStyle(row.tone.color).lineLimit(1)
    }
}

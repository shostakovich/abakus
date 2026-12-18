import Foundation

/// How an expense is split; the weight of a part means, by mode: `equal` none (stored as 1), `shares` a count of
/// shares, `percent` basis points summing to 10000, `amount` minor units of the original currency summing to the
/// original amount.
public enum KasseSplitMode: String, CaseIterable, Hashable, Sendable {
    case equal, shares, percent, amount

    public var label: String {
        switch self {
        case .equal: "Gleichmäßig"
        case .shares: "Nach Anteilen"
        case .percent: "Nach Prozent"
        case .amount: "Nach Beträgen"
        }
    }
}

/// A person and their weight, as a split takes them.
public struct KasseSplitPart: Hashable, Sendable {
    public var participantId: String
    public var weight: Int

    public init(participantId: String, weight: Int = 1) {
        self.participantId = participantId
        self.weight = weight
    }
}

/// `Abakus.Kasse.Split`: euro cents go by the largest remainder, and ties take turns by a number from the expense's
/// id (ADR 0034), so every writer splits alike.
public enum KasseSplit {
    public static let maxCents = 1_000_000_000_000
    private static let maxShares = 1_000_000

    public struct Failure: Error, Hashable, Sendable {
        public let message: String
    }

    /// The last 32 bits of the expense's id as an unsigned number.
    public static func rotation(of expenseId: String) -> Int {
        Int(expenseId.suffix(8), radix: 16) ?? 0
    }

    /// The shares of `totalCents` among `parts`, sorted by participant id, each with its weight; an `amount` split's
    /// weights add up to `original` minor units of `currency`.
    public static func split(
        _ mode: KasseSplitMode, totalCents: Int, parts: [KasseSplitPart], rotation: Int = 0, original: Int? = nil,
        currency: String = "EUR"
    ) -> Result<[KasseShare], Failure> {
        let parts = parts.sorted { $0.participantId < $1.participantId }
        if let failure = checkTotal(totalCents) ?? checkParts(mode, parts)
            ?? checkWeights(mode, parts, original: original ?? totalCents, currency: currency)
        {
            return .failure(Failure(message: failure))
        }
        let weighted = mode == .equal ? parts.map { KasseSplitPart(participantId: $0.participantId) } : parts
        let cents = allocate(totalCents, weights: weighted.map(\.weight), rotation: rotation)
        return .success(
            zip(weighted, cents).map {
                KasseShare(participantId: $0.participantId, amount: SyncFormat.amount(cents: $1), weight: $0.weight)
            })
    }

    /// An equal split of `amount` euros as a form previews it, by participant id; none while it cannot split.
    public static func equalShares(of amount: Decimal, among participantIds: [String], expenseId: String)
        -> [String: Decimal]
    {
        let result = split(
            .equal, totalCents: SyncFormat.cents(amount),
            parts: participantIds.map { KasseSplitPart(participantId: $0) },
            rotation: rotation(of: expenseId))
        guard case .success(let shares) = result else { return [:] }
        return Dictionary(uniqueKeysWithValues: shares.map { ($0.participantId, $0.amount) })
    }

    /// Distributes `total` in proportion to `weights`: leftover cents go by remainder, then position; within tied
    /// remainders the order is rotated by `rotation`.
    public static func allocate(_ total: Int, weights: [Int], rotation: Int) -> [Int] {
        let sum = weights.reduce(0, +)
        guard sum > 0 else { return weights.map { _ in 0 } }
        let divided = weights.map { weight in
            let product = total.multipliedFullWidth(by: weight)
            return sum.dividingFullWidth((product.high, product.low))
        }
        let leftover = total - divided.map(\.quotient).reduce(0, +)
        let ranked = divided.enumerated().map { (index: $0.offset, remainder: $0.element.remainder) }
            .sorted { ($1.remainder, $0.index) < ($0.remainder, $1.index) }
        var rotated: [Int] = []
        var start = 0
        while start < ranked.count {
            var end = start
            while end < ranked.count && ranked[end].remainder == ranked[start].remainder { end += 1 }
            let tied = ranked[start..<end].map(\.index)
            let turn = ((rotation % tied.count) + tied.count) % tied.count
            rotated += tied[turn...] + tied[..<turn]
            start = end
        }
        let lucky = Set(rotated.prefix(leftover))
        return divided.enumerated().map { $0.element.quotient + (lucky.contains($0.offset) ? 1 : 0) }
    }

    private static func checkTotal(_ total: Int) -> String? {
        if total <= 0 { return "Der Betrag muss größer als 0 sein." }
        if total > maxCents { return "Der Betrag ist zu groß." }
        return nil
    }

    private static func checkParts(_ mode: KasseSplitMode, _ parts: [KasseSplitPart]) -> String? {
        if parts.isEmpty { return "Mindestens eine Person muss an der Ausgabe beteiligt sein." }
        for (index, part) in parts.enumerated() {
            if part.participantId.isEmpty { return "Ungültige Person in der Aufteilung." }
            if index > 0 && parts[index - 1].participantId == part.participantId {
                return "Eine Person ist in der Aufteilung doppelt aufgeführt."
            }
            if mode != .equal && part.weight < 0 { return "Anteile dürfen nicht negativ sein." }
        }
        return nil
    }

    private static func checkWeights(_ mode: KasseSplitMode, _ parts: [KasseSplitPart], original: Int, currency: String)
        -> String?
    {
        let weights = parts.map(\.weight)
        let (sum, overflow) = weights.reduce((0, false)) { total, weight in
            let added = total.0.addingReportingOverflow(weight)
            return (added.partialValue, total.1 || added.overflow)
        }
        let formatter = BudgetFormatter()
        switch mode {
        case .equal:
            return nil
        case .shares:
            if weights.contains(where: { $0 > maxShares }) { return "Anteile dürfen höchstens \(maxShares) sein." }
            return sum <= 0 ? "Die Summe der Anteile muss größer als 0 sein." : nil
        case .percent:
            if weights.contains(where: { $0 > 10_000 }) { return "Die Prozente müssen zusammen 100 % ergeben." }
            let percent = formatter.currencySimple(SyncFormat.amount(cents: sum))
            return sum != 10_000 ? "Die Prozente müssen zusammen 100 % ergeben (aktuell \(percent) %)." : nil
        case .amount:
            if overflow { return "Der Betrag ist zu groß." }
            guard sum != original else { return nil }
            func money(_ minor: Int) -> String {
                KasseCurrency.isEuro(currency)
                    ? formatter.currency(SyncFormat.amount(cents: minor))
                    : formatter.money(minorUnits: minor, currency: currency)
            }
            return "Die Beträge müssen zusammen \(money(original)) ergeben (aktuell \(money(sum)))."
        }
    }
}

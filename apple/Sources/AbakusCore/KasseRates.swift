import Foundation

/// A rate entered by hand: 1 € = `rate` units of `currency` from `date` on, its id named after both.
public struct KasseManualRate: Hashable, Identifiable, Sendable {
    public let id: String
    public let currency: String
    public let date: DateWithoutTime
    /// Decimal text, as it travels.
    public var rate: String

    public init(currency: String, date: DateWithoutTime, rate: String) {
        self.init(
            id: EntityID.kasseManualRate(currency: currency, date: date), currency: currency, date: date, rate: rate)
    }

    init(id: String, currency: String, date: DateWithoutTime, rate: String) {
        self.id = id
        self.currency = KasseCurrency.normalized(currency)
        self.date = date
        self.rate = rate
    }

    public var value: Double { Double(rate) ?? 0 }

    init?(id: String, row: SyncRow) {
        guard let currency = row.text("currency"), let date = row.date("date"), let rate = row.text("rate") else {
            return nil
        }
        self.init(id: id, currency: currency, date: date, rate: rate)
    }

    var row: SyncRow {
        ["currency": .text(currency), "date": .date(date), "rate": .text(rate), "deleted_at": .null]
    }
}

/// The ECB reference rates a device holds, which travel beside the messages: 1 € = rate × currency on a day.
public struct KasseECBRates: Hashable, Sendable {
    public struct Day: Hashable, Sendable {
        public var date: DateWithoutTime
        /// Decimal text, as it travels.
        public var rate: String
    }

    /// Oldest first.
    public private(set) var byCurrency: [String: [Day]]

    public init(_ rates: [String: [String: String]] = [:]) {
        byCurrency = [:]
        merge(rates)
    }

    /// Rates as they travel: by currency the rate of each ISO day; a day held already takes the newer rate.
    public mutating func merge(_ rates: [String: [String: String]]) {
        for (currency, days) in rates {
            var merged = Dictionary((byCurrency[currency] ?? []).map { ($0.date, $0.rate) }) { $1 }
            for (day, rate) in days {
                guard let date = DateWithoutTime(string: day), Double(rate) != nil else { continue }
                merged[date] = rate
            }
            byCurrency[currency] = merged.map { Day(date: $0.key, rate: $0.value) }.sorted { $0.date < $1.date }
        }
    }

    public var isEmpty: Bool { byCurrency.values.allSatisfy(\.isEmpty) }

    public var count: Int { byCurrency.values.reduce(0) { $0 + $1.count } }

    public var lastDate: DateWithoutTime? { byCurrency.values.compactMap(\.last?.date).max() }

    public var firstDate: DateWithoutTime? { byCurrency.values.compactMap(\.first?.date).min() }

    /// The rates of the newest day, by currency.
    public var latest: [(currency: String, day: Day)] {
        guard let lastDate else { return [] }
        return byCurrency.compactMap { currency, days in
            days.last.flatMap { $0.date == lastDate ? (currency, $0) : nil }
        }.sorted { $0.currency < $1.currency }
    }

    /// The newest rate of `currency` on or before `date`, but not before `notBefore`.
    func newest(_ currency: String, on date: DateWithoutTime, notBefore: DateWithoutTime) -> Day? {
        byCurrency[currency]?.last { $0.date <= date && $0.date >= notBefore }
    }
}

/// A rate found for a currency on a day, as `Abakus.Kasse.Rates.rate/4` gives it.
public struct KasseRate: Hashable, Sendable {
    public enum Source: String, Hashable, Sendable {
        case ecb, manual, fixed
    }

    public var currency: String
    public var date: DateWithoutTime
    public var source: Source
    public var rate: Double
}

extension Kasse {
    private static let lookbackDays = 10

    /// `Abakus.Kasse.Rates.rate/4`: a day after `today` counts as today; the newest manual rate valid then, however
    /// old, or else the ECB rate of that day or of up to ten days before. Euros are 1.
    public func rate(of currency: String, on date: DateWithoutTime, today: DateWithoutTime, ecb: KasseECBRates)
        -> KasseRate?
    {
        let code = KasseCurrency.normalized(currency)
        if code == "EUR" { return KasseRate(currency: code, date: date, source: .fixed, rate: 1) }
        guard KasseCurrency.isValid(code) else { return nil }
        let day = min(date, today)
        if let manual = manualRates.filter({ $0.currency == code && $0.date <= day }).max(by: { $0.date < $1.date }) {
            return KasseRate(currency: code, date: manual.date, source: .manual, rate: manual.value)
        }
        return ecb.newest(code, on: day, notBefore: day.addingDays(-Self.lookbackDays)).map {
            KasseRate(currency: code, date: $0.date, source: .ecb, rate: Double($0.rate) ?? 0)
        }
    }
}

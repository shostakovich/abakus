import Foundation

/// What a manual rate's form shows at its fields when the Kasse refuses it.
public enum KasseManualRateField: Hashable, Sendable {
    case currency, date, rate, rateList
}

public struct KasseManualRateError: Error, Hashable, Sendable, LocalizedError {
    public var messages: [KasseManualRateField: String]

    public init(messages: [KasseManualRateField: String]) {
        self.messages = messages
    }

    public var errorDescription: String? {
        [.rateList, .currency, .date, .rate].compactMap { messages[$0] }.first
    }
}

extension Kasse {
    private static let maxRate = 1.0e9
    static let rateNotFound = "Diesen manuellen Kurs gibt es nicht (mehr)."

    /// `Abakus.Kasse.Rates.put_manual_rate/2`: a rate for a currency from a day on, replacing one of the same day,
    /// with its activity entry.
    public mutating func putManualRate(
        currency: String, date: DateWithoutTime, rate: Double?, stamp: KasseEntryStamp
    ) throws(KasseManualRateError) {
        let code = KasseCurrency.normalized(currency)
        var messages: [KasseManualRateField: String] = [:]
        if code == "EUR" {
            messages[.currency] = "Für Euro braucht es keinen Kurs."
        } else if !KasseCurrency.isValid(code) {
            messages[.currency] = "Bitte einen dreistelligen Währungscode angeben (z. B. USD)."
        }
        if !(rate.map { $0 > 0 && $0 <= Self.maxRate } ?? false) {
            messages[.rate] = "Der Kurs muss größer als 0 sein."
        }
        guard messages.isEmpty, let rate else { throw KasseManualRateError(messages: messages) }
        let saved = KasseManualRate(currency: code, date: date, rate: KasseMoney.decimalText(rate))
        manualRates.removeAll { $0.id == saved.id }
        manualRates.append(saved)
        manualRates.sort(by: Self.byCurrencyNewestFirst)
        logSettings(
            stamp,
            "Manueller Kurs für \(code) ab \(BudgetFormatter().dateLong(date)) gespeichert: "
                + "1 € = \(KasseMoney.rateText(rate)) \(code)")
    }

    /// `Abakus.Kasse.Rates.delete_manual_rate/3`: the manual rate of a currency from a day on becomes a tombstone,
    /// with its activity entry; the ECB rates stay.
    public mutating func deleteManualRate(currency: String, date: DateWithoutTime, stamp: KasseEntryStamp)
        throws(KasseManualRateError)
    {
        let code = KasseCurrency.normalized(currency)
        guard manualRates.contains(where: { $0.currency == code && $0.date == date }) else {
            throw KasseManualRateError(messages: [.rateList: Self.rateNotFound])
        }
        manualRates.removeAll { $0.currency == code && $0.date == date }
        logSettings(stamp, "Manueller Kurs für \(code) ab \(BudgetFormatter().dateLong(date)) gelöscht")
    }

    /// `Abakus.Kasse.Activities.log_settings/2`.
    private mutating func logSettings(_ stamp: KasseEntryStamp, _ text: String) {
        activities.append(
            KasseActivity(
                id: stamp.activityId, actorId: stamp.actorId, action: "settings_updated", expenseId: nil,
                details: KasseActivityDetails(text: text).json, insertedAt: stamp.at))
        activities.sort { $0.id > $1.id }
    }
}

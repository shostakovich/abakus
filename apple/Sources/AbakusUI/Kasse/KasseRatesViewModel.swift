import AbakusCore
import Foundation
import Observation

/// A manual rate as Wechselkurse lists it: "USD", "01.11.2026", "1,085 USD".
public struct KasseManualRateRow: Identifiable, Hashable, Sendable {
    public var id: String
    public var currency: String
    public var date: DateWithoutTime
    public var dateText: String
    public var rateText: String

    /// "Kurs für USD ab 01.11.2026 löschen"
    public var deleteLabel: String { "Kurs für \(currency) ab \(dateText) löschen" }
}

/// An ECB rate of the newest day the device holds.
public struct KasseECBRateRow: Identifiable, Hashable, Sendable {
    public var id: String { currency }
    public var currency: String
    public var dateText: String
    public var rateText: String
}

/// The rate of one of the newest expenses in another currency.
public struct KasseUsedRateRow: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var dateText: String
    public var rateText: String
    /// "EZB" or "manuell".
    public var sourceText: String
}

/// Einstellungen › Wechselkurse as on the web: the manual rates, added and deleted offline too, the ECB rates the
/// device holds with those of their newest day, and the rates the newest foreign expenses used. Fetching the ECB rates
/// now stays on the web.
@MainActor
@Observable
public final class KasseRatesViewModel {
    nonisolated public static let title = "Wechselkurse"
    nonisolated public static let intro =
        "Kurse gelten wie bei der EZB als Einheiten der Fremdwährung pro 1 €. Für ein Ausgabedatum gilt der jüngste "
        + "manuelle Kurs mit „gültig ab“ am oder vor diesem Datum – er hat Vorrang vor dem EZB-Kurs, bis ein neuerer "
        + "manueller Kurs eingetragen oder er gelöscht wird. Ohne manuellen Kurs gilt der EZB-Referenzkurs vom "
        + "Ausgabedatum bzw. vom letzten Bankarbeitstag davor."
    nonisolated public static let manualTitle = "Manuelle Kurse"
    nonisolated public static let manualHint =
        "Zum Beispiel für den echten Kartenkurs oder für Währungen, die die EZB nicht führt."
    nonisolated public static let noManualRates = "Noch keine manuellen Kurse."
    nonisolated public static let currencyLabel = "Währung"
    nonisolated public static let dateLabel = "Gültig ab"
    nonisolated public static let rateLabel = "Kurs (1 € = …)"
    nonisolated public static let rateHint = "Für 1 € gibt es 1,08 US-Dollar → 1,08."
    nonisolated public static let saveTitle = "Kurs speichern"
    nonisolated public static let ecbTitle = "EZB-Referenzkurse"
    nonisolated public static let usedTitle = "Zuletzt verwendet"
    nonisolated public static let usedHint = "Kurse der jüngsten Ausgaben in Fremdwährung."
    nonisolated public static let deleteDetail = "Ausgaben, die ihn schon nutzen, behalten ihren Kurs."
    private static let usedCount = 10

    @ObservationIgnored private let store: BudgetStore
    private let formatter = BudgetFormatter()
    public var currencyText = "" { didSet { errors[.currency] = nil } }
    public var date: DateWithoutTime
    @ObservationIgnored private var defaultDate: DateWithoutTime
    public var rateText = "" { didSet { errors[.rate] = nil } }
    public private(set) var errors: [KasseManualRateField: String] = [:]
    /// What the last save or deletion did: "Kurs für USD gespeichert."
    public private(set) var notice: String?
    /// The rate whose deletion waits for its confirmation.
    public private(set) var pendingDeletion: KasseManualRateRow?

    public init(store: BudgetStore) {
        self.store = store
        date = store.today()
        defaultDate = store.today()
    }

    /// A date left as it was offered moves on to today.
    public func shown() {
        if date == defaultDate { date = store.today() }
        defaultDate = store.today()
    }

    /// Only a participant changes the Kasse, as the activity log names them.
    public var canChange: Bool { store.identity?.participantId != nil }

    public var manualRates: [KasseManualRateRow] {
        store.kasse.manualRates.map { rate in
            KasseManualRateRow(
                id: rate.id, currency: rate.currency, date: rate.date, dateText: formatter.dateLong(rate.date),
                rateText: "\(KasseMoney.rateText(rate.value)) \(rate.currency)")
        }
    }

    /// The codes the currency field offers: those of an ECB or a manual rate.
    public var currencies: [String] {
        Set(store.ecbRates.byCurrency.keys).union(store.kasse.manualRates.map(\.currency)).sorted()
    }

    /// "Auf diesem Gerät: 7.512 Kurse für 30 Währungen vom 02.01.2026 bis 18.12.2026."
    public var ecbSummary: String {
        let rates = store.ecbRates
        guard let first = rates.firstDate, let last = rates.lastDate else {
            return "Noch keine EZB-Kurse auf diesem Gerät. Sie kommen mit der nächsten Synchronisierung."
        }
        let count = rates.count.formatted(.number.locale(Locale(identifier: "de_DE")))
        return "Auf diesem Gerät: \(count) Kurse für \(rates.byCurrency.count) Währungen vom "
            + "\(formatter.dateLong(first)) bis \(formatter.dateLong(last)). Neue Kurse kommen mit der "
            + "Synchronisierung; jetzt abrufen lassen sie sich im Web."
    }

    public var latestECBRates: [KasseECBRateRow] {
        store.ecbRates.latest.map { currency, day in
            KasseECBRateRow(
                currency: currency, dateText: formatter.dateLong(day.date),
                rateText: "\(KasseMoney.rateText(Double(day.rate) ?? 0)) \(currency)")
        }
    }

    public var usedRates: [KasseUsedRateRow] {
        store.kasse.expenses.filter(\.isForeign).prefix(Self.usedCount).map { expense in
            KasseUsedRateRow(
                id: expense.id, title: expense.title, dateText: formatter.dateLong(expense.date),
                rateText:
                    "\(KasseMoney.rateText(expense.fxRate.flatMap(Double.init) ?? 0)) \(expense.originalCurrency)",
                sourceText: Self.sourceText(expense.fxSource))
        }
    }

    private static func sourceText(_ source: String?) -> String {
        switch source {
        case "ecb": "EZB"
        case "manual": "manuell"
        default: "fest"
        }
    }

    /// Errors of what did not read stand before what the Kasse refuses.
    public func saveClicked() {
        let code = KasseCurrency.normalized(currencyText)
        let typed = rateText.trimmingCharacters(in: .whitespaces).isEmpty ? nil : KasseMoney.parseRate(rateText)
        do {
            try store.perform(.putManualRate(currency: code, date: date, rate: try? typed?.get()))
            notice = "Kurs für \(code) gespeichert."
            currencyText = ""
            rateText = ""
            date = store.today()
            defaultDate = date
            errors = [:]
        } catch let error as KasseManualRateError {
            errors = error.messages
            if case .failure(let failure) = typed { errors[.rate] = failure.message }
        } catch {
            errors = [.rateList: error.localizedDescription]
        }
    }

    public func deleteClicked(_ row: KasseManualRateRow) {
        pendingDeletion = row
    }

    /// "Manuellen Kurs für USD ab 01.11.2026 löschen?"
    public var deleteQuestion: String {
        pendingDeletion.map { "Manuellen Kurs für \($0.currency) ab \($0.dateText) löschen?" } ?? ""
    }

    public func confirmDeletion() {
        guard let row = pendingDeletion else { return }
        pendingDeletion = nil
        do {
            try store.perform(.deleteManualRate(currency: row.currency, date: row.date))
            notice = "Manueller Kurs für \(row.currency) gelöscht."
        } catch {
            notice = error.localizedDescription
        }
    }

    public func cancelDeletion() {
        pendingDeletion = nil
    }
}

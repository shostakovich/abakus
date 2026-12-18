import AbakusCore
import CoreTransferable
import Foundation
import Observation
import UniformTypeIdentifiers

/// Einstellungen › Export as on the web: the expenses of everything or a period as CSV or JSON, made on the device, so
/// offline too, and handed to the system's share or save dialog.
@MainActor
@Observable
public final class KasseExportViewModel {
    nonisolated public static let title = "Export"
    nonisolated public static let symbol = "square.and.arrow.up"
    nonisolated public static let intro = "Ausgaben exportieren – alles oder nur einen Zeitraum."
    nonisolated public static let limitsFromLabel = "Ab einem Datum"
    nonisolated public static let fromLabel = "Von"
    nonisolated public static let limitsToLabel = "Bis zu einem Datum"
    nonisolated public static let toLabel = "Bis"
    nonisolated public static let periodHint = "Ohne Zeitraum alle Ausgaben."
    nonisolated public static let expensesTitle = "Alle Ausgaben"
    nonisolated public static let expensesHint =
        "Mit Kategorie, Fremdwährung und den Anteilen aller Personen. Gelöschte Ausgaben fehlen."

    @ObservationIgnored private let store: BudgetStore
    public var limitsFrom = false
    public var from: DateWithoutTime
    public var limitsTo = false
    public var to: DateWithoutTime
    @ObservationIgnored private var defaultDate: DateWithoutTime
    /// Why saving the file failed, on the Mac.
    public private(set) var saveError: String?

    public init(store: BudgetStore) {
        self.store = store
        from = store.today()
        to = store.today()
        defaultDate = store.today()
    }

    /// Dates left as they were offered move on to today.
    public func shown() {
        let today = store.today()
        if from == defaultDate { from = today }
        if to == defaultDate { to = today }
        defaultDate = today
    }

    public var period: KasseExportPeriod {
        KasseExportPeriod(from: limitsFrom ? from : nil, to: limitsTo ? to : nil)
    }

    /// "„Bis“ liegt vor „Von“." while the period is none.
    public var periodError: String? {
        period.isValid ? nil : KasseExportPeriod.endBeforeStart
    }

    public var canExport: Bool { period.isValid }

    /// The file of the expenses as the device holds them now, made when it is shared or saved.
    public func item(_ format: KasseExportFormat) -> KasseExportItem {
        let kasse = store.kasse
        let period = period
        let today = store.today()
        return KasseExportItem(format: format, filename: period.filename(format, today: today)) { now in
            kasse.export(format, period: period, now: now, today: today)
        }
    }

    public func saved(_ result: Result<URL, any Error>) {
        if case .failure(let error) = result {
            saveError = error.localizedDescription
        } else {
            saveError = nil
        }
    }
}

/// An export the share sheet or the save panel writes as a file of its name; `exported_at` is the moment it does.
public struct KasseExportItem: Transferable, Sendable {
    public let format: KasseExportFormat
    public let filename: String
    private let make: @Sendable (Date) -> KasseExportFile

    init(format: KasseExportFormat, filename: String, make: @escaping @Sendable (Date) -> KasseExportFile) {
        self.format = format
        self.filename = filename
        self.make = make
    }

    public func file(at now: Date) -> KasseExportFile { make(now) }

    public var contentType: UTType {
        switch format {
        case .csv: .commaSeparatedText
        case .json: .json
        }
    }

    public static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { try $0.written() }
            .exportingCondition { $0.format == .csv }
        FileRepresentation(exportedContentType: .json) { try $0.written() }
            .exportingCondition { $0.format == .json }
    }

    /// In a folder of its own, so that two exports of one name do not meet.
    private func written() throws -> SentTransferredFile {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(filename)
        try file(at: Date()).data.write(to: url)
        return SentTransferredFile(url)
    }
}

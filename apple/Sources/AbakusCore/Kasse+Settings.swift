import Foundation

/// Why the Kasse refuses a change of its settings or its recurring expenses, in the server's words.
public struct KasseSettingsError: Error, Hashable, Sendable, LocalizedError {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

public enum KasseCategoryMove: Hashable, Sendable {
    case up, down
}

/// The group's name, its participants and its categories, as `Abakus.Kasse.Settings`, `Participants` and
/// `Categories` change them, each change with the server's activity entry.
extension Kasse {
    static let maxName = 60
    static let participantNotFound = "Person nicht gefunden."
    static let categoryNotFound = "Kategorie nicht gefunden."
    private static let other = "sonstiges"

    /// Renames the group; logged only when the name changes.
    public mutating func renameGroup(_ name: String, stamp: KasseEntryStamp) throws(KasseSettingsError) {
        let name = try Self.validName(name, of: "die Gruppe")
        let old = groupName
        guard name != old else { return }
        storedGroupName = name
        logSettings(stamp, "Gruppe umbenannt: „\(old)“ → „\(name)“")
    }

    /// Renames a person; unique regardless of ASCII case, logged only when the name changes.
    public mutating func renameParticipant(id: String, to name: String, stamp: KasseEntryStamp)
        throws(KasseSettingsError)
    {
        guard let index = participants.firstIndex(where: { $0.id == id }) else {
            throw KasseSettingsError(Self.participantNotFound)
        }
        let name = try Self.validName(name, of: "die Person")
        if participants.contains(where: { $0.id != id && Self.sameName($0.name, name) }) {
            throw KasseSettingsError("„\(name)“ gibt es schon.")
        }
        let old = participants[index].name
        guard name != old else { return }
        participants[index].name = name
        participants.sort(by: Self.byName)
        logSettings(stamp, "Person „\(old)“ umbenannt in „\(name)“")
    }

    /// Archives a person; refused while their balance on this device is not 0, as they would vanish from the forms
    /// while money is still owed.
    public mutating func archiveParticipant(id: String, stamp: KasseEntryStamp) throws(KasseSettingsError) {
        guard let person = participant(id) else { throw KasseSettingsError(Self.participantNotFound) }
        let balance = balance(of: id)
        guard balance == 0 else {
            throw KasseSettingsError(
                "\(person.name) hat noch einen Saldo von \(BudgetFormatter().currency(balance)). "
                    + "Bitte erst ausgleichen, dann archivieren.")
        }
        setArchived(participant: id, at: stamp.at, stamp: stamp, verb: "archiviert")
    }

    /// Brings an archived person back.
    public mutating func reactivateParticipant(id: String, stamp: KasseEntryStamp) throws(KasseSettingsError) {
        guard participant(id) != nil else { throw KasseSettingsError(Self.participantNotFound) }
        setArchived(participant: id, at: nil, stamp: stamp, verb: "reaktiviert")
    }

    /// Logged even when nothing changes, as on the server.
    private mutating func setArchived(participant id: String, at moment: Date?, stamp: KasseEntryStamp, verb: String) {
        guard let index = participants.firstIndex(where: { $0.id == id }) else { return }
        participants[index].archivedAt = moment
        logSettings(stamp, "Person „\(participants[index].name)“ \(verb)")
    }

    public func category(_ id: String) -> KasseCategory? {
        categories.first { $0.id == id }
    }

    /// Adds a category before the active "Sonstiges", wherever that was moved to, or at the end.
    public mutating func addCategory(id: String, name: String, stamp: KasseEntryStamp) throws(KasseSettingsError) {
        let name = try freeCategoryName(name, for: id)
        var active = categories.filter { !$0.isArchived }
        let index = active.firstIndex { $0.name.lowercased() == Self.other } ?? active.count
        active.insert(KasseCategory(id: id, name: name), at: index)
        categories.append(active[index])
        renumber(active)
        logSettings(stamp, "Kategorie „\(name)“ hinzugefügt")
    }

    /// Renames a category; unique among the live ones regardless of ASCII case, logged only when the name changes.
    public mutating func renameCategory(id: String, to name: String, stamp: KasseEntryStamp)
        throws(KasseSettingsError)
    {
        guard let index = categories.firstIndex(where: { $0.id == id }) else {
            throw KasseSettingsError(Self.categoryNotFound)
        }
        let name = try freeCategoryName(name, for: id)
        let old = categories[index].name
        guard name != old else { return }
        categories[index].name = name
        categories.sort(by: Self.inOrder)
        logSettings(stamp, "Kategorie „\(old)“ umbenannt in „\(name)“")
    }

    /// Swaps an active category with its neighbour; at the edge nothing happens.
    public mutating func moveCategory(id: String, _ move: KasseCategoryMove, stamp: KasseEntryStamp)
        throws(KasseSettingsError)
    {
        var active = categories.filter { !$0.isArchived }
        guard let index = active.firstIndex(where: { $0.id == id }) else {
            throw KasseSettingsError(Self.categoryNotFound)
        }
        let other = move == .up ? index - 1 : index + 1
        guard active.indices.contains(other) else { return }
        active.swapAt(index, other)
        renumber(active)
        logSettings(stamp, "Kategorie „\(active[other].name)“ nach \(move == .up ? "oben" : "unten") verschoben")
    }

    /// Archives a category; old expenses keep it.
    public mutating func archiveCategory(id: String, stamp: KasseEntryStamp) throws(KasseSettingsError) {
        try setArchived(category: id, at: stamp.at, stamp: stamp, verb: "archiviert")
    }

    /// Brings an archived category back.
    public mutating func reactivateCategory(id: String, stamp: KasseEntryStamp) throws(KasseSettingsError) {
        try setArchived(category: id, at: nil, stamp: stamp, verb: "reaktiviert")
    }

    /// Logged even when nothing changes, as on the server.
    private mutating func setArchived(category id: String, at moment: Date?, stamp: KasseEntryStamp, verb: String)
        throws(KasseSettingsError)
    {
        guard let index = categories.firstIndex(where: { $0.id == id }) else {
            throw KasseSettingsError(Self.categoryNotFound)
        }
        categories[index].archivedAt = moment
        logSettings(stamp, "Kategorie „\(categories[index].name)“ \(verb)")
    }

    private func freeCategoryName(_ name: String, for id: String) throws(KasseSettingsError) -> String {
        let name = try Self.validName(name, of: "die Kategorie")
        if categories.contains(where: { $0.id != id && Self.sameName($0.name, name) }) {
            throw KasseSettingsError("Die Kategorie „\(name)“ gibt es schon.")
        }
        return name
    }

    /// Positions 10, 20, … in the order given.
    private mutating func renumber(_ ordered: [KasseCategory]) {
        let positions = Dictionary(
            ordered.enumerated().map { ($0.element.id, ($0.offset + 1) * 10) }
        ) { first, _ in first }
        for index in categories.indices {
            if let position = positions[categories[index].id] { categories[index].position = position }
        }
        categories.sort(by: Self.inOrder)
    }

    /// `Abakus.Kasse.Names.validate/3`: runs of whitespace collapse into single spaces, 1 to 60 characters.
    static func validName(_ text: String, of owner: String) throws(KasseSettingsError) -> String {
        let name = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if name.isEmpty { throw KasseSettingsError("Bitte einen Namen für \(owner) angeben.") }
        if name.unicodeScalars.count > maxName {
            throw KasseSettingsError("Der Name ist zu lang (höchstens \(maxName) Zeichen).")
        }
        return name
    }

    /// Names compare as SQLite's NOCASE does, which folds ASCII letters only.
    static func sameName(_ lhs: String, _ rhs: String) -> Bool {
        func folded(_ name: String) -> [UInt32] {
            name.unicodeScalars.map { (65...90).contains($0.value) ? $0.value + 32 : $0.value }
        }
        return folded(lhs) == folded(rhs)
    }

    mutating func changeSettings(_ command: KasseCommand, stamp: KasseEntryStamp) throws(KasseSettingsError) {
        switch command {
        case .renameGroup(let name): try renameGroup(name, stamp: stamp)
        case .renameParticipant(let id, let name): try renameParticipant(id: id, to: name, stamp: stamp)
        case .archiveParticipant(let id): try archiveParticipant(id: id, stamp: stamp)
        case .reactivateParticipant(let id): try reactivateParticipant(id: id, stamp: stamp)
        case .addCategory(let id, let name): try addCategory(id: id, name: name, stamp: stamp)
        case .renameCategory(let id, let name): try renameCategory(id: id, to: name, stamp: stamp)
        case .moveCategory(let id, let move): try moveCategory(id: id, move, stamp: stamp)
        case .archiveCategory(let id): try archiveCategory(id: id, stamp: stamp)
        case .reactivateCategory(let id): try reactivateCategory(id: id, stamp: stamp)
        default: return
        }
    }

    /// `Abakus.Kasse.Activities.log_settings/2`.
    mutating func logSettings(_ stamp: KasseEntryStamp, _ text: String) {
        record(stamp, "settings_updated", expenseId: nil, KasseActivityDetails(text: text))
    }

    /// `Abakus.Kasse.Activities.log/4`: the entry the change is written with.
    mutating func record(
        _ stamp: KasseEntryStamp, _ action: String, expenseId: String?, _ details: KasseActivityDetails
    ) {
        activities.append(
            KasseActivity(
                id: stamp.activityId, actorId: stamp.actorId, action: action, expenseId: expenseId,
                details: details.json, insertedAt: stamp.at))
        activities.sort { $0.id > $1.id }
    }
}

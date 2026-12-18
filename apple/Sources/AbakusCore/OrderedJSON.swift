import Foundation

/// JSON whose objects keep their key order, indented as `Abakus.Kasse.OrderedJSON.format!/1` writes it with OTP's
/// `json:format/3`: two spaces a level, an object of one plain value on one line, the text unescaped but for quotes,
/// backslashes and control characters, a newline at the end. Lists hold objects or strings, one per line.
indirect enum OrderedJSON {
    case null
    case bool(Bool)
    case integer(Int)
    /// A number as its JSON text.
    case number(String)
    case string(String)
    case list([OrderedJSON])
    case object([(String, OrderedJSON)])

    static func nullable(_ value: String?) -> OrderedJSON {
        value.map(OrderedJSON.string) ?? .null
    }

    var formatted: String { format(level: 0) + "\n" }

    private func format(level: Int) -> String {
        switch self {
        case .null: "null"
        case .bool(let value): value ? "true" : "false"
        case .integer(let value): String(value)
        case .number(let text): text
        case .string(let text): Self.quoted(text)
        case .list(let items): Self.format(items, level: level)
        case .object(let pairs): Self.format(pairs, level: level)
        }
    }

    private var isContainer: Bool {
        switch self {
        case .list, .object: true
        default: false
        }
    }

    private static func format(_ items: [OrderedJSON], level: Int) -> String {
        guard !items.isEmpty else { return "[]" }
        let indent = newline(level + 1)
        return "[" + indent + items.map { $0.format(level: level + 1) }.joined(separator: "," + indent)
            + newline(level) + "]"
    }

    private static func format(_ pairs: [(String, OrderedJSON)], level: Int) -> String {
        let entries = pairs.map { quoted($0.0) + ": " + $0.1.format(level: level + 1) }
        if pairs.isEmpty { return "{}" }
        if pairs.count == 1, !pairs[0].1.isContainer { return "{ " + entries[0] + " }" }
        let indent = newline(level + 1)
        return "{" + indent + entries.joined(separator: "," + indent) + newline(level) + "}"
    }

    private static func newline(_ level: Int) -> String {
        "\n" + String(repeating: " ", count: level * 2)
    }

    private static func quoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\u{08}": result += "\\b"
            case "\t": result += "\\t"
            case "\n": result += "\\n"
            case "\u{0C}": result += "\\f"
            case "\r": result += "\\r"
            case _ where scalar.value < 0x20: result += String(format: "\\u%04X", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }
}

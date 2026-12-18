import Foundation

/// How the Kasse's form reads amounts and percentages, as `Abakus.Money.parse/2` and `parse_basis_points/1` do: a
/// comma or a dot as decimal separator and the other one as thousands separator; a single dot before exactly three
/// digits groups thousands unless the currency has three decimals or only zeros precede it.
public enum KasseMoney {
    public static let blank = "Bitte einen Betrag eingeben."
    private static let tooLarge = "Der Betrag ist zu groß."
    private static let maxDigits = 15

    /// `text` in minor units with `decimals` places; empty text is an error.
    public static func parse(_ text: String, decimals: Int = 2) -> Result<Int, KasseSplit.Failure> {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix("€") { text.removeLast() }
        text = withoutSpaces(text)
        guard !text.isEmpty else { return .failure(KasseSplit.Failure(message: blank)) }
        return parseFixed(text, decimals: decimals)
    }

    /// A percentage in basis points: "12,5 %" is 1250.
    public static func parseBasisPoints(_ text: String) -> Result<Int, KasseSplit.Failure> {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix("%") { text.removeLast() }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard case .success(let points) = parseFixed(withoutSpaces(text), decimals: 2) else {
            return .failure(KasseSplit.Failure(message: "Ungültige Prozentangabe „\(text)“."))
        }
        return .success(points)
    }

    /// Basis points as the form shows a percentage: "50", "33,33".
    public static func percentText(_ points: Int) -> String {
        points % 100 == 0 ? String(points / 100) : minorText(points, decimals: 2)
    }

    /// `Abakus.Money.format_minor/2`: no grouping, a decimal comma.
    public static func minorText(_ value: Int, decimals: Int) -> String {
        let scale = Int(pow(10, Double(decimals)))
        let sign = value < 0 ? "-" : ""
        let whole = sign + String(abs(value) / scale)
        guard decimals > 0 else { return whole }
        let fraction = String(abs(value) % scale)
        return whole + "," + String(repeating: "0", count: decimals - fraction.count) + fraction
    }

    private static func withoutSpaces(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00A0}", with: "")
    }

    private static func parseFixed(_ text: String, decimals: Int) -> Result<Int, KasseSplit.Failure> {
        guard let (isNegative, whole, fraction) = splitNumber(text, dotGroupsThousands: decimals < 3) else {
            return .failure(KasseSplit.Failure(message: "Ungültiger Betrag „\(text)“."))
        }
        var places = fraction
        while places.count > decimals && places.hasSuffix("0") { places.removeLast() }
        if places.count > decimals {
            let message =
                decimals == 0
                ? "Dieser Betrag darf keine Nachkommastellen haben." : "Höchstens \(decimals) Nachkommastellen erlaubt."
            return .failure(KasseSplit.Failure(message: message))
        }
        guard whole.count <= maxDigits,
            let value = Int(whole + places.padding(toLength: decimals, withPad: "0", startingAt: 0))
        else { return .failure(KasseSplit.Failure(message: tooLarge)) }
        return .success(isNegative ? -value : value)
    }

    private static func splitNumber(_ text: String, dotGroupsThousands: Bool) -> (Bool, String, String)? {
        var digits = Substring(text)
        var isNegative = false
        if let sign = digits.first, ["-", "−", "+"].contains(sign) {
            isNegative = sign != "+"
            digits = digits.dropFirst()
        }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCIIDigit || $0 == "." || $0 == "," }),
            digits.contains(where: \.isASCIIDigit),
            let (whole, fraction, thousands) = separate(String(digits), dotGroupsThousands: dotGroupsThousands),
            !fraction.contains(where: { $0 == "." || $0 == "," }),
            let ungrouped = ungroup(whole, thousands)
        else { return nil }
        return (isNegative, ungrouped.isEmpty ? "0" : ungrouped, fraction)
    }

    private static func separate(_ digits: String, dotGroupsThousands: Bool) -> (String, String, Character?)? {
        let dots = digits.filter { $0 == "." }.count
        let commas = digits.filter { $0 == "," }.count
        guard let last = digits.lastIndex(where: { $0 == "." || $0 == "," }) else { return (digits, "", nil) }
        let whole = String(digits[..<last])
        let fraction = String(digits[digits.index(after: last)...])
        if dots > 0 && commas > 0 {
            switch digits[last] {
            case "." where dots == 1: return (whole, fraction, ",")
            case "," where commas == 1: return (whole, fraction, ".")
            default: return nil
            }
        }
        if dots + commas > 1 { return (digits, "", commas > 0 ? "," : ".") }
        if digits[last] == "." && fraction.count == 3 && dotGroupsThousands && whole.contains(where: { $0 != "0" }) {
            return (digits, "", ".")
        }
        return (whole, fraction, nil)
    }

    private static func ungroup(_ whole: String, _ thousands: Character?) -> String? {
        guard let thousands else { return whole.contains(where: { $0 == "." || $0 == "," }) ? nil : whole }
        let groups = whole.split(separator: thousands, omittingEmptySubsequences: false)
        guard let first = groups.first, !first.isEmpty, first.count <= 3,
            groups.dropFirst().allSatisfy({ $0.count == 3 })
        else { return nil }
        return ungroup(groups.joined(), nil)
    }
}

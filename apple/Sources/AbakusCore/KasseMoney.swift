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

    /// `Abakus.Money.parse_rate/1`: units of the currency per 1 €; a dot before three digits groups.
    public static func parseRate(_ text: String) -> Result<Double, KasseSplit.Failure> {
        let text = withoutSpaces(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let (isNegative, whole, fraction) = splitNumber(text, dotGroupsThousands: true), !isNegative,
            whole.count <= 12, fraction.count <= 12, let rate = Double(whole + "." + fraction + "0"), rate > 0
        else {
            return .failure(
                KasseSplit.Failure(
                    message:
                        "Ungültiger Wechselkurs „\(text)“ – bitte eine Zahl größer als 0 angeben "
                        + "(Einheiten der Währung pro 1 €)."))
        }
        return .success(rate)
    }

    /// `Abakus.Money.format_rate/1`: the shortest digits that read back as the rate, a decimal comma, no exponent.
    public static func rateText(_ rate: Double) -> String {
        guard rate > 0, rate.isFinite else { return "" }
        return fixed(rate, separator: ",", wholeSuffix: "")
    }

    /// A rate as it travels, as `Abakus.Sync.Tables.encode/1` writes a float: decimal text without exponent, a whole
    /// number with ".0" unless it is shorter with an exponent ("1234567.0", "1000000000").
    public static func decimalText(_ rate: Double) -> String {
        let (digits, point) = shortestDigits(rate)
        let text = fixed(rate, separator: ".", wholeSuffix: ".0")
        let exponential = "\(digits.prefix(1)).\(digits.count > 1 ? String(digits.dropFirst()) : "0")e\(point - 1)"
        return point >= digits.count && exponential.count < text.count ? String(text.dropLast(2)) : text
    }

    /// A rate as the web's JSON writes a float, `:erlang.float_to_binary(rate, [:short])`: decimal or with an
    /// exponent, whichever is shorter, decimal on a tie ("1.0", "0.0001", "1.0e3", "1.7e4", "8.5e-4").
    public static func floatText(_ rate: Double) -> String {
        let (digits, point) = shortestDigits(rate)
        let decimal = fixed(rate, separator: ".", wholeSuffix: ".0")
        let exponential = "\(digits.prefix(1)).\(digits.count > 1 ? String(digits.dropFirst()) : "0")e\(point - 1)"
        return (rate < 0 ? "-" : "") + (exponential.count < decimal.count ? exponential : decimal)
    }

    private static func fixed(_ value: Double, separator: String, wholeSuffix: String) -> String {
        let (digits, point) = shortestDigits(value)
        if point <= 0 { return "0" + separator + String(repeating: "0", count: -point) + digits }
        if point >= digits.count { return digits + String(repeating: "0", count: point - digits.count) + wholeSuffix }
        return digits.prefix(point) + separator + digits.dropFirst(point)
    }

    /// The shortest digits that read back as `value`, without leading or trailing zeros, and where the point goes.
    private static func shortestDigits(_ value: Double) -> (digits: String, point: Int) {
        let parts = value.magnitude.description.lowercased().split(separator: "e")
        let exponent = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let mantissa = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        let whole = String(mantissa[0])
        var digits = whole + (mantissa.count > 1 ? String(mantissa[1]) : "")
        var point = whole.count + exponent
        while digits.count > 1 && digits.hasPrefix("0") {
            digits.removeFirst()
            point -= 1
        }
        while digits.count > 1 && digits.hasSuffix("0") { digits.removeLast() }
        return (digits, point)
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

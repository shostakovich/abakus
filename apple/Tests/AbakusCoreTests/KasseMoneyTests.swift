import Testing

@testable import AbakusCore

/// `Abakus.Money.parse/2` and `parse_basis_points/1`, as the Kasse's form reads amounts and weights.
@Suite struct KasseMoneyTests {
    @Test(arguments: [
        ("12,50", 1250), ("12.50", 1250), ("1.234", 123_400), ("1.234,5", 123_450), ("1,234.5", 123_450),
        ("12,", 1200), ("−5", -500), ("12 €", 1200), ("1.200,00", 120_000), ("0.85", 85),
    ])
    func readsAnAmount(_ text: String, _ cents: Int) {
        #expect(KasseMoney.parse(text) == .success(cents))
    }

    @Test(arguments: [
        ("", "Bitte einen Betrag eingeben."), ("abc", "Ungültiger Betrag „abc“."),
        ("1,2,3", "Ungültiger Betrag „1,2,3“."), ("0.856", "Höchstens 2 Nachkommastellen erlaubt."),
        ("1234567890123456", "Der Betrag ist zu groß."),
    ])
    func refusesAnAmount(_ text: String, _ message: String) {
        #expect(KasseMoney.parse(text) == .failure(KasseSplit.Failure(message: message)))
    }

    @Test func readsWholeUnitsOfACurrencyWithoutDecimals() {
        #expect(KasseMoney.parse("1.200", decimals: 0) == .success(1200))
        #expect(
            KasseMoney.parse("12,5", decimals: 0)
                == .failure(KasseSplit.Failure(message: "Dieser Betrag darf keine Nachkommastellen haben.")))
    }

    @Test func readsAPercentage() {
        #expect(KasseMoney.parseBasisPoints("12,5 %") == .success(1250))
        #expect(
            KasseMoney.parseBasisPoints("viel %")
                == .failure(KasseSplit.Failure(message: "Ungültige Prozentangabe „viel“.")))
        #expect([KasseMoney.percentText(5000), KasseMoney.percentText(3333)] == ["50", "33,33"])
    }

    @Test func writesANegativeAmountWithItsSign() {
        #expect(KasseMoney.minorText(-5, decimals: 2) == "-0,05")
        #expect(KasseMoney.minorText(-1205, decimals: 0) == "-1205")
        #expect(KasseMoney.minorText(1205, decimals: 2) == "12,05")
    }
}

import Foundation
import Testing

@testable import AbakusCore

/// The rates and conversions of `sync/examples/kasse_conversion.json`, which the server computes alike.
struct KasseConversionExamples: Decodable, Sendable {
    struct Conversion: Decodable, Sendable, CustomTestStringConvertible {
        let name: String
        let amount: Int
        let currency: String
        let rate: String
        let cents: Int?
        let error: String?

        var testDescription: String { name }
    }

    struct RateText: Decodable, Sendable, CustomTestStringConvertible {
        let text: String
        let rate: String?
        let shown: String?
        let error: String?

        var testDescription: String { "„\(text)“" }
    }

    struct Lookup: Decodable, Sendable, CustomTestStringConvertible {
        struct Rate: Decodable, Sendable {
            let currency: String
            let date: String
            let rate: String
            let deleted: Bool?
        }

        struct Found: Decodable, Equatable, Sendable {
            let source: String
            let date: String
            let rate: String
        }

        let name: String
        let manual: [Rate]
        let ecb: [Rate]
        let currency: String
        let date: String
        let rate: Found?

        var testDescription: String { name }
    }

    let today: String
    let conversions: [Conversion]
    let rateTexts: [RateText]
    let lookups: [Lookup]

    private enum CodingKeys: String, CodingKey {
        case today, conversions, lookups
        case rateTexts = "rate_texts"
    }

    static let all: KasseConversionExamples = {
        let url = SharedCase.folder.deletingLastPathComponent().appendingPathComponent("examples/kasse_conversion.json")
        return try! JSONDecoder().decode(KasseConversionExamples.self, from: Data(contentsOf: url))
    }()
}

@Suite struct KasseConversionTests {
    @Test(arguments: KasseConversionExamples.all.conversions)
    func convertsAsTheServerDoes(_ example: KasseConversionExamples.Conversion) throws {
        let rate = try #require(Double(example.rate))
        switch KasseCurrency.euroCents(minor: example.amount, currency: example.currency, rate: rate) {
        case .success(let cents): #expect(cents == example.cents)
        case .failure(let failure): #expect(failure.message == example.error)
        }
    }

    @Test(arguments: KasseConversionExamples.all.rateTexts)
    func readsARateAsTheServerDoes(_ example: KasseConversionExamples.RateText) {
        switch KasseMoney.parseRate(example.text) {
        case .success(let rate):
            #expect(KasseMoney.decimalText(rate) == example.rate)
            #expect(KasseMoney.rateText(rate) == example.shown)
        case .failure(let failure):
            #expect(failure.message == example.error)
        }
    }

    @Test(arguments: KasseConversionExamples.all.lookups)
    func looksUpARateAsTheServerDoes(_ example: KasseConversionExamples.Lookup) throws {
        let manual = example.manual.filter { $0.deleted != true }.map {
            KasseManualRate(currency: $0.currency, date: date($0.date), rate: $0.rate)
        }
        var ecb: [String: [String: String]] = [:]
        for rate in example.ecb { ecb[rate.currency, default: [:]][rate.date] = rate.rate }
        let found = Kasse(manualRates: manual).rate(
            of: example.currency, on: date(example.date), today: date(KasseConversionExamples.all.today),
            ecb: KasseECBRates(ecb))
        #expect(
            found.map {
                KasseConversionExamples.Lookup.Found(
                    source: $0.source.rawValue, date: $0.date.description, rate: KasseMoney.decimalText($0.rate))
            } == example.rate)
    }
}

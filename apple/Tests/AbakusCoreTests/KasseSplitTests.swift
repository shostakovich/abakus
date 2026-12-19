import Foundation
import Testing

@testable import AbakusCore

/// The splits of `sync/examples/kasse_split.json`, which the server computes alike.
struct KasseSplitExample: Decodable, Sendable, CustomTestStringConvertible {
    struct Part: Decodable, Sendable {
        let participantId: String
        let weight: Int

        private enum CodingKeys: String, CodingKey {
            case participantId = "participant_id"
            case weight
        }
    }

    let name: String
    let mode: String
    let total: Int
    let expenseId: String
    let parts: [Part]
    let original: Int?
    let currency: String?
    let shares: [String: Int]?
    let error: String?

    private enum CodingKeys: String, CodingKey {
        case name, mode, total, parts, original, currency, shares, error
        case expenseId = "expense_id"
    }

    var testDescription: String { name }

    static var all: [KasseSplitExample] {
        get throws {
            struct File: Decodable { let examples: [KasseSplitExample] }
            let url = SharedCase.folder.deletingLastPathComponent().appendingPathComponent("examples/kasse_split.json")
            return try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).examples
        }
    }
}

@Suite struct KasseSplitTests {
    @Test(arguments: try KasseSplitExample.all)
    func splitsAsTheServerDoes(_ example: KasseSplitExample) throws {
        let mode = try #require(KasseSplitMode(rawValue: example.mode))
        let result = KasseSplit.split(
            mode, totalCents: example.total,
            parts: example.parts.map { KasseSplitPart(participantId: $0.participantId, weight: $0.weight) },
            rotation: KasseSplit.rotation(of: example.expenseId), original: example.original,
            currency: example.currency ?? "EUR")
        switch result {
        case .success(let shares):
            #expect(example.error == nil)
            #expect(shares.map(\.participantId) == shares.map(\.participantId).sorted())
            #expect(
                Dictionary(uniqueKeysWithValues: shares.map { ($0.participantId, SyncFormat.cents($0.amount)) })
                    == example.shares)
        case .failure(let failure):
            #expect(failure.message == example.error)
        }
    }

    @Test func anEqualSplitStoresWeightOne() throws {
        let shares = try KasseSplit.split(
            .equal, totalCents: 100, parts: [KasseSplitPart(participantId: "a", weight: 0), .init(participantId: "b")]
        ).get()
        #expect(shares.map(\.weight) == [1, 1])
    }

    @Test func theRotationIsTheIdsLastEightHexDigits() {
        #expect(KasseSplit.rotation(of: "01890a5d-ac96-774b-bcce-b302099a8057") == 161_120_343)
    }

    @Test func allocatesExactlyBeyondSixtyFourBits() {
        let max = KasseSplit.maxCents
        #expect(KasseSplit.allocate(max, weights: [999_999_999_999_999, 1], rotation: 0) == [max, 0])
        #expect(KasseSplit.allocate(max, weights: [max * 100, max * 100], rotation: 1) == [max / 2, max / 2])
        #expect(
            KasseSplit.allocate(7, weights: Array(repeating: 1, count: 8), rotation: 5) == [1, 1, 1, 1, 0, 1, 1, 1])
    }

    @Test func aSharesIdIsNamedAfterItsExpenseAndPerson() {
        #expect(
            EntityID.kasseExpenseShare(
                expenseId: "01890a5d-ac96-774b-bcce-b302099a8057", participantId: "01890a5d-ac96-774b-bcce-b302099a8058"
            )
                == "59e3c5dc-b2f6-5e0e-b60b-c633fce6253c")
    }
}

import AbakusCore
import Foundation
import Testing

private struct AnsweringTransport: HTTPTransport {
    var status = 200
    let contentType: String
    let body: String

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": contentType])!
        return (Data(body.utf8), response)
    }
}

struct AbakusServerTests {
    @discardableResult
    private func exchange(status: Int = 200, contentType: String, body: String) async throws -> SyncGrant {
        let server = AbakusServer(
            url: URL(string: "https://abakus.test")!,
            transport: AnsweringTransport(status: status, contentType: contentType, body: body))
        return try await server.exchange(code: "code", verifier: String(repeating: "v", count: 43), now: Date())
    }

    private static let tokens = """
        "access_token": "a", "token_type": "Bearer", "expires_in": 3600, "refresh_token": "r", "device_id": "mac-1"
        """

    @Test func theTokenAnswerNamesTheParticipantAndWhetherTheUserOwnsTheBudget() async throws {
        let participant = try await exchange(
            contentType: "application/json",
            body:
                "{\(Self.tokens), \"participant_id\": \"0190ABCD-0000-7000-8000-000000000001\", \"budget_owner\": false}"
        )
        #expect(
            participant.identity
                == SyncIdentity(participantId: "0190abcd-0000-7000-8000-000000000001", ownsBudget: false))
        #expect(participant.tokens.deviceId == "mac-1")

        let owner = try await exchange(
            contentType: "application/json", body: "{\(Self.tokens), \"participant_id\": null, \"budget_owner\": true}")
        #expect(owner.identity == SyncIdentity(participantId: nil, ownsBudget: true))
    }

    @Test func anOlderServerSignsInOnlyTheBudgetOwner() async throws {
        let grant = try await exchange(contentType: "application/json", body: "{\(Self.tokens)}")
        #expect(grant.identity == SyncIdentity(participantId: nil, ownsBudget: true))
    }

    @Test func aWebPageInsteadOfDataPointsAtASignInServiceInFront() async throws {
        await #expect(
            throws: SyncError.refused(
                "Abakus antwortete mit einer Webseite statt mit Daten. Vermutlich lässt ein Anmeldedienst vor dem "
                    + "Server die App nicht durch.")
        ) {
            try await exchange(contentType: "text/html; charset=utf-8", body: "<!doctype html><title>Login</title>")
        }
    }

    @Test func aRefusingWebPageAlsoPointsAtASignInServiceInFront() async throws {
        await #expect(
            throws: SyncError.refused(
                "Abakus antwortete mit einer Webseite statt mit Daten. Vermutlich lässt ein Anmeldedienst vor dem "
                    + "Server die App nicht durch.")
        ) {
            try await exchange(status: 403, contentType: "text/html", body: "<!doctype html><title>Forbidden</title>")
        }
        await #expect(throws: SyncError.invalidToken) {
            try await exchange(status: 401, contentType: "text/html", body: "<!doctype html><title>Login</title>")
        }
    }

    @Test func otherUnreadableDataSaysSo() async throws {
        await #expect(throws: SyncError.refused("Die Antwort von Abakus ließ sich nicht lesen.")) {
            try await exchange(contentType: "application/json", body: "{\"unexpected\": true}")
        }
    }
}

import XCTest
@testable import LifeOS

private final class ClaudeModelFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertNil(request.httpBody)
        XCTAssertEqual(url.host, "api.anthropic.com")
        XCTAssertEqual(url.path, "/v1/models")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        let key = request.value(forHTTPHeaderField: "x-api-key")
        let after = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "after_id" }?.value
        let payload: [String: Any]
        var status = 200
        switch key {
        case "invalid":
            payload = [:]; status = 401
        case "empty":
            payload = ["data": [], "has_more": false]
        case "loop":
            payload = ["data": [], "has_more": true, "last_id": "repeated"]
        case "test" where after == nil:
            payload = ["data": [["id": "newest", "display_name": "First"], ["id": "retired", "display_name": "Retired", "lifecycle": "retired"]], "has_more": true, "last_id": "retired"]
        case "test":
            XCTAssertEqual(after, "retired")
            payload = ["data": [["id": "newest", "display_name": "First"], ["id": "claude-opus-5-5", "display_name": "Claude Opus 5.5"]], "has_more": false]
        default: XCTFail("Unexpected account"); payload = [:]
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: payload))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class ClaudeCatalogTests: XCTestCase {
    private func fixtureSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ClaudeModelFixture.self]
        return URLSession(configuration: config)
    }

    func testAccountPagesAndMigration() async throws {
        let session = fixtureSession()
        defer { session.invalidateAndCancel() }
        let client = ClaudeCatalog()
        let models = try await client.models(key: "test", session: session)
        XCTAssertEqual(models.map(\.id), ["newest", "claude-opus-5-5"])
        XCTAssertEqual(ClaudeCatalog.selection(saved: "opus5.5", available: models)?.id, "claude-opus-5-5")
        XCTAssertEqual(ClaudeCatalog.selection(saved: "claude-opus-5-5", available: models)?.id, "claude-opus-5-5")
        XCTAssertEqual(ClaudeCatalog.selection(saved: "no-longer-listed", available: models)?.id, "newest")
        do {
            _ = try await client.models(key: "invalid", session: session)
            XCTFail("An invalid replacement key must not reuse another account’s catalog")
        } catch { XCTAssertTrue(error.localizedDescription.contains("rejected")) }
    }

    func testEmptyAndIncompleteListsAreActionable() async {
        let session = fixtureSession()
        defer { session.invalidateAndCancel() }
        for (key, reason) in [("loop", "incomplete"), ("empty", "No Claude models")] {
            do {
                _ = try await ClaudeCatalog().models(key: key, session: session)
                XCTFail("Expected model discovery to fail")
            } catch { XCTAssertTrue(error.localizedDescription.contains(reason)) }
        }
    }
}

import Foundation
import Testing
@testable import JournalCore

struct OpenAICompatibleModelTests {
    private let lan = URL(string: "http://studio.local:8080")!
    private let tailscale = URL(string: "http://studio.tailnet.ts.net:8080")!
    private let schema = JSONSchema(name: "place", root: JSONSchema.object([
        "place": JSONSchema.string("Place name"),
        "region": JSONSchema.string(),
    ], required: ["place"]))

    private func model(_ poster: FakePoster, baseURLs: [URL]? = nil, apiKey: String? = "secret-key")
        -> OpenAICompatibleModel {
        OpenAICompatibleModel(baseURLs: baseURLs ?? [lan], model: "qwen3.8-flash-next",
                              apiKey: apiKey, poster: poster)
    }

    @Test func requestCarriesModelMessagesSchemaAndKey() async throws {
        let poster = FakePoster([.answer(200, completion(#"{"place":"Queenstown"}"#))])
        _ = try await model(poster).respond(instructions: "Research the place.",
                                            prompt: "When does the run start?", schema: schema)

        let request = try #require(poster.requests.first)
        #expect(request.url.absoluteString == "http://studio.local:8080/v1/chat/completions")
        #expect(request.timeout == 600)
        #expect(request.headers["Content-Type"] == "application/json")
        #expect(request.headers["Authorization"] == "Bearer secret-key")

        let body = try request.json()
        #expect(body["model"]?.stringValue == "qwen3.8-flash-next")
        #expect(body["temperature"]?.numberValue == 0.2)

        let messages = try #require(body["messages"]?.arrayValue)
        #expect(messages.count == 2)
        #expect(messages[0]["role"]?.stringValue == "system")
        #expect(messages[0]["content"]?.stringValue == "Research the place.")
        #expect(messages[1]["role"]?.stringValue == "user")
        #expect(messages[1]["content"]?.stringValue == "When does the run start?")

        let format = try #require(body["response_format"]?.objectValue)
        #expect(format["type"]?.stringValue == "json_schema")
        let jsonSchema = try #require(format["json_schema"]?.objectValue)
        #expect(jsonSchema["name"]?.stringValue == "place")
        #expect(jsonSchema["strict"]?.boolValue == true)
        #expect(jsonSchema["schema"]?.objectValue?["type"]?.stringValue == "object")
    }

    @Test func noKeyMeansNoAuthorizationHeader() async throws {
        for apiKey in [nil, ""] {
            let poster = FakePoster([.answer(200, completion(#"{"place":"Queenstown"}"#))])
            _ = try await model(poster, apiKey: apiKey).respond(instructions: "i", prompt: "p", schema: schema)
            #expect(poster.requests.first?.headers["Authorization"] == nil)
        }
    }

    @Test func idAndContextWindow() async throws {
        let poster = FakePoster([])
        let model = OpenAICompatibleModel(baseURLs: [lan], model: "qwen3.8-flash-next", apiKey: nil,
                                          contextTokens: 128_000, poster: poster)
        #expect(model.id == "openai:qwen3.8-flash-next")
        #expect(try await model.contextTokens() == 128_000)
    }

    @Test func aFailedConnectionMovesToTheNextBaseURL() async throws {
        let poster = FakePoster([.refusal(URLError(.cannotConnectToHost)),
                                 .answer(200, completion(#"{"place":"Wanaka"}"#))])
        let data = try await model(poster, baseURLs: [lan, tailscale])
            .respond(instructions: "i", prompt: "p", schema: schema)

        #expect(try object(data)["place"]?.stringValue == "Wanaka")
        #expect(poster.requests.map(\.url.absoluteString) == [
            "http://studio.local:8080/v1/chat/completions",
            "http://studio.tailnet.ts.net:8080/v1/chat/completions",
        ])
    }

    @Test func everyURLRefusingIsUnavailable() async throws {
        let poster = FakePoster([.refusal(URLError(.cannotConnectToHost)), .refusal(URLError(.timedOut))])
        do {
            _ = try await model(poster, baseURLs: [lan, tailscale])
                .respond(instructions: "i", prompt: "p", schema: schema)
            Issue.record("expected .unavailable")
        } catch {
            let reason = try #require(unavailableReason(error))
            #expect(reason.contains("http://studio.local:8080"))
            #expect(reason.contains("http://studio.tailnet.ts.net:8080"))
        }
    }

    @Test func wrongKeyIsUnavailableAndStaysOnThatServer() async throws {
        let poster = FakePoster([.answer(401, Data(#"{"error":{"message":"Invalid API key"}}"#.utf8)),
                                 .answer(200, completion(#"{"place":"Wanaka"}"#))])
        do {
            _ = try await model(poster, baseURLs: [lan, tailscale])
                .respond(instructions: "i", prompt: "p", schema: schema)
            Issue.record("expected .unavailable")
        } catch {
            #expect(unavailableReason(error) == "authentication failed")
        }
        #expect(poster.requests.count == 1)   // the next URL is for unreachable servers only
    }

    @Test func otherStatusesAreUnavailable() async throws {
        let poster = FakePoster([.answer(500, Data(#"{"error":{"message":"boom"}}"#.utf8))])
        do {
            _ = try await model(poster).respond(instructions: "i", prompt: "p", schema: schema)
            Issue.record("expected .unavailable")
        } catch {
            #expect(unavailableReason(error) == "boom (HTTP 500)")
        }
    }

    @Test func aServerWithoutResponseFormatIsAskedOnceWithTheSchemaInThePrompt() async throws {
        let rejection = Data(#"{"error":{"message":"Unsupported parameter: 'response_format'"}}"#.utf8)
        let poster = FakePoster([.answer(400, rejection),
                                 .answer(200, completion(#"the answer is {"place":"Te Anau"}"#))])
        let data = try await model(poster).respond(instructions: "Research the place.",
                                                   prompt: "p", schema: schema)

        #expect(try object(data)["place"]?.stringValue == "Te Anau")
        #expect(poster.requests.count == 2)
        #expect(poster.requests[0].url == poster.requests[1].url)   // the same server answers

        let retry = try poster.requests[1].json()
        #expect(retry["response_format"] == nil)
        let system = try #require(retry["messages"]?.arrayValue?.first?["content"]?.stringValue)
        #expect(system.contains("Research the place."))
        #expect(system.contains("Reply with only a JSON object matching this JSON Schema:"))
        #expect(system.contains("\"place\""))   // the schema itself came along
    }

    @Test func proseAndCodeFencesAroundTheObjectStillParse() async throws {
        let content = "Sure!\n```json\n{\"place\":\"Queenstown\", \"region\":\"Otago\"}\n```\nHope that helps."
        let poster = FakePoster([.answer(200, completion(content))])
        let data = try await model(poster).respond(instructions: "i", prompt: "p", schema: schema)

        #expect(try object(data)["place"]?.stringValue == "Queenstown")
        #expect(try object(data)["region"]?.stringValue == "Otago")
    }

    @Test func missingRequiredKeyIsInvalidOutput() async throws {
        let poster = FakePoster([.answer(200, completion(#"{"region":"Otago"}"#))])
        do {
            _ = try await model(poster).respond(instructions: "i", prompt: "p", schema: schema)
            Issue.record("expected .invalidOutput")
        } catch {
            let reason = try #require(invalidOutputReason(error))
            #expect(reason.contains("place"))
        }
    }

    @Test func aBraceInsideAStringDoesNotEndTheObject() async throws {
        let poster = FakePoster([.answer(200, completion(#"{"place":"Queenstown } Mavora","note":"{ and } too"}"#))])
        let data = try await model(poster).respond(instructions: "i", prompt: "p", schema: schema)

        #expect(try object(data)["place"]?.stringValue == "Queenstown } Mavora")
        #expect(try object(data)["note"]?.stringValue == "{ and } too")
    }
}

// MARK: - Fake transport

/// Scripted poster: answers in script order and records every request. Out of script means
/// the connection is refused, so a test can leave the tail of a URL list unscripted.
private final class FakePoster: HTTPPoster, @unchecked Sendable {
    struct Request {
        let url: URL
        let body: Data
        let headers: [String: String]
        let timeout: TimeInterval

        /// The JSON body as fields, for asserting on what was sent.
        func json() throws -> [String: JSONValue] {
            try #require(try JSONDecoder().decode(JSONValue.self, from: body).objectValue,
                        "request body was not a JSON object")
        }
    }

    enum Script {
        case answer(_ status: Int, _ body: Data)
        case refusal(_ error: any Error)
    }

    private let lock = NSLock()
    private var script: [Script]
    private var _requests: [Request] = []

    init(_ script: [Script]) { self.script = script }

    var requests: [Request] { lock.withLock { _requests } }

    func post(_ url: URL, body: Data, headers: [String: String],
              timeout: TimeInterval) async throws -> (status: Int, body: Data) {
        let next: Script = lock.withLock {
            _requests.append(Request(url: url, body: body, headers: headers, timeout: timeout))
            return script.isEmpty ? .refusal(URLError(.cannotConnectToHost)) : script.removeFirst()
        }
        switch next {
        case .answer(let status, let body): return (status, body)
        case .refusal(let error): throw error
        }
    }
}

// MARK: - Helpers

/// An OpenAI chat completion whose message says `content`.
private func completion(_ content: String) -> Data {
    let reply = JSONValue.object(["choices": .array([
        .object(["message": .object(["role": .string("assistant"), "content": .string(content)])]),
    ])])
    return try! JSONEncoder().encode(reply)
}

/// The model's output as fields.
private func object(_ data: Data) throws -> [String: JSONValue] {
    try #require(try JSONDecoder().decode(JSONValue.self, from: data).objectValue, "output was not an object")
}

private func unavailableReason(_ error: any Error) -> String? {
    guard case ResearchModelError.unavailable(let reason)? = error as? ResearchModelError else { return nil }
    return reason
}

private func invalidOutputReason(_ error: any Error) -> String? {
    guard case ResearchModelError.invalidOutput(let reason)? = error as? ResearchModelError else { return nil }
    return reason
}

private extension JSONValue {
    var objectValue: [String: JSONValue]? { if case .object(let fields) = self { fields } else { nil } }
    var arrayValue: [JSONValue]? { if case .array(let items) = self { items } else { nil } }
    var stringValue: String? { if case .string(let s) = self { s } else { nil } }
    var numberValue: Double? { if case .number(let n) = self { n } else { nil } }
    var boolValue: Bool? { if case .bool(let b) = self { b } else { nil } }

    subscript(key: String) -> JSONValue? { objectValue?[key] }
}

struct ServerAddressTests {
    @Test func aRefusalIsReportedInTheServersWords() {
        let busy = Data(#"{"error":{"message":"studio is reserved by a benchmark run since 11:16; try again later","type":"api_error"}}"#.utf8)
        #expect(OpenAICompatibleModel.failure(503, busy) == "studio is reserved by a benchmark run since 11:16; try again later (HTTP 503)")
        #expect(OpenAICompatibleModel.failure(404, Data(#"{"error":"model not found"}"#.utf8)) == "model not found (HTTP 404)")
        #expect(OpenAICompatibleModel.failure(502, Data("<html>Bad Gateway</html>".utf8)) == "HTTP 502")
        #expect(OpenAICompatibleModel.failure(500, Data()) == "HTTP 500")
    }

    @Test func addressesAreTakenAsTyped() {
        #expect(OpenAICompatibleModel.baseURL(from: "studio.example.ts.net:8080")?.absoluteString == "http://studio.example.ts.net:8080")
        #expect(OpenAICompatibleModel.baseURL(from: " http://studio.local:8080/ ")?.absoluteString == "http://studio.local:8080")
        #expect(OpenAICompatibleModel.baseURL(from: "https://models.example.com/v1/")?.absoluteString == "https://models.example.com")
        #expect(OpenAICompatibleModel.baseURL(from: "192.168.1.20:8080")?.absoluteString == "http://192.168.1.20:8080")
        #expect(OpenAICompatibleModel.baseURL(from: "") == nil)
        #expect(OpenAICompatibleModel.baseURL(from: "   ") == nil)
    }
}

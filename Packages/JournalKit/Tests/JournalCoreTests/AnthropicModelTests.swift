import Foundation
import Testing
@testable import JournalCore

struct AnthropicModelTests {
    /// Replies with canned bodies and keeps the requests it was sent.
    final class FakePoster: HTTPPoster, @unchecked Sendable {
        var replies: [(Int, String)]
        private(set) var bodies: [[String: JSONValue]] = []
        private(set) var headers: [[String: String]] = []
        init(_ replies: [(Int, String)]) { self.replies = replies }

        func post(_ url: URL, body: Data, headers: [String: String], timeout: TimeInterval) async throws -> (status: Int, body: Data) {
            if case .object(let o) = try JSONDecoder().decode(JSONValue.self, from: body) { bodies.append(o) }
            self.headers.append(headers)
            let (status, text) = replies.isEmpty ? (500, "") : replies.removeFirst()
            return (status, Data(text.utf8))
        }
    }

    final class Meter: @unchecked Sendable { var total = ModelUsage() }

    let schema = JSONSchema(name: "plan", root: JSONSchema.object([
        "queries": JSONSchema.array(JSONSchema.string("A search."), maxItems: 5),
    ]))
    let ok = #"{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"{\"queries\":[\"Tumalo Falls trail\"]}"}],"stop_reason":"end_turn","usage":{"input_tokens":1200,"output_tokens":300}}"#

    @Test func asksForJSONInTheSchemaAndReturnsTheText() async throws {
        let poster = FakePoster([(200, ok)])
        let meter = Meter()
        let model = AnthropicModel(apiKey: "test-key", poster: poster, onUsage: { meter.total = meter.total + $0 })
        let data = try await model.respond(instructions: "Research.", prompt: "Plan.", schema: schema)
        #expect(String(decoding: data, as: UTF8.self) == #"{"queries":["Tumalo Falls trail"]}"#)

        let body = try #require(poster.bodies.first)
        #expect(body["model"] == .string("claude-haiku-5-5"))
        #expect(body["system"] == .string("Research."))
        #expect(body["temperature"] == nil)                      // rejected by current models
        let sent = try JSONEncoder().encode(body["output_config"])
        let text = String(decoding: sent, as: UTF8.self)
        #expect(text.contains(#""type":"json_schema""#))
        #expect(!text.contains("maxItems"))                      // not accepted in structured output
        #expect(text.contains(#""additionalProperties":false"#))
        #expect(poster.headers.first?["x-api-key"] == "test-key")
        #expect(poster.headers.first?["anthropic-version"] == "2026-10-21")
        #expect(meter.total == ModelUsage(calls: 1, inputTokens: 1200, outputTokens: 300))
        #expect(abs(AnthropicModel.haikuPrice.dollars(meter.total) - 0.00027) < 1e-9)
    }

    @Test func sonnetAndOpusAskForTheServerSideFallbackAndHaveTheirOwnPrices() async throws {
        for (id, price) in [(AnthropicModel.sonnetID, 0.0054), (AnthropicModel.opusID, 0.0108)] {
            let poster = FakePoster([(200, ok)])
            _ = try await AnthropicModel(model: id, apiKey: "test-key", poster: poster).respond(instructions: "Research.", prompt: "Plan.", schema: schema)
            let body = try #require(poster.bodies.first)
            #expect(body["model"] == .string(id))
            #expect(body["fallbacks"] == .string("default"))
            #expect(poster.headers.first?["anthropic-beta"] == "server-side-fallback-2026-07-01")
            let dollars = try #require(AnthropicModel.price(of: id)).dollars(ModelUsage(calls: 1, inputTokens: 1200, outputTokens: 300))
            #expect(abs(dollars - price) < 1e-9)
        }
        // Haiku has no server-side fallback, and a model the app doesn't know has no price.
        let poster = FakePoster([(200, ok)])
        _ = try await AnthropicModel(apiKey: "test-key", poster: poster).respond(instructions: "Research.", prompt: "Plan.", schema: schema)
        #expect(poster.bodies.first?["fallbacks"] == nil)
        #expect(AnthropicModel.price(of: "claude-something-else") == nil)
    }

    @Test func aBadKeyIsUnavailableWithTheApisMessage() async {
        let poster = FakePoster([(401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#)])
        await #expect(throws: ResearchModelError.unavailable("Anthropic API 401: invalid x-api-key")) {
            _ = try await AnthropicModel(apiKey: "bad", poster: poster).respond(instructions: "", prompt: "", schema: schema)
        }
        #expect(poster.bodies.count == 1)                        // not retried
    }

    @Test func aRefusalAndACutOffReplyAreNotAnswers() async {
        let refusal = #"{"content":[],"stop_reason":"refusal","usage":{"input_tokens":10,"output_tokens":0}}"#
        await #expect(throws: ResearchModelError.unavailable("the model declined this request")) {
            _ = try await AnthropicModel(apiKey: "k", poster: FakePoster([(200, refusal)])).respond(instructions: "", prompt: "", schema: schema)
        }
        let cut = #"{"content":[{"type":"text","text":"{\"queries\":["}],"stop_reason":"max_tokens","usage":{"input_tokens":10,"output_tokens":16000}}"#
        await #expect(throws: ResearchModelError.invalidOutput("reply cut off at max_tokens")) {
            _ = try await AnthropicModel(apiKey: "k", poster: FakePoster([(200, cut)])).respond(instructions: "", prompt: "", schema: schema)
        }
    }

    @Test func withoutAKeyNothingIsSent() async {
        let poster = FakePoster([])
        await #expect(throws: ResearchModelError.unavailable("no Anthropic API key")) {
            _ = try await AnthropicModel(apiKey: "", poster: poster).respond(instructions: "", prompt: "", schema: schema)
        }
        #expect(poster.bodies.isEmpty)
    }
}

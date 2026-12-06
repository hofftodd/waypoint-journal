import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Token counts a model reported for its requests.
public struct ModelUsage: Codable, Hashable, Sendable {
    public var calls: Int
    public var inputTokens: Int
    public var outputTokens: Int

    public init(calls: Int = 0, inputTokens: Int = 0, outputTokens: Int = 0) {
        self.calls = calls; self.inputTokens = inputTokens; self.outputTokens = outputTokens
    }

    public static func + (a: ModelUsage, b: ModelUsage) -> ModelUsage {
        ModelUsage(calls: a.calls + b.calls, inputTokens: a.inputTokens + b.inputTokens, outputTokens: a.outputTokens + b.outputTokens)
    }
    public static func - (a: ModelUsage, b: ModelUsage) -> ModelUsage {
        ModelUsage(calls: a.calls - b.calls, inputTokens: a.inputTokens - b.inputTokens, outputTokens: a.outputTokens - b.outputTokens)
    }
}

/// US dollars per million tokens.
public struct ModelPrice: Hashable, Sendable {
    public var input: Double
    public var output: Double

    public init(input: Double, output: Double) { self.input = input; self.output = output }

    public func dollars(_ usage: ModelUsage) -> Double {
        Double(usage.inputTokens) / 1e6 * input + Double(usage.outputTokens) / 1e6 * output
    }
}

/// Claude through Anthropic's Messages API (docs/models.md). Off unless the user adds a key
/// and picks it for a job: it's the one model here that costs money. Raw HTTP, because
/// there's no official Swift SDK. Structured output through `output_config.format`;
/// thinking is left at the model's default.
public struct AnthropicModel: ResearchModel {
    /// Claude Haiku 5.5 and its price for prompts up to 100K tokens (chunks here stay under).
    public static let haikuID = "claude-haiku-5-5"
    public static let haikuPrice = ModelPrice(input: 0.10, output: 0.50)
    /// The larger models: about 17 and 36 times Haiku's cost for a day (docs/models.md).
    public static let sonnetID = "claude-sonnet-5-5"
    public static let sonnetPrice = ModelPrice(input: 2.00, output: 10.00)
    public static let opusID = "claude-opus-5-5"
    public static let opusPrice = ModelPrice(input: 4.00, output: 20.00)

    /// The price of a model this app can call, or nil for one it doesn't know.
    public static func price(of model: String) -> ModelPrice? {
        [haikuID: haikuPrice, sonnetID: sonnetPrice, opusID: opusPrice][model]
    }

    public var model: String
    public var apiKey: String
    /// Left nil, the model's own default applies (medium on Haiku 5.5).
    public var effort: String?
    /// Ask the API to re-run a request its safety classifiers decline on the fallback model
    /// Anthropic recommends (`fallbacks: "default"`). For models that have server-side
    /// fallback (Sonnet 5.5, Opus); Haiku 5.5 has none.
    public var serverFallback = false
    public var poster: any HTTPPoster
    /// Called with each reply's token counts, for showing what it cost.
    public var onUsage: (@Sendable (ModelUsage) -> Void)?

    public init(model: String = AnthropicModel.haikuID, apiKey: String, effort: String? = nil,
                poster: any HTTPPoster = URLSessionPoster(), onUsage: (@Sendable (ModelUsage) -> Void)? = nil) {
        self.model = model; self.apiKey = apiKey; self.effort = effort; self.poster = poster; self.onUsage = onUsage
        // Sonnet and Opus can decline a request and have a server-side fallback; Haiku has none.
        serverFallback = model != Self.haikuID
    }

    public var id: String { "anthropic:" + model + (effort.map { "@" + $0 } ?? "") }

    /// Chunks of at most 64K tokens: a whole page in one piece nearly always, and inside the
    /// lower price tier.
    public func contextTokens() async throws -> Int { 64_000 }

    public func respond(instructions: String, prompt: String, schema: JSONSchema) async throws -> Data {
        guard !apiKey.isEmpty else { throw ResearchModelError.unavailable("no Anthropic API key") }
        var outputConfig: [String: JSONValue] = [
            "format": .object(["type": .string("json_schema"), "schema": Self.supported(schema.root)]),
        ]
        if let effort { outputConfig["effort"] = .string(effort) }
        var request: [String: JSONValue] = [
            "model": .string(model),
            "max_tokens": .number(16_000),
            "system": .string(instructions),
            "messages": .array([.object(["role": .string("user"), "content": .string(prompt)])]),
            "output_config": .object(outputConfig),
        ]
        var headers = ["content-type": "application/json", "x-api-key": apiKey, "anthropic-version": "2026-10-21"]
        if serverFallback {
            request["fallbacks"] = .string("default")
            headers["anthropic-beta"] = "server-side-fallback-2026-07-01"
        }
        let body = try JSONEncoder().encode(JSONValue.object(request))
        let url = URL(string: "https://api.anthropic.com/v1/messages")!

        var reply: (status: Int, body: Data) = (0, Data())
        for attempt in 0..<4 {
            do {
                reply = try await poster.post(url, body: body, headers: headers, timeout: 300)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                reply = (0, Data("\(error)".utf8))
            }
            // Rate limits, overload and server errors are worth another try; nothing else is.
            guard reply.status == 0 || reply.status == 429 || reply.status >= 500 else { break }
            if attempt < 3 { try await Task.sleep(for: .seconds(Double(attempt + 1) * 4)) }
        }
        guard reply.status == 200 else {
            let message = (try? JSONDecoder().decode(ErrorReply.self, from: reply.body))?.error.message
                ?? String(decoding: reply.body.prefix(300), as: UTF8.self)
            // Still rate limited or overloaded after the retries above: wait, don't give up.
            if reply.status == 429 || reply.status == 503 || reply.status == 529 {
                throw ResearchModelError.busy("Anthropic API \(reply.status): \(message)")
            }
            throw ResearchModelError.unavailable("Anthropic API \(reply.status): \(message)")
        }
        guard let message = try? JSONDecoder().decode(Message.self, from: reply.body) else {
            throw ResearchModelError.invalidOutput("unreadable reply from the Anthropic API")
        }
        onUsage?(ModelUsage(calls: 1,
                            inputTokens: message.usage.input_tokens + (message.usage.cache_creation_input_tokens ?? 0)
                                + (message.usage.cache_read_input_tokens ?? 0),
                            outputTokens: message.usage.output_tokens))
        switch message.stop_reason {
        case "refusal": throw ResearchModelError.unavailable("the model declined this request")
        case "max_tokens": throw ResearchModelError.invalidOutput("reply cut off at max_tokens")
        default: break
        }
        guard let text = message.content.first(where: { $0.type == "text" })?.text else {
            throw ResearchModelError.invalidOutput("no text in the reply")
        }
        return Data(text.utf8)
    }

    /// The schema without what structured output doesn't take (array length limits).
    static func supported(_ value: JSONValue) -> JSONValue {
        switch value {
        case .object(let node):
            var out: [String: JSONValue] = [:]
            for (key, child) in node where !["maxItems", "minItems"].contains(key) { out[key] = supported(child) }
            return .object(out)
        case .array(let items): return .array(items.map(supported))
        default: return value
        }
    }

    private struct Message: Decodable {
        struct Block: Decodable { var type: String; var text: String? }
        struct Tokens: Decodable {
            var input_tokens: Int
            var output_tokens: Int
            var cache_creation_input_tokens: Int?
            var cache_read_input_tokens: Int?
        }
        var content: [Block]
        var stop_reason: String?
        var usage: Tokens
    }

    private struct ErrorReply: Decodable {
        struct Detail: Decodable { var message: String }
        var error: Detail
    }
}

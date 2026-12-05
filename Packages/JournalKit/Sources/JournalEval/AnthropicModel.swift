import Foundation
import JournalCore

/// Token counts a model reported, for costing a run.
struct Usage: Codable, Sendable {
    var calls = 0
    var inputTokens = 0
    var outputTokens = 0

    static func - (a: Usage, b: Usage) -> Usage {
        Usage(calls: a.calls - b.calls, inputTokens: a.inputTokens - b.inputTokens, outputTokens: a.outputTokens - b.outputTokens)
    }
    static func + (a: Usage, b: Usage) -> Usage {
        Usage(calls: a.calls + b.calls, inputTokens: a.inputTokens + b.inputTokens, outputTokens: a.outputTokens + b.outputTokens)
    }
}

/// US dollars per million tokens.
struct Price: Sendable {
    var input: Double
    var output: Double

    func dollars(_ usage: Usage) -> Double {
        Double(usage.inputTokens) / 1e6 * input + Double(usage.outputTokens) / 1e6 * output
    }
}

/// A model that counts what it used.
protocol MeteredModel: ResearchModel {
    var price: Price { get }
    func usage() -> Usage
}

/// Claude through the Messages API, for comparison only: the app itself never calls
/// Anthropic. Raw HTTP because there's no official Swift SDK. Structured output through
/// `output_config.format`; thinking is left at the model's default (adaptive).
final class AnthropicModel: MeteredModel, @unchecked Sendable {
    /// Claude Haiku 5.5, for prompts up to 100K tokens (the chunks here stay well under).
    static let haiku = (id: "claude-haiku-5-5", price: Price(input: 0.10, output: 0.50))

    let model: String
    let price: Price
    let apiKey: String
    /// Left unset, the model's own default applies (medium on Haiku 5.5).
    let effort: String?
    private let poster = URLSessionPoster()
    private let lock = NSLock()
    private var total = Usage()

    init(model: String, price: Price, apiKey: String, effort: String? = nil) {
        self.model = model; self.price = price; self.apiKey = apiKey; self.effort = effort
    }

    var id: String { "anthropic:" + model + (effort.map { "@" + $0 } ?? "") }

    /// Chunks of at most 64K tokens: a whole page in one piece nearly always, and inside
    /// the lower price tier.
    func contextTokens() async throws -> Int { 64_000 }

    func usage() -> Usage { lock.withLock { total } }

    func respond(instructions: String, prompt: String, schema: JSONSchema) async throws -> Data {
        var outputConfig: [String: JSONValue] = [
            "format": .object(["type": .string("json_schema"), "schema": Self.supported(schema.root)]),
        ]
        if let effort { outputConfig["effort"] = .string(effort) }
        let body = try JSONEncoder().encode(JSONValue.object([
            "model": .string(model),
            "max_tokens": .number(16_000),
            "system": .string(instructions),
            "messages": .array([.object(["role": .string("user"), "content": .string(prompt)])]),
            "output_config": .object(outputConfig),
        ]))
        let headers = ["content-type": "application/json", "x-api-key": apiKey, "anthropic-version": "2026-10-21"]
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
            try await Task.sleep(for: .seconds(Double(attempt + 1) * 4))
        }
        guard reply.status == 200 else {
            let message = (try? JSONDecoder().decode(ErrorReply.self, from: reply.body))?.error.message
                ?? String(decoding: reply.body.prefix(300), as: UTF8.self)
            throw ResearchModelError.unavailable("Anthropic API \(reply.status): \(message)")
        }
        let message = try JSONDecoder().decode(Message.self, from: reply.body)
        lock.withLock {
            total.calls += 1
            total.inputTokens += message.usage.input_tokens + (message.usage.cache_creation_input_tokens ?? 0) + (message.usage.cache_read_input_tokens ?? 0)
            total.outputTokens += message.usage.output_tokens
        }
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

/// A key from the environment, or else from the login keychain, so it never has to be
/// typed into a command line or a chat. Add one with:
///   security add-generic-password -U -a "$USER" -s <service> -w
func secret(environment: String, keychainService: String) -> String? {
    if let value = ProcessInfo.processInfo.environment[environment], !value.isEmpty { return value }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    process.arguments = ["find-generic-password", "-s", keychainService, "-w"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = Pipe()
    guard (try? process.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    return process.terminationStatus == 0 && !value.isEmpty ? value : nil
}

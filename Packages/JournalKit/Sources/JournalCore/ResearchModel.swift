import Foundation

/// Any JSON value. Used for JSON Schemas and for model output we haven't decoded yet.
public indirect enum JSONValue: Codable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        case .null: try c.encodeNil()
        }
    }
}

/// A JSON Schema (the subset structured output needs: object, array, string, number,
/// integer, boolean, enum, required, descriptions). Build with the static helpers.
public struct JSONSchema: Codable, Hashable, Sendable {
    public var name: String
    public var root: JSONValue

    public init(name: String, root: JSONValue) { self.name = name; self.root = root }

    public static func object(_ properties: [String: JSONValue], required: [String]? = nil, description: String? = nil) -> JSONValue {
        var o: [String: JSONValue] = [
            "type": .string("object"),
            "properties": .object(properties),
            "required": .array((required ?? properties.keys.sorted()).map(JSONValue.string)),
            "additionalProperties": .bool(false),
        ]
        if let description { o["description"] = .string(description) }
        return .object(o)
    }

    public static func array(_ items: JSONValue, maxItems: Int? = nil, description: String? = nil) -> JSONValue {
        var o: [String: JSONValue] = ["type": .string("array"), "items": items]
        if let maxItems { o["maxItems"] = .number(Double(maxItems)) }
        if let description { o["description"] = .string(description) }
        return .object(o)
    }

    public static func string(_ description: String? = nil, enum values: [String]? = nil) -> JSONValue {
        var o: [String: JSONValue] = ["type": .string("string")]
        if let values { o["enum"] = .array(values.map(JSONValue.string)) }
        if let description { o["description"] = .string(description) }
        return .object(o)
    }

    public static func number(_ description: String? = nil, nullable: Bool = false) -> JSONValue {
        var o: [String: JSONValue] = ["type": nullable ? .array([.string("number"), .string("null")]) : .string("number")]
        if let description { o["description"] = .string(description) }
        return .object(o)
    }

    public static func integer(_ description: String? = nil) -> JSONValue {
        var o: [String: JSONValue] = ["type": .string("integer")]
        if let description { o["description"] = .string(description) }
        return .object(o)
    }

    public static func boolean(_ description: String? = nil) -> JSONValue {
        var o: [String: JSONValue] = ["type": .string("boolean")]
        if let description { o["description"] = .string(description) }
        return .object(o)
    }
}

public enum ResearchModelError: Error, Equatable, Sendable {
    /// The model isn't usable right now (no Apple Intelligence, server unreachable).
    case unavailable(String)
    /// Out of quota (Private Cloud Compute); try again after the date if known.
    case quotaExceeded(resetAt: Date?)
    /// The reply wasn't JSON matching the schema.
    case invalidOutput(String)
    /// The model is there but turning work away for now (a busy or reserved server, a rate
    /// limit). Worth waiting for: the chain doesn't move on to a lesser model.
    case busy(String)
}

/// One model the research pipeline and writer can use (docs/plan.md, Discovery → Models).
public protocol ResearchModel: Sendable {
    /// "apple.pcc", "apple.device", "openai:qwen3.8-flash-next".
    var id: String { get }
    /// Context window in tokens; the pipeline sizes text chunks from it.
    func contextTokens() async throws -> Int
    /// One structured step: JSON matching `schema`.
    func respond(instructions: String, prompt: String, schema: JSONSchema) async throws -> Data
}

/// Tries models in order. Moves to the next on any `ResearchModelError` or a network error;
/// reports which model answered.
public struct ResearchModelChain: Sendable {
    public var models: [any ResearchModel]
    public init(_ models: [any ResearchModel]) { self.models = models }

    public func respond(instructions: String, prompt: String, schema: JSONSchema) async throws -> (data: Data, modelID: String) {
        var lastError: (any Error)?
        for model in models {
            do {
                let data = try await model.respond(instructions: instructions, prompt: prompt, schema: schema)
                return (data, model.id)
            } catch is CancellationError {
                throw CancellationError()
            } catch ResearchModelError.busy(let why) {
                // The model the user wants is busy, not gone: wait for it.
                throw ResearchModelError.busy(why)
            } catch {
                lastError = error
            }
        }
        throw lastError ?? ResearchModelError.unavailable("no models configured")
    }

    /// The smallest context among models: a size that fits whichever model answers. Page
    /// reading doesn't use it (`DiscoverySteps.read` sizes chunks per model).
    public func contextTokens() async -> Int {
        var smallest = Int.max
        for model in models {
            if let n = try? await model.contextTokens() { smallest = min(smallest, n) }
        }
        return smallest == .max ? 4096 : smallest
    }
}

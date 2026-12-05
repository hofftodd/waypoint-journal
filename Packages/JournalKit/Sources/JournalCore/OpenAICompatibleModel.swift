import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// POSTs a JSON body and reports the status and the raw body. A transport so tests never
/// need a network.
public protocol HTTPPoster: Sendable {
    func post(_ url: URL, body: Data, headers: [String: String],
              timeout: TimeInterval) async throws -> (status: Int, body: Data)
}

/// The production poster. A response that isn't HTTP (a proxy, an odd redirect) reports status 0.
public struct URLSessionPoster: HTTPPoster {
    public var session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    public func post(_ url: URL, body: Data, headers: [String: String],
                     timeout: TimeInterval) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = timeout
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        let (data, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

/// The user's own model server (ai-swap) as a `ResearchModel`: any OpenAI-compatible
/// `POST /v1/chat/completions`, reached by LAN name first and Tailscale name next.
/// URLSession only, so it builds and runs on Linux (docs/plan.md, Discovery → Models).
public struct OpenAICompatibleModel: ResearchModel {
    /// Base URLs in priority order; the first that answers wins.
    public var baseURLs: [URL]
    public var model: String        // "qwen3.8-flash-next"
    public var apiKey: String?      // from the Keychain; nil or empty sends no Authorization
    /// Context window in tokens, what `contextTokens()` reports.
    public var contextWindow: Int
    /// Long, because local models take minutes for one step.
    public var timeout: TimeInterval
    public var poster: any HTTPPoster

    public init(baseURLs: [URL], model: String, apiKey: String?, contextTokens: Int = 32_768,
                timeout: TimeInterval = 600, poster: any HTTPPoster = URLSessionPoster()) {
        self.baseURLs = baseURLs
        self.model = model
        self.apiKey = apiKey
        self.contextWindow = contextTokens
        self.timeout = timeout
        self.poster = poster
    }

    public var id: String { "openai:" + model }

    public func contextTokens() async throws -> Int { contextWindow }

    public func respond(instructions: String, prompt: String, schema: JSONSchema) async throws -> Data {
        var tried: [String] = []
        var lastFailure: String?
        for base in baseURLs {
            tried.append(base.absoluteString)
            let url = Self.endpoint(base)
            let reply: (status: Int, body: Data)
            do {
                reply = try await poster.post(url,
                                              body: try requestBody(instructions: instructions, prompt: prompt,
                                                                    schema: schema, withResponseFormat: true),
                                              headers: requestHeaders, timeout: timeout)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastFailure = error.localizedDescription
                continue        // connection refused, timeout, DNS: the next base URL
            }
            // Any status means the server is there, so this is its answer.
            return try await answer(reply, at: url, instructions: instructions, prompt: prompt, schema: schema)
        }
        // Say why, not only where: "could not connect" and "a secure connection is required"
        // need different fixes.
        throw ResearchModelError.unavailable("no model server answered at \(tried.joined(separator: ", "))"
                                             + (lastFailure.map { " (\($0))" } ?? ""))
    }

    /// A server address as the user typed it, made into a base URL: "studio.local:8080"
    /// gets "http://", and a trailing "/" or "/v1" is dropped (the path is added per request).
    /// Nil for something that isn't an address.
    public static func baseURL(from text: String) -> URL? {
        var address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return nil }
        if !address.lowercased().hasPrefix("http://") && !address.lowercased().hasPrefix("https://") { address = "http://" + address }
        while address.hasSuffix("/") { address.removeLast() }
        if address.lowercased().hasSuffix("/v1") { address.removeLast(3) }
        guard let url = URL(string: address), let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    // MARK: - Request

    private static func endpoint(_ base: URL) -> URL {
        base.appendingPathComponent("v1").appendingPathComponent("chat").appendingPathComponent("completions")
    }

    private var requestHeaders: [String: String] {
        var headers = ["Content-Type": "application/json"]
        if let apiKey, !apiKey.isEmpty { headers["Authorization"] = "Bearer \(apiKey)" }
        return headers
    }

    /// Without `response_format` the schema goes in the system message instead.
    private func requestBody(instructions: String, prompt: String, schema: JSONSchema,
                             withResponseFormat: Bool) throws -> Data {
        let system = withResponseFormat ? instructions : Self.instructionsWithSchema(instructions, schema: schema)
        var body: [String: JSONValue] = [
            "model": .string(model),
            "messages": .array([
                .object(["role": .string("system"), "content": .string(system)]),
                .object(["role": .string("user"), "content": .string(prompt)]),
            ]),
            "temperature": .number(0.2),
        ]
        if withResponseFormat {
            body["response_format"] = .object([
                "type": .string("json_schema"),
                "json_schema": .object([
                    "name": .string(schema.name),
                    "schema": schema.root,
                    "strict": .bool(true),
                ]),
            ])
        }
        return try JSONEncoder().encode(JSONValue.object(body))
    }

    private static func instructionsWithSchema(_ instructions: String, schema: JSONSchema) -> String {
        let text = (try? JSONEncoder().encode(schema.root)).flatMap { String(data: $0, encoding: .utf8) }
            ?? "{}"
        return "\(instructions)\n\nReply with only a JSON object matching this JSON Schema:\n\(text)"
    }

    // MARK: - Reply

    /// One server's answer. Only a transport error moves on to the next URL.
    private func answer(_ reply: (status: Int, body: Data), at url: URL, instructions: String,
                        prompt: String, schema: JSONSchema) async throws -> Data {
        if (200..<300).contains(reply.status) {
            return try Self.jsonObject(in: try Self.content(of: reply.body), schema: schema)
        }
        if reply.status == 401 || reply.status == 403 {
            throw ResearchModelError.unavailable("authentication failed")
        }
        // A server that doesn't implement response_format: ask once more with the schema in the prompt.
        if (reply.status == 400 || reply.status == 422), Self.rejectsResponseFormat(reply.body) {
            let retry = try? await poster.post(
                url,
                body: try requestBody(instructions: instructions, prompt: prompt, schema: schema,
                                      withResponseFormat: false),
                headers: requestHeaders, timeout: timeout
            )
            guard let retry else { throw ResearchModelError.unavailable("no answer from \(url.absoluteString)") }
            guard (200..<300).contains(retry.status) else {
                throw ResearchModelError.unavailable(Self.failure(retry.status, retry.body))
            }
            return try Self.jsonObject(in: try Self.content(of: retry.body), schema: schema)
        }
        // Busy or reserved (ai-swap answers 503 while a benchmark holds the machine), or rate
        // limited: the server is fine, so this is worth waiting for.
        if reply.status == 503 || reply.status == 429 {
            throw ResearchModelError.busy(Self.failure(reply.status, reply.body))
        }
        throw ResearchModelError.unavailable(Self.failure(reply.status, reply.body))
    }

    /// What went wrong, in the server's own words when it gives any: "studio is reserved by
    /// a benchmark run; try again later (HTTP 503)" says what to do, "HTTP 503" doesn't.
    static func failure(_ status: Int, _ body: Data) -> String {
        struct Reply: Decodable {
            struct Detail: Decodable { var message: String? }
            var error: Detail?
            var message: String?
        }
        struct Plain: Decodable { var error: String? }
        let said = (try? JSONDecoder().decode(Reply.self, from: body)).flatMap { $0.error?.message ?? $0.message }
            ?? (try? JSONDecoder().decode(Plain.self, from: body))?.error
        guard let said = said?.trimmingCharacters(in: .whitespacesAndNewlines), !said.isEmpty else { return "HTTP \(status)" }
        return "\(said.prefix(300)) (HTTP \(status))"
    }

    private static func rejectsResponseFormat(_ body: Data) -> Bool {
        let text = String(decoding: body, as: UTF8.self).lowercased()
        return text.contains("response_format") || text.contains("json_schema")
    }

    private struct ChatReply: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message?
        }
        let choices: [Choice]?
    }

    /// `choices[0].message.content`.
    private static func content(of body: Data) throws -> String {
        let reply = try? JSONDecoder().decode(ChatReply.self, from: body)
        guard let text = reply?.choices?.first?.message?.content, !text.isEmpty else {
            throw ResearchModelError.invalidOutput("reply had no message content")
        }
        return text
    }

    /// The first complete top-level JSON object in the reply, checked lightly against the
    /// schema: servers that ignore `response_format` wrap the JSON in prose and fences.
    private static func jsonObject(in text: String, schema: JSONSchema) throws -> Data {
        guard let slice = firstJSONObject(in: stripCodeFence(text)) else {
            throw ResearchModelError.invalidOutput("no JSON object in the reply")
        }
        let data = Data(slice.utf8)
        guard case .object(let fields)? = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw ResearchModelError.invalidOutput("the JSON object did not parse")
        }
        for key in requiredKeys(of: schema.root) where fields[key] == nil {
            throw ResearchModelError.invalidOutput("missing required key \"\(key)\"")
        }
        return data
    }

    /// A fence may sit around the whole reply, with or without a language tag.
    private static func stripCodeFence(_ text: String) -> Substring {
        var result = text[...].trimmingCharacters(in: .whitespacesAndNewlines)[...]
        if result.hasPrefix("```") {
            let rest = result.dropFirst(3)
            result = rest.firstIndex(of: "\n").map { rest[$0...] } ?? rest
        }
        if result.hasSuffix("```") { result = result.dropLast(3) }
        return result
    }

    /// Braces counted outside strings, so a "}" inside a value doesn't close the object.
    private static func firstJSONObject(in text: Substring) -> Substring? {
        var depth = 0
        var inString = false
        var escaped = false
        var start: Substring.Index?
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            if inString {
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" { inString = false }
            } else if c == "\"" {
                inString = true
            } else if c == "{" {
                if depth == 0 { start = i }
                depth += 1
            } else if c == "}", depth > 0, let opened = start {
                depth -= 1
                if depth == 0 { return text[opened...i] }
            }
            i = text.index(after: i)
        }
        return nil
    }

    private static func requiredKeys(of root: JSONValue) -> [String] {
        guard case .object(let node) = root, case .array(let keys) = node["required"] else { return [] }
        return keys.compactMap { key in
            guard case .string(let name) = key else { return nil }
            return name
        }
    }
}

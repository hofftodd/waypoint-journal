import Foundation
import FoundationModels
import JournalCore

/// Apple's models as `ResearchModel`s (docs/plan.md, Discovery → Models):
/// Private Cloud Compute first, then on device. Both take the pipeline's JSON Schema,
/// converted to a `DynamicGenerationSchema`, and return the generated content as JSON.
public struct AppleResearchModel: ResearchModel {
    public enum Kind: Sendable { case privateCloudCompute, onDevice }

    public let kind: Kind
    public init(_ kind: Kind) { self.kind = kind }

    public var id: String { kind == .privateCloudCompute ? "apple.pcc" : "apple.device" }

    /// Whether this build carries `com.apple.developer.private-cloud-compute`. Creating a
    /// `PrivateCloudComputeLanguageModel` without it is a fatal error, not a thrown one, so
    /// the model is never touched unless the app's Info.plist says the entitlement is there
    /// (`WaypointPrivateCloudCompute`, set in project.yml alongside the entitlement).
    public static var privateCloudComputeEntitled: Bool {
        Bundle.main.object(forInfoDictionaryKey: "WaypointPrivateCloudCompute") as? Bool == true
    }

    public func contextTokens() async throws -> Int {
        switch kind {
        case .privateCloudCompute:
            guard Self.privateCloudComputeEntitled else { throw ResearchModelError.unavailable("Private Cloud Compute not enabled for this build") }
            return try await PrivateCloudComputeLanguageModel().contextSize
        case .onDevice: return SystemLanguageModel.default.contextSize
        }
    }

    public func respond(instructions: String, prompt: String, schema: JSONSchema) async throws -> Data {
        let generationSchema: GenerationSchema
        do {
            var dependencies: [DynamicGenerationSchema] = []
            let root = try Self.dynamicSchema(schema.root, name: schema.name, dependencies: &dependencies)
            generationSchema = try GenerationSchema(root: root, dependencies: dependencies)
        } catch {
            throw ResearchModelError.invalidOutput("schema not supported: \(error)")
        }
        do {
            let session: LanguageModelSession
            switch kind {
            case .privateCloudCompute:
                guard Self.privateCloudComputeEntitled else { throw ResearchModelError.unavailable("Private Cloud Compute not enabled for this build") }
                let model = PrivateCloudComputeLanguageModel()
                guard model.isAvailable else { throw ResearchModelError.unavailable("Private Cloud Compute unavailable") }
                if case .limitReached = model.quotaUsage.status {
                    throw ResearchModelError.quotaExceeded(resetAt: model.quotaUsage.resetDate)
                }
                session = LanguageModelSession(model: model, instructions: instructions)
            case .onDevice:
                guard case .available = SystemLanguageModel.default.availability else {
                    throw ResearchModelError.unavailable("Apple Intelligence unavailable on this device")
                }
                session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
            }
            // A ceiling on the reply: left alone, the on-device model sometimes writes until
            // its 8K window is full, and the whole request fails (two days in the first
            // model comparison lost all their research that way).
            let response = try await session.respond(to: prompt, schema: generationSchema,
                                                     options: GenerationOptions(maximumResponseTokens: 2_000))
            return Data(response.content.jsonString.utf8)
        } catch let error as ResearchModelError {
            throw error
        } catch let error as PrivateCloudComputeLanguageModel.Error {
            if case .quotaLimitReached = error { throw ResearchModelError.quotaExceeded(resetAt: nil) }
            throw ResearchModelError.unavailable(String(describing: error))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Guardrails, context overflow, unsupported language: let the chain try the next model.
            throw ResearchModelError.unavailable(String(describing: error))
        }
    }

    /// JSON Schema subset → `DynamicGenerationSchema`. Nested objects get path-based names,
    /// since generation schemas must name every object.
    static func dynamicSchema(_ value: JSONValue, name: String, dependencies: inout [DynamicGenerationSchema]) throws -> DynamicGenerationSchema {
        guard case .object(let node) = value else { throw ResearchModelError.invalidOutput("schema node is not an object") }
        let description: String? = if case .string(let d) = node["description"] { d } else { nil }
        if case .array(let values) = node["enum"] {
            let choices = values.compactMap { if case .string(let s) = $0 { s } else { nil } }
            return DynamicGenerationSchema(name: name, description: description, anyOf: choices)
        }
        let type: String = switch node["type"] {
        case .string(let t): t
        case .array(let ts): ts.compactMap { if case .string(let t) = $0, t != "null" { t } else { nil } }.first ?? "string"
        default: "string"
        }
        switch type {
        case "object":
            guard case .object(let properties) = node["properties"] else {
                return DynamicGenerationSchema(name: name, description: description, properties: [])
            }
            let required: Set<String> = if case .array(let r) = node["required"] {
                Set(r.compactMap { if case .string(let s) = $0 { s } else { nil } })
            } else { [] }
            let props = try properties.keys.sorted().map { key in
                let propDescription: String? = if case .object(let p) = properties[key], case .string(let d) = p["description"] { d } else { nil }
                return DynamicGenerationSchema.Property(
                    name: key,
                    description: propDescription,
                    schema: try dynamicSchema(properties[key]!, name: "\(name)_\(key)", dependencies: &dependencies),
                    isOptional: !required.contains(key) || isNullable(properties[key]!)
                )
            }
            return DynamicGenerationSchema(name: name, description: description, properties: props)
        case "array":
            let items = try dynamicSchema(node["items"] ?? .object(["type": .string("string")]), name: "\(name)_item", dependencies: &dependencies)
            let maxItems: Int? = if case .number(let n) = node["maxItems"] { Int(n) } else { nil }
            return DynamicGenerationSchema(arrayOf: items, maximumElements: maxItems)
        case "number": return DynamicGenerationSchema(type: Double.self)
        case "integer": return DynamicGenerationSchema(type: Int.self)
        case "boolean": return DynamicGenerationSchema(type: Bool.self)
        default: return DynamicGenerationSchema(type: String.self)
        }
    }

    private static func isNullable(_ value: JSONValue) -> Bool {
        guard case .object(let node) = value, case .array(let types) = node["type"] else { return false }
        return types.contains(.string("null"))
    }
}

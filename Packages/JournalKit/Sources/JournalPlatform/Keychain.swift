import Foundation
import Security
import JournalCore

/// Small Keychain wrapper for secrets such as the model server's API key. Items are
/// synchronizable, so iCloud Keychain carries the key to the user's other devices.
public enum Keychain {
    private static let service = "com.hoffmannet.WaypointJournal"

    public static func set(_ value: String?, for account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecAttrSynchronizable as String: true]
        SecItemDelete(query as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    public static func get(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// User settings for AI and capture (docs/plan.md, Discovery → Models; Battery).
public struct IntelligenceSettings: Codable, Sendable, Equatable {
    public enum DiscoveryMode: String, Codable, Sendable, CaseIterable { case off, askFirst, automatic }

    public var discovery: DiscoveryMode = .automatic
    public var useApplePCC = true
    public var useAppleOnDevice = true
    public var useOwnServer = false
    /// Put the user's own models first.
    public var preferOwnServer = false
    /// LAN name first, Tailscale MagicDNS name next.
    public var serverURLs: [String] = ["http://studio.local:8080"]
    public var serverModel = "qwen3.8-flash-next"
    /// The server model's context window in tokens; pages are cut to fit it.
    public var serverContextTokens = 32_768
    /// Which model does each job (docs/models.md). A job not listed is automatic.
    public var jobModels: [String: ModelChoice] = [:]
    /// When the chosen model can't be reached, use Apple's on-device model rather than
    /// wait (research then retries later; the activity and summary fall back to rules).
    public var fallBackToDevice = true
    public var capture: CaptureLevel = .placesOnly
    public var stopRecordingAtBattery = 0.20
    /// Read workouts (type, route, distance, climb, heart rate) from Apple Health.
    public var useHealthWorkouts = true

    public init() {}

    /// Every key is optional, so settings saved by an older build keep their values when a
    /// newer one adds a setting (the synthesized decoder would throw and reset them all).
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = IntelligenceSettings()
        discovery = try c.decodeIfPresent(DiscoveryMode.self, forKey: .discovery) ?? d.discovery
        useApplePCC = try c.decodeIfPresent(Bool.self, forKey: .useApplePCC) ?? d.useApplePCC
        useAppleOnDevice = try c.decodeIfPresent(Bool.self, forKey: .useAppleOnDevice) ?? d.useAppleOnDevice
        useOwnServer = try c.decodeIfPresent(Bool.self, forKey: .useOwnServer) ?? d.useOwnServer
        preferOwnServer = try c.decodeIfPresent(Bool.self, forKey: .preferOwnServer) ?? d.preferOwnServer
        serverURLs = try c.decodeIfPresent([String].self, forKey: .serverURLs) ?? d.serverURLs
        serverModel = try c.decodeIfPresent(String.self, forKey: .serverModel) ?? d.serverModel
        serverContextTokens = try c.decodeIfPresent(Int.self, forKey: .serverContextTokens) ?? d.serverContextTokens
        jobModels = try c.decodeIfPresent([String: ModelChoice].self, forKey: .jobModels) ?? d.jobModels
        fallBackToDevice = try c.decodeIfPresent(Bool.self, forKey: .fallBackToDevice) ?? d.fallBackToDevice
        capture = try c.decodeIfPresent(CaptureLevel.self, forKey: .capture) ?? d.capture
        stopRecordingAtBattery = try c.decodeIfPresent(Double.self, forKey: .stopRecordingAtBattery) ?? d.stopRecordingAtBattery
        useHealthWorkouts = try c.decodeIfPresent(Bool.self, forKey: .useHealthWorkouts) ?? d.useHealthWorkouts
    }

    public static let apiKeyAccount = "model-server-api-key"
    public static let anthropicKeyAccount = "anthropic-api-key"
    static let defaultsKey = "IntelligenceSettings"

    /// This device's settings, with the ones shared through iCloud (`SharedAISettings`) taken
    /// from there when the app has turned sync on. Without iCloud, the copy on this device.
    public static func load(defaults: UserDefaults = .standard,
                            cloud: (any SettingsCloud)? = SettingsSync.cloud) -> IntelligenceSettings {
        var settings = local(defaults)
        if let cloud, let shared = SharedAISettings.read(cloud) { shared.apply(to: &settings) }
        return settings
    }

    /// The copy kept on this device, which is also the fallback when iCloud isn't there.
    static func local(_ defaults: UserDefaults) -> IntelligenceSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let s = try? JSONDecoder().decode(IntelligenceSettings.self, from: data) else { return IntelligenceSettings() }
        return s
    }

    /// Saves on this device, and sends the shared settings to the user's other devices when
    /// they differ from what iCloud already holds (so saving unchanged settings sends nothing).
    public func save(defaults: UserDefaults = .standard, cloud: (any SettingsCloud)? = SettingsSync.cloud, now: Date = .now) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.defaultsKey)
        guard let cloud else { return }
        var mine = SharedAISettings(self)
        if let current = SharedAISettings.read(cloud), current.sameValues(as: mine) { return }
        mine.updatedAt = now
        mine.write(to: cloud)
        defaults.set(now, forKey: SettingsSync.sentKey)
    }

    // MARK: Models

    /// The model the user chose for `job`; automatic when they haven't.
    public func choice(for job: ModelJob) -> ModelChoice { jobModels[job.rawValue] ?? .automatic }

    public mutating func setChoice(_ choice: ModelChoice, for job: ModelJob) {
        jobModels[job.rawValue] = choice == .automatic ? nil : choice
    }

    /// One configured model, or nil when it isn't set up (no key, no address, not in this build).
    public func model(_ choice: ModelChoice) -> (any ResearchModel)? {
        switch choice {
        case .automatic: return nil
        case .appleDevice: return AppleResearchModel(.onDevice)
        case .applePCC: return AppleResearchModel.privateCloudComputeEntitled ? AppleResearchModel(.privateCloudCompute) : nil
        case .ownServer:
            let urls = serverURLs.compactMap(OpenAICompatibleModel.baseURL(from:))
            guard !urls.isEmpty, !serverModel.isEmpty else { return nil }
            return OpenAICompatibleModel(baseURLs: urls, model: serverModel, apiKey: Keychain.get(Self.apiKeyAccount),
                                         contextTokens: max(4_096, serverContextTokens))
        case .claudeHaiku, .claudeSonnet, .claudeOpus:
            guard let id = choice.anthropicModelID, let key = Keychain.get(Self.anthropicKeyAccount), !key.isEmpty else { return nil }
            return AnthropicModel(model: id, apiKey: key, onUsage: { ModelSpend.record($0, model: id) })
        }
    }

    /// The models to try, in order, for `job`. Automatic is Apple's models and the user's
    /// server in the order Settings gives; a chosen model goes first, with the on-device
    /// model behind it when falling back is on.
    public func modelChain(for job: ModelJob) -> ResearchModelChain {
        let choice = choice(for: job)
        guard choice != .automatic, let chosen = model(choice) else { return modelChain() }
        var models = [chosen]
        if fallBackToDevice, choice != .appleDevice { models.append(AppleResearchModel(.onDevice)) }
        return ResearchModelChain(models)
    }

    /// The automatic chain: Apple's models and the user's server.
    public func modelChain() -> ResearchModelChain {
        var apple: [any ResearchModel] = []
        if useApplePCC && AppleResearchModel.privateCloudComputeEntitled { apple.append(AppleResearchModel(.privateCloudCompute)) }
        if useAppleOnDevice { apple.append(AppleResearchModel(.onDevice)) }
        var own: [any ResearchModel] = []
        let urls = serverURLs.compactMap(OpenAICompatibleModel.baseURL(from:))
        if useOwnServer, !urls.isEmpty {
            own.append(OpenAICompatibleModel(baseURLs: urls, model: serverModel, apiKey: Keychain.get(Self.apiKeyAccount),
                                             contextTokens: max(4_096, serverContextTokens)))
        }
        return ResearchModelChain(preferOwnServer ? own + apple : apple + own)
    }
}

/// The three things the journal asks a model to do (docs/models.md).
public enum ModelJob: String, CaseIterable, Sendable, Identifiable {
    case activity, writing, research
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .activity: "Choose the activity"
        case .writing: "Write the summary"
        case .research: "Research the place"
        }
    }
}

/// A model the user can give a job to.
public enum ModelChoice: String, Codable, CaseIterable, Sendable, Identifiable {
    case automatic, appleDevice, applePCC, ownServer, claudeHaiku, claudeSonnet, claudeOpus
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: "Automatic"
        case .appleDevice: "Apple, on this device"
        case .applePCC: "Apple Private Cloud Compute"
        case .ownServer: "My model server"
        case .claudeHaiku: "Claude Haiku (paid)"
        case .claudeSonnet: "Claude Sonnet (paid, about 17× Haiku)"
        case .claudeOpus: "Claude Opus (paid, about 36× Haiku)"
        }
    }

    /// The Anthropic model behind a Claude choice; nil for the others.
    public var anthropicModelID: String? {
        switch self {
        case .claudeHaiku: AnthropicModel.haikuID
        case .claudeSonnet: AnthropicModel.sonnetID
        case .claudeOpus: AnthropicModel.opusID
        default: nil
        }
    }
}

/// What the paid models have cost, by month, on this device (docs/models.md). Token counts
/// come from the API's own replies.
public enum ModelSpend {
    private static let key = "modelSpend"
    /// Replies can land together (two steps on two models); without this, one's spend was lost.
    private static let lock = NSLock()

    public struct Month: Codable, Sendable, Equatable {
        public var usage = ModelUsage()
        public var dollars = 0.0
    }

    static func monthKey(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    public static func record(_ usage: ModelUsage, model: String, at date: Date = .now) {
        guard let price = AnthropicModel.price(of: model) else { return }
        lock.lock()
        defer { lock.unlock() }
        var months = stored()
        var month = months[monthKey(date)] ?? Month()
        month.usage = month.usage + usage
        month.dollars += price.dollars(usage)
        months[monthKey(date)] = month
        UserDefaults.standard.set(try? JSONEncoder().encode(months), forKey: key)
    }

    public static func month(_ date: Date = .now) -> Month { stored()[monthKey(date)] ?? Month() }

    /// Every month with spend, newest first.
    public static func all() -> [(month: String, spend: Month)] {
        stored().sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }

    private static func stored() -> [String: Month] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Month].self, from: $0) } ?? [:]
    }
}

/// Sends one tiny request to a model, for the Test buttons in Settings.
public enum ModelCheck {
    /// "Works (1.2 s)" or what went wrong, in words to show the user.
    public static func run(_ model: (any ResearchModel)?) async -> (ok: Bool, message: String) {
        guard let model else { return (false, "Not set up yet.") }
        let start = ContinuousClock.now
        do {
            _ = try await model.respond(instructions: "Answer in JSON.", prompt: "Say ok.",
                                        schema: JSONSchema(name: "ok", root: JSONSchema.object(["ok": JSONSchema.boolean("true")])))
            let elapsed = ContinuousClock.now - start
            return (true, String(format: "Works (%.1f s).", Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18))
        } catch ResearchModelError.unavailable(let why) {
            return (false, why)
        } catch ResearchModelError.invalidOutput(let why) {
            return (false, "It answered, but not in the form asked for: \(why)")
        } catch ResearchModelError.busy(let why) {
            return (false, "Reached it, but it's busy: \(why)")
        } catch ResearchModelError.quotaExceeded {
            return (false, "Out of quota for now.")
        } catch {
            return (false, error.localizedDescription)
        }
    }
}

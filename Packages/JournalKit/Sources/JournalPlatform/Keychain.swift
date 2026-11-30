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
        capture = try c.decodeIfPresent(CaptureLevel.self, forKey: .capture) ?? d.capture
        stopRecordingAtBattery = try c.decodeIfPresent(Double.self, forKey: .stopRecordingAtBattery) ?? d.stopRecordingAtBattery
        useHealthWorkouts = try c.decodeIfPresent(Bool.self, forKey: .useHealthWorkouts) ?? d.useHealthWorkouts
    }

    public static let apiKeyAccount = "model-server-api-key"
    private static let defaultsKey = "IntelligenceSettings"

    public static func load() -> IntelligenceSettings {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let s = try? JSONDecoder().decode(IntelligenceSettings.self, from: data) else { return IntelligenceSettings() }
        return s
    }

    public func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.defaultsKey)
    }

    /// The model chain these settings describe.
    public func modelChain() -> ResearchModelChain {
        var apple: [any ResearchModel] = []
        if useApplePCC && AppleResearchModel.privateCloudComputeEntitled { apple.append(AppleResearchModel(.privateCloudCompute)) }
        if useAppleOnDevice { apple.append(AppleResearchModel(.onDevice)) }
        var own: [any ResearchModel] = []
        let urls = serverURLs.compactMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }
        if useOwnServer, !urls.isEmpty {
            own.append(OpenAICompatibleModel(baseURLs: urls, model: serverModel, apiKey: Keychain.get(Self.apiKeyAccount)))
        }
        return ResearchModelChain(preferOwnServer ? own + apple : apple + own)
    }
}

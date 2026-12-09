import Foundation
import JournalCore

/// Where the shared AI settings are kept: iCloud's key-value store in the app, a dictionary
/// in the tests.
public protocol SettingsCloud: AnyObject, Sendable {
    func data(forKey key: String) -> Data?
    func set(_ data: Data?, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

/// iCloud's key-value store (`NSUbiquitousKeyValueStore`), which carries small values to the
/// user's other devices signed in to the same Apple Account. Needs the
/// `com.apple.developer.ubiquity-kvstore-identifier` entitlement; without iCloud it keeps
/// values on this device only.
public final class ICloudSettings: SettingsCloud, @unchecked Sendable {
    // NSUbiquitousKeyValueStore is documented as safe to use from any thread.
    private let store: NSUbiquitousKeyValueStore

    public init(_ store: NSUbiquitousKeyValueStore = .default) { self.store = store }

    public func data(forKey key: String) -> Data? { store.data(forKey: key) }
    public func set(_ data: Data?, forKey key: String) {
        if let data { store.set(data, forKey: key) } else { store.removeObject(forKey: key) }
    }
    @discardableResult public func synchronize() -> Bool { store.synchronize() }
}

/// The AI settings that follow the user from device to device: which model does each job,
/// the model server, research on or off. What depends on the device itself stays on it:
/// location capture, the battery limit for recordings and Apple Health (the Mac has no
/// Health). API keys travel separately, in iCloud Keychain.
///
/// Every field is optional, so a build that doesn't know a field leaves the device's own
/// value alone, and fields a newer build adds are ignored by an older one.
struct SharedAISettings: Codable, Equatable {
    var discovery: IntelligenceSettings.DiscoveryMode?
    var useApplePCC: Bool?
    var useAppleOnDevice: Bool?
    var useOwnServer: Bool?
    var preferOwnServer: Bool?
    var serverURLs: [String]?
    var serverModel: String?
    var serverContextTokens: Int?
    var jobModels: [String: ModelChoice]?
    var fallBackToDevice: Bool?
    /// When a device last changed them. Settings sent only to fill an empty iCloud from a
    /// device's old ones carry `.distantPast`, so they never beat a change someone made.
    var updatedAt: Date = .distantPast

    static let key = "IntelligenceSettings.shared"

    init(_ s: IntelligenceSettings) {
        discovery = s.discovery
        useApplePCC = s.useApplePCC
        useAppleOnDevice = s.useAppleOnDevice
        useOwnServer = s.useOwnServer
        preferOwnServer = s.preferOwnServer
        serverURLs = s.serverURLs
        serverModel = s.serverModel
        serverContextTokens = s.serverContextTokens
        jobModels = s.jobModels
        fallBackToDevice = s.fallBackToDevice
    }

    func apply(to s: inout IntelligenceSettings) {
        if let discovery { s.discovery = discovery }
        if let useApplePCC { s.useApplePCC = useApplePCC }
        if let useAppleOnDevice { s.useAppleOnDevice = useAppleOnDevice }
        if let useOwnServer { s.useOwnServer = useOwnServer }
        if let preferOwnServer { s.preferOwnServer = preferOwnServer }
        if let serverURLs { s.serverURLs = serverURLs }
        if let serverModel { s.serverModel = serverModel }
        if let serverContextTokens { s.serverContextTokens = serverContextTokens }
        if let jobModels { s.jobModels = jobModels }
        if let fallBackToDevice { s.fallBackToDevice = fallBackToDevice }
    }

    /// The same settings, whenever they were made.
    func sameValues(as other: SharedAISettings) -> Bool {
        var a = self, b = other
        a.updatedAt = .distantPast
        b.updatedAt = .distantPast
        return a == b
    }

    static func read(_ cloud: any SettingsCloud) -> SharedAISettings? {
        cloud.data(forKey: key).flatMap { try? JSONDecoder().decode(SharedAISettings.self, from: $0) }
    }

    func write(to cloud: any SettingsCloud) {
        cloud.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}

/// Keeps the shared AI settings in step across the user's devices through iCloud's
/// key-value store, with the copy in `UserDefaults` as the fallback (no iCloud account, the
/// command-line tools, the tests). `IntelligenceSettings.load()` and `save()` use the store
/// set here.
public enum SettingsSync {
    /// Posted on the main queue when settings changed on another device and were taken here.
    public static let changedElsewhere = Notification.Name("WaypointSettingsChangedElsewhere")
    /// In `UserDefaults`: when this device last sent its settings to iCloud.
    static let sentKey = "IntelligenceSettings.sentAt"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var current: (any SettingsCloud)?
    nonisolated(unsafe) private static var observer: (any NSObjectProtocol)?
    /// The device's settings that changes from iCloud go to (UserDefaults isn't Sendable, so
    /// the observer reads it here on the main actor rather than capturing it).
    @MainActor private static var observedDefaults: UserDefaults = .standard

    /// The store `load()` and `save()` use by default; nil (the default) keeps settings on
    /// this device only.
    public static var cloud: (any SettingsCloud)? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    /// Turns sync on, at launch. Fills an empty iCloud from this device's settings, and takes
    /// settings that arrive from the user's other devices from then on.
    @MainActor
    public static func start(_ cloud: any SettingsCloud = ICloudSettings(), defaults: UserDefaults = .standard) {
        guard observer == nil else { return }
        self.cloud = cloud
        observedDefaults = defaults
        cloud.synchronize()
        fillEmptyCloud(cloud, defaults: defaults)
        // Delivered on the main queue, so the handler runs on the main actor (ARCHITECTURE.md,
        // Concurrency: callbacks from system frameworks).
        observer = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                          object: nil, queue: .main) { note in
            let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            guard keys?.contains(SharedAISettings.key) ?? true else { return }
            MainActor.assumeIsolated {
                if received(cloud, defaults: observedDefaults, reason: reason) {
                    NotificationCenter.default.post(name: changedElsewhere, object: nil)
                }
            }
        }
    }

    /// The first time a device with sync opens, iCloud has nothing yet: send this device's
    /// settings if the user ever changed them, marked as old so a real change elsewhere wins.
    /// A device still on the defaults sends nothing, so it can't undo choices made on another.
    static func fillEmptyCloud(_ cloud: any SettingsCloud, defaults: UserDefaults) {
        guard SharedAISettings.read(cloud) == nil else { return }
        let mine = SharedAISettings(IntelligenceSettings.local(defaults))
        guard !mine.sameValues(as: SharedAISettings(IntelligenceSettings())) else { return }
        mine.write(to: cloud)   // updatedAt is .distantPast
    }

    /// Settings arrived from iCloud. They're kept on this device too, so they last without
    /// iCloud, unless this device's own change is newer: then it's sent again. True when
    /// this device's settings changed.
    @discardableResult
    static func received(_ cloud: any SettingsCloud, defaults: UserDefaults, reason: Int?) -> Bool {
        if reason == NSUbiquitousKeyValueStoreQuotaViolationChange { return false }
        guard let incoming = SharedAISettings.read(cloud) else { return false }
        var settings = IntelligenceSettings.local(defaults)
        let mine = SharedAISettings(settings)
        if mine.sameValues(as: incoming) { return false }
        if let sent = defaults.object(forKey: sentKey) as? Date, sent > incoming.updatedAt {
            var resend = mine
            resend.updatedAt = sent
            resend.write(to: cloud)
            return false
        }
        incoming.apply(to: &settings)
        defaults.set(try? JSONEncoder().encode(settings), forKey: IntelligenceSettings.defaultsKey)
        return true
    }
}

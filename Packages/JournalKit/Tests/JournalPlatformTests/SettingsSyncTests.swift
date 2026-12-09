import Foundation
import Testing
import JournalCore
@testable import JournalPlatform

/// The AI settings follow the user between devices through iCloud's key-value store, with
/// the copy on each device as the fallback. Each "device" here is its own `UserDefaults`
/// suite; the store is a dictionary.
struct SettingsSyncTests {
    final class FakeCloud: SettingsCloud, @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: Data] = [:]
        private(set) var writes = 0

        func data(forKey key: String) -> Data? { lock.withLock { values[key] } }
        func set(_ data: Data?, forKey key: String) { lock.withLock { values[key] = data; writes += 1 } }
        func synchronize() -> Bool { true }
        /// What another device's store holds once iCloud has delivered this one's.
        func copy() -> FakeCloud {
            let other = FakeCloud()
            lock.withLock { other.values = values }
            return other
        }
    }

    static func device() -> UserDefaults { UserDefaults(suiteName: "SettingsSyncTests-\(UUID().uuidString)")! }

    @Test func modelChoiceMadeOnTheMacReachesThePhone() {
        let cloud = FakeCloud(), mac = Self.device(), phone = Self.device()
        var settings = IntelligenceSettings.load(defaults: mac, cloud: cloud)
        settings.setChoice(.claudeOpus, for: .research)
        settings.setChoice(.claudeHaiku, for: .activity)
        settings.serverModel = "qwen-next"
        settings.discovery = .askFirst
        settings.save(defaults: mac, cloud: cloud)

        let onPhone = IntelligenceSettings.load(defaults: phone, cloud: cloud)
        #expect(onPhone.choice(for: .research) == .claudeOpus)
        #expect(onPhone.choice(for: .activity) == .claudeHaiku)
        #expect(onPhone.choice(for: .writing) == .automatic)
        #expect(onPhone.serverModel == "qwen-next")
        #expect(onPhone.discovery == .askFirst)
    }

    @Test func locationAndHealthStayOnEachDevice() {
        let cloud = FakeCloud(), phone = Self.device(), mac = Self.device()
        var settings = IntelligenceSettings.load(defaults: phone, cloud: cloud)
        settings.capture = .placesAndRecording
        settings.stopRecordingAtBattery = 0.35
        settings.useHealthWorkouts = false
        settings.setChoice(.claudeSonnet, for: .writing)
        settings.save(defaults: phone, cloud: cloud)

        let onMac = IntelligenceSettings.load(defaults: mac, cloud: cloud)
        #expect(onMac.choice(for: .writing) == .claudeSonnet)
        #expect(onMac.capture == IntelligenceSettings().capture)
        #expect(onMac.stopRecordingAtBattery == IntelligenceSettings().stopRecordingAtBattery)
        #expect(onMac.useHealthWorkouts)
        // And the phone's own stay as they were.
        #expect(IntelligenceSettings.load(defaults: phone, cloud: cloud).capture == .placesAndRecording)
    }

    @Test func withoutICloudSettingsStayOnTheDevice() {
        let device = Self.device()
        var settings = IntelligenceSettings.load(defaults: device, cloud: nil)
        settings.setChoice(.ownServer, for: .research)
        settings.save(defaults: device, cloud: nil)
        #expect(IntelligenceSettings.load(defaults: device, cloud: nil).choice(for: .research) == .ownServer)
    }

    @Test func savingUnchangedSettingsSendsNothing() {
        let cloud = FakeCloud(), device = Self.device()
        var settings = IntelligenceSettings.load(defaults: device, cloud: cloud)
        settings.setChoice(.claudeOpus, for: .research)
        settings.save(defaults: device, cloud: cloud)
        #expect(cloud.writes == 1)
        IntelligenceSettings.load(defaults: device, cloud: cloud).save(defaults: device, cloud: cloud)
        // Device-only changes don't go to iCloud either.
        var local = IntelligenceSettings.load(defaults: device, cloud: cloud)
        local.capture = .off
        local.save(defaults: device, cloud: cloud)
        #expect(cloud.writes == 1)
    }

    @Test func settingsFromAnotherDeviceAreKeptForWhenICloudIsGone() {
        let cloud = FakeCloud(), mac = Self.device(), phone = Self.device()
        var settings = IntelligenceSettings.load(defaults: mac, cloud: cloud)
        settings.setChoice(.claudeOpus, for: .research)
        settings.save(defaults: mac, cloud: cloud)

        #expect(SettingsSync.received(cloud, defaults: phone, reason: NSUbiquitousKeyValueStoreServerChange))
        #expect(IntelligenceSettings.load(defaults: phone, cloud: nil).choice(for: .research) == .claudeOpus)
        // Nothing new the second time.
        #expect(!SettingsSync.received(cloud, defaults: phone, reason: NSUbiquitousKeyValueStoreServerChange))
    }

    @Test func aDeviceOnTheDefaultsDoesNotOverwriteChoicesMadeElsewhere() {
        let mac = Self.device(), phone = Self.device()
        var macSettings = IntelligenceSettings.local(mac)
        macSettings.setChoice(.claudeOpus, for: .research)
        macSettings.save(defaults: mac, cloud: nil)   // chosen before this build

        // The phone opens first with sync: it has nothing of its own to send.
        let cloud = FakeCloud()
        SettingsSync.fillEmptyCloud(cloud, defaults: phone)
        #expect(cloud.writes == 0)

        // Then the Mac fills iCloud from its old settings, and the phone takes them.
        SettingsSync.fillEmptyCloud(cloud, defaults: mac)
        #expect(cloud.writes == 1)
        #expect(SettingsSync.received(cloud, defaults: phone, reason: NSUbiquitousKeyValueStoreInitialSyncChange))
        #expect(IntelligenceSettings.load(defaults: phone, cloud: cloud).choice(for: .research) == .claudeOpus)

        // A device opening later doesn't replace what iCloud already holds.
        SettingsSync.fillEmptyCloud(cloud, defaults: Self.device())
        #expect(cloud.writes == 1)
    }

    @Test func aChangeSomeoneMadeBeatsOldSettingsSentToFillICloud() {
        let mac = Self.device(), phone = Self.device()
        var old = IntelligenceSettings.local(mac)
        old.setChoice(.claudeHaiku, for: .research)
        old.save(defaults: mac, cloud: nil)
        let macCloud = FakeCloud(), phoneCloud = FakeCloud()

        // Offline from each other: the Mac fills its store with old settings, while on the
        // phone the user picks Opus. iCloud then delivers the Mac's to the phone.
        SettingsSync.fillEmptyCloud(macCloud, defaults: mac)
        var onPhone = IntelligenceSettings.load(defaults: phone, cloud: phoneCloud)
        onPhone.setChoice(.claudeOpus, for: .research)
        onPhone.save(defaults: phone, cloud: phoneCloud, now: Date(timeIntervalSince1970: 1_000))
        let delivered = macCloud.copy()

        #expect(!SettingsSync.received(delivered, defaults: phone, reason: NSUbiquitousKeyValueStoreServerChange))
        #expect(IntelligenceSettings.load(defaults: phone, cloud: delivered).choice(for: .research) == .claudeOpus)
        // ...and the phone sent its choice again, for the Mac to take.
        #expect(SettingsSync.received(delivered.copy(), defaults: mac, reason: NSUbiquitousKeyValueStoreServerChange))
        #expect(IntelligenceSettings.load(defaults: mac, cloud: nil).choice(for: .research) == .claudeOpus)
    }

    @Test func aNewerChangeFromAnotherDeviceIsTaken() {
        let cloud = FakeCloud(), mac = Self.device(), phone = Self.device()
        var onPhone = IntelligenceSettings.load(defaults: phone, cloud: cloud)
        onPhone.setChoice(.claudeHaiku, for: .writing)
        onPhone.save(defaults: phone, cloud: cloud, now: Date(timeIntervalSince1970: 1_000))
        var onMac = IntelligenceSettings.load(defaults: mac, cloud: cloud)
        onMac.setChoice(.claudeSonnet, for: .writing)
        onMac.save(defaults: mac, cloud: cloud, now: Date(timeIntervalSince1970: 2_000))

        #expect(SettingsSync.received(cloud, defaults: phone, reason: NSUbiquitousKeyValueStoreServerChange))
        #expect(IntelligenceSettings.load(defaults: phone, cloud: nil).choice(for: .writing) == .claudeSonnet)
    }

    /// A build that doesn't know a setting leaves this device's value alone; one that knows
    /// more is read without the extra.
    @Test func settingsFromOlderAndNewerBuildsAreRead() throws {
        let cloud = FakeCloud(), device = Self.device()
        var mine = IntelligenceSettings.local(device)
        mine.serverModel = "my-model"
        mine.save(defaults: device, cloud: nil)
        let fromOtherBuild = #"{"jobModels":{"research":"claudeOpus"},"someFutureSetting":true,"updatedAt":0}"#
        cloud.set(Data(fromOtherBuild.utf8), forKey: SharedAISettings.key)

        let loaded = IntelligenceSettings.load(defaults: device, cloud: cloud)
        #expect(loaded.choice(for: .research) == .claudeOpus)
        #expect(loaded.serverModel == "my-model")
    }
}

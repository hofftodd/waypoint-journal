import Foundation
import JournalCore

/// Adds up what a metered model used during a run.
final class UsageMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var total = ModelUsage()
    func add(_ usage: ModelUsage) { lock.withLock { total = total + usage } }
    func usage() -> ModelUsage { lock.withLock { total } }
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

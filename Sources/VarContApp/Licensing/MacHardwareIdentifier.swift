#if VARCONT_DIRECT_LICENSING
import CryptoKit
import Foundation
import IOKit

/// Produces an anonymous, stable hardware identifier hash for this Mac so a
/// 2-Mac seat limit can be enforced without collecting the raw serial or UUID.
enum MacHardwareIdentifier {
    private static let saltPrefix = "varcont-direct-license-v1:"

    /// Lowercase 64-character SHA-256 hex digest derived from the Mac's
    /// `IOPlatformUUID` (or `nil` only if `IOPlatformExpertDevice` cannot be read).
    static func currentHardwareHash() -> String? {
        guard let uuid = platformUUID() else { return nil }
        return hardwareHash(fromPlatformUUID: uuid)
    }

    static func hardwareHash(fromPlatformUUID uuid: String) -> String {
        let normalized = uuid.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let digest = SHA256.hash(data: Data((saltPrefix + normalized).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func deviceLabel() -> String {
        let raw = ProcessInfo.processInfo.hostName
            .replacingOccurrences(of: ".local", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "Mac" : String(raw.prefix(64))
    }

    private static func platformUUID() -> String? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPlatformExpertDevice")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        guard let prop = IORegistryEntryCreateCFProperty(
            service,
            "IOPlatformUUID" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? String else {
            return nil
        }
        return prop
    }
}
#endif

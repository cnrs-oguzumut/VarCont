#if VARCONT_DIRECT_LICENSING
import CryptoKit
import Foundation

struct DirectLicensePayload: Codable, Equatable, Sendable {
    let v: Int
    let licenseKey: String
    let email: String
    let hardwareHash: String
    let maxSeats: Int
    let seatsUsed: Int
    let issuedAt: Int
}

enum DirectLicenseVerifier {
    /// Raw 32-byte Ed25519 public key (standard Base64) matching the Cloudflare Worker's
    /// `LICENSE_PUBLIC_KEY_B64` / `LICENSE_SIGNING_PRIVATE_KEY` keypair.
    static let publicKeyBase64 = "q67z+5JWEVy7+rP+9pGiyLY+4yWDKpqbnD4kJndiqxM="

    /// Verifies a signed activation certificate (`<base64url(json)>.<base64url(ed25519_sig)>`)
    /// completely offline using the embedded Ed25519 public key and checks hardware binding.
    static func verify(
        certificate: String,
        expectedHardwareHash: String,
        publicKeyBase64: String = DirectLicenseVerifier.publicKeyBase64
    ) -> DirectLicensePayload? {
        let trimmed = certificate.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }

        let payloadB64 = String(parts[0])
        let sigB64 = String(parts[1])
        guard !payloadB64.isEmpty, !sigB64.isEmpty,
              let pubKeyData = Data(base64Encoded: publicKeyBase64),
              let sigData = base64UrlDecode(sigB64),
              let payloadData = base64UrlDecode(payloadB64) else {
            return nil
        }

        do {
            let pubKey = try Curve25519.Signing.PublicKey(rawRepresentation: pubKeyData)
            guard pubKey.isValidSignature(sigData, for: Data(payloadB64.utf8)) else {
                return nil
            }
            let payload = try JSONDecoder().decode(DirectLicensePayload.self, from: payloadData)
            guard payload.v == 1,
                  payload.hardwareHash.lowercased() == expectedHardwareHash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  payload.licenseKey.hasPrefix("VCNT-"),
                  payload.maxSeats >= 1 else {
                return nil
            }
            return payload
        } catch {
            return nil
        }
    }

    static func base64UrlDecode(_ input: String) -> Data? {
        var normalized = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = normalized.count % 4
        if rem != 0 {
            normalized += String(repeating: "=", count: 4 - rem)
        }
        return Data(base64Encoded: normalized)
    }

    static func base64UrlEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
#endif

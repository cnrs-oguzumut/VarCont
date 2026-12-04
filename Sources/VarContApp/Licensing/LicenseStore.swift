#if VARCONT_DIRECT_LICENSING
import Foundation
import Security

protocol LicenseCertificateStoring: Sendable {
    func loadCertificate() -> String?
    func saveCertificate(_ certificate: String) throws
    func clearCertificate() throws
}

enum KeychainLicenseStoreError: Error, LocalizedError, Equatable, Sendable {
    case unexpectedStatus(OSStatus)

    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            return "macOS Keychain error (OSStatus \(status))."
        }
    }
}

struct KeychainLicenseStore: LicenseCertificateStoring, Sendable {
    let service: String
    let account: String

    init(
        service: String = "app.siliconsuite.varcont.direct-license",
        account: String = "activation-certificate"
    ) {
        self.service = service
        self.account = account
    }

    func loadCertificate() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    func saveCertificate(_ certificate: String) throws {
        let data = Data(certificate.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw KeychainLicenseStoreError.unexpectedStatus(updateStatus)
        }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainLicenseStoreError.unexpectedStatus(addStatus)
        }
    }

    func clearCertificate() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainLicenseStoreError.unexpectedStatus(status)
        }
    }
}

/// Persists free trial continuation usage across both `UserDefaults` and Keychain so
/// replacing `VarCont.app` during updates or clearing preferences keeps the quota consistent.
struct DurableTrialQuotaStore: Sendable {
    private static let defaultsKey = "varcont.direct.trialRunsUsed.v1"
    private let keychainStore = KeychainLicenseStore(
        service: "app.siliconsuite.varcont.direct-trial",
        account: "continuation-runs-used"
    )

    func loadUsedRuns() -> Int {
        let defaultsCount = max(0, UserDefaults.standard.integer(forKey: Self.defaultsKey))
        let keychainCount: Int = {
            guard let raw = keychainStore.loadCertificate(),
                  let parsed = Int(raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                return 0
            }
            return max(0, parsed)
        }()
        let reconciled = max(defaultsCount, keychainCount)
        if defaultsCount != reconciled || keychainCount != reconciled {
            saveUsedRuns(reconciled)
        }
        return reconciled
    }

    func saveUsedRuns(_ count: Int) {
        let safe = max(0, count)
        UserDefaults.standard.set(safe, forKey: Self.defaultsKey)
        try? keychainStore.saveCertificate(String(safe))
    }
}
#endif

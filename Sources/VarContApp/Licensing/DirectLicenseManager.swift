#if VARCONT_DIRECT_LICENSING
import Foundation
import Observation

/// Offline-verified Ed25519 direct license manager and durable 5-run trial quota tracker.
/// Compiled ONLY under `-DVARCONT_DIRECT_LICENSING` (never included in Mac App Store builds).
@MainActor
@Observable
final class DirectLicenseManager {
    static let shared = DirectLicenseManager()
    static let totalFreeRuns = 5

    private let licenseStore: KeychainLicenseStore
    private let trialStore: DurableTrialQuotaStore
    private let apiClient: LicenseAPIClient

    private(set) var licensePayload: DirectLicensePayload? = nil
    private(set) var usedFreeRuns: Int = 0
    private(set) var isBusy: Bool = false
    private(set) var errorMessage: String? = nil

    var isLicensed: Bool {
        licensePayload != nil
    }

    var remainingFreeRuns: Int {
        max(0, Self.totalFreeRuns - usedFreeRuns)
    }

    var canRunContinuation: Bool {
        isLicensed || remainingFreeRuns > 0
    }

    private init(
        licenseStore: KeychainLicenseStore = KeychainLicenseStore(),
        trialStore: DurableTrialQuotaStore = DurableTrialQuotaStore(),
        apiClient: LicenseAPIClient = LicenseAPIClient()
    ) {
        self.licenseStore = licenseStore
        self.trialStore = trialStore
        self.apiClient = apiClient
        self.usedFreeRuns = trialStore.loadUsedRuns()
        refreshFromKeychain()
    }

    func clearError() {
        errorMessage = nil
    }

    func refreshFromKeychain() {
        usedFreeRuns = trialStore.loadUsedRuns()
        guard let hardwareHash = MacHardwareIdentifier.currentHardwareHash(),
              let certificate = licenseStore.loadCertificate(),
              let payload = DirectLicenseVerifier.verify(
                  certificate: certificate,
                  expectedHardwareHash: hardwareHash
              ) else {
            licensePayload = nil
            return
        }
        licensePayload = payload
    }

    /// Returns `true` if the continuation run is permitted.
    /// Consumes 1 free trial run when unlicensed; returns `false` once all 5 free runs are used.
    func consumeFreeRunIfNeeded() -> Bool {
        if isLicensed {
            return true
        }
        let current = trialStore.loadUsedRuns()
        usedFreeRuns = current
        guard current < Self.totalFreeRuns else {
            return false
        }
        let next = current + 1
        trialStore.saveUsedRuns(next)
        usedFreeRuns = next
        return true
    }

    func activate(key rawKey: String) async {
        let trimmedKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmedKey.isEmpty else {
            errorMessage = "Enter a license key (VCNT-XXXX-XXXX-XXXX-XXXX)."
            return
        }
        guard let hardwareHash = MacHardwareIdentifier.currentHardwareHash() else {
            errorMessage = "Could not read this Mac's hardware identifier."
            return
        }

        isBusy = true
        defer { isBusy = false }

        do {
            let response = try await apiClient.activate(
                licenseKey: trimmedKey,
                hardwareHash: hardwareHash,
                deviceLabel: MacHardwareIdentifier.deviceLabel()
            )
            guard let payload = DirectLicenseVerifier.verify(
                certificate: response.certificate,
                expectedHardwareHash: hardwareHash
            ) else {
                errorMessage = "License certificate verification failed. Please update VarCont."
                return
            }
            try licenseStore.saveCertificate(response.certificate)
            licensePayload = payload
            errorMessage = nil
        } catch let error as LicenseAPIError {
            errorMessage = Self.mapError(error)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deactivate() async {
        guard let payload = licensePayload,
              let hardwareHash = MacHardwareIdentifier.currentHardwareHash() else {
            try? licenseStore.clearCertificate()
            licensePayload = nil
            errorMessage = nil
            return
        }

        isBusy = true
        defer { isBusy = false }

        do {
            _ = try await apiClient.deactivate(
                licenseKey: payload.licenseKey,
                hardwareHash: hardwareHash
            )
        } catch let error as LicenseAPIError {
            errorMessage = "Could not deactivate on server: \(Self.mapError(error))"
            return
        } catch {
            errorMessage = "Could not deactivate on server: \(error.localizedDescription)"
            return
        }

        licensePayload = nil
        do {
            try licenseStore.clearCertificate()
            errorMessage = nil
        } catch {
            errorMessage = "Deactivated on server, but failed to clear local Keychain entry: \(error.localizedDescription)"
        }
    }

    private static func mapError(_ error: LicenseAPIError) -> String {
        switch error {
        case .invalidLicenseKey:
            return "License key not found. Check for typos and try again."
        case .revoked:
            return "This license has been refunded or revoked."
        case .seatLimitReached(let used, let max):
            return "Already active on \(used) of \(max) Macs. Deactivate another Mac first."
        case .hardwareUnavailable:
            return "Could not read this Mac's hardware identifier."
        case .invalidResponse:
            return "Invalid response from licensing server."
        case .server(let message):
            return message
        case .network(let message):
            return "Network error: \(message)"
        }
    }
}
#endif

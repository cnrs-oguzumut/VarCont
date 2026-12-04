#if VARCONT_DIRECT_LICENSING
import Foundation

struct LicenseActivationResponse: Codable, Equatable, Sendable {
    let certificate: String
    let email: String
    let seatsUsed: Int
    let maxSeats: Int
}

struct LicenseDeactivationResponse: Codable, Equatable, Sendable {
    let deactivated: Bool
    let seatsUsed: Int
    let maxSeats: Int
}

enum LicenseAPIError: Error, Equatable, Sendable {
    case invalidLicenseKey
    case revoked
    case seatLimitReached(used: Int, max: Int)
    case hardwareUnavailable
    case invalidResponse
    case server(message: String)
    case network(message: String)
}

private struct LicenseAPIErrorBody: Decodable {
    let error: String?
    let message: String?
    let seatsUsed: Int?
    let maxSeats: Int?
}

struct LicenseAPIClient: Sendable {
    static let defaultBaseURL = URL(string: "https://varcont-license.siliconsuite.app")!
    static let checkoutURL = URL(string: "https://varcont-license.siliconsuite.app/buy")!
    static let redownloadURL = URL(string: "https://varcont-license.siliconsuite.app/redownload")!

    let baseURL: URL
    private let session: URLSession

    init(
        baseURL: URL = LicenseAPIClient.defaultBaseURL,
        session: URLSession? = nil
    ) {
        self.baseURL = baseURL
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 25
            self.session = URLSession(configuration: config)
        }
    }

    func activate(
        licenseKey: String,
        hardwareHash: String,
        deviceLabel: String
    ) async throws -> LicenseActivationResponse {
        let payload: [String: String] = [
            "licenseKey": licenseKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            "hardwareHash": hardwareHash.lowercased(),
            "deviceLabel": deviceLabel
        ]
        return try await post(path: "v1/activate", body: payload)
    }

    func deactivate(
        licenseKey: String,
        hardwareHash: String
    ) async throws -> LicenseDeactivationResponse {
        let payload: [String: String] = [
            "licenseKey": licenseKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            "hardwareHash": hardwareHash.lowercased()
        ]
        return try await post(path: "v1/deactivate", body: payload)
    }

    private func post<Response: Decodable>(
        path: String,
        body: [String: String]
    ) async throws -> Response {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw LicenseAPIError.network(message: error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw LicenseAPIError.invalidResponse
        }

        if (200...299).contains(http.statusCode) {
            do {
                return try JSONDecoder().decode(Response.self, from: data)
            } catch {
                throw LicenseAPIError.invalidResponse
            }
        }

        let errBody = try? JSONDecoder().decode(LicenseAPIErrorBody.self, from: data)
        switch errBody?.error {
        case "invalid_license":
            throw LicenseAPIError.invalidLicenseKey
        case "license_revoked":
            throw LicenseAPIError.revoked
        case "seat_limit_reached":
            throw LicenseAPIError.seatLimitReached(
                used: errBody?.seatsUsed ?? 2,
                max: errBody?.maxSeats ?? 2
            )
        default:
            let message = errBody?.message ?? "Licensing server returned HTTP \(http.statusCode)."
            throw LicenseAPIError.server(message: message)
        }
    }
}
#endif

// Zero-dependency async/await networking client for the self-hosted Leapmotor C10 bridge.

import Foundation

public enum C10APIError: Error, LocalizedError, Sendable {
    case invalidURL(String)
    case unauthorized
    case insecureConnection
    case httpError(statusCode: Int, message: String)
    case invalidResponse
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "Invalid server URL: \(raw)"
        case .unauthorized:
            return "You're signed out. Sign in again."
        case .insecureConnection:
            return "Use an https:// address. Your login and PIN aren't sent over an unencrypted connection."
        case .httpError(_, let message):
            return message
        case .invalidResponse:
            return "Received a non-HTTP response from the C10 server."
        case .decodingFailed(let detail):
            return "Failed to decode server payload: \(detail)"
        }
    }
}

private struct C10LoginRequestBody: Encodable {
    let username: String
    let password: String
    let device: String
}

private struct C10LoginResponse: Decodable {
    let token: String
}

private struct C10LogoutResponse: Decodable {
    let ok: Bool
}

private struct C10EmptyBody: Encodable {}

/// A command's own fields plus the car's PIN, which the server uses once and doesn't keep.
private struct C10CommandBody<Body: Encodable>: Encodable {
    let body: Body
    let pin: String?

    enum CodingKeys: String, CodingKey { case pin }

    func encode(to encoder: Encoder) throws {
        try body.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(pin, forKey: .pin)
    }
}

private struct C10BootRequestBody: Encodable {
    let action: C10BootAction
}

private struct C10ChargeLimitRequestBody: Encodable {
    let percent: Int
}

private struct C10ChargeRequestBody: Encodable {
    let action: C10ChargeAction
}

private struct C10QuickClimateRequestBody: Encodable {
    let mode: C10QuickClimateMode
    let targetTempC: Int

    enum CodingKeys: String, CodingKey {
        case mode
        case targetTempC = "target_temp_c"
    }
}

private struct C10ClimateRequestBody: Encodable {
    let active: Bool
    let targetTempC: Int?

    enum CodingKeys: String, CodingKey {
        case active
        case targetTempC = "target_temp_c"
    }
}

private struct C10RucConfigRequestBody: Encodable {
    let plate: String?
    let licensedToKm: Int
    let blockStartKm: Int?
    let warnKm: Int
    let criticalKm: Int

    enum CodingKeys: String, CodingKey {
        case plate
        case licensedToKm = "licensed_to_km"
        case blockStartKm = "block_start_km"
        case warnKm = "warn_km"
        case criticalKm = "critical_km"
    }
}

private struct C10RucPurchaseRequestBody: Encodable {
    let units1000Km: Int
    let endKm: Int?
    let licenceNumber: String?
    let notes: String?

    enum CodingKeys: String, CodingKey {
        case units1000Km = "units_1000km"
        case endKm = "end_km"
        case licenceNumber = "licence_number"
        case notes
    }
}

private struct C10RucReceiptImportBody: Encodable {
    let text: String
}

private struct C10ErrorDetail: Decodable {
    let detail: String?
}

public actor C10APIClient {
    private let baseURL: URL
    private let apiToken: String?
    private let pin: String?
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public init(
        baseURL: URL,
        apiToken: String? = nil,
        pin: String? = nil,
        session: URLSession = .shared
    ) {
        self.baseURL = baseURL
        self.apiToken = apiToken?.isEmpty == true ? nil : apiToken
        self.pin = pin?.isEmpty == true ? nil : pin
        self.session = session
        self.decoder = JSONDecoder()
        self.encoder = JSONEncoder()
    }

    /// True when a login or PIN can be sent safely: HTTPS, or a server on this same device.
    private var isPrivate: Bool {
        baseURL.scheme?.lowercased() == "https" || ["localhost", "127.0.0.1"].contains(baseURL.host ?? "")
    }

    /// Exchanges a Leapmotor login for a token. Nothing here keeps the password.
    public func login(username: String, password: String, device: String) async throws -> String {
        guard isPrivate else { throw C10APIError.insecureConnection }
        let body = C10LoginRequestBody(username: username, password: password, device: device)
        let reply: C10LoginResponse = try await request(path: "api/v1/login", method: "POST", body: body)
        return reply.token
    }

    public func logout() async throws {
        let _: C10LogoutResponse = try await request(path: "api/v1/logout", method: "POST")
    }

    private func command<B: Encodable>(_ path: String, body: B) async throws -> C10CommandResponse {
        try await request(
            path: "api/v1/commands/\(path)", method: "POST",
            body: C10CommandBody(body: body, pin: isPrivate ? pin : nil)
        )
    }

    public func fetchHealth() async throws -> C10HealthResponse {
        try await request(path: "api/v1/health", method: "GET")
    }

    public func fetchStatus() async throws -> C10VehicleStatusResponse {
        try await request(path: "api/v1/status", method: "GET")
    }

    public func refresh() async throws -> C10VehicleStatusResponse {
        try await request(path: "api/v1/refresh", method: "POST")
    }

    public func setLocked(_ locked: Bool) async throws -> C10CommandResponse {
        try await command(locked ? "lock" : "unlock", body: C10EmptyBody())
    }

    public func setBootOpen(_ open: Bool) async throws -> C10CommandResponse {
        let body = C10BootRequestBody(action: open ? .open : .close)
        return try await command("boot", body: body)
    }

    public func setChargeLimit(_ percent: Int) async throws -> C10CommandResponse {
        let body = C10ChargeLimitRequestBody(percent: percent)
        return try await command("charge-limit", body: body)
    }

    public func sendChargeAction(_ action: C10ChargeAction) async throws -> C10CommandResponse {
        let body = C10ChargeRequestBody(action: action)
        return try await command("charge", body: body)
    }

    public func setClimate(active: Bool, targetTempC: Int? = 21) async throws -> C10CommandResponse {
        let body = C10ClimateRequestBody(active: active, targetTempC: targetTempC)
        return try await command("climate", body: body)
    }

    /// Fast cool / fast heat to `targetTempC`. `.auto` lets the server pick from the latest cabin
    /// temperature; it answers 409 when that reading is unknown, stale, or already at target.
    public func quickClimate(mode: C10QuickClimateMode = .auto, targetTempC: Int = 21) async throws -> C10CommandResponse {
        let body = C10QuickClimateRequestBody(mode: mode, targetTempC: targetTempC)
        return try await command("climate/quick", body: body)
    }

    public func fetchTrips(limit: Int = 50) async throws -> C10TripsResponse {
        try await request(
            path: "api/v1/trips",
            method: "GET",
            queryItems: [URLQueryItem(name: "limit", value: String(limit))]
        )
    }

    public func fetchCharges(limit: Int = 50) async throws -> C10ChargesResponse {
        try await request(
            path: "api/v1/charges",
            method: "GET",
            queryItems: [URLQueryItem(name: "limit", value: String(limit))]
        )
    }

    public func fetchAudit(limit: Int = 50) async throws -> [C10AuditEntryDTO] {
        try await request(
            path: "api/v1/audit",
            method: "GET",
            queryItems: [URLQueryItem(name: "limit", value: String(limit))]
        )
    }

    public func fetchRuc() async throws -> C10RucStatusResponse {
        try await request(path: "api/v1/ruc", method: "GET")
    }

    public func updateRucConfig(
        plate: String?,
        licensedToKm: Int,
        blockStartKm: Int? = nil,
        warnKm: Int = 500,
        criticalKm: Int = 150
    ) async throws -> C10RucStatusResponse {
        let body = C10RucConfigRequestBody(
            plate: plate,
            licensedToKm: licensedToKm,
            blockStartKm: blockStartKm,
            warnKm: warnKm,
            criticalKm: criticalKm
        )
        return try await request(path: "api/v1/ruc/config", method: "POST", body: body)
    }

    public func recordRucPurchase(
        units1000Km: Int,
        endKm: Int? = nil,
        licenceNumber: String? = nil,
        notes: String? = nil
    ) async throws -> C10RucStatusResponse {
        let body = C10RucPurchaseRequestBody(
            units1000Km: units1000Km,
            endKm: endKm,
            licenceNumber: licenceNumber,
            notes: notes
        )
        return try await request(path: "api/v1/ruc/purchases", method: "POST", body: body)
    }

    public func importRucReceipt(text: String) async throws -> C10RucStatusResponse {
        let body = C10RucReceiptImportBody(text: text)
        return try await request(path: "api/v1/ruc/import-receipt", method: "POST", body: body)
    }

    private func buildURL(path: String, queryItems: [URLQueryItem]) throws -> URL {
        let trimmedBase = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let full = "\(trimmedBase)/\(path)"
        guard var components = URLComponents(string: full) else {
            throw C10APIError.invalidURL(full)
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw C10APIError.invalidURL(full)
        }
        return url
    }

    private func request<T: Decodable>(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = []
    ) async throws -> T {
        let req = try makeRequest(path: path, method: method, queryItems: queryItems, bodyData: nil)
        return try await perform(req)
    }

    private func request<T: Decodable, B: Encodable>(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = [],
        body: B
    ) async throws -> T {
        let bodyData = try encoder.encode(body)
        let req = try makeRequest(path: path, method: method, queryItems: queryItems, bodyData: bodyData)
        return try await perform(req)
    }

    private func makeRequest(
        path: String,
        method: String,
        queryItems: [URLQueryItem],
        bodyData: Data?
    ) throws -> URLRequest {
        let url = try buildURL(path: path, queryItems: queryItems)
        var req = URLRequest(url: url)
        req.httpMethod = method
        // The car can take up to a minute to confirm a command.
        req.timeoutInterval = path.contains("/commands/") ? 90 : 30
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = apiToken {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let data = bodyData {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = data
        }
        return req
    }

    private func perform<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw C10APIError.invalidResponse
        }
        if http.statusCode == 401 {
            throw C10APIError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = (try? decoder.decode(C10ErrorDetail.self, from: data))?.detail
            let fallback = String(data: data, encoding: .utf8) ?? "Request failed"
            throw C10APIError.httpError(statusCode: http.statusCode, message: detail ?? fallback)
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw C10APIError.decodingFailed(String(describing: error))
        }
    }
}

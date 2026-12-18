import Foundation

/// Dates on the wire are Int64 milliseconds since 1970 UTC.
enum SyncTime {
    static func ms(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    static func date(fromMs ms: Int64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
    }
}

// MARK: DTOs

struct ProgressDTO: Codable, Equatable {
    var key: String
    var correctCount: Int
    var wrongCount: Int
    var streak: Int
    var status: String
    var lastSeen: Int64?
    var updatedAt: Int64

    private enum CodingKeys: String, CodingKey {
        case key, correctCount, wrongCount, streak, status, lastSeen, updatedAt
    }

    /// Always writes `lastSeen`, as `null` when the word was never seen.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(key, forKey: .key)
        try container.encode(correctCount, forKey: .correctCount)
        try container.encode(wrongCount, forKey: .wrongCount)
        try container.encode(streak, forKey: .streak)
        try container.encode(status, forKey: .status)
        try container.encode(lastSeen, forKey: .lastSeen)
        try container.encode(updatedAt, forKey: .updatedAt)
    }
}

struct ConjugationDTO: Codable, Equatable {
    var key: String
    var entries: [ConjugationEntry]
    var updatedAt: Int64
}

struct PullResponse: Codable, Equatable {
    var serverTime: Int64
    var progress: [ProgressDTO]
    var conjugations: [ConjugationDTO]

    init(serverTime: Int64, progress: [ProgressDTO] = [], conjugations: [ConjugationDTO] = []) {
        self.serverTime = serverTime
        self.progress = progress
        self.conjugations = conjugations
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        serverTime = try container.decode(Int64.self, forKey: .serverTime)
        progress = try container.decodeIfPresent([ProgressDTO].self, forKey: .progress) ?? []
        conjugations = try container.decodeIfPresent([ConjugationDTO].self, forKey: .conjugations) ?? []
    }
}

struct PushBody: Codable, Equatable {
    var progress: [ProgressDTO]
    var conjugations: [ConjugationDTO]
}

private struct ErrorBody: Decodable {
    struct Detail: Decodable {
        var code: String?
        var message: String?
    }
    var error: Detail
}

// MARK: Errors

enum SyncError: LocalizedError, Equatable {
    case network
    case unauthorized
    case rateLimited
    case server(Int)
    case rejected(Int, code: String?)
    case invalidResponse
    /// Server address or app token missing in „Einstellungen“.
    case notConfigured

    var errorDescription: String? {
        switch self {
        case .network: "Keine Verbindung zum Server."
        case .unauthorized: "Der Schlüssel wurde vom Server nicht akzeptiert."
        case .rateLimited: "Zu viele Anfragen. Die Sicherung wird später wiederholt."
        case .server: "Serverfehler. Die Sicherung wird später wiederholt."
        case .rejected(let status, _): "Der Server hat die Daten abgelehnt (\(status))."
        case .invalidResponse: "Ungültige Antwort vom Server."
        case .notConfigured: "Server-Adresse und App-Token fehlen. Trage sie unter „Einstellungen“ ein."
        }
    }
}

// MARK: Client

/// HTTP client for the progress backup backend. The device key is sent only in the
/// Authorization header and never logged.
struct SyncClient {
    static let timeout: TimeInterval = 20
    static let userAgent = "Wortschatz/1.0"

    /// Entered by the user in „Einstellungen“ (see CloudSettings); nothing is hard-coded.
    var baseURL: URL
    var session: URLSession = .shared
    /// Sent as `X-App-Token` on every request. Kept in the Keychain by CloudSettings.
    var appToken: String

    private var progressURL: URL { baseURL.appending(path: "v1/progress") }

    func health(key: String? = nil) async throws {
        _ = try await send(request(url: baseURL.appending(path: "v1/health"), method: "GET", key: key))
    }

    func fetchProgress(since: Int64, key: String) async throws -> PullResponse {
        let url = progressURL.appending(queryItems: [URLQueryItem(name: "since", value: String(since))])
        let data = try await send(request(url: url, method: "GET", key: key))
        do {
            return try JSONDecoder().decode(PullResponse.self, from: data)
        } catch {
            throw SyncError.invalidResponse
        }
    }

    /// A 200 means the batch is stored; the response counters are informational and not read.
    func push(_ body: PushBody, key: String) async throws {
        var request = request(url: progressURL, method: "PUT", key: key)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        _ = try await send(request)
    }

    func deleteAll(key: String) async throws {
        _ = try await send(request(url: progressURL, method: "DELETE", key: key))
    }

    private func request(url: URL, method: String, key: String?) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.timeout)
        request.httpMethod = method
        request.setValue(appToken, forHTTPHeaderField: "X-App-Token")
        if let key {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SyncError.network
        }
        guard let http = response as? HTTPURLResponse else { throw SyncError.invalidResponse }
        switch http.statusCode {
        case 200:
            return data
        case 401:
            throw SyncError.unauthorized
        case 429:
            throw SyncError.rateLimited
        case 500...599:
            throw SyncError.server(http.statusCode)
        default:
            let body = try? JSONDecoder().decode(ErrorBody.self, from: data)
            throw SyncError.rejected(http.statusCode, code: body?.error.code)
        }
    }
}

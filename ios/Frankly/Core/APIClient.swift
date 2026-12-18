import Foundation

/// Where the API lives. Read from Info.plist (`API_BASE_URL`), which takes it from the
/// build configuration's xcconfig, so Debug and Release can point at different servers
/// without the URL ever being written into Swift. Same rule as `VITE_API_URL`.
enum AppConfig {
    static let apiBaseURL: URL = {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "API_BASE_URL") as? String,
              !raw.isEmpty, !raw.hasPrefix("$("), let url = URL(string: raw)
        else {
            fatalError("API_BASE_URL is missing from Info.plist. See ios/README.md.")
        }
        return url
    }()

    static let privacyPolicyURL = URL(string: "https://askfrankly.app/privacy.html")!

    /// Must be a mailbox someone reads: App Review checks it. Confirm before submitting.
    static let supportEmail = "support@askfrankly.app"
    static let supportURL = URL(string: "mailto:\(supportEmail)")!
}

enum APIError: LocalizedError, Equatable {
    /// The session is gone and could not be renewed: the user must sign in again.
    case unauthorized
    /// The server answered with an error; `message` is its own `detail`, safe to show.
    case server(status: Int, message: String, verificationRequired: Bool)
    /// No answer at all: offline, DNS, or a cold start that outlasted the timeout.
    case network
    case decoding

    var errorDescription: String? {
        switch self {
        case .unauthorized: "Your session has ended. Please sign in again."
        case .server(_, let message, _): message
        case .network: "Can't reach Frankly right now. Check your connection and try again."
        case .decoding: "Something unexpected came back from the server."
        }
    }

    var status: Int? {
        if case .server(let status, _, _) = self { return status }
        return nil
    }
}

/// The one way this app talks to the API.
///
/// Auth: the access token lives here, in memory only. The refresh token is the
/// server's httpOnly cookie on path `/auth`, which `URLSession`'s shared cookie store
/// keeps and sends back by itself. Native apps are not subject to the browser rules
/// that block third-party cookies, so no backend change is needed. On a 401 the client
/// makes one `/auth/refresh` (shared by every request that hit the 401 at the same
/// moment) and retries once.
///
/// Nothing here caches a response. A cached balance is a confidently wrong number.
actor APIClient {
    static let shared = APIClient()

    private let session: URLSession
    private let baseURL: URL
    private var accessToken: String?
    private var refreshTask: Task<Bool, Never>?
    private var onSignedOut: (@Sendable () async -> Void)?

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()

    init(baseURL: URL = AppConfig.apiBaseURL) {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        // Render's free tier sleeps; waking it takes ~30s. Leave room for that.
        config.timeoutIntervalForRequest = 60
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
        self.baseURL = baseURL
    }

    func setAccessToken(_ token: String?) { accessToken = token }
    func hasAccessToken() -> Bool { accessToken != nil }

    func setOnSignedOut(_ handler: @escaping @Sendable () async -> Void) {
        onSignedOut = handler
    }

    // MARK: Requests

    func get<T: Decodable & Sendable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        try await send("GET", path, query: query, body: Optional<Empty>.none)
    }

    func post<T: Decodable & Sendable, B: Encodable & Sendable>(
        _ path: String, query: [String: String] = [:], body: B, authed: Bool = true
    ) async throws -> T {
        try await send("POST", path, query: query, body: body, authed: authed)
    }

    func post<T: Decodable & Sendable>(_ path: String, authed: Bool = true) async throws -> T {
        try await send("POST", path, body: Optional<Empty>.none, authed: authed)
    }

    func patch<T: Decodable & Sendable, B: Encodable & Sendable>(_ path: String, body: B) async throws -> T {
        try await send("PATCH", path, body: body)
    }

    func put<T: Decodable & Sendable, B: Encodable & Sendable>(
        _ path: String, query: [String: String] = [:], body: B
    ) async throws -> T {
        try await send("PUT", path, query: query, body: body)
    }

    func delete(_ path: String, query: [String: String] = [:]) async throws {
        let _: Empty = try await send("DELETE", path, query: query, body: Optional<Empty>.none)
    }

    func delete<B: Encodable & Sendable>(_ path: String, body: B) async throws {
        let _: Empty = try await send("DELETE", path, body: body)
    }

    /// The response body as bytes, for a file the user keeps (`/export`).
    func raw(_ path: String) async throws -> Data {
        let wrapped: RawBody = try await send("GET", path, body: Optional<Empty>.none)
        return wrapped.data
    }

    private func send<T: Decodable & Sendable, B: Encodable & Sendable>(
        _ method: String,
        _ path: String,
        query: [String: String] = [:],
        body: B?,
        authed: Bool = true,
        isRetry: Bool = false
    ) async throws -> T {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try encoder.encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if authed, let accessToken {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError.network
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.network }

        if http.statusCode == 401 && authed {
            if !isRetry, await refreshSession() {
                return try await send(method, path, query: query, body: body, authed: authed, isRetry: true)
            }
            await signOutLocally()
            throw APIError.unauthorized
        }

        guard (200..<300).contains(http.statusCode) else {
            throw APIError.server(
                status: http.statusCode,
                message: Self.detail(from: data, status: http.statusCode),
                verificationRequired: http.value(forHTTPHeaderField: "x-verification-required") == "1"
            )
        }

        if T.self == Empty.self { return Empty() as! T }
        if T.self == RawBody.self { return RawBody(data: data) as! T }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding
        }
    }

    /// A server-sent event stream (`/advisor/ask`): yields `(event, data)` per block as it
    /// arrives, so the reasoning can render progressively. Same auth and single retry as
    /// every other request.
    func eventStream<B: Encodable & Sendable>(_ path: String, body: B, isRetry: Bool = false) async throws
        -> AsyncThrowingStream<(event: String, data: Data), Error> {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.httpBody = try encoder.encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let accessToken { request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization") }

        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            throw APIError.network
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.network }
        if http.statusCode == 401 {
            if !isRetry, await refreshSession() { return try await eventStream(path, body: body, isRetry: true) }
            await signOutLocally()
            throw APIError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.server(status: http.statusCode, message: "Frankly is unavailable right now.", verificationRequired: false)
        }

        return AsyncThrowingStream { continuation in
            let task = Task {
                var event = "message"
                var dataLines: [String] = []
                do {
                    for try await line in bytes.lines {
                        if line.hasPrefix("event:") {
                            event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:") {
                            dataLines.append(line.dropFirst(5).trimmingCharacters(in: .whitespaces))
                            // `lines` drops the blank separator, so a data line ends the block.
                            continuation.yield((event, Data(dataLines.joined(separator: "\n").utf8)))
                            event = "message"
                            dataLines = []
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: APIError.network)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Decode a payload with the client's own conventions (snake_case keys).
    nonisolated func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return try d.decode(type, from: data)
    }

    // MARK: Session

    /// Exchange the refresh cookie for a new access token. Single-flight: concurrent
    /// callers await the same attempt, because the server rotates the refresh token and
    /// treats a second use of the old one as theft.
    @discardableResult
    func refreshSession() async -> Bool {
        if let refreshTask { return await refreshTask.value }
        let task = Task<Bool, Never> { [weak self] in
            guard let self else { return false }
            do {
                let token: TokenOut = try await self.send(
                    "POST", "auth/refresh", body: Optional<Empty>.none, authed: false
                )
                await self.setAccessToken(token.accessToken)
                return true
            } catch {
                return false
            }
        }
        refreshTask = task
        let ok = await task.value
        refreshTask = nil
        return ok
    }

    /// Forget the session on this device: the access token and the refresh cookie.
    func clearLocalSession() {
        accessToken = nil
        let storage = session.configuration.httpCookieStorage ?? .shared
        for cookie in storage.cookies(for: baseURL) ?? [] {
            storage.deleteCookie(cookie)
        }
    }

    private func signOutLocally() async {
        clearLocalSession()
        await onSignedOut?()
    }

    /// FastAPI sends `{"detail": "..."}`, or a list of validation errors on a 422.
    private static func detail(from data: Data, status: Int) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let text = obj["detail"] as? String { return text }
            if let list = obj["detail"] as? [[String: Any]],
               let first = list.first?["msg"] as? String {
                return first.replacingOccurrences(of: "Value error, ", with: "")
            }
        }
        switch status {
        case 429: return "Too many tries. Wait a minute and try again."
        case 500...: return "Frankly hit a problem on its side. Try again shortly."
        default: return "That didn't work (\(status))."
        }
    }
}

/// Marks a request whose body is returned as-is rather than decoded.
struct RawBody: Decodable, Sendable {
    let data: Data
}

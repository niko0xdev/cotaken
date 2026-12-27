import Foundation

public struct HTTPResponse: Sendable {
    public let statusCode: Int
    public let data: Data
    public let headers: [String: String]

    public init(statusCode: Int, data: Data, headers: [String: String] = [:]) {
        self.statusCode = statusCode
        self.data = data
        self.headers = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value) })
    }
}

public protocol HTTPClient: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
}

public struct URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    public init(timeout: TimeInterval = 15) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        self.session = URLSession(configuration: config)
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderFetchError.networkError("Response is not HTTP")
        }
        var lowerHeaders: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            lowerHeaders[String(describing: key).lowercased()] = String(describing: value)
        }
        return HTTPResponse(statusCode: http.statusCode, data: data, headers: lowerHeaders)
    }
}

public enum ProviderFetchError: Error, LocalizedError, Sendable {
    case notConfigured(String)
    case authExpired(String)
    case rateLimited(retryAfter: Date?)
    case httpError(Int, String)
    case decodingError(String)
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let msg): return msg
        case .authExpired(let msg): return msg
        case .rateLimited: return "Rate limited (HTTP 429)"
        case .httpError(let code, let msg): return "HTTP \(code): \(msg)"
        case .decodingError(let msg): return "Parsing error: \(msg)"
        case .networkError(let msg): return "Network error: \(msg)"
        }
    }
}

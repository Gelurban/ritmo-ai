import Foundation
import Darwin

public enum RitmoClientError: Error, Equatable, Sendable {
    case invalidOrigin, invalidPayload, incompatibleVersion(Int)
    case redirectBlocked, accessDenied, serverError(Int), clientError(Int), unexpectedResponse
    case network, timeout, storage, unconfigured, superseded
    case retryAfter(Date)

    var transient: Bool {
        switch self {
        case .network, .timeout, .serverError, .clientError(408), .clientError(429): true
        default: false
        }
    }
}

public struct ServerOrigin: Hashable, Codable, Sendable {
    public let url: URL

    public init(_ value: String) throws {
        guard var parts = URLComponents(string: value, encodingInvalidCharacters: false),
              parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              ["", "/"].contains(parts.percentEncodedPath),
              !value.hasSuffix(":"), !value.hasSuffix(":/"),
              parts.rangeOfPort == nil || parts.port != nil,
              (1...65535).contains(parts.port ?? 443),
              let host = parts.percentEncodedHost?.lowercased(), Self.validHost(host)
        else { throw RitmoClientError.invalidOrigin }
        parts.scheme = "https"
        parts.host = host
        parts.path = ""
        let port = parts.port
        parts.port = port == 443 ? nil : port
        guard let url = parts.url else { throw RitmoClientError.invalidOrigin }
        self.url = url
    }

    private static func validHost(_ host: String) -> Bool {
        if host.hasPrefix("["), host.hasSuffix("]") {
            var address = in6_addr()
            return inet_pton(AF_INET6, String(host.dropFirst().dropLast()), &address) == 1
        }
        guard !host.isEmpty, host.utf8.count <= 253 else { return false }
        if host.allSatisfy({ $0.isNumber || $0 == "." }) {
            var address = in_addr()
            return inet_pton(AF_INET, host, &address) == 1
        }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { part in
            (1...63).contains(part.utf8.count) && part.first != "-" && part.last != "-" &&
            part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    public init(from decoder: Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(url.absoluteString)
    }
}

public protocol RitmoTransport: Sendable {
    func fetch(from origin: ServerOrigin) async throws -> Data
}

final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public struct URLSessionRitmoTransport: RitmoTransport {
    private let session: URLSession

    static func configuration(timeout: TimeInterval = 10) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        return config
    }

    public init(timeout: TimeInterval = 10) {
        session = URLSession(configuration: Self.configuration(timeout: timeout))
    }

    public func fetch(from origin: ServerOrigin) async throws -> Data {
        let request = URLRequest(url: origin.url.appending(path: "v1/quotas"))
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: RedirectBlocker())
        } catch URLError.timedOut {
            throw RitmoClientError.timeout
        } catch {
            throw RitmoClientError.network
        }
        guard let http = response as? HTTPURLResponse else { throw RitmoClientError.unexpectedResponse }
        try Self.validate(status: http.statusCode)
        return data
    }

    static func validate(status: Int) throws {
        switch status {
        case 200: return
        case 300...399: throw RitmoClientError.redirectBlocked
        case 403: throw RitmoClientError.accessDenied
        case 400...499: throw RitmoClientError.clientError(status)
        case 500...599: throw RitmoClientError.serverError(status)
        default: throw RitmoClientError.unexpectedResponse
        }
    }
}

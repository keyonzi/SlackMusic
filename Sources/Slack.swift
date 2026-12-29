import Foundation
import Security

enum Failure: Error {
    case keychain(OSStatus), rejected(String), retry(Int?), invalid
    static let authCodes = ["invalid_auth", "account_inactive", "token_revoked", "token_expired",
                            "not_allowed_token_type", "not_authed"]
    var requiresVerification: Bool {
        guard case .rejected(let code) = self else { return false }
        return Self.authCodes.contains(code)
    }
    var label: String {
        switch self {
        case .keychain(let code): return "Keychain error \(code)"
        case .rejected(let code): return "Slack • \(code)"
        case .invalid: return "Unexpected Slack response"
        case .retry: return "Slack temporarily unavailable"
        }
    }
}

enum Vault {
    static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "local.personal.SlackMusic.user-token",
        kSecAttrAccount as String: "personal"
    ]
    static func load() throws -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var value: CFTypeRef?
        let code = SecItemCopyMatching(q as CFDictionary, &value)
        if code == errSecItemNotFound { return nil }
        guard code == errSecSuccess, let data = value as? Data,
              let token = String(data: data, encoding: .utf8) else { throw Failure.keychain(code) }
        return token
    }
    static func save(_ token: String) throws {
        var q = query
        q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let code = SecItemAdd(q as CFDictionary, nil)
        guard code == errSecSuccess else { throw Failure.keychain(code) }
    }
    static func remove() throws {
        let code = SecItemDelete(query as CFDictionary)
        guard code == errSecSuccess || code == errSecItemNotFound else { throw Failure.keychain(code) }
    }
}

final class Slack: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let token: String
    private let session: URLSession
    init(_ token: String) {
        self.token = token
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 12
        session = URLSession(configuration: config)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    private struct Reply: Decodable {
        let ok: Bool
        let profile: Profile?
        let error: String?
    }
    private struct Profile: Decodable {
        let status_text: String
        let status_emoji: String
        let status_expiration: Int?
    }
    static func parse(_ data: Data, _ response: HTTPURLResponse) throws -> Status {
        let code = response.statusCode
        if code == 429 {
            let delay = Int(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60
            throw Failure.retry(min(max(delay, 1), Int.max / 2))
        }
        if code >= 500 || code == 408 { throw Failure.retry(nil) }
        if code == 401 { throw Failure.rejected("invalid_auth") }
        guard code == 200 else {
            throw Failure.rejected("HTTP \(code) • check response")
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw Failure.invalid }
        if !reply.ok {
            let safe = Failure.authCodes + ["missing_scope", "restricted_action", "invalid_profile"]
            if reply.error == "internal_error" || reply.error == "fatal_error" { throw Failure.retry(nil) }
            if reply.error == "ratelimited" { throw Failure.retry(60) }
            throw Failure.rejected(safe.first(where: { $0 == reply.error }) ?? "API error")
        }
        guard let profile = reply.profile else { throw Failure.invalid }
        // A cleared status has no expiration to own. Never infer a clear
        // from a missing text or emoji field.
        if profile.status_text.isEmpty && profile.status_emoji.isEmpty { return .empty }
        // Omitted expiration means no expiry. It can never match a music lease.
        return Status(status_text: profile.status_text, status_emoji: profile.status_emoji,
                      status_expiration: profile.status_expiration ?? 0)
    }
    private enum Method: String {
        case account = "auth.test", read = "users.profile.get", write = "users.profile.set"
    }
    private func send(_ method: Method, body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: URL(string: "https://slack.com/api/" + method.rawValue)!)
        request.httpMethod = method == .read ? "GET" : "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request, delegate: self)
        guard let http = response as? HTTPURLResponse else { throw Failure.invalid }
        return (data, http)
    }
    private struct Account: Decodable { let ok: Bool; let team: String; let user: String }
    func account() async throws -> String {
        let (data, http) = try await send(.account)
        guard http.statusCode == 200,
              let info = try? JSONDecoder().decode(Account.self, from: data), info.ok else {
            _ = try Self.parse(data, http)
            throw Failure.invalid
        }
        return "\(info.team) • @\(info.user)"
    }
    func profile(_ change: Status? = nil) async throws -> Status {
        let body = try change.map { try JSONEncoder().encode(["profile": $0]) }
        let (data, http) = try await send(change == nil ? .read : .write, body: body)
        return try Self.parse(data, http)
    }
}

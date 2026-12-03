import Foundation
import CryptoKit

final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Experimental endpoints are isolated here. No persisted cookies, cache, or redirects.
public final class DotHTTPClient: Sendable {
    private let session: URLSession
    private let credentials: ChatGPTCredentials

    public init(credentials: ChatGPTCredentials) {
        self.credentials = credentials
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 30
        session = URLSession(configuration: configuration, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }

    init(credentials: ChatGPTCredentials, session: URLSession) {
        self.credentials = credentials
        self.session = session
    }

    deinit { session.invalidateAndCancel() }

    public func discover() async throws -> DotIdentity {
        try DotIdentity(primary: await authenticatedJSON(EndpointPolicy.api.appendingPathComponent("tbo/primary")))
    }

    public func verifyThread(_ dot: DotIdentity) async throws {
        let url = EndpointPolicy.cloud.appendingPathComponent("v1/threads").appendingPathComponent(dot.threadID)
        let response = try await authenticatedJSON(url)
        guard response["thread"]["id"].string == dot.threadID else { throw DotError.identityMismatch }
    }

    public func snapshot(_ snapshot: DotIdentity.Snapshot) async throws -> Data {
        try EndpointPolicy.validateSnapshot(snapshot.url)
        // Signed asset URLs are sufficient. Never send account authorization to the CDN.
        var request = URLRequest(url: snapshot.url)
        request.httpMethod = "GET"
        let (data, response) = try await session.data(for: request)
        try Self.check(response)
        guard data.count <= 16 * 1024 * 1024 else { throw DotError.invalidResponse }
        guard Self.sha256(data) == snapshot.sha256 else { throw DotError.snapshotMismatch }
        return data
    }

    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func authenticatedJSON(_ url: URL) async throws -> JSONValue {
        let (data, response) = try await authenticatedRequest(url)
        try Self.check(response)
        return try JSONValue.decode(data)
    }

    func authenticatedRequest(_ url: URL, method: String = "GET", body: JSONValue? = nil) async throws -> (Data, HTTPURLResponse) {
        try EndpointPolicy.validateAuthenticated(url)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer " + credentials.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue(credentials.accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
        request.setValue("codex", forHTTPHeaderField: "X-OpenAI-Product-Sku")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("DotWatchDiagnostic/0.1", forHTTPHeaderField: "User-Agent")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try body.encoded()
        }
        let label = DotHTTPDiagnostics.label(url), host = url.host ?? ""
        let metrics = DotHTTPMetricsCollector()
        let data: Data, received: URLResponse
        do { (data, received) = try await session.data(for: request, delegate: metrics) }
        catch {
            var entry: [String: Any] = ["request": label, "host": host,
                                        "error": (error as? URLError).map { "network_\($0.code.rawValue)" } ?? "other"]
            entry.merge(metrics.summary) { current, _ in current }
            DotHTTPDiagnostics.shared.record(entry)
            throw error
        }
        guard let response = received as? HTTPURLResponse else { throw DotError.invalidResponse }
        var entry: [String: Any] = ["request": label, "host": host, "status": response.statusCode, "bytes": data.count,
            "content_type": response.value(forHTTPHeaderField: "Content-Type") ?? "",
            "server": response.value(forHTTPHeaderField: "Server") ?? "",
            "via": response.value(forHTTPHeaderField: "Via") ?? "",
            "cloudflare_ray": response.value(forHTTPHeaderField: "CF-Ray") != nil]
        if response.statusCode >= 400 { entry["error_body"] = DotHTTPDiagnostics.errorBodyPrefix(data) }
        entry.merge(metrics.summary) { current, _ in current }
        DotHTTPDiagnostics.shared.record(entry)
        guard data.count <= 8 * 1024 * 1024 else { throw DotError.invalidResponse }
        return (data, response)
    }

    private static func check(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { throw DotError.invalidResponse }
        guard response.statusCode == 200 else { throw DotError.http(response.statusCode) }
    }
}

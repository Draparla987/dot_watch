import Foundation

/// Registro de red sin datos de la cuenta: qué petición se hizo, qué estado
/// devolvió y por qué camino salió. Nunca guarda la cabecera de autorización,
/// identificadores de la ruta ni el cuerpo de una respuesta correcta.
public final class DotHTTPDiagnostics: @unchecked Sendable {
    public static let shared = DotHTTPDiagnostics()
    private let lock = NSLock()
    private var entries: [[String: Any]] = []

    public func reset() { lock.withLock { entries.removeAll() } }
    public var snapshot: [[String: Any]] { lock.withLock { entries } }

    func record(_ entry: [String: Any]) {
        lock.withLock {
            entries.append(entry)
            if entries.count > 12 { entries.removeFirst(entries.count - 12) }
        }
    }

    /// Nombre fijo de la petición: la ruta real lleva identificadores de la cuenta.
    static func label(_ url: URL) -> String {
        let path = url.path
        if path.hasSuffix("/tbo/primary") { return "dot_lookup" }
        if path.contains("/v1/threads/") { return "thread_check" }
        if path.hasSuffix("/attach") { return "call_attach" }
        if path.hasSuffix("/stop") { return "call_stop" }
        if path.hasSuffix("/voice/calls") { return "call_create" }
        return "other"
    }

    /// Principio de una respuesta de error, sin secuencias largas que puedan
    /// ser identificadores o claves.
    static func errorBodyPrefix(_ data: Data) -> String {
        guard let text = String(data: data.prefix(400), encoding: .utf8) else { return "binary" }
        let scrubbed = text
            .replacingOccurrences(of: "[^\\s\"'<>]+@[^\\s\"'<>]+", with: "…", options: .regularExpression)
            .replacingOccurrences(of: "[A-Za-z0-9_.~+/=-]{24,}", with: "…", options: .regularExpression)
        return String(scrubbed.prefix(240))
    }
}

/// Métricas de la conexión de una sola petición: si pasó por un proxy, el
/// protocolo y el tipo de red. No guarda direcciones ni contenido.
final class DotHTTPMetricsCollector: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var value: [String: Any] = [:]
    var summary: [String: Any] { lock.withLock { value } }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let last = metrics.transactionMetrics.last else { return }
        let summary: [String: Any] = [
            "proxy": last.isProxyConnection, "reused_connection": last.isReusedConnection,
            "protocol": last.networkProtocolName ?? "unknown", "cellular": last.isCellular,
            "expensive": last.isExpensive, "constrained": last.isConstrained,
            "milliseconds": Int(metrics.taskInterval.duration * 1000),
        ]
        lock.withLock { value = summary }
    }
}

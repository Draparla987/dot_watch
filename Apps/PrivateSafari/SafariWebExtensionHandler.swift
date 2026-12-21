import Foundation
import SafariServices
import DotCore

/// Safari routes native messages only from this app's own signed extension.
/// Nothing is read from the official ChatGPT application's Keychain.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        guard let item = context.inputItems.first as? NSExtensionItem,
              let message = item.userInfo?[SFExtensionMessageKey] as? [String: Any],
              message["operation"] as? String == "connect",
              let credentials = message["credentials"] as? [String: Any],
              let token = credentials["access_token"] as? String, token.utf8.count <= 60_000,
              let account = credentials["account_id"] as? String, account.utf8.count <= 128,
              let data = try? JSONSerialization.data(withJSONObject: ["access_token": token, "account_id": account]),
              let transfer = try? PrivateCredentialTransfer(data: data, existingAccountID: nil) else {
            Self.reply(context, code: "invalid_session")
            return
        }
        let reply = ReplyContext(context)
        Task {
            var paso = NSLocalizedString("buscar tu Dot", comment: "")
            do {
                // Server authentication, Dot discovery and conversation validation
                // establish actual access; locally decoded JWT claims are only a
                // routing hint. This does not start voice or alter a conversation.
                let http = DotHTTPClient(credentials: transfer.credentials)
                let dot = try await http.discover()
                paso = NSLocalizedString("verificar la conversación de tu Dot", comment: "")
                try await http.verifyThread(dot)
                paso = NSLocalizedString("guardar la vinculación local", comment: "")
                try await BrowserStagingWorker.shared.stage(transfer)
                reply.complete(code: "ready")
            } catch {
                if (error as? DotError) == .accountChangeRequiresSignOut { reply.complete(code: "sign_out_first") }
                else { reply.complete(code: "access_unavailable", detalle: Self.detalle(seguroPara: error, paso: paso)) }
            }
        }
    }

    private static func detalle(seguroPara error: any Error, paso: String) -> String {
        // Nunca devuelve descripciones de errores de red, direcciones ni contenido del servidor.
        let mensaje = String(format: NSLocalizedString("La prueba falló al %@.", comment: ""), paso)
        switch error as? DotError {
        case .http(let codigo): return String(format: NSLocalizedString("%@ El servicio devolvió HTTP %@.", comment: ""), mensaje, String(codigo))
        case .invalidCredentials: return String(format: NSLocalizedString("%@ La sesión no es válida para esta operación.", comment: ""), mensaje)
        case .invalidResponse: return String(format: NSLocalizedString("%@ La respuesta del servicio no tiene el formato esperado.", comment: ""), mensaje)
        case .unavailable: return String(format: NSLocalizedString("%@ El servicio no indicó un Dot disponible para esta cuenta.", comment: ""), mensaje)
        case .identityMismatch: return String(format: NSLocalizedString("%@ El servicio devolvió una conversación distinta de la esperada.", comment: ""), mensaje)
        default:
            if let errorDeRed = error as? URLError {
                return String(format: NSLocalizedString("%@ Error de conexión %@.", comment: ""), mensaje, String(errorDeRed.errorCode))
            }
            return mensaje
        }
    }

    private static func reply(_ context: NSExtensionContext, code: String, detalle: String? = nil) {
        let item = NSExtensionItem()
        var respuesta: [String: Any] = ["ok": code == "ready", "code": code]
        respuesta["detalle"] = detalle
        item.userInfo = [SFExtensionMessageKey: respuesta]
        context.completeRequest(returningItems: [item], completionHandler: nil)
    }

    private final class ReplyContext: @unchecked Sendable {
        let context: NSExtensionContext
        init(_ context: NSExtensionContext) { self.context = context }
        func complete(code: String, detalle: String? = nil) {
            SafariWebExtensionHandler.reply(context, code: code, detalle: detalle)
        }
    }
}

private actor BrowserStagingWorker {
    static let shared = BrowserStagingWorker()
    func stage(_ transfer: PrivateCredentialTransfer) throws { try PrivateBrowserStaging.stage(transfer) }
}

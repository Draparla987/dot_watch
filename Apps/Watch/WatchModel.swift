import SwiftUI
@preconcurrency import WatchConnectivity
import DotCompanion

@MainActor final class WatchModel: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var character: UIImage?
    @Published private(set) var message = "Abre Dot en el iPhone para sincronizar tu Dot."
    @Published private(set) var phoneReachable = false
    private var store: WatchCharacterStore?
    private let session = WCSession.default
    #if PERSONAL_DIAGNOSTICS
    let voice = WatchVoiceController()
    var voicePairing: CharacterPairing? { store?.context }
    @Published private(set) var watchSignInReady = false
    @Published private(set) var syncingSignIn = false
    @Published private(set) var signInMessage = "Abre Dot en el iPhone para vincular el reloj."
    #endif

    override init() {
        super.init()
        if ReadmeDemo.enabled {
            character = UIImage(named: "ReadmeDemoDot")
            message = "Demostración sin cuenta"
            return
        }
        do {
            #if PERSONAL_DIAGNOSTICS
            // The phone hint can arrive during allocation. Replace that
            // transient journal snapshot once teardown has settled.
            voice.onReleaseFinished = { [weak self] recovering in
                guard let self else { return }
                let stored = (try? PrivateWatchKeychain.record())?.credential != nil
                self.saveReadiness(voiceAvailable: self.watchSignInReady, credentialsStored: stored)
                if recovering && !self.voice.busy { self.refresh() }
            }
            #else
            try PrivateWatchKeychain.clearPublicUpgrade()
            #endif
            store = try WatchCharacterStore(directory: URL.applicationSupportDirectory.appendingPathComponent("DotCharacter", isDirectory: true))
            updateImage()
        } catch { message = "No se pudo cargar tu Dot. Vuelve a sincronizar." }
        if WCSession.isSupported() {
            session.delegate = self
            session.activate()
        }
    }

    func refresh() {
        guard session.activationState == .activated else {
            message = "Conectando con el iPhone…"; return
        }
        phoneReachable = session.isReachable
        let context = session.receivedApplicationContext
        if let state = context["dot-character-state"] as? Data { receive(state) }
        #if PERSONAL_DIAGNOSTICS
        if let data = context[PrivateWatchPush.contextKey] as? Data { receiveHint(data) }
        #endif
        #if PERSONAL_DIAGNOSTICS
        // An explicit phone handover must not be undone by automatic refresh.
        if !watchSignInReady, !voice.busy, (try? PrivateWatchKeychain.record()) == nil {
            Task { await syncSignIn() }
        }
        #endif
        guard phoneReachable else {
            message = character == nil ? "Abre Dot en el iPhone para sincronizar tu Dot." : "Mostrando tu Dot guardado. Abre Dot en el iPhone para actualizarlo."
            return
        }
        message = "Sincronizando con el iPhone…"
        session.sendMessageData(Data("refresh-character-v1".utf8), replyHandler: nil) { @Sendable [weak self] _ in
            Task { @MainActor in self?.message = "Abre Dot en los dos dispositivos y vuelve a sincronizar." }
        }
    }

    private func receive(_ encoded: Data) {
        do {
            try store?.receiveContext(CharacterPairing.decode(encoded))
            #if PERSONAL_DIAGNOSTICS
            if let record = try PrivateWatchKeychain.record(),
               store?.context.map({ VoiceControl.pairingMatches(record.grant.pairing, $0) }) != true {
                voice.end(reason: "pairing_changed")
                try PrivateWatchKeychain.clearCredential()
            }
            #endif
            updateImage()
        } catch PairingError.staleTransfer { /* Late context cannot undo sign-out. */ }
        catch { message = "No se pudo sincronizar tu Dot. Vuelve a intentarlo." }
    }

    private func receive(image: Data, state: Data) {
        do {
            guard let store else { throw PairingError.invalidState }
            try store.receiveImage(image, state: CharacterPairing.decode(state))
            updateImage()
        } catch PairingError.staleTransfer { /* Ignore obsolete artwork. */ }
        catch { message = "No se pudo sincronizar tu Dot. Vuelve a intentarlo." }
    }

    private func updateImage() {
        character = store?.image().flatMap(UIImage.init(data:))
        #if PERSONAL_DIAGNOSTICS
        voice.verifyPairing(store?.context)
        let credentialRecord = try? PrivateWatchKeychain.record()
        let credentialsStored = credentialRecord?.credential != nil
        voice.updateCredentialPresence(credentialsStored)
        watchSignInReady = credentialRecord.map { record in
            record.grant.owner == .watch && record.credential != nil &&
            store?.context.map { VoiceControl.pairingMatches(record.grant.pairing, $0) } == true
        } ?? false
        let voiceAvailable = watchSignInReady
        if voiceAvailable, let pairing = store?.context {
            voice.recoverUnusedPreparation(pairing)
        }
        #else
        let credentialsStored = false, voiceAvailable = false
        #endif
        message = character == nil ? "Abre Dot en el iPhone para sincronizar tu Dot." : "Tu Dot está guardado en el reloj"
        saveReadiness(voiceAvailable: voiceAvailable, credentialsStored: credentialsStored)
    }

    private func saveReadiness(voiceAvailable: Bool, credentialsStored: Bool) {
        var report: [String: Any] = ["schema": 2, "authentic_character_loaded": character != nil,
                                    "voice_available": voiceAvailable, "credentials_stored": credentialsStored,
                                    "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"]
        #if PERSONAL_DIAGNOSTICS
        report["phone_push_receipt"] = voice.pushStatus
        // Report only whether cleanup is pending. A missing journal cannot
        // prove how a previous process ended or what the server acknowledged.
        do {
            if let entry = try PrivateWatchKeychain.journal() {
                report["voice_journal_state"] = entry.callID == nil ? "unresolved" : "known_target"
            } else { report["voice_journal_state"] = "clear" }
        } catch { report["voice_journal_state"] = "unavailable" }
        report["updated_at"] = Date().ISO8601Format(.init(includingFractionalSeconds: true))
        #endif
        if let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys) {
            try? CompanionStorage.write(data, to: URL.documentsDirectory.appendingPathComponent("diagnostics.json"))
        }
    }

    #if PERSONAL_DIAGNOSTICS
    private func receiveHint(_ data: Data) {
        guard !syncingSignIn, let pairing = voicePairing, data.count <= 2048,
              let push = try? JSONDecoder().decode(PrivateWatchPush.self, from: data) else { return }
        voice.acceptPush(push, for: pairing)
        saveReadiness(voiceAvailable: watchSignInReady, credentialsStored: (try? PrivateWatchKeychain.record()?.credential) != nil)
    }

    func syncSignIn() async {
        guard !syncingSignIn, voice.canSyncSignIn else { return }
        voice.resetVerification(reason: .sync)
        syncingSignIn = true; signInMessage = "Vinculando el reloj…"
        defer { syncingSignIn = false }
        do {
            let key = try PrivateWatchKeychain.key()
            let response = try await PrivateWatchChannel.send(PrivateWatchMessage(.sync, publicKey: key.publicKey.rawRepresentation))
            guard response.kind == .grant, let grant = response.grant, let envelope = response.envelope else { throw PrivateWatchError.invalid }
            try grant.follows(PrivateWatchKeychain.record()?.grant)
            let (value, hint) = try envelope.openForSync(with: key, grant: grant)
            // This correlated response is from the paired app, like its context.
            receive(try grant.pairing.encoded())
            guard store?.context == grant.pairing else { throw PrivateWatchError.stale }
            try PrivateWatchKeychain.save(PrivateWatchRecord(grant: grant, credential: value))
            updateImage()
            let accepted = voice.acceptPhoneHint(hint, for: grant.pairing)
            signInMessage = accepted ? "Reloj vinculado. Conversación sincronizada." : "Reloj vinculado. Se comprobará la conversación antes de llamar."
        } catch {
            voice.phoneSyncFailed()
            signInMessage = "Abre Dot en el iPhone y vuelve a tocar Vincular reloj."
        }
    }

    private func receivePrivate(_ message: PrivateWatchMessage, reply: PrivateWatchReply) async {
        guard message.kind == .revoke, let grant = message.grant, !syncingSignIn else {
            reply.send(PrivateWatchMessage(.failed, requestID: message.requestID, error: .busy)); return
        }
        voice.resetVerification(reason: .handover)
        syncingSignIn = true
        defer { syncingSignIn = false }
        do {
            try grant.follows(PrivateWatchKeychain.record()?.grant)
            try await voice.releaseForHandover()
            try PrivateWatchKeychain.save(PrivateWatchRecord(grant: grant, credential: nil))
            updateImage()
            signInMessage = "La voz está en el iPhone. Vuelve a vincular para llamar desde el reloj."
            reply.send(PrivateWatchMessage(.ack, requestID: message.requestID, grant: grant))
        } catch {
            reply.send(PrivateWatchMessage(.failed, requestID: message.requestID, error: .release))
        }
    }
    #endif

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor [weak self] in self?.refresh() }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor [weak self] in
            self?.phoneReachable = reachable
            if reachable { self?.refresh() }
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext["dot-character-state"] as? Data else { return }
        #if PERSONAL_DIAGNOSTICS
        let hint = applicationContext[PrivateWatchPush.contextKey] as? Data
        #endif
        Task { @MainActor [weak self] in
            self?.receive(data)
            #if PERSONAL_DIAGNOSTICS
            if let hint { self?.receiveHint(hint) }
            #endif
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        guard messageData.count <= 4096 else { return }
        #if PERSONAL_DIAGNOSTICS
        if messageData.starts(with: PrivateWatchPush.prefix) {
            let hint = Data(messageData.dropFirst(PrivateWatchPush.prefix.count))
            Task { @MainActor [weak self] in self?.receiveHint(hint) }
            return
        }
        #endif
        Task { @MainActor [weak self] in self?.receive(messageData) }
    }
    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data,
                             replyHandler: @escaping (Data) -> Void) {
        #if PERSONAL_DIAGNOSTICS
        if let request = try? PrivateWatchMessage.decode(messageData) {
            let reply = PrivateWatchReply(replyHandler)
            Task { @MainActor [weak self] in
                guard let self else { reply.send(PrivateWatchMessage(.failed, requestID: request.requestID, error: .setup)); return }
                await self.receivePrivate(request, reply: reply)
            }
            return
        }
        guard let request = try? VoiceControl.decode(messageData) else { replyHandler(Data()); return }
        let reply = VoiceControlReply(replyHandler)
        Task { @MainActor [weak self] in await self?.voice.receive(request, reply: reply) }
        #else
        replyHandler(Data())
        #endif
    }
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard file.metadata?["dot-character"] as? Int == 1,
              let state = file.metadata?["dot-character-state"] as? Data,
              let size = try? file.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 2 * 1024 * 1024,
              let data = try? Data(contentsOf: file.fileURL) else { return }
        // Copy before returning: WCSession removes the received temporary file.
        let latest = session.receivedApplicationContext["dot-character-state"] as? Data
        Task { @MainActor [weak self] in
            if let latest { self?.receive(latest) }
            self?.receive(image: data, state: state)
        }
    }
}

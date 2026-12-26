import Foundation
@preconcurrency import Network

/// Listen only for the short, user-confirmed handoff. The peer supplies no
/// text, coordinates or device identifiers. All callbacks run on the main queue.
@MainActor final class KeyboardDelivery {
    private let authorizedKey: () -> Data?
    init(authorizedKey: @escaping () -> Data? = {
        UserDefaults.standard.bool(forKey:"pad.keyboard") ? KeyboardKey.load() : nil
    }) {
        self.authorizedKey = authorizedKey
    }
    private var listener: NWListener?
    private var deadline: Task<Void,Never>?
    private var offer: KeyboardOffer?
    private var peers = [ObjectIdentifier:NWConnection]()
    private var completion: ((Bool) -> Void)?
    var pending: Bool { offer != nil }
    static var enabled: Bool {
        UserDefaults.standard.bool(forKey:"pad.keyboard") && KeyboardKey.load() != nil
    }

    func begin(_ text: String, valid: @escaping @MainActor @Sendable () -> Bool,
               completed: @escaping (Bool) -> Void) -> Bool {
        guard !pending, let key = authorizedKey(),
              let ticket = KeyboardOffer(text,now:ProcessInfo.processInfo.systemUptime) else { return false }
        let params = KeyboardWire.parameters()
        params.requiredLocalEndpoint = KeyboardWire.endpoint
        guard let server = try? NWListener(using:params) else { return false }
        offer = ticket
        completion = completed
        listener = server
        let id = ticket.id
        server.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                Task { @MainActor in if self?.offer?.id == id { self?.cancel() } }
            }
        }
        server.newConnectionHandler = { [weak self] peer in
            MainActor.assumeIsolated {
                guard let self, self.offer?.id == id, self.peers.count < 4 else { peer.cancel(); return }
                let keyID = ObjectIdentifier(peer)
                self.peers[keyID] = peer
                peer.start(queue:.main)
                DispatchQueue.main.asyncAfter(deadline:.now()+2) { [weak self,weak peer] in
                    if let peer, self?.peers[keyID] === peer {
                        self?.peers[keyID] = nil
                        peer.cancel()
                    }
                }
                peer.receiveMessage { [weak self,weak peer] data,_,_,_ in
                    MainActor.assumeIsolated {
                        guard let self, let peer, self.peers.removeValue(forKey:keyID) === peer,
                              self.offer?.id == id, let data,
                              let request = try? KeyboardWire.open(data,key:key,reply:false),
                              valid(), let result = self.offer?.response(request,now:ProcessInfo.processInfo.systemUptime),
                              let reply = try? KeyboardWire.seal(result,key:key,reply:true) else {
                            peer?.cancel()
                            return
                        }
                        peer.send(content:reply,completion:.contentProcessed { _ in peer.cancel() })
                        if self.offer?.finished == true { self.finish(request.operation == .submitted) }
                    }
                }
            }
        }
        deadline = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(KeyboardDraft.lifetime)) } catch { return }
            if self?.offer?.id == id { self?.cancel() }
        }
        server.start(queue:.main)
        return true
    }

    func cancel() { finish(false) }

    private func finish(_ dispatched: Bool) {
        deadline?.cancel(); deadline = nil
        listener?.cancel(); listener = nil
        for peer in peers.values { peer.cancel() }
        peers.removeAll()
        let done = completion
        completion = nil
        offer = nil
        done?(dispatched)
    }
}

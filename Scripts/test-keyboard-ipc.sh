#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/Check.swift" <<'SWIFT'
import Foundation
import Network
@main struct Check {
    @MainActor static func main() async throws {
        let key = KeyboardKey.generate()
        let host = KeyboardDelivery(authorizedKey:{ key })
        let text = "中文 iPad Pro 测试 🇨🇳"
        var dispatched: Bool?
        let ok = host.begin(text,valid:{ true },completed:{ dispatched = $0 })
        precondition(ok && host.pending)
        let timer = Task {
            try await Task.sleep(for:.seconds(12))
            fatalError("Loopback deadline")
        }
        try await Task.sleep(for:.milliseconds(400))
        func request(_ packet:KeyboardPacket) async throws -> KeyboardPacket {
            let peer = NWConnection(to:KeyboardWire.endpoint,using:KeyboardWire.parameters())
            peer.start(queue:.main)
            defer { peer.cancel() }
            let body = try KeyboardWire.seal(packet,key:key,reply:false)
            let data: Data = try await withCheckedThrowingContinuation { done in
                peer.send(content:body,completion:.contentProcessed { _ in })
                peer.receiveMessage { bytes,_,_,_ in
                    if let bytes { done.resume(returning:bytes) }
                    else { done.resume(throwing:CocoaError(.fileReadUnknown)) }
                }
            }
            let answer = try KeyboardWire.open(data,key:key,reply:true)
            precondition(answer.request == packet.request)
            return answer
        }
        let draft = try await request(.init(operation:.fetch))
        precondition(draft.text == text && draft.operation == .preview && dispatched == nil)
        let accepted = try await request(.init(operation:.approve,ticket:draft.ticket))
        precondition(accepted.operation == .permit && dispatched == nil)
        let ack = try await request(.init(operation:.submitted,ticket:draft.ticket))
        precondition(ack.operation == .acknowledged && dispatched == true && !host.pending)
        timer.cancel()
        print("PASS: real local socket, user review, one-shot grant and delivery receipt on macOS")
    }
}
SWIFT
swiftc -swift-version 6 Examples/KeyboardLink/*.swift Examples/CellUseDemo/KeyboardDelivery.swift "$tmp/Check.swift" -o "$tmp/test"
"$tmp/test"

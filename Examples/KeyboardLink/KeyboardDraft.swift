import Foundation

/// A proposed insertion is separate from the reply inbox, clipboard and HID
/// commands. Text is never put in the diagnostic or session history formats.
enum KeyboardDraft {
    static let limit = 8192
    static let lifetime = 45.0
    static func permitted(_ text: String) -> Bool {
        guard !text.isEmpty, text.utf8.count <= limit,
              !text.lowercased().hasPrefix("[[skydive:"),
              !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return false }
        // Do not silently delete characters or fold Unicode. Allow LF and ZWJ,
        // reject control keys and invisible bidi override/isolation directives.
        return text.unicodeScalars.allSatisfy {
            switch $0.value {
            case 0x0A: true
            case 0...0x1F, 0x7F...0x9F, 0x202A...0x202E, 0x2066...0x2069: false
            default: true
            }
        }
    }

    static func pairingPublicKey(_ marker: String) -> Data? {
        guard marker.hasPrefix("SD80#"), marker.utf8.count == 49,
              let data = Data(base64Encoded:String(marker.dropFirst(5))), data.count == 32 else { return nil }
        return data
    }
}

struct KeyboardPacket: Codable, Sendable {
    enum Operation: String, Codable, Sendable {
        case fetch, preview, approve, permit, submitted, cancel, acknowledged
    }
    let operation: Operation
    var request = UUID()
    var ticket: UUID?
    var text: String?
    var expires: Double?

    // Keep the authenticated datagram below 9 KiB even for 8192 bytes of
    // quotes, slashes or newlines. JSON-escaping the draft can double its size.
    func encoded() throws -> Data {
        var header = self
        header.text = nil
        var bytes = try JSONEncoder().encode(header)
        bytes.append(0)
        if let text {
            guard operation == .preview, KeyboardDraft.permitted(text) else {
                throw CocoaError(.coderInvalidValue)
            }
            bytes.append(contentsOf:text.utf8)
        }
        guard bytes.count < 9000 else { throw CocoaError(.coderInvalidValue) }
        return bytes
    }

    static func decode(_ bytes: Data) throws -> Self {
        guard bytes.count < 9000, let separator = bytes.firstIndex(of:0) else {
            throw CocoaError(.coderInvalidValue)
        }
        var packet = try JSONDecoder().decode(Self.self,from:Data(bytes[..<separator]))
        let body = bytes[bytes.index(after:separator)...]
        guard packet.text == nil else { throw CocoaError(.coderInvalidValue) }
        if packet.operation == .preview {
            guard let draft = String(data:body,encoding:.utf8), KeyboardDraft.permitted(draft) else {
                throw CocoaError(.coderInvalidValue)
            }
            packet.text = draft
        } else if !body.isEmpty { throw CocoaError(.coderInvalidValue) }
        return packet
    }
}

/// Requests must be authenticated before entering this state machine. The
/// keyboard can only submit its own reviewed, non-expired, single-use ticket.
struct KeyboardOffer {
    let id = UUID()
    let text: String
    let expires: Double
    private(set) var granted = false
    private(set) var finished = false

    init?(_ text: String, now: Double) {
        guard KeyboardDraft.permitted(text) else { return nil }
        self.text = text
        expires = now + KeyboardDraft.lifetime
    }

    mutating func response(_ packet: KeyboardPacket, now: Double) -> KeyboardPacket? {
        guard !finished, now < expires, packet.text == nil else { return nil }
        if packet.operation == .fetch, !granted, packet.ticket == nil {
            return KeyboardPacket(operation:.preview,request:packet.request,ticket:id,text:text,expires:expires)
        }
        guard packet.ticket == id else { return nil }
        switch packet.operation {
        case .approve where !granted:
            granted = true
            return KeyboardPacket(operation:.permit,request:packet.request,ticket:id,expires:min(now+1,expires))
        case .submitted where granted, .cancel where !granted:
            finished = true
            return KeyboardPacket(operation:.acknowledged,request:packet.request,ticket:id)
        default:
            return nil
        }
    }
}

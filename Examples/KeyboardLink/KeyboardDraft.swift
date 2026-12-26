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

    static func pairingMarker(_ text: String) -> Bool {
        text.hasPrefix("Skydive#") && text.utf8.count == 14 &&
        text.utf8.suffix(6).allSatisfy { (48...57).contains($0) }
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

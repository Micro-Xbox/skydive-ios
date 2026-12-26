import AppIntents
import Foundation

/// LiveActivityIntent runs in the containing app process. Never let a button
/// from an expired Live Activity mutate a more recent session.
@MainActor enum SessionButtons {
    static var id = ""
    static var pause: (() -> Void)?
    static var stop: (() -> Void)?

    static func clear(_ token: String) {
        guard token == id else { return }
        id = ""
        pause = nil
        stop = nil
    }
}

struct PauseSkydiveSession: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause Skydive"
    static var isDiscoverable: Bool { false }
    @Parameter(title:"Session") var token: String
    init() {}
    init(_ token: String) { self.token = token }
    @MainActor func perform() async throws -> some IntentResult {
        if token == SessionButtons.id { SessionButtons.pause?() }
        return .result()
    }
}

struct EndSkydiveSession: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Skydive"
    static var isDiscoverable: Bool { false }
    @Parameter(title:"Session") var token: String
    init() {}
    init(_ token: String) { self.token = token }
    @MainActor func perform() async throws -> some IntentResult {
        if token == SessionButtons.id { SessionButtons.stop?() }
        return .result()
    }
}

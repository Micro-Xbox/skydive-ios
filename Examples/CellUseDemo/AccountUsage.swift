import Foundation

struct AccountUsage: Decodable, Sendable {
    struct Limits: Decodable, Sendable {
        let primary_window: Window?
        let secondary_window: Window?

        private enum CodingKeys: String, CodingKey { case primary_window, secondary_window }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy:CodingKeys.self)
            primary_window = try? values.decode(Window.self,forKey:.primary_window)
            secondary_window = try? values.decode(Window.self,forKey:.secondary_window)
        }
    }
    struct Window: Decodable, Sendable {
        let used_percent: Double
        let limit_window_seconds: Int
        let reset_at: Int

        var label: String {
            let seconds = limit_window_seconds
            if seconds == 604800 { return "Weekly" }
            if seconds % 3600 == 0 { return "\(seconds/3600) hour" }
            return "\(seconds/60) min"
        }
        var remaining: String { (1-used_percent/100).formatted(.percent.precision(.fractionLength(0...2))) }
    }
    let plan_type: String?
    var plan: String? { SessionModelReport.name(plan_type) }
    var currentWindows: [Window] { current(at:Date()) }
    func current(at date: Date) -> [Window] {
        windows.filter { Double($0.reset_at) > date.timeIntervalSince1970 }
    }
    var highestUsage: Double? {
        currentWindows.map(\.used_percent).max()
    }
    enum Warning: Equatable { case near, reached }
    var warning: Warning? {
        guard let peak = highestUsage, peak >= 90 else { return nil }
        return peak >= 100 ? .reached : .near
    }
    let rate_limit: Limits?
    var windows: [Window] {
        [rate_limit?.primary_window,rate_limit?.secondary_window].compactMap { $0 }.filter {
            (0...100).contains($0.used_percent) && $0.limit_window_seconds > 0 && $0.reset_at > 0
        }
    }

    struct Change: Codable, Sendable {
        let seconds: Int
        let points: Double
    }
    func changes(since before: AccountUsage) -> [Change] {
        windows.compactMap { current in
            guard let start = before.windows.first(where:{
                $0.limit_window_seconds == current.limit_window_seconds && $0.reset_at == current.reset_at
            }), current.used_percent >= start.used_percent else { return nil }
            return Change(seconds:current.limit_window_seconds,points:current.used_percent-start.used_percent)
        }
    }
}

/// A read-only projection of explicit server fields. Do not derive an
/// entitlement, model selection or inference speed from plan or local pacing.
struct SessionModelReport: Equatable, Sendable {
    private(set) var model: String?
    private(set) var speed: String?

    init(_ fields: [String:Any] = [:]) { merge(fields) }

    mutating func merge(_ fields: [String:Any]) {
        if fields["model"] != nil {
            let reported = Self.name(fields["model"])
            if model != reported { speed = nil }
            model = reported
        }
        if fields["model_speed"] != nil {
            speed = Self.name(fields["model_speed"])
        }
    }

    static func name(_ input: Any?) -> String? {
        guard let value = input as? String, !value.isEmpty, value.utf8.count <= 96,
              value.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                    (97...122).contains($0) || [45,46,47,58,95].contains($0) }) else { return nil }
        return value
    }
}

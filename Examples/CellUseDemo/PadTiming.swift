import Foundation

/// Width and height used *both* for the advertised viewport and WebRTC.
struct StreamViewport: Equatable {
    let width: Int
    let height: Int

    init(pixels: CGSize, tablet: Bool, compact: Bool) {
        let ratio = pixels.width / pixels.height
        if tablet && !compact && ratio > 1 {
            // The old 720x540 landscape stream had only 56% of the pixels of
            // the same iPad in portrait. Keep the short edge, cap the budget.
            width = min(1152, 2 * Int((360 * ratio).rounded()))
        } else {
            width = 720
        }
        height = max(2, 2 * Int((Double(width) / (2 * ratio)).rounded()))
    }
}

/// Budget the actual HID transport time into each interval. Never run a
/// backlog of overdue key presses or shorten the final vertical lift hold.
struct PadTiming {
    let mode: String
    init(_ preference: String?) { mode = preference ?? "balanced" }

    func wait(requested: Double, typing: Bool, transport: Double) -> Double {
        if !typing && requested >= 0.10 { return requested }
        let target: Double
        if typing {
            target = mode == "fast" ? 0.021 : (mode == "slow" ? 0.060 : 0.032)
        } else {
            target = requested
        }
        return max(0, target - max(0, transport))
    }

    var dragStepMS: Int { mode == "fast" ? 14 : (mode == "slow" ? 26 : 18) }
}

import SwiftUI
import VideoToolbox

/// One session, opt-in. Retain a reference to the last published source and
/// at most one action frame. No recording, file writes or extra capture pump.
@MainActor @Observable final class PadVideoMonitor {
    private(set) var enabled = false
    @ObservationIgnored private(set) var source: CGImage?
    @ObservationIgnored private var expiry: Task<Void,Never>?
    private(set) var snapshot: MonitorFrame?

    func setEnabled(_ value: Bool) {
        clear()
        enabled = value
    }
    func published(_ image: CGImage) {
        if enabled { source = image }
    }
    func record(_ frame: MonitorFrame) {
        guard enabled, !frame.trace.isEmpty else { return }
        snapshot = frame
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(15)) } catch { return }
            self?.discard()
        }
    }
    func discard() {
        expiry?.cancel()
        expiry = nil
        snapshot = nil
    }
    func clear() {
        source = nil
        discard()
    }
    func returned() { source = nil }
    func stop() { setEnabled(false) }
}

/// Show a single, user-requested frame only after screen sharing has paused.
/// Changing the scene, resuming or dismissing destroys the review.
struct ActionReview: View {
    let frame: MonitorFrame
    let dismiss: () -> Void
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        VStack(spacing:8) {
            if let image {
                Image(decorative:image,scale:2).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius:15))
                    .allowsHitTesting(false)
            } else if failed {
                Text("Preview unavailable")
            } else { ProgressView() }
            Text("Earlier shared frame. The pointer shows the requested target or delivered touch.").font(.caption)
            Button("Clear preview",action:dismiss)
        }
        .privacySensitive()
        .task {
            let emblem = ImageRenderer(content:SkydiveEmblem(size:90,compact:true)).cgImage
            let renderer = MonitorRenderer(logo:emblem,reduceMotion:UIAccessibility.isReduceMotionEnabled)
            guard let pixel = await renderer.render(frame), !Task.isCancelled else { failed = true; return }
            var output: CGImage?
            if VTCreateCGImageFromCVPixelBuffer(pixel.value,options:nil,imageOut:&output) == noErr,
               let output { image = output } else { failed = true }
        }
        .task {
            do { try await Task.sleep(for:.seconds(15)) } catch { return }
            dismiss()
        }
    }
}

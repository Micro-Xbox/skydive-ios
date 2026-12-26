@preconcurrency import AVKit
import CoreMedia
import SwiftUI

/// Explicit AVKit video-call PiP. It never creates a floating UIWindow, plays
/// silent audio, or starts by itself. The OS owns placement and transport UI.
@MainActor @Observable final class PadVideoMonitor: NSObject, AVPictureInPictureControllerDelegate {
    private(set) var running = false
    private(set) var problem = ""
    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var surface: VideoSurface?
    @ObservationIgnored private var pump: Task<Void,Never>?
    @ObservationIgnored private var watchdog: Task<Void,Never>?
    @ObservationIgnored private var revision: UInt64 = 0

    func start(from anchor: UIView, read: @escaping @MainActor () -> MonitorFrame?) {
        guard !running, anchor.window != nil, AVPictureInPictureController.isPictureInPictureSupported() else {
            problem = "系统当前不支持画中画。"
            return
        }
        guard read() != nil else { problem = "请等共享画面就绪后再试。"; return }
        let call = AVPictureInPictureVideoCallViewController()
        call.preferredContentSize = CGSize(width:432,height:243)
        let video = VideoSurface(frame:call.view.bounds)
        video.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        video.display.videoGravity = .resizeAspect
        // The PiP preview must not become a recursive, tappable screen inside
        // the stream. Some recording/mirroring configurations may blank it.
        video.display.preventsCapture = true
        call.view.addSubview(video)
        let source = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView:anchor,contentViewController:call)
        let pip = AVPictureInPictureController(contentSource:source)
        pip.canStartPictureInPictureAutomaticallyFromInline = false
        pip.delegate = self
        controller = pip
        surface = video
        problem = ""
        running = true
        let emblem = ImageRenderer(content:SkydiveEmblem(size:90,compact:true)).cgImage
        let renderer = MonitorRenderer(logo:emblem,reduceMotion:UIAccessibility.isReduceMotionEnabled)
        pump = Task { [weak self,weak video,weak pip] in
            var requested = false
            var cleared = false
            while !Task.isCancelled {
                guard let self, let video, let pip, self.controller === pip else { return }
                let version = self.revision
                if let frame = read() {
                    if video.ready, let pixel = await renderer.render(frame),
                       !Task.isCancelled, self.controller === pip, version == self.revision {
                        video.enqueue(pixel.value)
                        cleared = false
                        if !requested, pip.isPictureInPicturePossible {
                            requested = true
                            pip.startPictureInPicture()
                        }
                    }
                } else if !cleared {
                    video.clear()
                    cleared = true
                }
                do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
            }
        }
        watchdog = Task { [weak self,weak pip] in
            do { try await Task.sleep(for:.seconds(5)) } catch { return }
            guard let self, let pip, self.controller === pip, !pip.isPictureInPictureActive else { return }
            self.stop()
            self.problem = "画中画未启动，请检查系统多任务与画中画设置。"
        }
    }

    func clear() {
        revision &+= 1
        surface?.clear()
    }

    func stop() {
        watchdog?.cancel(); watchdog = nil
        pump?.cancel(); pump = nil
        clear()
        controller?.delegate = nil
        if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
        controller?.contentSource = nil
        controller = nil
        surface = nil
        running = false
        problem = ""
    }

    // AVKit's protocol does not require a main actor caller. Only pass
    // stable identity and integer error codes across the actor boundary.
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pip: AVPictureInPictureController) {
        let id = ObjectIdentifier(pip)
        Task { @MainActor [weak self] in
            guard let self, let current = self.controller, ObjectIdentifier(current) == id else { return }
            self.watchdog?.cancel()
            self.watchdog = nil
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pip: AVPictureInPictureController) {
        let id = ObjectIdentifier(pip)
        Task { @MainActor [weak self] in
            guard let self, let current = self.controller, ObjectIdentifier(current) == id else { return }
            self.stop()
        }
    }

    nonisolated func pictureInPictureController(_ pip: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        let id = ObjectIdentifier(pip)
        let code = (error as NSError).code
        Task { @MainActor [weak self] in
            guard let self, let current = self.controller, ObjectIdentifier(current) == id else { return }
            self.stop()
            self.problem = "系统拒绝启动画中画（\(code)）。会话仍在运行。"
        }
    }

    nonisolated func pictureInPictureController(_ pip: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        // The app has a single existing scene with a persistent call surface.
        completionHandler(true)
    }
}

@MainActor private final class VideoSurface: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var display: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    var ready: Bool {
        if display.sampleBufferRenderer.requiresFlushToResumeDecoding { clear() }
        return display.sampleBufferRenderer.isReadyForMoreMediaData
    }
    func clear() {
        display.sampleBufferRenderer.flush(removingDisplayedImage:true,completionHandler:nil)
    }
    func enqueue(_ pixel: CVPixelBuffer) {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator:kCFAllocatorDefault,imageBuffer:pixel,
            formatDescriptionOut:&format) == noErr, let format else { return }
        var timing = CMSampleTimingInfo(duration:CMTime(value:1,timescale:10),
            presentationTimeStamp:CMClockGetTime(CMClockGetHostTimeClock()),decodeTimeStamp:.invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator:kCFAllocatorDefault,imageBuffer:pixel,
            formatDescription:format,sampleTiming:&timing,sampleBufferOut:&sample) == noErr, let sample else { return }
        if let array = CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:true),
           let raw = CFArrayGetValueAtIndex(array,0) {
            let attributes = unsafeBitCast(raw,to:CFMutableDictionary.self)
            CFDictionarySetValue(attributes,Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        display.sampleBufferRenderer.enqueue(sample)
    }
}

struct MonitorButton: UIViewRepresentable {
    let monitor: PadVideoMonitor
    let read: @MainActor () -> MonitorFrame?
    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(configuration:.tinted())
        button.addAction(UIAction { [weak button] _ in
            guard let button else { return }
            if monitor.running { monitor.stop() } else { monitor.start(from:button,read:read) }
        },for:.primaryActionTriggered)
        return button
    }
    func updateUIView(_ button: UIButton, context: Context) {
        var style = UIButton.Configuration.tinted()
        style.image = UIImage(systemName:monitor.running ? "pip.exit" : "pip.enter")
        style.imagePadding = 7
        style.title = monitor.running ? "关闭画中画" : "打开会话画中画"
        button.configuration = style
    }
}

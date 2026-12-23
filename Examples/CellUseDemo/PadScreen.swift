import UIKit
import DeviceHubCore
import DeviceHubClient
import CellUse
import CellUseRuntime

// Screenshot metadata distinguishes aspect ratios but cannot identify which
// landscape edge is up. Resolve the digitizer origin using UIKit's fixed space.
@MainActor enum PadScreen {
    // Only taps use the measured insets. Swipes keep their wider edge exclusions.
    static func tapBounds() -> ClosedRange<Double> {
        let fallback = 0.055...0.95
        guard UIDevice.current.userInterfaceIdiom == .pad,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive && $0.session.role == .windowApplication }),
              let window = scene.keyWindow else { return fallback }
        let screen = scene.screen.bounds
        guard abs(window.bounds.height-screen.height)<2, abs(window.bounds.width-screen.width)<2,
              screen.height > 0 else { return fallback }
        let top = max(28, window.safeAreaInsets.top + 4)
        let bottom = max(24, window.safeAreaInsets.bottom + 4)
        guard top + bottom < screen.height else { return fallback }
        return Double(top/screen.height)...Double(1-bottom/screen.height)
    }

    static func orientation(_ frame: RemoteDisplayFrame) -> ScreenOrientation? {
        let w = frame.image.width, h = frame.image.height
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            return frame.metadata.orientation == .portrait && h > w ? .portrait : nil
        }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.session.role == .windowApplication && $0.activationState != .unattached })
        else { return nil }
        let space = scene.screen.coordinateSpace
        let fixed = scene.screen.fixedCoordinateSpace
        let bounds = space.bounds
        guard w > 0, h > 0, bounds.height > 0,
              abs(Double(w)/Double(h) - Double(bounds.width/bounds.height)) < 0.025 else { return nil }
        let corner = space.convert(bounds.origin, to: fixed)
        let right = corner.x > fixed.bounds.midX
        let bottom = corner.y > fixed.bounds.midY
        switch (right, bottom, w > h) {
        case (false,false,false): return .portrait
        case (true,true,false): return .portraitUpsideDown
        case (true,false,true): return .landscapeLeft
        case (false,true,true): return .landscapeRight
        default: return nil
        }
    }

    static func command(_ event: PhoneInputEvent, size: CGSize, orientation: ScreenOrientation) throws -> DeviceCommand {
        let w = Int(size.width), h = Int(size.height)
        if orientation == .portrait { return CellUseRuntime.nativeCommand(event, width:w, height:h) }
        let pixels = orientation.orientedSize(for: PixelSize(width:w, height:h))
        let viewport = Viewport(origin: Point2D(x:0,y:0), size: Size2D(width:Double(w),height:Double(h)))
        func point(_ x: Double, _ y: Double) throws -> TargetPixelPoint {
            guard let result = RemoteCoordinateMapper.mapInitialTouch(
                Point2D(x:x*Double(w), y:y*Double(h)), in:viewport,
                targetPixels:pixels, orientation:orientation) else { throw GlideReconnectError.portrait }
            return result
        }
        switch event {
        case let .tap(x,y): return .tap(try point(x,y))
        case let .touch(x,y,phase):
            let native: TouchPhase = switch phase { case .began: .began; case .moved: .moved; case .ended: .ended }
            return .touch(TouchCommand(contactID:0, point:try point(x,y), phase:native))
        default: return CellUseRuntime.nativeCommand(event, width:w, height:h)
        }
    }
}

import CellUse
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct MonitorGeometry {
    static let canvas = CGSize(width:864,height:486)
    let screen: CGRect
    let captions: CGRect

    init(source: CGSize) {
        let space = CGRect(x:16,y:16,width:source.width > source.height ? 478 : 330,height:454)
        let scale = min(space.width / source.width,space.height / source.height)
        let width = source.width * scale, height = source.height * scale
        screen = CGRect(x:space.midX-width/2,y:space.midY-height/2,width:width,height:height)
        captions = CGRect(x:space.maxX+20,y:16,width:Self.canvas.width-space.maxX-52,height:454)
    }

    /// Input is expressed in top-left normalized *stream* coordinates. Never
    /// rotate a second time using the physical digitizer orientation.
    func pixel(_ point: CGPoint) -> CGPoint {
        CGPoint(x:screen.minX + point.x*screen.width,y:screen.maxY - point.y*screen.height)
    }
}

struct ControlTrace: Sendable {
    struct Sample: Sendable {
        let point: CGPoint
        let time: Double
        let tap: Bool
    }
    private var samples: [Sample] = []
    private(set) var lastAction = -Double.infinity

    /// A validated computer.move without a held contact indicates a target
    /// only. It never creates a click ring or increments delivered actions.
    mutating func point(at point: CGPoint, time: Double) {
        guard (0...1).contains(point.x), (0...1).contains(point.y) else { return }
        samples = [Sample(point:point,time:time,tap:false)]
    }

    /// Called only after DeviceSession.command returned successfully.
    mutating func delivered(_ event: PhoneInputEvent, at time: Double) {
        switch event {
        case let .tap(x,y):
            samples = [Sample(point:CGPoint(x:x,y:y),time:time,tap:true)]
        case let .touch(x,y,phase):
            if phase == .began { samples.removeAll(keepingCapacity:true) }
            samples.append(Sample(point:CGPoint(x:x,y:y),time:time,tap:false))
            if samples.count > 16 { samples.removeFirst(samples.count - 16) }
        case .character, .releaseAll:
            samples.removeAll(keepingCapacity:true)
        }
        lastAction = time
    }

    func visible(at now: Double) -> [Sample] {
        guard let last = samples.last, (0...1.1).contains(now-last.time) else { return [] }
        return samples.filter { now-$0.time <= 0.36 || $0.time == last.time }
    }
}

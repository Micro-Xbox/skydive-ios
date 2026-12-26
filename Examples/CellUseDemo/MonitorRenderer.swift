import CoreGraphics
import CoreText
import CoreVideo
import Foundation

/// Immutable, local preview of an actual frame from the WebRTC screen call.
/// None of these composed pixels are passed back to the outgoing video source.
struct MonitorFrame: Sendable {
    let image: CGImage
    let trace: [ControlTrace.Sample]
    let state: String
    let speech: String
    let reply: String
    let level: Double
    let working: Bool
    let time: Double
    let streamingReply: Bool
    let showRing: Bool
}

struct MonitorPixel: @unchecked Sendable {
    // Read-only after leaving the serial drawing actor.
    let value: CVPixelBuffer
}

actor MonitorRenderer {
    private var pool: CVPixelBufferPool?
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let logo: CGImage?
    private let reduceMotion: Bool

    init(logo: CGImage?, reduceMotion: Bool) {
        self.logo = logo
        self.reduceMotion = reduceMotion
    }

    func render(_ frame: MonitorFrame) -> MonitorPixel? {
        let bounds = CGRect(origin:.zero,size:MonitorGeometry.canvas)
        let width = Int(bounds.width), height = Int(bounds.height)
        if pool == nil {
            let options: [CFString:Any] = [
                kCVPixelBufferIOSurfacePropertiesKey:[:] as CFDictionary,
                kCVPixelBufferWidthKey:width,kCVPixelBufferHeightKey:height,
                kCVPixelBufferPixelFormatTypeKey:kCVPixelFormatType_32BGRA,
                kCVPixelBufferCGBitmapContextCompatibilityKey:true
            ]
            guard CVPixelBufferPoolCreate(nil,nil,options as CFDictionary,&pool) == kCVReturnSuccess else { return nil }
        }
        var buffer: CVPixelBuffer?
        let cap = [kCVPixelBufferPoolAllocationThresholdKey:5] as CFDictionary
        guard !Task.isCancelled, let pool,
              CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil,pool,cap,&buffer) == kCVReturnSuccess,
              let pixel = buffer, CVPixelBufferLockBaseAddress(pixel,[]) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixel,[]) }
        guard let base = CVPixelBufferGetBaseAddress(pixel),
              let ctx = CGContext(data:base,width:width,height:height,bitsPerComponent:8,
                bytesPerRow:CVPixelBufferGetBytesPerRow(pixel),space:colorSpace,
                bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        let layout = MonitorGeometry(source:CGSize(width:frame.image.width,height:frame.image.height))
        let light = CGColor(gray:0.98,alpha:1)
        let blue = CGColor(red:0.51,green:0.81,blue:1,alpha:1)
        ctx.setFillColor(CGColor(red:0.042,green:0.075,blue:0.135,alpha:1))
        ctx.fill(bounds)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect:layout.screen,cornerWidth:14,cornerHeight:14,transform:nil))
        ctx.clip()
        ctx.interpolationQuality = .medium
        ctx.draw(frame.image,in:layout.screen)
        pointer(frame,layout:layout,in:ctx)
        ctx.restoreGState()

        let column = layout.captions
        let amplitude = reduceMotion ? 0 : min(1,max(0,frame.level))
        let size = 68.0 + amplitude * 11
        if let logo {
            ctx.saveGState()
            ctx.translateBy(x:column.minX+42,y:column.maxY-52)
            let angle = frame.working && !reduceMotion ? 0.13 * sin(frame.time*5) : 0
            ctx.rotate(by:angle)
            ctx.setShadow(offset:.zero,blur:frame.working ? 18 : 7,color:blue)
            ctx.draw(logo,in:CGRect(x:-size/2,y:-size/2,width:size,height:size))
            ctx.restoreGState()
        }
        draw(frame.state,size:30,color:blue,
             rect:CGRect(x:column.minX+90,y:column.maxY-84,width:column.width-90,height:55),in:ctx)
        var top = column.maxY - 100
        if !frame.speech.isEmpty {
            draw(String(frame.speech.suffix(36)),size:26,color:blue,tail:true,
                 rect:CGRect(x:column.minX,y:top-93,width:column.width,height:93),in:ctx)
            top -= 105
        }
        let rect = CGRect(x:column.minX,y:column.minY+8,width:column.width,height:top-column.minY-8)
        ctx.setFillColor(CGColor(gray:1,alpha:0.09))
        ctx.addPath(CGPath(roundedRect:rect,cornerWidth:20,cornerHeight:20,transform:nil))
        ctx.fillPath()
        let content = frame.streamingReply ? String(frame.reply.suffix(150)) : String(frame.reply.prefix(150))
        draw(content,size:29,color:light,tail:frame.streamingReply,rect:rect.insetBy(dx:16,dy:12),in:ctx)
        ctx.flush()
        return MonitorPixel(value:pixel)
    }

    private func draw(_ text: String, size: CGFloat, color: CGColor, tail: Bool = false, rect: CGRect, in context: CGContext) {
        let font = CTFontCreateWithName("PingFangSC-Medium" as CFString,size,nil)
        let string = NSAttributedString(string:text,attributes:[
            NSAttributedString.Key(kCTFontAttributeName as String):font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):color
        ])
        let setter = CTFramesetterCreateWithAttributedString(string)
        let path = CGPath(rect:rect,transform:nil)
        var frame = CTFramesetterCreateFrame(setter,CFRangeMake(0,0),path,nil)
        // Keep recent lines visible while a transcript is growing. Sample
        // complete grapheme boundaries so emoji and mixed text stay intact.
        if tail, CTFrameGetVisibleStringRange(frame).length < string.length {
            let boundaries = text.indices.map { $0.utf16Offset(in:text) }
            var low = 1, high = boundaries.count - 1
            while low < high {
                let mid = (low+high)/2
                let candidate = CTFramesetterCreateFrame(setter,CFRangeMake(boundaries[mid],0),path,nil)
                let range = CTFrameGetVisibleStringRange(candidate)
                if range.location + range.length >= string.length { high = mid }
                else { low = mid + 1 }
            }
            if boundaries.indices.contains(low) {
                frame = CTFramesetterCreateFrame(setter,CFRangeMake(boundaries[low],0),path,nil)
            }
        }
        context.saveGState()
        context.textMatrix = .identity
        CTFrameDraw(frame,context)
        context.restoreGState()
    }

    private func pointer(_ frame: MonitorFrame, layout: MonitorGeometry, in ctx: CGContext) {
        guard let last = frame.trace.last else { return }
        ctx.saveGState()
        let glow = CGColor(red:0.35,green:0.36,blue:1,alpha:0.76)
        if !reduceMotion, frame.trace.count > 1 {
            ctx.addLines(between:frame.trace.map { layout.pixel($0.point) })
            ctx.setStrokeColor(glow); ctx.setLineWidth(3); ctx.strokePath()
        }
        let p = layout.pixel(last.point)
        ctx.translateBy(x:p.x,y:p.y)
        if frame.showRing && last.tap && frame.time-last.time < 0.24 {
            ctx.setStrokeColor(glow); ctx.setLineWidth(3)
            ctx.strokeEllipse(in:CGRect(x:-10,y:-10,width:20,height:20))
        }
        ctx.setShadow(offset:.zero,blur:6,color:glow)
        ctx.setFillColor(CGColor(gray:0.07,alpha:1))
        ctx.setStrokeColor(CGColor(gray:1,alpha:1))
        ctx.setLineWidth(2.5); ctx.setLineJoin(.round)
        ctx.addLines(between:[.zero,CGPoint(x:6,y:-32),CGPoint(x:13,y:-23),
                              CGPoint(x:20,y:-34),CGPoint(x:26,y:-30),
                              CGPoint(x:19,y:-19),CGPoint(x:31,y:-18)])
        ctx.closePath()
        ctx.drawPath(using:.fillStroke)
        ctx.restoreGState()
    }
}

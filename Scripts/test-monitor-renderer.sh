#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 6 -emit-module -module-name CellUse Sources/CellUse/*.swift -emit-module-path "$tmp/CellUse.swiftmodule" -emit-library -static -o "$tmp/libCellUse.a"
cat > "$tmp/Check.swift" <<'SWIFT'
import Foundation
import CoreGraphics
import CoreVideo
import CellUse

@main struct Test {
    static func picture() -> CGImage {
        let ctx = CGContext(data:nil,width:120,height:80,bitsPerComponent:8,bytesPerRow:480,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red:0,green:1,blue:0,alpha:1)
        ctx.fill(CGRect(x:0,y:0,width:120,height:80))
        ctx.setFillColor(red:1,green:0,blue:0,alpha:1)
        ctx.fill(CGRect(x:0,y:40,width:120,height:40))
        return ctx.makeImage()!
    }
    static func read(_ image: MonitorPixel, x: Int, y: Int) -> (r:UInt8,g:UInt8,b:UInt8) {
        let pixel = image.value
        precondition(CVPixelBufferLockBaseAddress(pixel,.readOnly) == kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(pixel,.readOnly) }
        let i = y * CVPixelBufferGetBytesPerRow(pixel) + 4*x
        let p = CVPixelBufferGetBaseAddress(pixel)!.assumingMemoryBound(to:UInt8.self)
        return (p[i+2],p[i+1],p[i])
    }
    static func main() async {
        let renderer = MonitorRenderer(logo:nil,reduceMotion:false)
        var trace = ControlTrace()
        trace.delivered(.tap(x:0.5,y:0.25),at:1)
        let source = picture()
        let frame = MonitorFrame(image:source,trace:trace.visible(at:1.1),state:"正在操作",
            speech:"请帮我打开 Notes 试一试中文输入。",reply:String(repeating:"👩🏾‍🚀识别中文和 English ",count:28),
            level:0.5,working:true,time:1.1,streamingReply:true,showRing:false)
        guard let image = await renderer.render(frame) else { fatalError("Render failed") }
        let size = MonitorGeometry.canvas
        precondition(CVPixelBufferGetWidth(image.value) == Int(size.width))
        precondition(CVPixelBufferGetHeight(image.value) == Int(size.height))
        let layout = MonitorGeometry(source:CGSize(width:120,height:80))
        let target = layout.pixel(CGPoint(x:0.5,y:0.25))
        let x = Int(target.x), y = Int(size.height-target.y)
        let above = read(image,x:x-80,y:y)
        let below = read(image,x:x-80,y:Int(size.height)-y)
        // Test orientation, independently of the display profile used by Quartz.
        precondition(Int(above.r)-Int(above.g) > 160 && Int(below.g)-Int(below.r) > 160,
                     "Expected red above green at x=\(x-80), y=\(y). Read \(above), \(below)")
        let arrow = read(image,x:x+9,y:y+14)
        precondition(arrow.r < 65 && arrow.g < 65 && arrow.b < 65, "Arrow interior was \(arrow)")
        var glyphs = 0
        for row in stride(from:220,to:430,by:4) {
            for col in stride(from:540,to:808,by:4) {
                if read(image,x:col,y:row).r > 150 { glyphs += 1 }
            }
        }
        precondition(glyphs > 25)
        print("PASS: 864 × 486 CVPixelBuffer, top-left origin, visible pointer at delivered target, mixed text ink")
    }
}
SWIFT
swiftc -swift-version 6 -I "$tmp" -L "$tmp" -lCellUse Examples/CellUseDemo/{MonitorGeometry,MonitorRenderer}.swift "$tmp/Check.swift" -o "$tmp/test"
"$tmp/test"

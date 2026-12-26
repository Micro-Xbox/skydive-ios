#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 6 -emit-module -module-name CellUse Sources/CellUse/*.swift -emit-module-path "$tmp/CellUse.swiftmodule" -emit-library -static -o "$tmp/libCellUse.a"
cat > "$tmp/main.swift" <<'SWIFT'
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import CellUse
for (width,height) in [(2752,2064),(2064,2752),(1668,2420),(2420,1668),(1024,768),(720,1560)] {
    let source = CGSize(width:Double(width),height:Double(height))
    let map = MonitorGeometry(source:source)
    let screen = map.screen
    precondition(!screen.intersects(map.captions))
    precondition(abs(screen.width/screen.height-source.width/source.height)<0.00001)
    for x in stride(from:0.0,through:1,by:0.125) {
        for y in stride(from:0.0,through:1,by:0.125) {
            let point = map.pixel(CGPoint(x:x,y:y))
            precondition(abs((point.x-screen.minX)/screen.width-x)<0.00001)
            precondition(abs((screen.maxY-point.y)/screen.height-y)<0.00001)
        }
    }
}
var trace = ControlTrace()
precondition(trace.visible(at:1).isEmpty)
trace.point(at:CGPoint(x:0.23,y:0.34),time:0.9)
precondition(trace.visible(at:1).last?.tap == false && trace.lastAction == -Double.infinity)
trace.point(at:CGPoint(x:1.2,y:0.2),time:1)
precondition(trace.visible(at:1).last?.point == CGPoint(x:0.23,y:0.34))
trace.delivered(.tap(x:0.12,y:0.6),at:1)
precondition(trace.visible(at:1.1).first?.tap == true)
precondition(trace.visible(at:2.2).isEmpty)
trace.delivered(.touch(x:0.2,y:0.2,phase:.began),at:3)
for i in 1...50 {
    trace.delivered(.touch(x:Double(i)/100,y:0.5,phase:.moved),at:3+Double(i)*0.01)
}
precondition(trace.visible(at:3.5).count == 16)
precondition(trace.visible(at:4).count == 1)
precondition(trace.visible(at:4).last?.point == CGPoint(x:0.5,y:0.5))
trace.delivered(.releaseAll,at:4.1)
precondition(trace.visible(at:4.1).isEmpty)
print("PASS: 486 mapped points across six viewports, bounded delivered touch traces, expiry and cancellation")
SWIFT
swiftc -swift-version 6 -I "$tmp" -L "$tmp" -lCellUse Examples/CellUseDemo/MonitorGeometry.swift "$tmp/main.swift" -o "$tmp/monitor"
"$tmp/monitor"

#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/main.swift" <<'SWIFT'
import Foundation
for (w,h) in [(2752,2064),(2420,1668),(2048,2732),(2732,2048),(2388,1668),(1024,768)] {
    let size = CGSize(width:Double(w),height:Double(h))
    let full = StreamViewport(pixels:size,tablet:true,compact:false)
    let lite = StreamViewport(pixels:size,tablet:true,compact:true)
    precondition(full.width.isMultiple(of:2) && full.height.isMultiple(of:2))
    precondition(abs(Double(full.width)/Double(full.height)-Double(w)/Double(h)) < 0.004)
    precondition(min(full.height,full.width) >= 718 && lite.width == 720)
    print("viewport \(w)x\(h) compact=\(lite.width)x\(lite.height) regular=\(full.width)x\(full.height)")
}
for mode in ["balanced","fast","slow"] {
    let timing = PadTiming(mode)
    for ms in [0.0,5,12,25,80] {
        let rtt = ms/1000
        let key = timing.wait(requested:0.06,typing:true,transport:rtt)
        let move = timing.wait(requested:0.23/12,typing:false,transport:rtt)
        let hold = timing.wait(requested:0.12,typing:false,transport:rtt)
        precondition(hold == 0.12 && key >= 0 && move >= 0)
        precondition(move+rtt >= 0.23/12 - 0.000001)
        precondition(key+rtt >= 0.021 - 0.000001)
        if ms == 12 {
            print(String(format:"Synthetic 12ms delivery: %@ 12-step swipe %.1f→%.1f ms, 16 keys %.1f→%.1f ms",
                         mode,350 + 13*ms,(move+rtt)*12000 + 120 + ms,
                         (39+ms)*16,(key+rtt)*16000))
        }
    }
}
SWIFT
swiftc -swift-version 6 Examples/CellUseDemo/PadTiming.swift "$tmp/main.swift" -o "$tmp/timing"
"$tmp/timing"

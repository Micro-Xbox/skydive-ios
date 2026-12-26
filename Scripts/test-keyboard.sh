#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/main.swift" <<'SWIFT'
import Foundation

let dictionary = try String(contentsOfFile: "Examples/PadKeyboard/Pinyin.tsv",encoding:.utf8)
let pinyin = PinyinIndex(contents:dictionary)
precondition(pinyin.candidates("ni").first?.text == "你")
precondition(pinyin.candidates("nihao").first?.text == "你好")
precondition(pinyin.candidates("zhongwen").first?.text == "中文")
precondition(pinyin.candidates("lv").contains { $0.text == "绿" })
precondition(pinyin.candidates("fangan").contains { $0.text == "反" && $0.consumed == 3 })
precondition(pinyin.candidates("fangan").contains { $0.text == "方" && $0.consumed == 4 })
precondition(pinyin.candidates("").isEmpty && pinyin.candidates("x\n").isEmpty)
precondition(KeyboardDraft.pairingMarker("Skydive#123456"))
precondition(!KeyboardDraft.pairingMarker("password") && !KeyboardDraft.pairingMarker("Skydive#12345x"))
print("PASS: offline Pinyin, mixed syllable boundaries and explicit pairing marker")

for input in [""," \n","[[SKYDIVE:clock]]","a\t","\u{202e}","\u{0000}",String(repeating:"字",count:2731)] {
    precondition(KeyboardOffer(input,now:0) == nil)
}
for input in ["中文 iPad，ABC 12","  e\u{301}👩🏽‍🚀\n🇨🇳  ",String(repeating:"字",count:2730)] {
    var draft = KeyboardOffer(input,now:0)!
    let fetch = KeyboardPacket(operation:.fetch)
    let preview = draft.response(fetch,now:1)!
    precondition(preview.request == fetch.request && preview.operation == .preview)
    precondition(Array(preview.text!.utf8) == Array(input.utf8))
    precondition(draft.response(.init(operation:.approve,ticket:UUID()),now:1) == nil)
    precondition(draft.response(.init(operation:.submitted,ticket:draft.id),now:1) == nil)
    let accept = KeyboardPacket(operation:.approve,ticket:draft.id)
    let grant = draft.response(accept,now:2)
    precondition(grant?.operation == .permit && grant?.expires == 3)
    precondition(draft.response(accept,now:2) == nil)
    precondition(draft.response(fetch,now:2) == nil)
    let done = KeyboardPacket(operation:.submitted,ticket:draft.id)
    precondition(draft.response(done,now:2.1)?.operation == .acknowledged)
    precondition(draft.finished && draft.response(done,now:2.2) == nil)
    var stale = KeyboardOffer(input,now:0)!
    precondition(stale.response(fetch,now:45) == nil)
    var declined = KeyboardOffer(input,now:0)!
    precondition(declined.response(.init(operation:.cancel,ticket:declined.id),now:0) != nil)
    precondition(declined.finished && declined.response(fetch,now:0) == nil)
}
print("PASS: byte-exact Chinese, emoji, combining marks, whitespace, limits, cancellation, expiry and replay guards")

#if canImport(CryptoKit)
let secret = KeyboardKey.generate()
let body = KeyboardPacket(operation:.preview,ticket:UUID(),text:"测试 80",expires:60)
let wire = try KeyboardWire.seal(body,key:secret,reply:true)
let decoded = try KeyboardWire.open(wire,key:secret,reply:true)
precondition(decoded.text == body.text && decoded.request == body.request)
precondition((try? KeyboardWire.open(wire,key:secret,reply:false)) == nil)
precondition((try? KeyboardWire.open(wire,key:KeyboardKey.generate(),reply:true)) == nil)
print("PASS: CryptoKit transfer round-trip and wrong direction/key rejection")
#endif
SWIFT
extra=()
if [[ $(uname -s) == Darwin ]]; then extra=(Examples/KeyboardLink/KeyboardChannel.swift); fi
swiftc -swift-version 6 Examples/KeyboardLink/KeyboardDraft.swift Examples/PadKeyboard/PinyinIndex.swift "${extra[@]}" "$tmp/main.swift" -o "$tmp/test"
"$tmp/test"

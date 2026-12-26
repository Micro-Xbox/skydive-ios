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
precondition(pinyin.completion("nihaozhongwen") == "你好中文")
precondition(pinyin.completion("nihaoqx") == "你好qx")
let marker80 = "SD80#" + Data(repeating:12,count:32).base64EncodedString()
precondition(KeyboardDraft.pairingPublicKey(marker80)?.count == 32)
precondition(KeyboardDraft.pairingPublicKey("password") == nil)
precondition(KeyboardDraft.pairingPublicKey(marker80+"x") == nil)
let quoted80 = String(repeating:"\"\\/\n",count:2048)
let max80 = KeyboardPacket(operation:.preview,ticket:UUID(),text:quoted80,expires:90)
let payload80 = try max80.encoded()
let copy80 = try KeyboardPacket.decode(payload80)
precondition(payload80.count < 9000 && copy80.text?.utf8.elementsEqual(quoted80.utf8) == true)
var bad80 = try KeyboardPacket(operation:.fetch).encoded()
bad80.append(31)
precondition((try? KeyboardPacket.decode(bad80)) == nil)
precondition((try? KeyboardPacket.decode(Data())) == nil)
precondition((try? KeyboardPacket(operation:.approve,text:"not allowed").encoded()) == nil)
print("PASS: max 8192-byte quote-heavy draft in \(payload80.count)-byte plaintext packet with exact UTF-8")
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
let left = KeyboardPairing(), right = KeyboardPairing()
let secret = left.localKey(peer:right.marker)!
precondition(secret.count == 32 && right.localKey(peer:left.marker) == secret)
precondition(left.localKey(peer:left.marker) == nil)
precondition(left.localKey(peer:"unexpected") == nil)
let maxWire = try KeyboardWire.seal(max80,key:secret,reply:true)
let maxCopy = try KeyboardWire.open(maxWire,key:secret,reply:true)
precondition(maxWire.count < 9216 && maxCopy.text?.utf8.elementsEqual(quoted80.utf8) == true)
print("PASS: public-only pairing markers, matched ephemeral setup, encrypted datagram size",maxWire.count)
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

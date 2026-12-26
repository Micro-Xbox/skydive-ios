import SwiftUI
import UIKit
@preconcurrency import Network

@MainActor final class KeyboardViewController: UIInputViewController {
    private let state = KeyboardState()

    override func viewDidLoad() {
        super.viewDidLoad()
        state.controller = self
        let host = UIHostingController(rootView:KeyboardPad(state:state))
        addChild(host)
        let body = host.view!
        body.backgroundColor = .clear
        body.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(body)
        let preferred = view.heightAnchor.constraint(equalToConstant:272)
        preferred.priority = .defaultHigh
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo:view.leadingAnchor),
            body.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            body.topAnchor.constraint(equalTo:view.topAnchor),
            body.bottomAnchor.constraint(equalTo:view.bottomAnchor), preferred
        ])
        host.didMove(toParent:self)
    }

    override func viewWillDisappear(_ animated: Bool) {
        state.reset()
        super.viewWillDisappear(animated)
    }
    override func textDidChange(_ textInput: (any UITextInput)?) { state.checkDocument() }
    override func selectionDidChange(_ textInput: (any UITextInput)?) { state.checkDocument() }
    override func textWillChange(_ textInput: (any UITextInput)?) { state.clearOffer() }
    override func selectionWillChange(_ textInput: (any UITextInput)?) { state.clearOffer() }
}

@MainActor @Observable private final class KeyboardState {
    @ObservationIgnored weak var controller: KeyboardViewController?
    private static let index: PinyinIndex = {
        let url = Bundle.main.url(forResource:"Pinyin",withExtension:"tsv")
        return PinyinIndex(contents:url.flatMap { try? String(contentsOf:$0,encoding:.utf8) } ?? "")
    }()
    var buffer = ""
    var chinese = true
    var numbers = false
    var uppercase = false
    var tip = ""
    private(set) var offer: KeyboardPacket?
    private var composition: UUID?
    private var document: UUID?
    private(set) var busy = false
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var expiration: Task<Void,Never>?
    @ObservationIgnored private var deadline: Task<Void,Never>?
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var candidates: [PinyinIndex.Choice] { Self.index.candidates(buffer) }

    func checkDocument() {
        let current = controller?.textDocumentProxy.documentIdentifier
        if let document, current != document { clearOffer() }
        if let composition, current != composition { buffer = ""; self.composition = nil }
    }

    func type(_ text: String) {
        checkDocument()
        guard !busy, offer == nil else { return }
        tip = ""
        if chinese && !numbers && text.count == 1 && text.first?.isASCII == true && text.first?.isLetter == true {
            composition = controller?.textDocumentProxy.documentIdentifier
            if buffer.count < 40 { buffer += text.lowercased() }
        } else {
            let prefix = Self.index.completion(buffer)
            buffer = ""
            composition = nil
            controller?.textDocumentProxy.insertText(prefix + text)
            uppercase = false
        }
    }

    func choose(_ candidate: PinyinIndex.Choice) {
        checkDocument()
        guard !busy, offer == nil, candidate.consumed <= buffer.count else { return }
        buffer.removeFirst(candidate.consumed)
        controller?.textDocumentProxy.insertText(candidate.text)
    }

    func space() {
        if let first = candidates.first { choose(first) }
        else if !buffer.isEmpty { choose(.init(text:buffer,consumed:buffer.count)) }
        else { type(" ") }
    }

    func erase() {
        checkDocument()
        if !buffer.isEmpty { buffer.removeLast() }
        else { controller?.textDocumentProxy.deleteBackward() }
    }

    // Only this explicit setup action examines text context. The private
    // setup field starts with a public challenge, contains no user text and
    // is cleared by the host as soon as the response is entered.
    func pair() {
        guard let controller, controller.hasFullAccess else { tip = "AI 接收需要完全访问"; return }
        guard let marker = controller.textDocumentProxy.documentContextBeforeInput,
              (controller.textDocumentProxy.documentContextAfterInput ?? "").isEmpty else {
            tip = "请先在 Skydive 设置中开始配对"; return
        }
        let pairing = KeyboardPairing()
        guard let key = pairing.localKey(peer:marker) else {
            tip = "请先在 Skydive 设置中开始配对"; return
        }
        guard KeyboardKey.save(key) else { tip = "无法保存配对，请解锁设备"; return }
        controller.textDocumentProxy.insertText(pairing.marker)
        tip = "请查看 Skydive 配对状态"
    }

    func reset() {
        clearOffer()
        composition = nil; buffer = ""; tip = ""; numbers = false; uppercase = false
    }

    func clearOffer() {
        connection?.cancel(); connection = nil
        expiration?.cancel(); expiration = nil
        deadline?.cancel(); deadline = nil
        document = nil; offer = nil; busy = false
    }

    func fetch() {
        guard buffer.isEmpty else { tip = "请先完成当前拼音"; return }
        clearOffer()
        guard let controller, controller.hasFullAccess else { tip = "AI 接收需要完全访问"; return }
        document = controller.textDocumentProxy.documentIdentifier
        exchange(KeyboardPacket(operation:.fetch)) { [weak self] response in
            guard let self, self.controller?.textDocumentProxy.documentIdentifier == self.document,
                  response.operation == .preview, response.ticket != nil,
                  let text = response.text, KeyboardDraft.permitted(text),
                  let end = response.expires, end > self.now, end <= self.now + KeyboardDraft.lifetime else {
                self?.clearOffer()
                return
            }
            self.offer = response
            self.tip = ""
            self.expiration = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(max(0,end-ProcessInfo.processInfo.systemUptime))) } catch { return }
                self?.clearOffer()
                self?.tip = "请求已过期"
            }
        }
    }

    func approve() {
        guard let offer, let trial = offer.ticket, let text = offer.text, let document,
              let controller, controller.textDocumentProxy.documentIdentifier == document,
              controller.hasFullAccess, (offer.expires ?? 0) > now else { clearOffer(); return }
        exchange(KeyboardPacket(operation:.approve,ticket:trial)) { [weak self] response in
            guard let self, let controller = self.controller,
                  response.operation == .permit, response.ticket == trial, self.offer?.ticket == trial,
                  controller.hasFullAccess, controller.viewIfLoaded?.window != nil,
                  controller.textDocumentProxy.documentIdentifier == document,
                  self.document == document, (response.expires ?? 0) > self.now else {
                self?.clearOffer()
                return
            }
            // Consume before invoking the host. UITextDocumentProxy provides
            // no success boolean. Never retry or press Return on its behalf.
            self.clearOffer()
            controller.textDocumentProxy.insertText(text)
            self.notify(.submitted,ticket:trial)
            self.tip = "已请求写入，请核对输入框"
        }
    }

    func decline() {
        let ticket = offer?.ticket
        clearOffer()
        if let ticket { notify(.cancel,ticket:ticket) }
        tip = "已取消"
    }

    private func notify(_ op: KeyboardPacket.Operation, ticket: UUID) {
        guard let controller, controller.hasFullAccess, let key = KeyboardKey.load(),
              let data = try? KeyboardWire.seal(KeyboardPacket(operation:op,ticket:ticket),key:key,reply:false) else { return }
        let peer = NWConnection(to:KeyboardWire.endpoint,using:KeyboardWire.parameters())
        peer.start(queue:.main)
        peer.send(content:data,completion:.contentProcessed { _ in peer.cancel() })
        DispatchQueue.main.asyncAfter(deadline:.now()+2) { peer.cancel() }
    }

    private func exchange(_ packet: KeyboardPacket, received: @escaping @MainActor @Sendable (KeyboardPacket) -> Void) {
        guard !busy, let key = KeyboardKey.load(),
              let data = try? KeyboardWire.seal(packet,key:key,reply:false) else {
            tip = "请先到 Skydive 配对"; return
        }
        let peer = NWConnection(to:KeyboardWire.endpoint,using:KeyboardWire.parameters())
        busy = true
        tip = "正在本机接收…"
        connection = peer
        peer.start(queue:.main)
        deadline = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(2)) } catch { return }
            guard let self, self.connection === peer else { return }
            self.clearOffer()
            self.tip = "未收到请求，请检查会话和配对"
        }
        peer.send(content:data,completion:.contentProcessed { _ in })
        peer.receiveMessage { [weak self,weak peer] data,_,_,_ in
            MainActor.assumeIsolated {
                guard let self, let peer, self.connection === peer else { return }
                self.deadline?.cancel()
                self.connection = nil
                peer.cancel()
                self.busy = false
                guard let data, let answer = try? KeyboardWire.open(data,key:key,reply:true),
                      answer.request == packet.request else {
                    self.clearOffer()
                    self.tip = "暂无请求或配对失效"
                    return
                }
                received(answer)
            }
        }
    }
}

private struct KeyboardPad: View {
    let state: KeyboardState
    private let alphabet = ["qwertyuiop","asdfghjkl","zxcvbnm"]
    private let symbols = ["1234567890","-/:;()¥&@","，。！？、…·"]

    var body: some View {
        VStack(spacing:5) {
            if let draft = state.offer?.text {
                Text("核对目标输入框与全文，不要写入敏感信息").font(.caption.bold())
                ScrollView {
                    Text(verbatim:draft).privacySensitive()
                        .frame(maxWidth:.infinity,alignment:.leading).padding(6)
                }
                HStack {
                    Button("取消") { state.decline() }
                    Spacer()
                    Button("确认插入") { state.approve() }.buttonStyle(.borderedProminent)
                }.disabled(state.busy)
            } else {
                suggestions
                ForEach(0..<3,id:\.self) { index in
                    HStack(spacing:4) {
                        if index == 2 && !state.numbers {
                            key(state.chinese ? "，" : (state.uppercase ? "⇪" : "⇧")) {
                                if state.chinese { state.type("，") } else { state.uppercase.toggle() }
                            }
                        }
                        ForEach(Array((state.numbers ? symbols : alphabet)[index]),id:\.self) { char in
                            let value = state.uppercase && !state.chinese ? String(char).uppercased() : String(char)
                            key(value) { state.type(value) }
                        }
                        if index == 2 { key("⌫") { state.erase() }.accessibilityLabel("退格") }
                    }
                }
                HStack(spacing:4) {
                    Button { state.controller?.advanceToNextInputMode() } label: {
                        Image(systemName:"globe").frame(minWidth:36,maxHeight:.infinity)
                    }.accessibilityLabel("下一个键盘")
                    key(state.numbers ? "ABC" : "123") { state.numbers.toggle() }
                    key(state.chinese ? "中" : "EN") {
                        if !state.buffer.isEmpty { state.choose(.init(text:state.buffer,consumed:state.buffer.count)) }
                        state.chinese.toggle(); state.uppercase = false; state.numbers = false
                    }
                    key("空格") { state.space() }.frame(minWidth:64)
                    key(state.chinese ? "。" : ".") { state.type(state.chinese ? "。" : ".") }
                    key("↵") {
                        if !state.buffer.isEmpty { state.choose(.init(text:state.buffer,consumed:state.buffer.count)) }
                        else { state.type("\n") }
                    }.accessibilityLabel("换行")
                }
            }
        }.padding(6).buttonStyle(.plain).background(Color(uiColor:.systemGroupedBackground))
    }

    @ViewBuilder private var suggestions: some View {
        if state.buffer.isEmpty {
            HStack {
                Button("配对") { state.pair() }.padding(.horizontal,5)
                Text(state.tip.isEmpty ? (state.chinese ? "拼音 · ü 用 v" : "English") : state.tip)
                    .font(.caption).minimumScaleFactor(0.7).lineLimit(2).frame(maxWidth:.infinity)
                Button("接收 AI") { state.fetch() }.fontWeight(.semibold).padding(.horizontal,5)
            }.disabled(state.busy).frame(height:40).foregroundStyle(.blue)
        } else {
            ScrollView(.horizontal,showsIndicators:false) {
                LazyHStack(spacing:0) {
                    Button(state.buffer) { state.choose(.init(text:state.buffer,consumed:state.buffer.count)) }
                        .foregroundStyle(.blue).padding(.horizontal,6)
                    ForEach(state.candidates,id:\.self) { option in
                        Button(option.text) { state.choose(option) }.padding(.horizontal,10).frame(height:40)
                    }
                }
            }.frame(height:40).id(state.buffer)
        }
    }

    private func key(_ title:String, action:@escaping () -> Void) -> some View {
        Button(action:action) {
            Text(verbatim:title).lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }.disabled(state.busy)
    }
}

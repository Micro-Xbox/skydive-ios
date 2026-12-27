import SwiftUI

struct KeyboardSetup: View {
    @AppStorage("pad.keyboard") private var enabled = false
    @State private var paired = KeyboardKey.load() != nil
    @State private var pairing: KeyboardPairing?
    @State private var marker = ""
    @State private var response = ""
    @State private var sample = ""
    @State private var status = ""
    @State private var test = KeyboardDelivery()
    @FocusState private var focus: Field?
    @Environment(\.scenePhase) private var phase
    private enum Field { case setup, test }
    private let phrase = "你好，Skydive！iPad 中文测试。"

    var body: some View {
        Form {
            Section("离线拼音与英文") {
                Text("在系统设置 → 通用 → 键盘 → 键盘 → 添加新键盘中选择 Pinyin（Skydive 拼音）。在输入框长按地球键切换。离线输入无需完全访问。")
                Text("输入拼音后选字，ü 用 v。可用中英切换键输入英文。密码框和禁用第三方键盘的应用不支持。")
            }
            Section("从本机接收 AI 草稿") {
                Text("可选功能。仅在你信任此键盘时开启“允许完全访问”。接收使用本机回环连接，不读取剪贴板，不上传键盘按键。每次都需要在目标输入框核对并确认。")
                Text("配对时请断开屏幕共享。先点开始配对，切换到 Pinyin（Skydive 拼音），再点键盘左上角的配对。只在此页面执行配对。")
                if marker.isEmpty {
                    Button(paired ? "重新配对" : "开始配对") {
                        test.cancel()
                        status = ""
                        let local = KeyboardPairing()
                        pairing = local
                        marker = local.marker
                        response = marker
                        focus = .setup
                    }
                } else {
                    TextField("配对专用输入框",text:$response)
                        .focused($focus,equals:.setup).autocorrectionDisabled()
                        .textInputAutocapitalization(.never).privacySensitive()
                        .foregroundStyle(.clear).accessibilityLabel("配对专用输入框")
                        .task(id:marker) {
                            focus = .setup
                            do { try await Task.sleep(for:.seconds(60)) } catch { return }
                            closeSetup()
                        }
                        .onChange(of:response) { _,value in
                            guard !marker.isEmpty, value != marker else { return }
                            defer { closeSetup() }
                            guard value.hasPrefix(marker),
                                  let bytes = pairing?.localKey(peer:String(value.dropFirst(marker.count))),
                                  KeyboardKey.save(bytes) else {
                                status = "配对失败，请重试"; return
                            }
                            paired = true
                            enabled = true
                            status = "已配对。请先测试键盘。"
                        }
                    Button("取消配对") { closeSetup() }
                }
                if paired {
                    Toggle("会话期间允许接收文字",isOn:$enabled)
                        .onChange(of:enabled) { _,on in if !on { test.cancel() } }
                    Button("撤销本机配对",role:.destructive) {
                        enabled = false; test.cancel(); KeyboardKey.clear()
                        paired = KeyboardKey.load() != nil
                        status = paired ? "请解锁后再次尝试" : "已撤销"
                    }
                }
                if !status.isEmpty { Text(verbatim:status) }
            }
            if paired && enabled && marker.isEmpty {
                Section("测试此设备上的写入") {
                    Text("点击下方按钮，然后在 Pinyin（Skydive 拼音）键盘上点“接收 AI”，核对样例并确认插入。测试不会创建线上会话。")
                    TextField("测试文字将显示在这里",text:$sample)
                        .focused($focus,equals:.test)
                        .autocorrectionDisabled().privacySensitive()
                    Button("发送中英文样例") {
                        test.cancel()
                        sample = ""; focus = .test; status = "正在等待键盘确认…"
                        if !test.begin(phrase,valid:{ phase == .active && focus == .test },completed:{ accepted in
                            status = accepted ? "键盘已调用写入，请核对测试框" : "已取消或超时"
                        }) {
                            status = "无法启动接收，请重新配对"
                        }
                    }
                    if sample.utf8.elementsEqual(phrase.utf8) { Label("样例文字完全匹配",systemImage:"checkmark.circle.fill") }
                }
            }
            Section("在其他 App 中使用") {
                Text("在实时会话中让 AI 聚焦目标输入框并输入中文。请提前切到 Pinyin（Skydive 拼音），发出指令后点接收 AI，检查内容后确认。45 秒内有效。请勿接收密码或验证码。")
                Text("AI 等待期间暂停自动操作和画面上传，麦克风仍按会话状态工作。插入后请检查目标 App 的实际结果。")
            }
        }
        .navigationTitle("跨应用中文输入")
        .onDisappear { closeSetup(); test.cancel(); sample = "" }
        .onChange(of:phase) { _,value in if value == .background { closeSetup(); test.cancel() } }
    }

    private func closeSetup() {
        marker = ""; response = ""; pairing = nil; focus = nil
    }
}

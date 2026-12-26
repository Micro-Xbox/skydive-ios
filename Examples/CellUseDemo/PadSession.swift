import SwiftUI

struct PadPreferences: View {
    @AppStorage("pad.language") var language = ""
    @AppStorage("pad.reply") var reply = ""
    @AppStorage("pad.style") var style = ""
    @AppStorage("pad.compactStream") var compactStream = false
    @AppStorage("pad.pace") var pace = "balanced"
    @AppStorage("pad.size") var size = 17.0
    @AppStorage("pad.theme") var theme = ""
    @AppStorage("pad.quietBanner") var quietBanner = false
    @AppStorage("pad.hidePointer") var hidePointer = false
    @AppStorage("pad.hideTapRing") var hideTapRing = false
    @AppStorage("pad.blue") var blue = false
    @AppStorage("pad.solid") var solid = false

    var body: some View {
        Form {
            Section("Language") {
                Picker("Interface", selection:$language) {
                    Text("System").tag("")
                    Text("简体中文").tag("zh-Hans")
                    Text("English").tag("en")
                }
                Picker("Reply language", selection:$reply) {
                    Text("Match request").tag("")
                    Text("简体中文").tag("zh")
                    Text("English").tag("en")
                }
                TextField("Reply preferences",text:$style,axis:.vertical)
                    .lineLimit(1...4)
                    .onChange(of:style) { _, value in
                        if value.count > 500 { style = String(value.prefix(500)) }
                    }
                Text("Saved on this device and sent to OpenAI each session. Avoid sensitive details.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Local action speed") {
                Picker("Pacing",selection:$pace) {
                    Text("Deliberate").tag("slow")
                    Text("Balanced").tag("balanced")
                    Text("Fast").tag("fast")
                }.pickerStyle(.segmented)
                Toggle("Use compact landscape video",isOn:$compactStream)
                Text("Local timing only. Model speed changes are unavailable. Screen checks remain enabled.").font(.footnote)
            }
            CaptionPreferences()
            Section("Captions") {
                Picker("Appearance",selection:$theme) {
                    Text("System").tag("")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                Toggle("关闭首次切出时的控制横幅",isOn:$quietBanner)
                Toggle("隐藏画中画中的操作指针",isOn:$hidePointer)
                if !hidePointer { Toggle("隐藏画中画中的点击反馈",isOn:$hideTapRing) }
                Toggle("Blue text",isOn:$blue)
                Toggle("Solid background",isOn:$solid)
                Stepper("Aa · \(Int(size)) pt",value:$size,in:14...30)
            }
            Button("Restore defaults") {
                language = ""; reply = ""; style = ""; pace = "balanced"
                for key in ["pad.localCaptions","pad.recognitionLanguage","pad.systemCaptions"] {
                    UserDefaults.standard.removeObject(forKey:key)
                }
                size = 17; theme = ""; blue = false; solid = false; compactStream = false; hidePointer = false; hideTapRing = false; quietBanner = false
            }
        }.navigationTitle("Interaction")
    }
}

private struct AudioBloom: View {
    let live: GlideLive
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase
    @State private var level: CGFloat = 0
    var body: some View {
        let follows = live.streaming && phase == .active && !reduce
        SkydiveBloom(size:42,listening:live.streaming,visible:follows)
            .scaleEffect(x:1 + level * 0.09,y:1 + level * 0.18)
            .saturation(live.paused ? 0.25 : 1)
            .overlay(alignment:.bottomTrailing) {
                if live.issue != nil { Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange) }
                else if live.paused { Image(systemName:"pause.circle.fill") }
            }
            .task(id:follows) {
                level = 0
                guard follows else { return }
                var meter = VoiceMeter()
                var outputMeter = VoiceMeter()
                while !Task.isCancelled {
                    let voice = meter.sample(live.microphoneSnapshot).max() ?? 0
                    let playback = outputMeter.sample(live.speakerSnapshot).max() ?? 0
                    let next = CGFloat(max(voice,playback)) / 8
                    if next != level {
                        withAnimation(.easeOut(duration:next > level ? 0.10 : 0.24)) { level = next }
                    }
                    do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
                }
            }
    }
}

struct PadSession: View {
    let live: GlideLive
    let title: String
    let detail: String
    let togglePause: () -> Void
    let openReply: () -> Void
    let openSettings: () -> Void
    let start: (String) -> Void
    @State private var expanded = false
    @State private var draft = ""
    @State private var confirm = false
    @AppStorage("pad.pace") private var pace = "balanced"
    @AppStorage("pad.size") private var size = 17.0
    @AppStorage("pad.blue") private var blue = false
    @AppStorage("pad.solid") private var solid = false
    private var localPace: LocalizedStringKey {
        switch pace {
        case "slow": "Deliberate"
        case "fast": "Fast"
        default: "Balanced"
        }
    }

    private var statusDetails: some View {
        VStack(alignment:.leading,spacing:7) {
            LabeledContent("Local session") {
                Text(live.sessionStart,style:.timer).monospacedDigit().fixedSize()
            }
            TimelineView(.periodic(from:.now,by:1)) { _ in
                let seconds = live.diagnostics.sharedMilliseconds / 1000
                LabeledContent("Sharing duration",value:String(format:"%d:%02d:%02d",seconds/3600,(seconds/60)%60,seconds%60))
                LabeledContent("Commands declined",value:String(live.diagnostics.declinedCount))
            }
            LabeledContent("Actions delivered",value:String(live.inputs))
            LabeledContent("Local action speed") { Text(localPace) }
            LabeledContent("Session model") {
                if let value = live.modelReport.model { Text(verbatim:value) } else { Text("Not reported") }
            }
            LabeledContent("Model speed") {
                if let value = live.modelReport.speed { Text(verbatim:value) } else { Text("Not reported") }
            }
            Divider()
            if let usage = live.usage, let stamp = live.usageReadAt {
                LabeledContent("Account usage") { Text(stamp,style:.time) }
                AccountWindowRows(usage:usage)
            } else {
                LabeledContent("Account usage") { Text("Unavailable") }
            }
        }.font(.footnote).privacySensitive().padding(.horizontal,12)
    }

    private var caption: some View {
        HStack(spacing:10) {
            Button {
                if live.note != nil { openReply() } else { expanded.toggle() }
            } label: {
                VStack(spacing:3) {
                    Text(LocalizedStringKey(title)).font(.caption.bold())
                    if !detail.isEmpty || !live.assistantCaption.isEmpty || live.note != nil {
                        Group {
                            if !live.assistantCaption.isEmpty && live.issue == nil && !live.paused {
                                Text(verbatim:live.assistantCaption).truncationMode(.head)
                            } else if let note = live.note, live.issue == nil && !live.paused {
                                Text(verbatim:note.text)
                            } else { Text(LocalizedStringKey(detail)) }
                        }.font(.system(size:size)).lineLimit(expanded ? 8 : 3)
                            .foregroundStyle(blue ? Color.blue : Color.primary)
                            .privacySensitive()
                    }
                }
            }
            Button { live.stop() } label: {
                Image(systemName:"stop.fill").font(.caption).foregroundStyle(.white)
                    .frame(width:28,height:28).background(.black,in:Circle()).frame(width:44,height:44)
            }.accessibilityLabel("Stop session").keyboardShortcut(".",modifiers:.command)
        }
        .padding(.leading,16).padding(.trailing,4).padding(.vertical,5)
        .background {
            if solid { RoundedRectangle(cornerRadius:24).fill(Color(uiColor:.secondarySystemBackground)) }
            else { RoundedRectangle(cornerRadius:24).fill(.regularMaterial) }
        }.shadow(color:.black.opacity(0.09),radius:8,y:3)
    }

    var body: some View {
        ScrollView {
            VStack(spacing:8) {
                Button { expanded.toggle() } label: {
                    AudioBloom(live:live).frame(width:60,height:56).contentShape(Rectangle())
                }.accessibilityLabel("Skydive")
                if live.active {
                    if !live.userCaption.isEmpty {
                        Text(verbatim:"你 · " + String(live.userCaption.suffix(72)))
                            .font(.system(size:size)).lineLimit(3).privacySensitive()
                            .padding(.vertical,7).padding(.horizontal,14)
                            .background(.thinMaterial,in:RoundedRectangle(cornerRadius:18))
                    }
                    caption
                    if !live.captionProblem.isEmpty {
                        Text(verbatim:live.captionProblem).font(.footnote).foregroundStyle(.orange)
                    }
                    if let warning = live.usage?.warning {
                        Text(LocalizedStringKey(warning == .reached ? "Account window limit reached" : "Account window at least 90% used"))
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    if live.connected {
                        Button(action:togglePause) {
                            Text(LocalizedStringKey(live.needsUnmute ? "Unmute and resume" : live.paused ? "Resume" : "Pause"))
                        }.keyboardShortcut("p",modifiers:[.command,.shift])
                        .frame(minHeight:44)
                    }
                    if live.streaming {
                        MonitorButton(monitor:live.monitor,read:{ [weak live] in live?.monitorFrame() })
                            .frame(width:220,height:44)
                        if !live.monitor.problem.isEmpty {
                            Text(verbatim:live.monitor.problem).font(.footnote).foregroundStyle(.orange)
                        }
                        Text("画中画会显示共享画面和字幕。若遮挡目标，请拖动移开。关闭画中画不会结束共享。")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    if expanded {
                        statusDetails
                        Text("Sharing stops when paused or ended.").font(.footnote)
                    }
                } else if expanded {
                    Button("Start session") { start("") }.buttonStyle(.borderedProminent)
                    TextField("Initial text request",text:$draft,axis:.vertical)
                        .lineLimit(1...5).textFieldStyle(.roundedBorder).privacySensitive()
                    Button("Start with text") { confirm = true }
                        .disabled(draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || draft.count > 2000)
                    HStack(spacing:30) {
                        Button("Replies",action:openReply)
                        Button("Settings",action:openSettings)
                    }.padding(.top)
                }
            }.buttonStyle(.plain).frame(maxWidth:460).padding()
                .frame(maxWidth:.infinity)
        }
        .alert("Share screen and microphone?",isPresented:$confirm) {
            Button("Start with text") { start(draft); draft = "" }
            Button("Cancel",role:.cancel) {}
        } message: {
            Text("Your request, screen and microphone will be shared with OpenAI until paused or stopped.")
        }
        .onChange(of:live.active) { _,_ in expanded = false; draft = "" }
    }
}

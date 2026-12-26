import ActivityKit
import SwiftUI
import WidgetKit

private struct Badge: View {
    let size: CGFloat
    var turns = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            SkydiveEmblem(size:size,compact:true)
                .rotationEffect(.degrees(reduceMotion ? 0 : Double(turns)*36))
                .animation(reduceMotion ? nil : .smooth(duration:0.46),value:turns)
            // Keep the original center aligned. Blend outside the cursor's
            // full radius so no rotated cursor edges peek through.
            SkydiveEmblem(size:size,compact:true)
                .mask {
                    RadialGradient(colors:[.black,.clear],center:.center,
                                   startRadius:size*0.29,endRadius:size*0.36)
                }
                .accessibilityHidden(true)
        }
    }
}

private struct SessionBanner: View {
    let state: SkydiveAttributes.ContentState
    let controlID: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    private var chinese: Bool { locale.language.languageCode?.identifier == "zh" }
    private var label: String {
        if state.phase == .paused { return chinese ? "已暂停共享" : "Sharing paused" }
        if state.issue != nil { return chinese ? "请检查连接" : "Check session" }
        if let note = state.feedbackNote {
            switch note.kind {
            case .reply: return chinese ? "回复" : "Reply"
            case .help: return chinese ? "需要协助" : "Needs help"
            case .progress: return chinese ? "正在执行" : "Working"
            case .done: return chinese ? "完成" : "Done"
            }
        }
        if state.voiceMuted == true { return chinese ? "共享屏幕 · 语音已静音" : "Sharing screen · Voice muted" }
        return chinese ? "屏幕与麦克风共享中" : "Sharing screen and mic"
    }

    var body: some View {
        HStack(spacing:10) {
            Badge(size:40,turns:state.turns)
                .scaleEffect(reduceMotion ? 1 : 1 + CGFloat(state.levels.max() ?? 0)*0.012)
                .animation(reduceMotion ? nil : .smooth(duration:0.25),value:state.levels)
                .saturation(state.phase == .paused ? 0.2 : 1)
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:6) {
                    Text("Skydive").font(.headline)
                    Text(verbatim:label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if state.actionCount > 0 {
                        Text(verbatim:"· \(state.actionCount)").font(.caption.monospacedDigit())
                    }
                }
                if let caption = state.caption {
                    Text(verbatim:(chinese ? "你 · " : "You · ") + caption)
                        .lineLimit(1).truncationMode(.head).font(.caption).foregroundStyle(.secondary).privacySensitive()
                }
                if let assistant = state.assistant, state.issue == nil, state.feedbackNote?.kind != .help {
                    Text(verbatim:assistant).font(.subheadline).lineLimit(2).truncationMode(.head).privacySensitive()
                } else if let note = state.feedbackNote {
                    Text(verbatim:note.text).font(.subheadline).lineLimit(2).privacySensitive()
                } else if let issue = state.issue {
                    Text(verbatim:issue.title).font(.caption).lineLimit(1)
                }
                if let warning = state.usageWarning {
                    Text(verbatim:warning).font(.caption.bold()).foregroundStyle(.orange).lineLimit(1)
                }
            }
            Spacer(minLength:0)
            if state.sharingActive {
                Button(intent:PauseSkydiveSession(controlID)) {
                    Image(systemName:"pause.fill").frame(width:38,height:44)
                }.buttonStyle(.plain).accessibilityLabel(chinese ? "暂停共享" : "Pause sharing")
            }
            Button(intent:EndSkydiveSession(controlID)) {
                Image(systemName:"stop.fill").font(.caption.bold()).foregroundStyle(.white)
                    .frame(width:32,height:32).background(.black,in:Circle()).frame(width:44,height:44)
            }.buttonStyle(.plain).accessibilityLabel(chinese ? "结束会话" : "Stop session")
        }.padding(.horizontal,14).padding(.vertical,12)
    }
}

@main struct SkydiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for:SkydiveAttributes.self) { context in
            SessionBanner(state:context.state,controlID:context.attributes.controlID)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Badge(size:40,turns:context.state.turns) }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing:3) {
                        Text("Skydive").font(.headline)
                        Text(context.state.title).font(.caption).foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment:.leading,spacing:4) {
                        if let issue = context.state.issue {
                            Text(issue.hint).font(.caption).foregroundStyle(.secondary)
                        }
                        if case .feedback(let note) = context.state.phase {
                            Text(verbatim:note.text)
                                .font(.subheadline).lineLimit(5).privacySensitive()
                                .fixedSize(horizontal:false,vertical:true)
                                .frame(maxWidth:.infinity,alignment:.leading)
                        }
                    }
                    .padding(.horizontal,8).padding(.bottom,6)
                }
            } compactLeading: {
                Badge(size:22,turns:context.state.turns)
            } compactTrailing: {
                if context.state.issue != nil {
                    Image(systemName:"exclamationmark.circle").foregroundStyle(.orange)
                        .accessibilityLabel(context.state.title)
                } else if let note = context.state.feedbackNote, note.needsAlert {
                    HStack(spacing:3) {
                        if note.kind == .done {
                            Image(systemName:"checkmark.circle.fill")
                                .font(.caption2).foregroundStyle(Color.green)
                        } else if note.kind == .help {
                            Image(systemName:"exclamationmark.circle.fill")
                                .font(.caption2).foregroundStyle(Color.orange)
                        }
                        Text(verbatim:note.islandText)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .privacySensitive()
                    }
                    .accessibilityLabel(note.text)
                } else if context.state.sharingActive {
                    VoiceBars(levels:context.state.levels)
                } else if context.state.phase == .ready {
                    Image(systemName:"ellipsis")
                } else {
                    Image(systemName:"pause.fill").font(.caption2).foregroundStyle(.secondary)
                }
            } minimal: {
                if let note = context.state.feedbackNote, note.needsAlert {
                    let symbol = note.kind == .done ? "checkmark.circle.fill"
                        : (note.kind == .help ? "exclamationmark.circle.fill" : "bubble.left.fill")
                    let tint: Color = note.kind == .done ? .green
                        : (note.kind == .help ? .orange : .cyan)
                    Image(systemName:symbol)
                        .font(.caption2)
                        .foregroundStyle(tint)
                        .accessibilityLabel(note.text)
                } else {
                    Badge(size:22,turns:context.state.turns)
                }
            }
        }
    }
}

private struct VoiceBars: View {
    let levels: [Int]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing:2) {
            ForEach(levels.indices,id:\.self) { i in
                let taper = 1 - CGFloat(abs(i-2))*0.16
                Capsule()
                    .fill(LinearGradient(colors:[Color(red:0.72,green:0.98,blue:1),.cyan,.blue],
                                         startPoint:.top,endPoint:.bottom))
                    .frame(width:3,height:3+CGFloat(levels[i])*2*taper)
            }
        }
        .frame(width:27,height:20)
        .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:levels)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("Microphone level")
        .accessibilityValue("\(levels.max() ?? 0) of 8")
    }
}

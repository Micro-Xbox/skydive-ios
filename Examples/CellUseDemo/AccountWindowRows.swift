import SwiftUI

struct AccountWindowRows: View {
    let usage: AccountUsage
    @Environment(\.locale) private var locale

    private func period(_ seconds: Int) -> String {
        let chinese = locale.language.languageCode?.identifier == "zh"
        if seconds == 604800 { return chinese ? "每周" : "Weekly" }
        if seconds % 3600 == 0 { return "\(seconds / 3600)" + (chinese ? " 小时" : " h") }
        if seconds % 60 == 0 { return "\(seconds / 60)" + (chinese ? " 分钟" : " min") }
        return "\(seconds)" + (chinese ? " 秒" : " s")
    }

    var body: some View {
        let windows = usage.currentWindows
        if let plan = usage.plan {
            LabeledContent("Plan",value:plan)
        } else { LabeledContent("Plan") { Text("Unavailable") } }
        if windows.isEmpty {
            Text("No current account window reported.").foregroundStyle(.secondary)
        } else {
            ForEach(windows.indices,id:\.self) { index in
                let window = windows[index]
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:period(window.limit_window_seconds)).fontWeight(.medium)
                    LabeledContent("Remaining",value:window.remaining)
                    LabeledContent("Used",value:(window.used_percent/100).formatted(.percent.precision(.fractionLength(0...2))))
                    ProgressView(value:window.used_percent,total:100)
                        .tint(window.used_percent >= 90 ? .orange : .blue)
                    LabeledContent("Resets") {
                        Text(Date(timeIntervalSince1970:Double(window.reset_at)),format:.dateTime.year().month().day().hour().minute())
                    }.foregroundStyle(.secondary)
                }
            }
            Text("Account windows may include other usage. No separate Skydive total reported.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

import SwiftUI
import Pulse

private extension HangPhase {
    var title: String {
        switch self {
        case .detected: return "观察中"
        case .cancelled: return "已取消"
        case .recovered: return "已恢复"
        }
    }
}

struct EventTimeline: View {
    @ObservedObject var model: DemoModel

    var body: some View {
        let events = model.visibleEvents
        let summary = EventSummary(events: events)
        return List {
            Section {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    metric("有结束边界", "\(summary.measuredCount) 次")
                    Spacer()
                    metric("P95", milliseconds(summary.p95Milliseconds))
                    Spacer()
                    metric("最长", milliseconds(summary.maximumMilliseconds))
                }.padding(.vertical, 8)
                Text("观察中 \(summary.detectedCount)  ·  取消 \(summary.cancelledCount)  ·  边界缺失 \(summary.unmeasuredRecoveryCount)")
                    .font(.subheadline).foregroundColor(.secondary)
            } footer: {
                Text("P95 和最长时长仅统计探针记录到结束边界的恢复事件。")
            }
            Section {
                Toggle("仅本次会话", isOn: $model.currentSessionOnly)
                Picker("事件状态", selection: $model.phase) {
                    Text("全部").tag(nil as HangPhase?)
                    ForEach([HangPhase.recovered, .detected, .cancelled], id: \.rawValue) { phase in
                        Text(phase.title).tag(Optional(phase))
                    }
                }
                Picker("最短时长", selection: $model.minimumMS) {
                    Text("不限").tag(0)
                    ForEach([250, 500, 1000], id: \.self) { value in Text("\(value) ms").tag(value) }
                }
            }
            Section {
                if events.isEmpty {
                    Text(model.events.isEmpty ? "先在实验页运行一次主线程等待。" : "没有符合条件的事件。")
                        .foregroundColor(.secondary)
                }
                ForEach(events) { event in
                    NavigationLink(destination: EventDetail(event: event)) {
                        row(event)
                    }
                }
            } header: { Text("匹配 \(events.count) 条") }
            footer: { Text("最短时长按列表显示的值筛选。旧版记录没有会话标识时，只在全部会话内可见。") }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: model.exportSummary) {
                    Label("分享摘要", systemImage: "square.and.arrow.up")
                }.disabled(model.exporting)
            }
        }
    }

    private func milliseconds(_ value: Double?) -> String {
        value.map { String(format: "%.0f ms", $0) } ?? "—"
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.caption).foregroundColor(.secondary)
            Text(value).font(.system(.headline, design: .rounded)).monospacedDigit()
        }
    }

    private func row(_ event: HangEvent) -> some View {
        let measured = event.measuredDuration != nil
        let phase = measured ? "边界已记录" : event.phase == .recovered ? "结束边界缺失" : "观测时长"
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(milliseconds((event.measuredDuration ?? event.duration) * 1000))
                    .font(.headline.monospacedDigit())
                Spacer()
                Text(event.phase.title).foregroundColor(measured ? .teal : .secondary).font(.caption)
            }
            Text("\(event.evidence?.context.page ?? "旧版事件") · \(phase)").font(.subheadline)
            let current = event.evidence?.context.sessionID == model.evidence.sessionID
            Text("\(current ? "本次" : "历史") · \(event.id.uuidString.prefix(8))")
                .font(.caption.monospaced()).foregroundColor(.secondary)
        }.padding(.vertical, 5)
    }
}

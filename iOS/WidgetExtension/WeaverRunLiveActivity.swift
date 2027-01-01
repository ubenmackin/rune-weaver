// Rune Weaver Widget Extension — ActivityKit Live Activity (Dynamic Island + Lock Screen).

import ActivityKit
import SwiftUI
import WidgetKit

struct WeaverRunLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WeaverRunActivityAttributes.self) { context in
            lockScreenBanner(context: context)
                .activityBackgroundTint(Color(red: 0x12 / 255, green: 0x12 / 255, blue: 0x16 / 255))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string: context.state.needsApproval ? "runeweaver://tab/inbox" : "runeweaver://tab/home")!)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    wispIcon(mood: context.state.wispMood, size: 28)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.startedAt, style: .timer)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .multilineTextAlignment(.trailing)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(context.state.needsApproval ? Color.orange : Color(red: 0x7C / 255, green: 0x6E / 255, blue: 0xE6 / 255))
                            .frame(width: 6, height: 6)
                        Text(context.state.phaseLabel)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.white.opacity(0.75))
                        if let tool = context.state.toolName, !tool.isEmpty {
                            Text("· \(tool)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.55))
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                }
            } compactLeading: {
                wispIcon(mood: context.state.wispMood, size: 20)
            } compactTrailing: {
                if context.state.needsApproval {
                    Circle().fill(.orange).frame(width: 8, height: 8)
                } else {
                    Text(context.attributes.startedAt, style: .timer)
                        .font(.system(size: 10.5, design: .monospaced))
                        .frame(maxWidth: 44)
                }
            } minimal: {
                wispIcon(mood: context.state.wispMood, size: 20)
            }
            .widgetURL(URL(string: context.state.needsApproval ? "runeweaver://tab/inbox" : "runeweaver://tab/home")!)
        }
    }

    private func lockScreenBanner(context: ActivityViewContext<WeaverRunActivityAttributes>) -> some View {
        HStack(spacing: 12) {
            wispIcon(mood: context.state.wispMood, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(context.attributes.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(context.state.phaseLabel)
                        .font(.system(size: 11.5))
                        .foregroundStyle(context.state.needsApproval ? Color.orange : Color.white.opacity(0.7))
                    if let tool = context.state.toolName, !tool.isEmpty {
                        Text(tool)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                }
            }
            Spacer()
            Text(context.attributes.startedAt, style: .timer)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.7))
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func wispIcon(mood: String, size: CGFloat) -> some View {
        let validMoods = ["idle", "working", "attention", "sleeping"]
        let safeMood = validMoods.contains(mood.lowercased()) ? mood.lowercased() : "working"
        return Image("wisp-violet-\(safeMood)")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

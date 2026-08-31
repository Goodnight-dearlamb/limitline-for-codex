import AppKit
import SwiftUI

struct MeterPopoverView: View {
    @ObservedObject var store: UsageStore
    let onOpenSettings: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            HStack(spacing: 0) {
                ExhibitionIndex(label: "LIMITLINE", code: "CAPACITY / LL–01")
                    .frame(width: 54)

                Rectangle()
                    .fill(MeterPalette.rule)
                    .frame(width: 1)

                VStack(spacing: 0) {
                    header
                    Rule()

                    if let error = store.errorMessage, store.snapshot == nil {
                        errorState(error)
                    } else if let snapshot = store.snapshot {
                        meterContent(snapshot, now: timeline.date)
                    } else {
                        loadingState
                    }
                }
            }
        }
        .frame(width: 420)
        .foregroundStyle(MeterPalette.ink)
        .background(MeterPalette.paper)
        .preferredColorScheme(.light)
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Limitline")
                    .font(.system(size: 17, weight: .bold))
                Text(store.snapshot.map(subtitle) ?? "读取本机 Codex 用量")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(MeterPalette.mutedInk)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HeaderAction(symbol: "arrow.clockwise", label: "刷新 Codex 用量", action: store.refresh)
                .opacity(store.isLoading ? 0.42 : 1)
                .disabled(store.isLoading)

            HeaderAction(symbol: "gearshape", label: "打开 Limitline 设置", action: onOpenSettings)
        }
        .padding(.horizontal, 15)
        .frame(height: 58)
    }

    private func meterContent(_ snapshot: UsageSnapshot, now: Date) -> some View {
        VStack(spacing: 0) {
            if let attentionState = store.attentionState {
                AttentionNotice(state: attentionState)
                Rule(color: MeterPalette.vermilion.opacity(0.42))
            }

            if let bindingLimit = snapshot.bindingLimit {
                quotaComposition(bindingLimit, now: now)
                UsageDatum(
                    usedPercent: bindingLimit.window.usedPercent,
                    color: levelColor(for: bindingLimit.window)
                )

                let supplementalLimits = snapshot.availableLimits.filter { $0.id != bindingLimit.id }
                if !supplementalLimits.isEmpty {
                    Rule()
                    ForEach(Array(supplementalLimits.enumerated()), id: \.element.id) { index, limit in
                        SupplementalLimitRow(limit: limit, now: now)
                        if index < supplementalLimits.count - 1 {
                            Rule().padding(.leading, 15)
                        }
                    }
                }
            } else {
                Text("Codex 当前没有返回通用限额窗口。")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MeterPalette.mutedInk)
                    .frame(maxWidth: .infinity, minHeight: 148, alignment: .leading)
                    .padding(.horizontal, 15)
            }

            Rule()
            statisticsGrid(snapshot)

            if snapshot.creditsBalance != nil || snapshot.creditsUnlimited || snapshot.resetCreditsAvailable > 0 {
                Rule()
                creditsRow(snapshot)
            }

            if let error = store.errorMessage {
                Rule(color: MeterPalette.vermilion.opacity(0.42))
                InlineError(message: error)
            }
        }
    }

    private func quotaComposition(_ limit: UsageLimit, now: Date) -> some View {
        let window = limit.window

        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text("当前约束")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(MeterPalette.blue)
                Text(limit.displayName)
                    .font(.system(size: 14, weight: .bold))
                    .padding(.top, 3)

                Spacer(minLength: 14)

                Text("距离重置")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(MeterPalette.mutedInk)
                Text(resetCountdown(for: window, now: now))
                    .font(.system(size: 16, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .padding(.top, 3)
            }
            .frame(maxWidth: .infinity, minHeight: 116, alignment: .topLeading)

            VStack(alignment: .trailing, spacing: 0) {
                Text("剩余")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(MeterPalette.mutedInk)

                HStack(alignment: .lastTextBaseline, spacing: 0) {
                    Text("\(window.remainingPercent)")
                        .font(.system(size: 74, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("%")
                        .font(.system(size: 27, weight: .bold, design: .rounded))
                        .padding(.bottom, 7)
                }
                .foregroundStyle(levelColor(for: window))
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, 15)
        .padding(.top, 15)
        .padding(.bottom, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "当前约束为\(limit.displayName)，剩余额度百分之\(window.remainingPercent)，距离重置\(resetCountdown(for: window, now: now))"
        )
    }

    private func statisticsGrid(_ snapshot: UsageSnapshot) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ExhibitionMetric(title: "累计 Token", value: fullTokenCount(snapshot.lifetimeTokens))
                Rule(vertical: true)
                ExhibitionMetric(
                    title: "连续使用时间",
                    value: snapshot.currentStreakDays.map { "\($0) 天" } ?? "—"
                )
            }

            Rule().padding(.horizontal, 15)

            HStack(spacing: 0) {
                ExhibitionMetric(title: "单日最高 Token", value: fullTokenCount(snapshot.peakDailyTokens))
                Rule(vertical: true)
                ExhibitionMetric(title: "日均 Token", value: fullTokenCount(snapshot.averageDailyTokens))
            }
        }
    }

    private func creditsRow(_ snapshot: UsageSnapshot) -> some View {
        HStack(spacing: 8) {
            RegistrationSquare(color: MeterPalette.blue)
                .frame(width: 7, height: 7)

            if snapshot.creditsUnlimited {
                Text("Credits  不限量")
            } else if let balance = snapshot.creditsBalance {
                Text("Credits  \(balance)")
            }

            Spacer()

            if snapshot.resetCreditsAvailable > 0 {
                Text("\(snapshot.resetCreditsAvailable) 次重置")
            }

            RegistrationMark()
                .frame(width: 18, height: 18)
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(MeterPalette.blue)
        .padding(.horizontal, 15)
        .frame(height: 38)
    }

    private var loadingState: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RegistrationSquare(color: MeterPalette.blue)
                    .frame(width: 8, height: 8)
                Text("正在连接 Codex")
                    .font(.system(size: 14, weight: .bold))
            }
            Text("首次读取可能需要几秒钟")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(MeterPalette.mutedInk)
            LoadingDatum()
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, minHeight: 274, alignment: .topLeading)
        .padding(18)
    }

    private func errorState(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                RegistrationSquare(color: MeterPalette.vermilion)
                    .frame(width: 8, height: 8)
                Text("暂时无法读取用量")
                    .font(.system(size: 14, weight: .bold))
            }
            Text(message)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MeterPalette.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
            Button("重新尝试", action: store.refresh)
                .buttonStyle(ExhibitionButtonStyle())
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, minHeight: 224, alignment: .topLeading)
        .padding(18)
    }

    private func resetCountdown(for window: UsageWindow, now: Date) -> String {
        guard let resetDate = window.resetsAt else { return "—" }
        let seconds = resetDate.timeIntervalSince(now)
        guard seconds > 0 else { return "即将重置" }
        let totalMinutes = max(1, Int(ceil(seconds / 60)))
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        if days > 0 { return hours > 0 ? "\(days) 天 \(hours) 小时" : "\(days) 天" }
        if hours > 0 { return minutes > 0 ? "\(hours) 小时 \(minutes) 分" : "\(hours) 小时" }
        return "\(totalMinutes) 分钟"
    }

    private func fullTokenCount(_ value: Int64?) -> String {
        guard let value else { return "—" }
        return value.formatted(.number.grouping(.automatic))
    }

    private func levelColor(for window: UsageWindow) -> Color {
        if window.remainingPercent <= 10 { return MeterPalette.vermilion }
        if window.remainingPercent <= 30 { return MeterPalette.vermilion }
        return MeterPalette.blue
    }

    private func subtitle(_ snapshot: UsageSnapshot) -> String {
        let freshness = snapshot.fetchedAt.formatted(.relative(presentation: .named))
        return "\(snapshot.displayName) · \(freshness)更新"
    }
}

struct MeterSettingsView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var loginItem: LoginItemManager

    var body: some View {
        HStack(spacing: 0) {
            ExhibitionIndex(label: "CODEX METER", code: "SETTINGS / CM–02", compact: true)
                .frame(width: 54)
            Rule(vertical: true)

            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("设置")
                            .font(.system(size: 20, weight: .bold))
                        Text("SETTINGS / DISPLAY & LAUNCH")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(MeterPalette.blue)
                    }
                    Spacer()
                    RegistrationMark()
                        .frame(width: 22, height: 22)
                }
                .padding(.horizontal, 18)
                .frame(height: 68)

                Rule()

                settingsRow(
                    title: "Touch Bar",
                    detail: TouchBarPresenter.isSystemModalAvailable
                        ? "选择用量条何时显示"
                        : "此 Mac 不支持系统 Touch Bar 展示"
                ) {
                    Picker("Touch Bar", selection: $store.touchBarMode) {
                        ForEach(TouchBarDisplayMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 154)
                    .disabled(!TouchBarPresenter.isSystemModalAvailable)
                    .opacity(TouchBarPresenter.isSystemModalAvailable ? 1 : 0.46)
                }

                Rule().padding(.leading, 18)

                settingsRow(title: "登录时启动", detail: "登录 Mac 后在菜单栏中运行") {
                    Toggle(
                        "登录时启动",
                        isOn: Binding(
                            get: { loginItem.isEnabled },
                            set: { loginItem.setEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                if let error = loginItem.errorMessage {
                    Rule(color: MeterPalette.vermilion.opacity(0.42))
                    InlineError(message: error)
                }

                Spacer(minLength: 10)
                Rule()

                HStack {
                    Text("CM–02 / 0.1.0")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(MeterPalette.blue)
                    Spacer()
                    Button("退出 Limitline") { NSApplication.shared.terminate(nil) }
                        .buttonStyle(ExhibitionButtonStyle())
                }
                .padding(.horizontal, 18)
                .frame(height: 48)
            }
        }
        .frame(width: 420, height: 286)
        .foregroundStyle(MeterPalette.ink)
        .background(MeterPalette.paper)
        .preferredColorScheme(.light)
    }

    private func settingsRow<Control: View>(
        title: String,
        detail: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 14) {
            RegistrationSquare(color: MeterPalette.ink)
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .bold))
                Text(detail)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(MeterPalette.mutedInk)
            }
            Spacer()
            control()
        }
        .padding(.horizontal, 18)
        .frame(height: 68)
    }
}

private struct ExhibitionIndex: View {
    let label: String
    let code: String
    var compact = false

    var body: some View {
        VStack(spacing: 0) {
            RegistrationSquare(color: MeterPalette.ink)
                .frame(width: 8, height: 8)
                .padding(.top, compact ? 11 : 16)

            Text(label)
                .font(.system(size: 8, weight: .bold))
                .tracking(0.7)
                .rotationEffect(.degrees(90))
                .fixedSize()
                .frame(width: 18, height: compact ? 90 : 105)
                .padding(.top, compact ? 4 : 8)

            Rectangle()
                .fill(MeterPalette.rule)
                .frame(width: 18, height: 1)
                .padding(.vertical, compact ? 8 : 12)

            Text(code)
                .font(.system(size: 8, weight: .bold))
                .tracking(0.7)
                .foregroundStyle(MeterPalette.blue)
                .rotationEffect(.degrees(90))
                .fixedSize()
                .frame(width: 18, height: compact ? 82 : 108)

            Spacer(minLength: 10)

            RegistrationSquare(color: MeterPalette.blue)
                .frame(width: 8, height: 8)

            Spacer(minLength: 14)

            RegistrationMark()
                .frame(width: 18, height: 18)
                .padding(.bottom, compact ? 8 : 15)
        }
        .frame(maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}

private struct ExhibitionMetric: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                RegistrationSquare(color: MeterPalette.ink)
                    .frame(width: 6, height: 6)
                Text(title)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(MeterPalette.mutedInk)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.62)
        }
        .frame(maxWidth: .infinity, minHeight: 61, alignment: .leading)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)，\(value)")
    }
}

private struct UsageDatum: View {
    let usedPercent: Int
    let color: Color

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Text("本周期已用")
                Spacer()
                Text("\(max(0, min(100, usedPercent)))%")
            }
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(color)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle().fill(MeterPalette.track)
                    Rectangle()
                        .fill(color)
                        .frame(width: proxy.size.width * CGFloat(max(0, min(100, usedPercent))) / 100)
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 15)
        .padding(.bottom, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("本周期已用百分之\(max(0, min(100, usedPercent)))")
    }
}

private struct SupplementalLimitRow: View {
    let limit: UsageLimit
    let now: Date

    var body: some View {
        HStack(spacing: 10) {
            RegistrationSquare(color: MeterPalette.ink)
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 2) {
                Text(limit.displayName)
                    .font(.system(size: 11, weight: .bold))
                Text("同时生效")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(MeterPalette.mutedInk)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text("剩余 \(limit.window.remainingPercent)%")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(levelColor)
                Text("距离重置 \(countdown)")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(MeterPalette.mutedInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(.horizontal, 15)
        .frame(height: 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(limit.displayName)，同时生效，剩余百分之\(limit.window.remainingPercent)，距离重置\(countdown)"
        )
    }

    private var countdown: String {
        guard let resetDate = limit.window.resetsAt else { return "—" }
        let seconds = resetDate.timeIntervalSince(now)
        guard seconds > 0 else { return "即将重置" }
        let totalMinutes = max(1, Int(ceil(seconds / 60)))
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        if days > 0 { return hours > 0 ? "\(days) 天 \(hours) 小时" : "\(days) 天" }
        if hours > 0 { return minutes > 0 ? "\(hours) 小时 \(minutes) 分" : "\(hours) 小时" }
        return "\(totalMinutes) 分钟"
    }

    private var levelColor: Color {
        limit.window.remainingPercent <= 30 ? MeterPalette.vermilion : MeterPalette.blue
    }
}

private struct LoadingDatum: View {
    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Text("AWAITING QUOTA DATA")
                Spacer()
                RegistrationSquare(color: MeterPalette.blue)
                    .frame(width: 6, height: 6)
            }
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(MeterPalette.blue)

            Rectangle()
                .fill(MeterPalette.track)
                .frame(height: 5)
        }
        .padding(.horizontal, 15)
        .padding(.bottom, 12)
        .accessibilityHidden(true)
    }
}

private struct HeaderAction: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 25, height: 25)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(MeterPalette.ink)
        .overlay(Rectangle().stroke(MeterPalette.rule, lineWidth: 1))
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct AttentionNotice: View {
    let state: CodexAttentionState

    var body: some View {
        HStack(spacing: 8) {
            RegistrationSquare(color: MeterPalette.vermilion)
                .frame(width: 7, height: 7)
            Text(state.touchBarMessage)
                .font(.system(size: 10, weight: .bold))
            Spacer()
            Text("ACTION REQUIRED")
                .font(.system(size: 9, weight: .bold))
                .tracking(0.6)
        }
        .foregroundStyle(MeterPalette.vermilionInk)
        .padding(.horizontal, 15)
        .frame(height: 34)
        .background(MeterPalette.vermilion.opacity(0.07))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.touchBarMessage)
    }
}

private struct InlineError: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RegistrationSquare(color: MeterPalette.vermilion)
                .frame(width: 7, height: 7)
                .padding(.top, 3)
            Text(message)
                .font(.system(size: 10, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(MeterPalette.vermilionInk)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
    }
}

private struct Rule: View {
    var color: Color = MeterPalette.rule
    var vertical = false

    var body: some View {
        Rectangle()
            .fill(color)
            .frame(width: vertical ? 1 : nil, height: vertical ? 44 : 1)
    }
}

private struct RegistrationSquare: View {
    let color: Color

    var body: some View {
        Rectangle().fill(color)
    }
}

private struct RegistrationMark: View {
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            var path = Path()
            path.move(to: CGPoint(x: center.x, y: 0))
            path.addLine(to: CGPoint(x: center.x, y: size.height))
            path.move(to: CGPoint(x: 0, y: center.y))
            path.addLine(to: CGPoint(x: size.width, y: center.y))
            path.addEllipse(in: CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8))
            context.stroke(path, with: .color(MeterPalette.ink.opacity(0.72)), lineWidth: 0.75)
        }
        .accessibilityHidden(true)
    }
}

private struct ExhibitionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(configuration.isPressed ? MeterPalette.paper : MeterPalette.ink)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(configuration.isPressed ? MeterPalette.blue : Color.clear)
            .overlay(Rectangle().stroke(MeterPalette.ink, lineWidth: 1))
    }
}

enum MeterPalette {
    static let paper = Color(red: 0.906, green: 0.902, blue: 0.875)
    static let ink = Color(red: 0.082, green: 0.082, blue: 0.074)
    static let blue = Color(red: 0.09, green: 0.20, blue: 0.82)
    static let vermilion = Color(red: 0.918, green: 0.247, blue: 0.157)
    static let vermilionInk = Color(red: 0.60, green: 0.09, blue: 0.035)
    static let mutedInk = ink.opacity(0.68)
    static let rule = ink.opacity(0.28)
    static let track = ink.opacity(0.12)
}

import AppKit
import Combine
import Darwin
import ObjectiveC.runtime
import SwiftUI

@MainActor
final class TouchBarPresenter: NSObject, NSTouchBarDelegate {
    private static let usageIdentifier = NSTouchBarItem.Identifier("io.github.goodnight-dearlamb.limitline.usage")
    private static let trayIdentifier = NSTouchBarItem.Identifier("io.github.goodnight-dearlamb.limitline.tray")
    private static let barIdentifier = NSTouchBar.CustomizationIdentifier("io.github.goodnight-dearlamb.limitline.touchbar")
    private static let dfrFoundationHandle = dlopen(
        "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation",
        RTLD_LAZY
    )

    private let store: UsageStore
    private lazy var touchBar = makeTouchBar()
    private var cancellables = Set<AnyCancellable>()
    private var workspaceObserver: NSObjectProtocol?
    private var trayItem: NSCustomTouchBarItem?
    private var trayIsRegistered = false
    private var isPresented = false

    static var isSystemModalAvailable: Bool {
        guard let touchBarClass: AnyClass = NSClassFromString("NSTouchBar") else { return false }
        return class_getClassMethod(
            touchBarClass,
            NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
        ) != nil && class_getClassMethod(
            touchBarClass,
            NSSelectorFromString("dismissSystemModalTouchBar:")
        ) != nil
    }

    init(store: UsageStore) {
        self.store = store
        super.init()

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updatePresentation()
            }
        }

        store.$touchBarMode
            .removeDuplicates()
            .sink { [weak self] _ in self?.updatePresentation() }
            .store(in: &cancellables)

        store.$attentionState
            .removeDuplicates()
            .sink { [weak self] _ in self?.updatePresentation() }
            .store(in: &cancellables)
    }

    func start() {
        updatePresentation()
    }

    func stop() {
        dismiss()
        unregisterSystemTrayItem()
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == Self.usageIdentifier else { return nil }
        let item = NSCustomTouchBarItem(identifier: identifier)
        let view = NSHostingView(rootView: TouchBarMeterView(store: store))
        view.setFrameSize(NSSize(width: 570, height: 30))
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        item.view = view
        item.customizationLabel = "Limitline"
        return item
    }

    private func makeTouchBar() -> NSTouchBar {
        let bar = NSTouchBar()
        bar.delegate = self
        bar.customizationIdentifier = Self.barIdentifier
        bar.defaultItemIdentifiers = [Self.usageIdentifier]
        bar.customizationAllowedItemIdentifiers = [Self.usageIdentifier]
        bar.principalItemIdentifier = Self.usageIdentifier
        return bar
    }

    private func updatePresentation() {
        switch store.touchBarMode {
        case .disabled:
            dismiss()
            unregisterSystemTrayItem()
        case .always:
            registerSystemTrayItem()
            present()
        case .whenCodexIsActive:
            registerSystemTrayItem()
            if store.attentionState != nil || Self.isCodex(NSWorkspace.shared.frontmostApplication) {
                present()
            } else {
                dismiss()
            }
        }
    }

    private static func isCodex(_ app: NSRunningApplication?) -> Bool {
        guard let bundleIdentifier = app?.bundleIdentifier else { return false }
        return bundleIdentifier == "com.openai.codex" || bundleIdentifier == "com.openai.chat"
    }

    private func present() {
        guard !isPresented,
              let touchBarClass: AnyClass = NSClassFromString("NSTouchBar")
        else { return }

        let selector = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
        guard let method = class_getClassMethod(touchBarClass, selector) else { return }
        typealias PresentFunction = @convention(c) (AnyObject, Selector, NSTouchBar, Int, NSString) -> Void
        let implementation = method_getImplementation(method)
        let function = unsafeBitCast(implementation, to: PresentFunction.self)
        function(touchBarClass, selector, touchBar, 1, Self.trayIdentifier.rawValue as NSString)
        isPresented = true
    }

    private func dismiss() {
        guard isPresented,
              let touchBarClass: AnyClass = NSClassFromString("NSTouchBar")
        else { return }

        let selector = NSSelectorFromString("dismissSystemModalTouchBar:")
        guard let method = class_getClassMethod(touchBarClass, selector) else { return }
        typealias DismissFunction = @convention(c) (AnyObject, Selector, NSTouchBar) -> Void
        let implementation = method_getImplementation(method)
        let function = unsafeBitCast(implementation, to: DismissFunction.self)
        function(touchBarClass, selector, touchBar)
        isPresented = false
    }

    @objc private func openFromSystemTray() {
        present()
    }

    private func registerSystemTrayItem() {
        guard !trayIsRegistered,
              let itemClass: AnyClass = NSClassFromString("NSTouchBarItem")
        else { return }

        let item = NSCustomTouchBarItem(identifier: Self.trayIdentifier)
        let button = NSButton(
            image: NSImage(systemSymbolName: "gauge.with.dots.needle.67percent", accessibilityDescription: "打开 Limitline")
                ?? NSImage(),
            target: self,
            action: #selector(openFromSystemTray)
        )
        button.bezelStyle = .texturedRounded
        button.setAccessibilityLabel("打开 Limitline")
        item.view = button
        item.customizationLabel = "Limitline"

        let selector = NSSelectorFromString("addSystemTrayItem:")
        guard let method = class_getClassMethod(itemClass, selector) else { return }
        typealias AddTrayItemFunction = @convention(c) (AnyObject, Selector, NSTouchBarItem) -> Void
        let function = unsafeBitCast(method_getImplementation(method), to: AddTrayItemFunction.self)
        function(itemClass, selector, item)

        trayItem = item
        trayIsRegistered = true
        setControlStripPresence(true)
    }

    private func unregisterSystemTrayItem() {
        guard trayIsRegistered,
              let trayItem,
              let itemClass: AnyClass = NSClassFromString("NSTouchBarItem")
        else { return }

        setControlStripPresence(false)
        let selector = NSSelectorFromString("removeSystemTrayItem:")
        if let method = class_getClassMethod(itemClass, selector) {
            typealias RemoveTrayItemFunction = @convention(c) (AnyObject, Selector, NSTouchBarItem) -> Void
            let function = unsafeBitCast(method_getImplementation(method), to: RemoveTrayItemFunction.self)
            function(itemClass, selector, trayItem)
        }
        self.trayItem = nil
        trayIsRegistered = false
    }

    private func setControlStripPresence(_ isPresent: Bool) {
        guard let handle = Self.dfrFoundationHandle,
              let symbol = dlsym(handle, "DFRElementSetControlStripPresenceForIdentifier")
        else { return }

        typealias SetPresenceFunction = @convention(c) (NSString, Bool) -> Void
        let function = unsafeBitCast(symbol, to: SetPresenceFunction.self)
        function(Self.trayIdentifier.rawValue as NSString, isPresent)
    }
}

private struct TouchBarMeterView: View {
    @ObservedObject var store: UsageStore

    var body: some View {
        Group {
            if let attentionState = store.attentionState {
                TouchBarAttentionBanner(state: attentionState)
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { timeline in
                    statistics(at: timeline.date)
                }
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30)
    }

    private func statistics(at now: Date) -> some View {
        let limit = store.snapshot?.bindingLimit
        let window = limit?.window

        return HStack(spacing: 4) {
            TouchBarStat(
                title: limit?.touchBarTitle ?? "剩余额度",
                value: window.map { "\($0.remainingPercent)%" } ?? "—",
                width: 78
            )

            TouchBarStat(
                title: "距离重置",
                value: resetCountdown(for: window, now: now),
                width: 100
            )

            Divider()
                .frame(height: 18)

            TouchBarStat(
                title: "累计 Token",
                value: fullTokenCount(store.snapshot?.lifetimeTokens),
                width: 88
            )

            TouchBarStat(
                title: "连续使用时间",
                value: store.snapshot?.currentStreakDays.map { "\($0) 天" } ?? "—",
                width: 76
            )

            TouchBarStat(
                title: "单日最高 Token",
                value: fullTokenCount(store.snapshot?.peakDailyTokens),
                width: 91
            )

            TouchBarStat(
                title: "日均 Token",
                value: fullTokenCount(store.snapshot?.averageDailyTokens),
                width: 88
            )
        }
    }

    private func fullTokenCount(_ value: Int64?) -> String {
        guard let value else { return "—" }
        return value.formatted(.number.grouping(.automatic))
    }

    private func resetCountdown(for window: UsageWindow?, now: Date) -> String {
        guard let resetDate = window?.resetsAt else { return "—" }
        let seconds = resetDate.timeIntervalSince(now)
        guard seconds > 0 else { return "即将重置" }

        let totalMinutes = max(1, Int(ceil(seconds / 60)))
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60

        if days > 0 {
            return hours > 0 ? "\(days) 天 \(hours) 小时" : "\(days) 天"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours) 小时 \(minutes) 分" : "\(hours) 小时"
        }
        return "\(totalMinutes) 分钟"
    }
}

private struct TouchBarAttentionBanner: View {
    let state: CodexAttentionState

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)

            TouchBarFittedText(
                state.touchBarMessage,
                size: 13,
                weight: .bold,
                color: .orange,
                alignment: .leading
            )
            .frame(maxWidth: .infinity, minHeight: 20, maxHeight: 20)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 27, maxHeight: 27)
        .background(Color.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.touchBarMessage)
    }
}

private struct TouchBarStat: View {
    let title: String
    let value: String
    let width: CGFloat

    var body: some View {
        VStack(alignment: .center, spacing: 1) {
            TouchBarFittedText(
                title,
                size: 8,
                weight: .medium,
                color: .secondary
            )
            .frame(height: 10)

            TouchBarFittedText(
                value,
                size: 11,
                weight: .semibold,
                design: .rounded
            )
            .frame(height: 14)
        }
        .frame(width: width, height: 27)
        .layoutPriority(2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)，\(value)")
    }
}

private struct TouchBarFittedText: View {
    enum HorizontalPlacement {
        case leading
        case center
        case trailing
    }

    let text: String
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design
    let color: Color
    let alignment: HorizontalPlacement

    init(
        _ text: String,
        size: CGFloat,
        weight: Font.Weight,
        design: Font.Design = .default,
        color: Color = .primary,
        alignment: HorizontalPlacement = .center
    ) {
        self.text = text
        self.size = size
        self.weight = weight
        self.design = design
        self.color = color
        self.alignment = alignment
    }

    var body: some View {
        Canvas { context, availableSize in
            let label = Text(text)
                .font(.system(size: size, weight: weight, design: design))
                .foregroundColor(color)
            let resolved = context.resolve(label)
            let measured = resolved.measure(in: CGSize(width: 4_096, height: 256))
            guard measured.width > 0, measured.height > 0,
                  availableSize.width > 0, availableSize.height > 0
            else { return }

            let scale = min(
                1,
                availableSize.width / measured.width,
                availableSize.height / measured.height
            )
            context.scaleBy(x: scale, y: scale)

            let drawingSize = CGSize(
                width: availableSize.width / scale,
                height: availableSize.height / scale
            )
            let placement: (CGPoint, UnitPoint) = switch alignment {
            case .leading:
                (CGPoint(x: 0, y: drawingSize.height / 2), .leading)
            case .center:
                (CGPoint(x: drawingSize.width / 2, y: drawingSize.height / 2), .center)
            case .trailing:
                (CGPoint(x: drawingSize.width, y: drawingSize.height / 2), .trailing)
            }
            context.draw(resolved, at: placement.0, anchor: placement.1)
        }
        .accessibilityHidden(true)
    }
}

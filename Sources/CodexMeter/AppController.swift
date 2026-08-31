import AppKit
import Combine
import SwiftUI

@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private let store: UsageStore
    private let loginItem = LoginItemManager()
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var eventMonitor: Any?
    private var cancellables = Set<AnyCancellable>()
    private var touchBarPresenter: TouchBarPresenter?
    private var previewWindow: NSWindow?
    private var settingsWindow: NSWindow?

    override init() {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--preview-plus") {
            store = UsageStore(initialSnapshot: .plusPreview, suspendsRefresh: true)
        } else {
            store = UsageStore()
        }
#else
        store = UsageStore()
#endif
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = ProcessInfo.processInfo.arguments
        let showsMeterPreview = arguments.contains("--preview-window") || arguments.contains("--preview-plus")
        let showsSettingsPreview = arguments.contains("--preview-settings")
        let isPreview = showsMeterPreview || showsSettingsPreview
        NSApplication.shared.setActivationPolicy(isPreview ? .regular : .accessory)
        configureStatusItem()
        configurePopover()
        if showsMeterPreview {
            showPreviewWindow()
        }
        if showsSettingsPreview {
            DispatchQueue.main.async { [weak self] in
                self?.showSettingsWindow()
            }
        }

        touchBarPresenter = TouchBarPresenter(store: store)
        touchBarPresenter?.start()
        store.start()

        store.$snapshot
            .combineLatest(store.$isLoading, store.$errorMessage)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _ in self?.updateStatusItem() }
            .store(in: &cancellables)
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stop()
        touchBarPresenter?.stop()
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            closePopover()
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            positionPopoverBelowMenuBar(relativeTo: button)
            DispatchQueue.main.async { [weak self, weak button] in
                guard let self, let button else { return }
                self.positionPopoverBelowMenuBar(relativeTo: button)
            }
            eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in self?.closePopover() }
            }
        }
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.image = NSImage(systemSymbolName: "gauge.with.dots.needle.67percent", accessibilityDescription: "Limitline")
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        }
        statusItem = item
        updateStatusItem()
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.contentSize = meterContentSize
        popover.contentViewController = NSHostingController(
            rootView: MeterPopoverView(
                store: store,
                onOpenSettings: { [weak self] in
                    Task { @MainActor in self?.showSettingsWindow() }
                }
            )
        )
    }

    private func showPreviewWindow() {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: meterContentSize),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Limitline Preview"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentViewController = NSHostingController(
            rootView: MeterPopoverView(store: store, onOpenSettings: {})
        )
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApplication.shared.activate(ignoringOtherApps: true)
        previewWindow = window
    }

    private func showSettingsWindow() {
        closePopover()
        if let settingsWindow {
            NSApplication.shared.activate(ignoringOtherApps: true)
            settingsWindow.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 286),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Limitline 设置"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.contentViewController = NSHostingController(
            rootView: MeterSettingsView(store: store, loginItem: loginItem)
        )
        if ProcessInfo.processInfo.arguments.contains("--preview-settings") {
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        }
        window.center()
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if ProcessInfo.processInfo.arguments.contains("--preview-settings") {
            window.orderFrontRegardless()
        }
        settingsWindow = window
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        button.title = " \(store.menuBarTitle)"
        button.toolTip = store.errorMessage ?? "Codex 5 小时与每周剩余额度"
        button.contentTintColor = store.errorMessage == nil ? nil : .systemOrange
        button.setAccessibilityLabel("Codex 用量，\(store.menuBarTitle)")
        updateMeterWindowSize(relativeTo: button)
    }

    private var meterContentSize: NSSize {
        NSSize(
            width: 420,
            height: MeterWindowSizing.height(forLimitCount: store.snapshot?.availableLimits.count ?? 1)
        )
    }

    private func updateMeterWindowSize(relativeTo button: NSStatusBarButton) {
        let size = meterContentSize
        if popover.contentSize != size {
            popover.contentSize = size
        }
        if let previewWindow, previewWindow.contentLayoutRect.size != size {
            previewWindow.setContentSize(size)
        }
        if popover.isShown {
            DispatchQueue.main.async { [weak self, weak button] in
                guard let self, let button else { return }
                self.positionPopoverBelowMenuBar(relativeTo: button)
            }
        }
    }

    private func closePopover() {
        popover.performClose(nil)
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }

    private func positionPopoverBelowMenuBar(relativeTo button: NSStatusBarButton) {
        guard let popoverWindow = popover.contentViewController?.view.window,
              let buttonWindow = button.window,
              let screen = buttonWindow.screen
        else { return }

        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let buttonRectOnScreen = buttonWindow.convertToScreen(buttonRectInWindow)
        let origin = PopoverPlacement.origin(
            popoverSize: popoverWindow.frame.size,
            buttonRect: buttonRectOnScreen,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            statusBarThickness: NSStatusBar.system.thickness
        )
        popoverWindow.setFrameOrigin(origin)
    }
}

enum MeterWindowSizing {
    static func height(forLimitCount count: Int) -> CGFloat {
        430 + CGFloat(max(0, count - 1) * 49)
    }
}

enum PopoverPlacement {
    static func origin(
        popoverSize: NSSize,
        buttonRect: NSRect,
        screenFrame: NSRect,
        visibleFrame: NSRect,
        statusBarThickness: CGFloat
    ) -> NSPoint {
        let screenMargin: CGFloat = 8
        let menuBarGap: CGFloat = 2
        let menuBarBottom = min(
            visibleFrame.maxY,
            screenFrame.maxY - statusBarThickness
        )
        let minimumX = visibleFrame.minX + screenMargin
        let maximumX = visibleFrame.maxX - screenMargin - popoverSize.width
        let centeredX = buttonRect.midX - popoverSize.width / 2
        let x = min(max(centeredX, minimumX), max(minimumX, maximumX))
        let preferredY = menuBarBottom - menuBarGap - popoverSize.height
        let y = max(visibleFrame.minY + screenMargin, preferredY)
        return NSPoint(x: x, y: y)
    }
}

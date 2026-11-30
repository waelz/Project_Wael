import AppKit
import Combine
import SwiftUI
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private let monitor = Monitor()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        statusItem.button?.imagePosition = .imageLeading

        popover.behavior = .transient
        // Fixed size set up front: letting the popover size itself from SwiftUI after it is shown
        // leaves the top of the content clipped under the arrow.
        let size = NSSize(width: 400, height: 580)
        let host = NSHostingController(rootView: RootView(monitor: monitor))
        host.sizingOptions = []
        host.view.frame = NSRect(origin: .zero, size: size)
        popover.contentViewController = host
        popover.contentSize = size
        popover.animates = false

        monitor.objectWillChange
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] in self?.updateStatusItem() }
            .store(in: &cancellables)
        monitor.start()
        updateStatusItem()

        // `--open [tab]` shows the popover right away (handy for screenshots/debugging).
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--open") {
            if i + 1 < args.count, let tab = Tab.allCases.first(where: { $0.rawValue == args[i + 1] }) {
                monitor.tab = tab
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.togglePopover() }
        }
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            monitor.refresh()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func updateStatusItem() {
        let b = monitor.battery
        guard let button = statusItem.button else { return }
        let symbol: String
        if !b.present {
            symbol = "bolt.circle"
        } else if b.isCharging {
            symbol = "battery.100.bolt"
        } else {
            let level = [0, 25, 50, 75, 100].min { abs($0 - b.percent) < abs($1 - b.percent) } ?? 100
            symbol = "battery.\(level)"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Batterie")
        image?.isTemplate = true
        button.image = image

        var title = b.present ? " \(b.percent)%" : ""
        if monitor.showWattsInMenuBar, let w = monitor.battery.systemLoadWatts {
            title += String(format: " · %.0fW", w)
        }
        let attention = monitor.recommendations.contains { $0.level != .info }
        if attention { title += " •" }
        button.title = title
        button.toolTip = "PowerPilot: \(b.stateLabel)" + (attention ? " · optimisations disponibles" : "")
    }

    // Show notifications even while the app is "frontmost" (menu bar apps always are).
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { if !self.popover.isShown { self.togglePopover() } }
        completionHandler()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

import AppKit
import ApplicationServices
import IOKit.pwr_mgt

// MARK: - Jiggler

final class Jiggler {
    private(set) var isRunning = false
    var interval: TimeInterval = 60 { didSet { if isRunning { restartTimer() } } }
    /// Only jiggle when the user has been idle at least this long (avoids disturbing real use).
    var onlyWhenIdle = true
    /// Also hold a power assertion so the display/system never idle-sleeps.
    var preventSleep = true { didSet { if isRunning { updateAssertion() } } }

    private var timer: Timer?
    private var assertionID: IOPMAssertionID = 0
    private var hasAssertion = false
    private var direction: CGFloat = 1

    func start() {
        guard !isRunning else { return }
        isRunning = true
        restartTimer()
        updateAssertion()
    }

    func stop() {
        isRunning = false
        timer?.invalidate()
        timer = nil
        releaseAssertion()
    }

    private func restartTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = min(2, interval * 0.1)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        if onlyWhenIdle {
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                              eventType: CGEventType(rawValue: ~0)!)
            if idle < interval * 0.9 { return }
        }
        jiggle()
    }

    /// Moves the pointer 1px and back via real HID events (resets the system idle timer).
    func jiggle() {
        guard let pos = CGEvent(source: nil)?.location else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        let nudged = CGPoint(x: pos.x + direction, y: pos.y + direction)
        direction = -direction
        for p in [nudged, pos] {
            CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                    mouseCursorPosition: p, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
    }

    private func updateAssertion() {
        if preventSleep && isRunning {
            guard !hasAssertion else { return }
            let ok = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Mouse Jiggler is active" as CFString,
                &assertionID)
            hasAssertion = (ok == kIOReturnSuccess)
        } else {
            releaseAssertion()
        }
    }

    private func releaseAssertion() {
        if hasAssertion { IOPMAssertionRelease(assertionID) }
        hasAssertion = false
    }
}

// MARK: - Menu bar UI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let jiggler = Jiggler()
    private var statusItem: NSStatusItem!
    private let defaults = UserDefaults.standard

    private let intervals: [(String, TimeInterval)] = [
        ("10 seconds", 10), ("30 seconds", 30), ("1 minute", 60),
        ("2 minutes", 120), ("5 minutes", 300),
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["interval": 60.0, "onlyWhenIdle": true,
                                     "preventSleep": true, "autoStart": true])
        jiggler.interval = defaults.double(forKey: "interval")
        jiggler.onlyWhenIdle = defaults.bool(forKey: "onlyWhenIdle")
        jiggler.preventSleep = defaults.bool(forKey: "preventSleep")

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        requestAccessibilityIfNeeded()
        if defaults.bool(forKey: "autoStart") { jiggler.start() }
        refresh()
    }

    func applicationWillTerminate(_ notification: Notification) { jiggler.stop() }

    // Left click toggles, right click (or ctrl-click) opens the menu.
    @objc private func statusClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            statusItem.menu = buildMenu()
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            toggle()
        }
    }

    @objc private func toggle() {
        jiggler.isRunning ? jiggler.stop() : jiggler.start()
        refresh()
    }

    private func refresh() {
        let name = jiggler.isRunning ? "cursorarrow.motionlines" : "cursorarrow"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Mouse Jiggler")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = !jiggler.isRunning
        statusItem.button?.toolTip = jiggler.isRunning
            ? "Mouse Jiggler: ON (click to pause, right-click for menu)"
            : "Mouse Jiggler: OFF (click to start, right-click for menu)"
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let status = NSMenuItem(title: jiggler.isRunning ? "● Jiggling" : "○ Paused",
                                action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(item(jiggler.isRunning ? "Pause" : "Start", #selector(toggle), key: "j"))
        menu.addItem(item("Jiggle Now", #selector(jiggleNow)))
        menu.addItem(.separator())

        let intervalMenu = NSMenu()
        for (i, (label, value)) in intervals.enumerated() {
            let it = item(label, #selector(setInterval(_:)))
            it.tag = i
            it.state = jiggler.interval == value ? .on : .off
            intervalMenu.addItem(it)
        }
        let intervalItem = NSMenuItem(title: "Interval", action: nil, keyEquivalent: "")
        intervalItem.submenu = intervalMenu
        menu.addItem(intervalItem)

        menu.addItem(check("Only When Idle", jiggler.onlyWhenIdle, #selector(toggleIdle)))
        menu.addItem(check("Prevent Display Sleep", jiggler.preventSleep, #selector(toggleSleep)))
        menu.addItem(check("Start Jiggling at Launch", defaults.bool(forKey: "autoStart"),
                           #selector(toggleAutoStart)))
        menu.addItem(.separator())

        if !AXIsProcessTrusted() {
            menu.addItem(item("⚠︎ Grant Accessibility Permission…", #selector(openAccessibility)))
            menu.addItem(.separator())
        }
        menu.addItem(item("Quit Mouse Jiggler", #selector(quit), key: "q"))
        return menu
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: key)
        it.target = self
        return it
    }

    private func check(_ title: String, _ on: Bool, _ action: Selector) -> NSMenuItem {
        let it = item(title, action)
        it.state = on ? .on : .off
        return it
    }

    @objc private func jiggleNow() { jiggler.jiggle() }

    @objc private func setInterval(_ sender: NSMenuItem) {
        jiggler.interval = intervals[sender.tag].1
        defaults.set(jiggler.interval, forKey: "interval")
    }

    @objc private func toggleIdle() {
        jiggler.onlyWhenIdle.toggle()
        defaults.set(jiggler.onlyWhenIdle, forKey: "onlyWhenIdle")
    }

    @objc private func toggleSleep() {
        jiggler.preventSleep.toggle()
        defaults.set(jiggler.preventSleep, forKey: "preventSleep")
    }

    @objc private func toggleAutoStart() {
        defaults.set(!defaults.bool(forKey: "autoStart"), forKey: "autoStart")
    }

    private func requestAccessibilityIfNeeded() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    @objc private func openAccessibility() {
        requestAccessibilityIfNeeded()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

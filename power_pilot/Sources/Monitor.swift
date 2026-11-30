import AppKit
import Combine
import ServiceManagement
import UserNotifications

struct Sample: Identifiable {
    let date: Date
    let percent: Int
    let watts: Double
    let cpu: Double
    var id: Date { date }
}

struct Recommendation: Identifiable {
    enum Level: Int { case info, warning, critical }
    let id: String
    let level: Level
    let icon: String
    let title: String
    let detail: String
    var actionLabel: String?
    var action: (() -> Void)?
}

/// Polls the system, keeps history, raises notifications and builds recommendations.
final class Monitor: ObservableObject {
    @Published private(set) var battery = BatteryInfo.read()
    @Published private(set) var stats = SystemStats()
    @Published private(set) var topCPU: [ProcessEntry] = []
    @Published private(set) var topMemory: [ProcessEntry] = []
    @Published private(set) var blockers: [SleepBlocker] = []
    @Published private(set) var history: [Sample] = []
    @Published private(set) var recommendations: [Recommendation] = []
    @Published var busyMessage: String?
    @Published var tab: Tab = .battery

    // Settings (persisted)
    @Published var chargeLimit: Int { didSet { save("chargeLimit", chargeLimit) } }
    @Published var lowThreshold: Int { didSet { save("lowThreshold", lowThreshold) } }
    @Published var alertsEnabled: Bool { didSet { save("alertsEnabled", alertsEnabled) } }
    @Published var hogAlerts: Bool { didSet { save("hogAlerts", hogAlerts) } }
    @Published var showWattsInMenuBar: Bool { didSet { save("showWatts", showWattsInMenuBar) } }
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

    private let sampler = SystemSampler()
    private let queue = DispatchQueue(label: "powerpilot.sampler", qos: .utility)
    private var timer: Timer?
    private var lastHistory = Date.distantPast
    private var notifiedHigh = false
    private var notifiedLow = false
    private var hotStreak: [Int32: Int] = [:]   // pid → consecutive samples above threshold
    private var notifiedHogs: Set<Int32> = []
    private let defaults = UserDefaults.standard

    static let tick: TimeInterval = 5

    init() {
        defaults.register(defaults: ["chargeLimit": 80, "lowThreshold": 20, "alertsEnabled": true,
                                     "hogAlerts": true, "showWatts": false])
        chargeLimit = defaults.integer(forKey: "chargeLimit")
        lowThreshold = defaults.integer(forKey: "lowThreshold")
        alertsEnabled = defaults.bool(forKey: "alertsEnabled")
        hogAlerts = defaults.bool(forKey: "hogAlerts")
        showWattsInMenuBar = defaults.bool(forKey: "showWatts")
    }

    private func save(_ key: String, _ value: Any) {
        defaults.set(value, forKey: key)
        refreshRecommendations()
    }

    func start() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        refresh()
        let t = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        queue.async { [weak self] in
            guard let self else { return }
            let battery = BatteryInfo.read()
            let stats = self.sampler.sample()
            let procs = ProcessList.all()
            let blockers = SleepBlockers.current()
            DispatchQueue.main.async {
                self.battery = battery
                self.stats = stats
                self.topCPU = Array(procs.sorted { $0.cpu > $1.cpu }.prefix(8))
                self.topMemory = Array(procs.sorted { $0.memBytes > $1.memBytes }.prefix(6))
                self.blockers = blockers
                self.recordHistory()
                self.checkAlerts(procs)
                self.refreshRecommendations()
            }
        }
    }

    private func recordHistory() {
        guard Date().timeIntervalSince(lastHistory) >= 60 || history.isEmpty else { return }
        lastHistory = Date()
        history.append(Sample(date: lastHistory, percent: battery.percent,
                              watts: battery.systemLoadWatts ?? 0, cpu: stats.cpuPercent))
        if history.count > 240 { history.removeFirst(history.count - 240) }   // 4 h
    }

    // MARK: Alerts

    private func checkAlerts(_ procs: [ProcessEntry]) {
        guard alertsEnabled, battery.present else { return }
        let b = battery

        if b.pluggedIn && b.percent >= chargeLimit && !notifiedHigh {
            notifiedHigh = true
            notify("Batterie à \(b.percent) %",
                   "Tu peux débrancher le chargeur. Rester entre 20 et \(chargeLimit) % ménage la batterie.")
        } else if !b.pluggedIn || b.percent < chargeLimit - 5 {
            notifiedHigh = false
        }

        if !b.pluggedIn && b.percent <= lowThreshold && !notifiedLow {
            notifiedLow = true
            notify("Batterie faible : \(b.percent) %",
                   stats.lowPowerMode ? "Branche ton chargeur." :
                   "Branche ton chargeur, ou active le mode économie d'énergie dans PowerPilot.")
        } else if b.pluggedIn || b.percent > lowThreshold + 5 {
            notifiedLow = false
        }

        // A process hogging the CPU for ~1 minute while on battery.
        let threshold = 80.0, needed = Int(60 / Self.tick)
        var streak: [Int32: Int] = [:]
        for p in procs where p.cpu >= threshold { streak[p.pid] = (hotStreak[p.pid] ?? 0) + 1 }
        hotStreak = streak
        notifiedHogs.formIntersection(streak.keys)
        guard hogAlerts, !b.pluggedIn else { return }
        for p in procs where (streak[p.pid] ?? 0) >= needed && !notifiedHogs.contains(p.pid) {
            notifiedHogs.insert(p.pid)
            notify("\(p.name) vide ta batterie",
                   "Il utilise \(Int(p.cpu)) % du CPU depuis plus d'une minute.")
        }
    }

    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // MARK: Recommendations

    func refreshRecommendations() {
        var recs: [Recommendation] = []
        let b = battery, s = stats

        if s.memPressure >= 2 {
            let names = topMemory.filter(\.isMine).prefix(3)
                .map { "\($0.name) (\(formatBytes($0.memBytes)))" }.joined(separator: ", ")
            recs.append(.init(id: "mem", level: s.memPressure >= 4 ? .critical : .warning, icon: "memorychip",
                              title: "Mémoire saturée (pression \(s.memPressureLabel.lowercased()))",
                              detail: "Le Mac utilise \(formatBytes(Int64(s.swapUsed))) de swap, ce qui le ralentit et use le SSD. "
                                  + "Les plus gros consommateurs : \(names). Ferme ce que tu n'utilises pas."))
        } else if s.swapUsed > 4 << 30 {
            recs.append(.init(id: "swap", level: .info, icon: "arrow.left.arrow.right",
                              title: "Beaucoup de swap (\(formatBytes(Int64(s.swapUsed))))",
                              detail: "Un redémarrage remet la mémoire à zéro si le Mac te semble lent."))
        }

        for blk in blockers where !blk.process.hasPrefix("PowerPilot") {
            guard let since = blk.since, Date().timeIntervalSince(since) > 3600 else { continue }
            let hours = Int(Date().timeIntervalSince(since) / 3600)
            let what = blk.preventsDisplaySleep ? "la mise en veille de l'écran" : "la mise en veille du Mac"
            var r = Recommendation(id: "blk-\(blk.id)", level: .warning, icon: "moon.zzz",
                                   title: "\(blk.process) empêche \(what)",
                                   detail: "Depuis \(hours) h (« \(blk.reason) »). Ça consomme de l'énergie même quand tu n'es pas là.")
            if blk.pid > 0, NSRunningApplication(processIdentifier: blk.pid) != nil {
                r.actionLabel = "Quitter \(blk.process)"
                r.action = { [weak self] in self?.quit(pid: blk.pid, name: blk.process) }
            }
            recs.append(r)
        }

        for p in topCPU where (hotStreak[p.pid] ?? 0) >= 3 && p.isMine {
            var r = Recommendation(id: "hog-\(p.pid)", level: .warning, icon: "flame",
                                   title: "\(p.name) utilise \(Int(p.cpu)) % du CPU",
                                   detail: "Un processus qui tourne à fond en continu chauffe le Mac et vide la batterie.")
            r.actionLabel = "Quitter"
            r.action = { [weak self] in self?.quit(pid: p.pid, name: p.name) }
            recs.append(r)
        }

        if !b.pluggedIn && b.percent <= max(lowThreshold, 30) && !s.lowPowerMode {
            var r = Recommendation(id: "lpm", level: .warning, icon: "leaf",
                                   title: "Active le mode économie d'énergie",
                                   detail: "Batterie à \(b.percent) %. Le mode économie réduit la fréquence du CPU et la luminosité.")
            r.actionLabel = "Activer"
            r.action = { [weak self] in self?.setLowPowerMode(true) }
            recs.append(r)
        }

        if s.thermal == .serious || s.thermal == .critical {
            recs.append(.init(id: "thermal", level: .critical, icon: "thermometer.high",
                              title: "Le Mac chauffe et réduit ses performances",
                              detail: "Ferme les apps gourmandes et dégage les aérations. Évite de travailler sur un lit ou un coussin."))
        }

        if b.present, b.pluggedIn, b.percent >= 95 {
            var r = Recommendation(id: "limit", level: .info, icon: "battery.75",
                                   title: "Ta batterie reste à 100 % sur secteur",
                                   detail: "Si ton Mac est souvent branché, active la recharge optimisée ou la limite de charge à 80 % dans Réglages › Batterie.")
            r.actionLabel = "Ouvrir Réglages Batterie"
            r.action = { Monitor.openSettings("com.apple.Battery-Settings.extension") }
            recs.append(r)
        }

        if let h = b.healthPercent, h < 80 {
            recs.append(.init(id: "health", level: .warning, icon: "cross.case",
                              title: "Batterie usée (\(h) % de sa capacité d'origine)",
                              detail: "En dessous de 80 %, Apple recommande de la faire remplacer."))
        }

        if s.diskTotal > 0, Double(s.diskFree) / Double(s.diskTotal) < 0.1 {
            var r = Recommendation(id: "disk", level: .warning, icon: "internaldrive",
                                   title: "Disque presque plein (\(formatBytes(s.diskFree)) libres)",
                                   detail: "macOS a besoin d'espace libre pour le swap et les mises à jour.")
            r.actionLabel = "Gérer le stockage"
            r.action = { Monitor.openSettings("com.apple.settings.Storage") }
            recs.append(r)
        }

        let uptimeDays = Int(ProcessInfo.processInfo.systemUptime / 86400)
        if uptimeDays >= 7 {
            recs.append(.init(id: "uptime", level: .info, icon: "arrow.clockwise",
                              title: "Pas redémarré depuis \(uptimeDays) jours",
                              detail: "Un redémarrage vide la mémoire et le swap et relance les services qui fuient."))
        }

        recommendations = recs.sorted { $0.level.rawValue > $1.level.rawValue }
    }

    // MARK: Actions

    func quit(pid: Int32, name: String) {
        let alert = NSAlert()
        alert.messageText = "Quitter « \(name) » ?"
        alert.informativeText = "Les modifications non enregistrées dans cette app peuvent être perdues."
        alert.addButton(withTitle: "Quitter")
        alert.addButton(withTitle: "Annuler")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if let app = NSRunningApplication(processIdentifier: pid) {
            app.terminate()
        } else if kill(pid, SIGTERM) != 0 {
            busyMessage = "Impossible de quitter \(name) (processus système ?)"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.refresh() }
    }

    func setLowPowerMode(_ on: Bool) {
        runPrivileged("pmset -a lowpowermode \(on ? 1 : 0)",
                      prompt: "PowerPilot veut \(on ? "activer" : "désactiver") le mode économie d'énergie.",
                      busy: on ? "Activation du mode économie…" : "Désactivation du mode économie…")
    }

    func purgeMemory() {
        runPrivileged("/usr/sbin/purge",
                      prompt: "PowerPilot veut vider les caches mémoire inactifs.",
                      busy: "Libération de la mémoire…")
    }

    private func runPrivileged(_ command: String, prompt: String, busy: String) {
        busyMessage = busy
        DispatchQueue.global(qos: .userInitiated).async {
            let error = runAsAdmin(command, prompt: prompt)
            DispatchQueue.main.async {
                if let error, !error.localizedCaseInsensitiveContains("cancel"), !error.contains("annulé") {
                    self.busyMessage = "Erreur : \(error)"
                } else {
                    self.busyMessage = nil
                }
                self.refresh()
            }
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            busyMessage = nil
        } catch {
            busyMessage = "Ouverture au démarrage impossible : installe l'app dans /Applications (\(error.localizedDescription))"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    static func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:\(pane)") { NSWorkspace.shared.open(url) }
    }
}

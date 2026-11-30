import Charts
import SwiftUI

enum Tab: String, CaseIterable, Identifiable {
    case battery = "Batterie", performance = "Performance", optimize = "Optimiser", settings = "Réglages"
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .battery: return "battery.75"
        case .performance: return "speedometer"
        case .optimize: return "wand.and.stars"
        case .settings: return "gearshape"
        }
    }
}

struct RootView: View {
    @ObservedObject var monitor: Monitor
    private var tab: Tab { monitor.tab }

    var body: some View {
        VStack(spacing: 0) {
            TabBar(monitor: monitor)
                .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 8)
            Divider().padding(.bottom, 10)

            if let msg = monitor.busyMessage {
                HStack {
                    if !msg.hasPrefix("Erreur") && !msg.hasPrefix("Impossible") { ProgressView().controlSize(.small) }
                    Text(msg).font(.caption).lineLimit(2)
                    Spacer()
                    Button { monitor.busyMessage = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                }
                .padding(.horizontal, 12).padding(.bottom, 8)
            }

            ScrollView {
                Group {
                    switch tab {
                    case .battery: BatteryTab(monitor: monitor)
                    case .performance: PerformanceTab(monitor: monitor)
                    case .optimize: OptimizeTab(monitor: monitor)
                    case .settings: SettingsTab(monitor: monitor)
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }

            Divider()
            HStack {
                Text("PowerPilot").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Moniteur d'activité") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                }
                Button("Quitter") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless).font(.caption)
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .frame(width: 400, height: 580)
    }
}

// MARK: - Battery

struct BatteryTab: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        let b = monitor.battery
        VStack(alignment: .leading, spacing: 12) {
            if !b.present {
                Text("Aucune batterie détectée.").foregroundStyle(.secondary)
            } else {
                HStack(alignment: .center, spacing: 16) {
                    Gauge(value: Double(b.percent), in: 0...100) {
                        EmptyView()
                    } currentValueLabel: {
                        Text("\(b.percent)%").font(.title3.bold())
                    }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(batteryColor(b))
                    .scaleEffect(1.4)
                    .frame(width: 80, height: 80)

                    VStack(alignment: .leading, spacing: 4) {
                        Label(b.stateLabel, systemImage: b.isCharging ? "bolt.fill" : b.pluggedIn ? "powerplug" : "battery.75")
                            .font(.headline)
                        if let m = b.minutesRemaining {
                            Text(b.isCharging ? "Pleine dans \(formatMinutes(m))" : "\(formatMinutes(m)) restantes")
                                .foregroundStyle(.secondary)
                        }
                        if let w = b.systemLoadWatts {
                            Text("Le Mac consomme \(String(format: "%.1f", w)) W").foregroundStyle(.secondary)
                        }
                    }
                }

                Card("Santé") {
                    Row("État de la batterie", b.healthPercent.map { "\($0) %" } ?? "–",
                        color: (b.healthPercent ?? 100) < 80 ? .orange : .green)
                    Row("Cycles de charge", "\(b.cycleCount)")
                    Row("Capacité actuelle / d'origine", "\(b.maxCapacity) / \(b.designCapacity) mAh")
                    if let t = b.temperature { Row("Température", String(format: "%.1f °C", t)) }
                }

                Card("Alimentation") {
                    Row(b.batteryWatts >= 0 ? "Entrée dans la batterie" : "Sortie de la batterie",
                        String(format: "%.1f W", abs(b.batteryWatts)))
                    Row("Tension", String(format: "%.2f V", b.voltage))
                    if let name = b.adapterName {
                        Row("Chargeur", name + (b.adapterWatts.map { " (\($0) W)" } ?? ""))
                    }
                    Row("Mode économie d'énergie", monitor.stats.lowPowerMode ? "Activé" : "Désactivé")
                }

                if monitor.history.count >= 2 {
                    Card("Historique (session)") {
                        Chart(monitor.history) { s in
                            LineMark(x: .value("Heure", s.date), y: .value("Batterie", s.percent))
                                .foregroundStyle(.green)
                                .interpolationMethod(.monotone)
                        }
                        .chartYScale(domain: 0...100)
                        .chartYAxis { AxisMarks(values: [0, 50, 100]) { v in
                            AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") } } }
                        .frame(height: 90)
                    }
                }

                HStack {
                    Button(monitor.stats.lowPowerMode ? "Désactiver le mode économie" : "Activer le mode économie") {
                        monitor.setLowPowerMode(!monitor.stats.lowPowerMode)
                    }
                    Spacer()
                    Button("Réglages Batterie…") { Monitor.openSettings("com.apple.Battery-Settings.extension") }
                }
            }
        }
    }

    private func batteryColor(_ b: BatteryInfo) -> Color {
        if b.isCharging || b.pluggedIn { return .green }
        return b.percent <= 20 ? .red : b.percent <= 40 ? .orange : .green
    }
}

// MARK: - Performance

struct PerformanceTab: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        let s = monitor.stats
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Meter(title: "CPU", value: s.cpuPercent / 100, label: "\(Int(s.cpuPercent)) %")
                Meter(title: "Mémoire", value: Double(s.memUsed) / Double(max(s.memTotal, 1)),
                      label: formatBytes(Int64(s.memUsed)),
                      tint: s.memPressure >= 4 ? .red : s.memPressure >= 2 ? .orange : .accentColor)
                Meter(title: "Disque", value: s.diskTotal > 0 ? 1 - Double(s.diskFree) / Double(s.diskTotal) : 0,
                      label: "\(formatBytes(s.diskFree)) libres")
            }

            Card("Système") {
                Row("Pression mémoire", s.memPressureLabel,
                    color: s.memPressure >= 4 ? .red : s.memPressure >= 2 ? .orange : .green)
                Row("Swap utilisé", formatBytes(Int64(s.swapUsed)))
                Row("Température", s.thermalLabel, color: s.thermal.rawValue >= 2 ? .red : .green)
                Row("Allumé depuis", formatMinutes(Int(ProcessInfo.processInfo.systemUptime / 60)))
            }

            if monitor.history.count >= 2 {
                Card("Consommation (W) et CPU (%)") {
                    Chart(monitor.history) { s in
                        LineMark(x: .value("Heure", s.date), y: .value("W", s.watts), series: .value("", "W"))
                            .foregroundStyle(.orange)
                        LineMark(x: .value("Heure", s.date), y: .value("CPU", s.cpu), series: .value("", "CPU"))
                            .foregroundStyle(.blue.opacity(0.6))
                    }
                    .frame(height: 90)
                }
            }

            ProcessCard(title: "Processus les plus gourmands (CPU)", procs: monitor.topCPU, monitor: monitor) {
                String(format: "%.0f %%", $0.cpu)
            }
            ProcessCard(title: "Plus gros consommateurs de mémoire", procs: monitor.topMemory, monitor: monitor) {
                formatBytes($0.memBytes)
            }

            Button("Libérer la mémoire inactive (purge)") { monitor.purgeMemory() }
                .help("Vide les caches de fichiers inactifs. Utile quand une app vient d'être fermée, effet limité sinon.")
        }
    }
}

struct ProcessCard: View {
    let title: String
    let procs: [ProcessEntry]
    @ObservedObject var monitor: Monitor
    let value: (ProcessEntry) -> String

    var body: some View {
        Card(title) {
            ForEach(procs) { p in
                HStack(spacing: 6) {
                    if let icon = NSRunningApplication(processIdentifier: p.pid)?.icon {
                        Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "gearshape").frame(width: 16, height: 16).foregroundStyle(.secondary)
                    }
                    Text(p.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(value(p)).monospacedDigit().foregroundStyle(.secondary)
                    Button { monitor.quit(pid: p.pid, name: p.name) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless)
                        .disabled(!p.isMine)
                        .help(p.isMine ? "Quitter \(p.name)" : "Processus système")
                }
                .font(.callout)
            }
        }
    }
}

// MARK: - Optimize

struct OptimizeTab: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if monitor.recommendations.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").font(.largeTitle).foregroundStyle(.green)
                    Text("Tout va bien").font(.headline)
                    Text("Aucune optimisation à proposer pour l'instant.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 30)
            }
            ForEach(monitor.recommendations) { r in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: r.icon).font(.title3).frame(width: 24)
                        .foregroundStyle(r.level == .critical ? .red : r.level == .warning ? .orange : .blue)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(r.title).font(.callout.bold())
                        Text(r.detail).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let label = r.actionLabel, let action = r.action {
                            Button(label, action: action).controlSize(.small).padding(.top, 2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            }

            if !monitor.blockers.isEmpty {
                Card("Ce qui empêche la mise en veille") {
                    ForEach(monitor.blockers) { blk in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(blk.process).font(.callout.bold())
                                Spacer()
                                Text(blk.preventsDisplaySleep ? "écran" : "système")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(blk.reason).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Settings

struct SettingsTab: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Card("Alertes batterie") {
                Toggle("Notifications activées", isOn: $monitor.alertsEnabled)
                Stepper("Prévenir à \(monitor.chargeLimit) % pour débrancher",
                        value: $monitor.chargeLimit, in: 50...100, step: 5)
                    .disabled(!monitor.alertsEnabled)
                Stepper("Prévenir à \(monitor.lowThreshold) % pour brancher",
                        value: $monitor.lowThreshold, in: 5...50, step: 5)
                    .disabled(!monitor.alertsEnabled)
                Toggle("Signaler les apps qui vident la batterie", isOn: $monitor.hogAlerts)
                    .disabled(!monitor.alertsEnabled)
                Text("Garder la charge entre 20 et 80 % ralentit l'usure chimique de la batterie.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Card("Affichage") {
                Toggle("Afficher la consommation (W) dans la barre de menus", isOn: $monitor.showWattsInMenuBar)
                Toggle("Ouvrir au démarrage", isOn: Binding(
                    get: { monitor.launchAtLogin }, set: { monitor.setLaunchAtLogin($0) }))
            }

            Card("Raccourcis macOS") {
                Button("Réglages Batterie…") { Monitor.openSettings("com.apple.Battery-Settings.extension") }
                Button("Stockage…") { Monitor.openSettings("com.apple.settings.Storage") }
                Button("Éléments de connexion…") { Monitor.openSettings("com.apple.LoginItems-Settings.extension") }
            }
            .buttonStyle(.link)
        }
    }
}

// MARK: - Building blocks

/// Icon + label tabs: fits four tabs in the popover width without truncation, unlike a segmented picker.
struct TabBar: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases) { t in
                let selected = monitor.tab == t
                Button { monitor.tab = t } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.icon).font(.system(size: 15, weight: .medium))
                            .frame(height: 18)
                            .overlay(alignment: .topTrailing) {
                                if t == .optimize, !monitor.recommendations.isEmpty {
                                    Text("\(monitor.recommendations.count)")
                                        .font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                                        .padding(.horizontal, 4).padding(.vertical, 1)
                                        .background(Capsule().fill(.red))
                                        .offset(x: 10, y: -4)
                                }
                            }
                        Text(t.rawValue).font(.caption).lineLimit(1).fixedSize()
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 6)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .background(RoundedRectangle(cornerRadius: 7)
                        .fill(selected ? Color.accentColor.opacity(0.15) : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct Card<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }
}

struct Row: View {
    let label: String
    let value: String
    var color: Color?
    init(_ label: String, _ value: String, color: Color? = nil) {
        self.label = label; self.value = value; self.color = color
    }

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            if let color { Circle().fill(color).frame(width: 7, height: 7) }
            Text(value).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}

struct Meter: View {
    let title: String
    let value: Double
    let label: String
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
            ProgressView(value: min(max(value, 0), 1)).tint(tint)
            Text(label).font(.caption).monospacedDigit().lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }
}

import SwiftUI
import AppKit

// MARK: - Model

struct AppTarget: Identifiable {
    let id: String           // bundle ID
    let name: String
    let icon: NSImage?
    let bundleID: String
    let appURL: URL?
    let category: Category
    let method: SpoofMethod
    var isRunning: Bool
    var isSpoofed: Bool = false

    enum Category: String { case browser, native, simulator }
}

struct LogEntry: Identifiable {
    let id = UUID()
    let time: String
    let message: String
    let isError: Bool
}

// MARK: - View

struct AppsView: View {
    @EnvironmentObject var loc: LocationStore
    @State private var apps: [AppTarget] = []
    @State private var sims: [SimDevice] = []
    @State private var log: [LogEntry] = []
    @State private var hookReady = false
    @State private var compiling = false
    @State private var filterText = ""

    var body: some View {
        HSplitView {
            leftPanel.frame(minWidth: 380)
            rightPanel.frame(minWidth: 240)
        }
        .onAppear { hookReady = DylibManager.isCompiled; refresh() }
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // MARK: - Left Panel
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

    private var leftPanel: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            filterBar
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    let browsers = filtered.filter { $0.category == .browser }
                    let natives  = filtered.filter { $0.category == .native }
                    if !browsers.isEmpty { section("Browsers", icon: "globe", items: browsers) }
                    if !natives.isEmpty  { section("Native Apps", icon: "app.fill", items: natives) }
                    if !sims.isEmpty     { simSection }
                    if browsers.isEmpty && natives.isEmpty && sims.isEmpty { empty }
                }
                .padding(14)
            }
            Divider()
            bottomBar
        }
    }

    // Toolbar
    private var toolbar: some View {
        HStack(spacing: 8) {
            Button {
                compiling = true
                DispatchQueue.global(qos: .userInitiated).async {
                    let (ok, msg) = DylibManager.compile()
                    DispatchQueue.main.async {
                        hookReady = ok; compiling = false
                        addLog(msg, error: !ok)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: hookReady ? "checkmark.circle.fill" : "hammer.fill")
                        .foregroundStyle(hookReady ? .green : .orange)
                    Text(compiling ? "Compiling…" : (hookReady ? "Hook Ready" : "Build Hook"))
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .buttonStyle(.bordered).controlSize(.small).disabled(compiling)

            Spacer()

            Button { refresh() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)

            HStack(spacing: 4) {
                Circle().fill(loc.active ? .green : .gray.opacity(0.3)).frame(width: 7, height: 7)
                Text(loc.active ? "ACTIVE" : "OFF")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(loc.active ? .green : .secondary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    // Filter
    private var filterBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.tertiary).font(.system(size: 11))
            TextField("Filter apps…", text: $filterText).textFieldStyle(.plain).font(.system(size: 12))
        }
        .padding(6)
        .background(.quaternary.opacity(0.3))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    // Section
    private func section(_ title: String, icon: String, items: [AppTarget]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10)).foregroundStyle(.secondary)
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                Spacer()
                Button("Spoof All") { spoofAll(items) }
                    .font(.system(size: 10, weight: .medium))
                    .buttonStyle(.borderless)
                    .foregroundStyle(.blue)
                    .disabled(!loc.active)
            }.padding(.horizontal, 2)

            VStack(spacing: 1) {
                ForEach(items) { app in appRow(app) }
            }
            .background(.quaternary.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    // App row
    private func appRow(_ app: AppTarget) -> some View {
        HStack(spacing: 8) {
            // Icon
            Group {
                if let icon = app.icon {
                    Image(nsImage: icon).resizable()
                } else {
                    RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                        .overlay(Image(systemName: "app.fill").font(.system(size: 14)).foregroundStyle(.secondary))
                }
            }.frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 6))

            // Name + bundle ID
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).font(.system(size: 12, weight: .medium))
                Text(app.bundleID).font(.system(size: 9, design: .monospaced)).foregroundStyle(.tertiary)
            }

            Spacer()

            // Method badge
            Text(app.method.rawValue)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(methodColor(app.method).opacity(0.12))
                .foregroundStyle(methodColor(app.method))
                .clipShape(Capsule())

            // Action
            if app.isSpoofed {
                Text("ACTIVE").font(.system(size: 9, weight: .bold)).foregroundStyle(.green)
            } else if app.method == .hardened || app.method == .unavailable {
                Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(.tertiary)
                    .help("Hardened runtime — DYLD injection blocked by SIP")
            } else if app.method == .manual {
                Image(systemName: "wrench.fill").font(.system(size: 10)).foregroundStyle(.orange)
                    .help("Requires manual configuration")
            } else {
                Button("Spoof") { spoofApp(app) }
                    .buttonStyle(.borderedProminent).tint(.blue).controlSize(.mini)
                    .disabled(!loc.active)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    // Simulator section
    private var simSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "iphone").font(.system(size: 10)).foregroundStyle(.secondary)
                Text("iOS Simulators").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            }.padding(.horizontal, 2)

            VStack(spacing: 1) {
                ForEach(sims) { sim in
                    HStack(spacing: 8) {
                        Image(systemName: "iphone").frame(width: 28, height: 28).foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(sim.name).font(.system(size: 12, weight: .medium))
                            Text(sim.runtime).font(.system(size: 9, design: .monospaced)).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Text("simctl").font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.cyan.opacity(0.12)).foregroundStyle(.cyan).clipShape(Capsule())
                        if sim.state == "Booted" {
                            Button("Spoof") {
                                SimHelper.setLocation(lat: loc.spoofLat, lon: loc.spoofLon)
                                addLog("simctl → \(sim.name): [\(f(loc.spoofLat)), \(f(loc.spoofLon))]", error: false)
                            }
                            .buttonStyle(.borderedProminent).tint(.blue).controlSize(.mini).disabled(!loc.active)
                        } else {
                            Text(sim.state).font(.system(size: 9)).foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                }
            }
            .background(.quaternary.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    // Empty state
    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "app.dashed").font(.system(size: 28)).foregroundStyle(.tertiary)
            Text("No running apps detected").font(.system(size: 12)).foregroundStyle(.secondary)
            Text("Open some apps and tap Refresh").font(.system(size: 11)).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity).padding(30)
    }

    // Bottom bar
    private var bottomBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "mappin.and.ellipse").font(.system(size: 10)).foregroundStyle(.secondary)
            Text(Coords.format(loc.spoofLat, loc.spoofLon))
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(.primary)
            if !loc.address.isEmpty {
                Text("— \(loc.address)").font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 8).background(.bar)
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // MARK: - Right Panel (Log)
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

    private var rightPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Activity Log").font(.headline)
                Spacer()
                Button("Clear") { log.removeAll() }.buttonStyle(.borderless).font(.system(size: 11))
            }
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 6)
            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(log) { entry in
                            HStack(alignment: .top, spacing: 4) {
                                Text(entry.time)
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                Circle()
                                    .fill(entry.isError ? Color.red : Color.green)
                                    .frame(width: 5, height: 5)
                                    .padding(.top, 3)
                                Text(entry.message)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(entry.isError ? .red : .secondary)
                                    .textSelection(.enabled)
                            }
                            .id(entry.id)
                        }
                    }
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: log.count) { _, _ in
                    if let last = log.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }

            Divider()
            // Legend
            VStack(alignment: .leading, spacing: 4) {
                Text("Methods:").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                legendRow(color: .blue,   text: "CDP — Chrome DevTools Protocol (Chromium browsers)")
                legendRow(color: .purple, text: "JS — Safari AppleScript injection")
                legendRow(color: .orange, text: "DYLD — Runtime hook via DYLD_INSERT_LIBRARIES")
                legendRow(color: .cyan,   text: "simctl — iOS Simulator location override")
                legendRow(color: .gray,   text: "Hardened — SIP blocks injection")
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.bar)
        }
    }

    private func legendRow(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(text).font(.system(size: 9)).foregroundStyle(.secondary)
        }
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // MARK: - Logic
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

    private var filtered: [AppTarget] {
        if filterText.isEmpty { return apps }
        let q = filterText.lowercased()
        return apps.filter { $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q) }
    }

    private func refresh() {
        // Running GUI apps
        apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { ra -> AppTarget? in
                guard let bid = ra.bundleIdentifier, let name = ra.localizedName else { return nil }
                // Skip self
                if bid == Bundle.main.bundleIdentifier { return nil }
                let appURL = ra.bundleURL
                let isBrowser = BrowserSpoofer.isBrowser(bid)
                let method = AppLauncher.spoofMethod(bundleID: bid, appURL: appURL)
                return AppTarget(
                    id: bid, name: name, icon: ra.icon, bundleID: bid,
                    appURL: appURL,
                    category: isBrowser ? .browser : .native,
                    method: method, isRunning: true,
                    isSpoofed: loc.spoofedApps.contains(bid)
                )
            }
            .sorted {
                if $0.category.rawValue != $1.category.rawValue { return $0.category.rawValue < $1.category.rawValue }
                return $0.name.lowercased() < $1.name.lowercased()
            }

        // Simulators
        sims = SimHelper.bootedSimulators()
    }

    private func spoofApp(_ app: AppTarget) {
        DispatchQueue.global(qos: .userInitiated).async {
            let (ok, msg): (Bool, String)
            switch app.method {
            case .cdp:
                (ok, msg) = AppLauncher.spoofBrowser(bundleID: app.bundleID, lat: loc.spoofLat, lon: loc.spoofLon)
            case .safariJS:
                (ok, msg) = BrowserSpoofer.spoofSafari(lat: loc.spoofLat, lon: loc.spoofLon)
            case .dyld:
                (ok, msg) = AppLauncher.launchWithHook(bundleID: app.bundleID)
            default:
                (ok, msg) = (false, "Method \(app.method.rawValue) not applicable")
            }
            DispatchQueue.main.async {
                addLog("\(app.name): \(msg)", error: !ok)
                if ok {
                    loc.spoofedApps.insert(app.bundleID)
                    addLog("  → \(Coords.format(loc.spoofLat, loc.spoofLon))", error: false)
                }
                refresh()
            }
        }
    }

    private func spoofAll(_ items: [AppTarget]) {
        for app in items where app.method != .hardened && app.method != .unavailable && app.method != .manual {
            spoofApp(app)
        }
    }

    private func addLog(_ msg: String, error: Bool) {
        let ts = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        log.append(LogEntry(time: ts, message: msg, isError: error))
    }

    private func methodColor(_ m: SpoofMethod) -> Color {
        switch m {
        case .cdp:         return .blue
        case .safariJS:    return .purple
        case .dyld:        return .orange
        case .simctl:      return .cyan
        case .manual:      return .yellow
        case .hardened:    return .gray
        case .unavailable: return .gray
        }
    }

    private func f(_ v: Double) -> String { String(format: "%.6f", v) }
}

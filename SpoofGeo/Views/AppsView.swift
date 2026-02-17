import SwiftUI
import AppKit

struct AppsView: View {
    @EnvironmentObject var loc: LocationStore
    @State private var apps: [RunningApp] = []
    @State private var selectedApps: Set<String> = []
    @State private var filterText = ""
    @State private var log: [String] = []

    var body: some View {
        HSplitView {
            appList
                .frame(minWidth: 300)
            logPanel
                .frame(minWidth: 250)
        }
        .onAppear { refreshApps() }
    }

    // MARK: - App List
    private var appList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Running Applications")
                    .font(.headline)
                Spacer()
                Button { refreshApps() } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 6)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.tertiary)
                    .font(.system(size: 11))
                TextField("Filter apps...", text: $filterText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
            }
            .padding(6)
            .background(.quaternary.opacity(0.3))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, 12)
            .padding(.bottom, 6)

            Divider()

            List(filteredApps, id: \.bundleId, selection: $selectedApps) { app in
                HStack(spacing: 8) {
                    if let icon = app.icon {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 24, height: 24)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    } else {
                        Image(systemName: "app.fill")
                            .frame(width: 24, height: 24)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.name)
                            .font(.system(size: 12, weight: .medium))
                        Text(app.bundleId)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }

                    Spacer()

                    if app.spoofed {
                        Text("SPOOFED")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.green.opacity(0.1))
                            .clipShape(Capsule())
                    }
                }
                .padding(.vertical, 2)
                .tag(app.bundleId)
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))

            Divider()

            bottomActions
        }
    }

    private var bottomActions: some View {
        HStack(spacing: 8) {
            Text("\(selectedApps.count) selected")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Spacer()

            Button("Spoof Selected") {
                spoofSelected()
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .controlSize(.small)
            .disabled(selectedApps.isEmpty || !loc.active)

            Button("Spoof All") {
                selectedApps = Set(filteredApps.map(\.bundleId))
                spoofSelected()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!loc.active)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Log Panel
    private var logPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Activity Log")
                    .font(.headline)
                Spacer()
                Button("Clear") { log.removeAll() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 6)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Spoof target:")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                Text("[\(String(format: "%.6f", loc.spoofLat)), \(String(format: "%.6f", loc.spoofLon))]")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.primary)
                if !loc.address.isEmpty {
                    Text(loc.address)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
        }
    }

    // MARK: - Logic

    private var filteredApps: [RunningApp] {
        if filterText.isEmpty { return apps }
        let q = filterText.lowercased()
        return apps.filter { $0.name.lowercased().contains(q) || $0.bundleId.lowercased().contains(q) }
    }

    private func refreshApps() {
        apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> RunningApp? in
                guard let bid = app.bundleIdentifier, let name = app.localizedName else { return nil }
                return RunningApp(
                    name: name,
                    bundleId: bid,
                    icon: app.icon,
                    pid: app.processIdentifier,
                    spoofed: loc.spoofedApps.contains(bid)
                )
            }
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    private func spoofSelected() {
        let ts = Date().formatted(date: .omitted, time: .standard)
        for bid in selectedApps {
            if let app = apps.first(where: { $0.bundleId == bid }) {
                loc.spoofedApps.insert(bid)
                log.append("[\(ts)] Spoofing \(app.name) (\(bid))")
                log.append("  → [\(String(format: "%.6f", loc.spoofLat)), \(String(format: "%.6f", loc.spoofLon))]")

                // For simulator instances
                SimHelper.setLocation(lat: loc.spoofLat, lon: loc.spoofLon)
                log.append("  → simctl: sent to booted simulators")
            }
        }
        refreshApps()
    }
}

struct RunningApp {
    let name: String
    let bundleId: String
    let icon: NSImage?
    let pid: pid_t
    var spoofed: Bool
}

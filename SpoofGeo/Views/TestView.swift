import SwiftUI
import CoreLocation
import MapKit

struct TestView: View {
    @EnvironmentObject var loc: LocationStore
    @State private var realLat: Double?
    @State private var realLon: Double?
    @State private var realAddr = ""
    @State private var authStatus = ""
    @State private var testResult = ""
    @State private var testing = false

    private let clManager = CLLocationManager()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                permissionsCard
                realLocationCard
                spoofedLocationCard
                simulatorCard
                actionButtons
                if !testResult.isEmpty { resultCard }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { refresh() }
    }

    // MARK: - Header
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Location Test")
                .font(.title2.weight(.semibold))
            Text("Verify permissions, real location, and spoofing status.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Permissions
    private var permissionsCard: some View {
        GroupBox("Permissions") {
            VStack(alignment: .leading, spacing: 8) {
                row("Location Services", CLLocationManager.locationServicesEnabled() ? "Enabled" : "Disabled",
                    CLLocationManager.locationServicesEnabled() ? .green : .red)
                row("Authorization", authStatus, authStatus.contains("Authorized") ? .green : .orange)
                row("App Sandbox", "Disabled (required for simctl)", .green)

                Button("Request Location Permission") {
                    loc.requestPermission()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { refresh() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 4)
            }
            .padding(4)
        }
    }

    // MARK: - Real Location
    private var realLocationCard: some View {
        GroupBox("Real Location (from macOS)") {
            VStack(alignment: .leading, spacing: 8) {
                if let la = realLat, let lo = realLon {
                    row("Latitude", String(format: "%.6f", la), .primary)
                    row("Longitude", String(format: "%.6f", lo), .primary)
                    row("Coordinates", "[\(String(format: "%.6f", la)), \(String(format: "%.6f", lo))]", .blue)
                    if !realAddr.isEmpty {
                        row("Address", realAddr, .secondary)
                    }
                } else {
                    Text("Location not available. Grant permission and retry.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(4)
        }
    }

    // MARK: - Spoofed
    private var spoofedLocationCard: some View {
        GroupBox("Spoofed Location") {
            VStack(alignment: .leading, spacing: 8) {
                row("Status", loc.active ? "ACTIVE" : "Inactive",
                    loc.active ? .green : .secondary)
                row("Latitude", String(format: "%.6f", loc.spoofLat), .primary)
                row("Longitude", String(format: "%.6f", loc.spoofLon), .primary)
                row("Coordinates", "[\(String(format: "%.6f", loc.spoofLat)), \(String(format: "%.6f", loc.spoofLon))]", .blue)
                if !loc.address.isEmpty {
                    row("Address", loc.address, .secondary)
                }

                if let la = realLat, let lo = realLon {
                    let dist = distance(la1: la, lo1: lo, la2: loc.spoofLat, lo2: loc.spoofLon)
                    row("Distance from real", formatDist(dist), .orange)
                }
            }
            .padding(4)
        }
    }

    // MARK: - Simulator
    private var simulatorCard: some View {
        GroupBox("iOS Simulator") {
            VStack(alignment: .leading, spacing: 8) {
                let sims = SimHelper.bootedSimulators()
                if sims.isEmpty {
                    Text("No booted simulators found.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sims, id: \.id) { s in
                        row(s.name, s.state, s.state == "Booted" ? .green : .secondary)
                    }
                }
            }
            .padding(4)
        }
    }

    // MARK: - Actions
    private var actionButtons: some View {
        HStack(spacing: 10) {
            Button {
                refresh()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                runTest()
            } label: {
                Label(testing ? "Testing..." : "Run Full Test", systemImage: "checkmark.shield")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(testing)

            Button {
                if let la = realLat, let lo = realLon {
                    loc.spoofLat = la
                    loc.spoofLon = lo
                }
            } label: {
                Label("Use Real Location", systemImage: "location")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(realLat == nil)
        }
    }

    // MARK: - Result
    private var resultCard: some View {
        GroupBox("Test Results") {
            Text(testResult)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .padding(4)
        }
    }

    // MARK: - Helpers

    private func row(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 140, alignment: .leading)
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(color)
                .textSelection(.enabled)
        }
    }

    private func refresh() {
        let status = clManager.authorizationStatus
        switch status {
        case .notDetermined:       authStatus = "Not Determined"
        case .restricted:          authStatus = "Restricted"
        case .denied:              authStatus = "Denied"
        case .authorizedAlways:    authStatus = "Authorized Always"
        @unknown default:          authStatus = "Unknown"
        }

        if let l = clManager.location {
            realLat = l.coordinate.latitude
            realLon = l.coordinate.longitude
            let geocoder = CLGeocoder()
            geocoder.reverseGeocodeLocation(l) { marks, _ in
                if let p = marks?.first {
                    realAddr = [p.name, p.locality, p.country].compactMap { $0 }.joined(separator: ", ")
                }
            }
        }
    }

    private func runTest() {
        testing = true
        var lines: [String] = []
        lines.append("=== SpoofGeo Test Report ===")
        lines.append("Date: \(Date().formatted())")
        lines.append("")
        lines.append("[Permissions]")
        lines.append("  Location Services: \(CLLocationManager.locationServicesEnabled() ? "ON" : "OFF")")
        lines.append("  Authorization: \(authStatus)")
        lines.append("")
        lines.append("[Real Location]")
        if let la = realLat, let lo = realLon {
            lines.append("  [\(String(format: "%.6f", la)), \(String(format: "%.6f", lo))]")
            lines.append("  \(realAddr)")
        } else {
            lines.append("  Not available")
        }
        lines.append("")
        lines.append("[Spoofed Location]")
        lines.append("  Active: \(loc.active)")
        lines.append("  [\(String(format: "%.6f", loc.spoofLat)), \(String(format: "%.6f", loc.spoofLon))]")
        lines.append("  \(loc.address)")
        lines.append("  Config file: \(SpoofConfig.isActive ? "WRITTEN" : "not present")")
        lines.append("")

        lines.append("[DYLD Hook]")
        lines.append("  Compiled: \(DylibManager.isCompiled ? "YES — \(DylibManager.dylibURL.path)" : "NO")")
        lines.append("")

        lines.append("[Chrome DevTools Protocol]")
        lines.append("  CDP active: \(BrowserSpoofer.isCDPActive ? "YES (port \(BrowserSpoofer.debugPort))" : "NO")")
        lines.append("")

        let sims = SimHelper.bootedSimulators()
        lines.append("[Simulators]")
        if sims.isEmpty {
            lines.append("  None booted")
        } else {
            for s in sims {
                lines.append("  \(s.name) — \(s.state)")
            }
        }

        lines.append("")
        lines.append("[simctl test]")
        let (ok, msg) = SimHelper.testSimctl(lat: loc.spoofLat, lon: loc.spoofLon)
        lines.append("  \(ok ? "SUCCESS" : "FAILED"): \(msg)")

        lines.append("")
        lines.append("[Spoofed Apps]")
        if loc.spoofedApps.isEmpty {
            lines.append("  None")
        } else {
            for bid in loc.spoofedApps.sorted() { lines.append("  • \(bid)") }
        }

        lines.append("")
        lines.append("=== End ===")
        testResult = lines.joined(separator: "\n")
        testing = false
    }

    private func distance(la1: Double, lo1: Double, la2: Double, lo2: Double) -> Double {
        let loc1 = CLLocation(latitude: la1, longitude: lo1)
        let loc2 = CLLocation(latitude: la2, longitude: lo2)
        return loc1.distance(from: loc2)
    }

    private func formatDist(_ m: Double) -> String {
        if m > 1000 { return String(format: "%.1f km", m / 1000) }
        return String(format: "%.0f m", m)
    }
}

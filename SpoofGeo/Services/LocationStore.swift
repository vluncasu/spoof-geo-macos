import Foundation
import CoreLocation
import AppKit
import UniformTypeIdentifiers

class LocationStore: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var spoofLat: Double = 46.7712    // Cluj default
    @Published var spoofLon: Double = 23.6236
    @Published var active = false
    @Published var address = ""
    @Published var spoofedApps: Set<String> = []
    @Published var permissionStatus: CLAuthorizationStatus = .notDetermined
    @Published var statusLog: [String] = []      // visible status messages

    private let clManager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var pushTimer: Timer?

    override init() {
        super.init()
        clManager.delegate = self
    }

    // MARK: - Permissions
    func requestPermission() {
        clManager.requestAlwaysAuthorization()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async {
            self.permissionStatus = manager.authorizationStatus
        }
    }

    // MARK: - Geocoding
    func reverseGeocode(_ coord: CLLocationCoordinate2D) {
        geocoder.cancelGeocode()
        let loc = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        geocoder.reverseGeocodeLocation(loc) { [weak self] marks, _ in
            DispatchQueue.main.async {
                guard let p = marks?.first else { self?.address = ""; return }
                let parts = [p.name, p.locality, p.country].compactMap { $0 }
                self?.address = parts.joined(separator: ", ")
            }
        }
    }

    // MARK: - Spoof (config + simulators + existing sessions only)

    /// Start spoofing — writes config, pushes to simulators, re-pushes to existing CDP sessions.
    /// Does NOT kill or relaunch any browsers. Use the Apps tab to explicitly launch/spoof browsers.
    func applySpoof() {
        log("Starting spoof → [\(f(spoofLat)), \(f(spoofLon))]")

        // 1. Config file (for DYLD hook)
        SpoofConfig.write(lat: spoofLat, lon: spoofLon)
        log("Config written → /tmp/spoofgeo_config.json")

        // 2. iOS Simulators
        SimHelper.setLocation(lat: spoofLat, lon: spoofLon)

        // 3. Push to existing CDP sessions (no relaunch!) — reload pages so they re-request geolocation
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            if BrowserSpoofer.isCDPActive {
                let (ok, msg) = BrowserSpoofer.setGeolocation(lat: spoofLat, lon: spoofLon, reload: true)
                DispatchQueue.main.async { [self] in
                    log("CDP push: \(msg)")
                    if ok {
                        // Find which chromium is running
                        let running = NSWorkspace.shared.runningApplications
                            .compactMap { $0.bundleIdentifier }
                            .filter { BrowserSpoofer.isChromium($0) }
                        for bid in running { spoofedApps.insert(bid) }
                    }
                }
            } else {
                DispatchQueue.main.async { [self] in
                    log("No CDP session — use Apps tab → Launch with Debug for Chrome")
                }
            }

            // 4. Push to Safari if running (JS inject, no kill)
            let safariRunning = !NSRunningApplication
                .runningApplications(withBundleIdentifier: BrowserSpoofer.safariID).isEmpty
            if safariRunning {
                let (ok, msg) = BrowserSpoofer.spoofSafari(lat: spoofLat, lon: spoofLon)
                DispatchQueue.main.async { [self] in
                    log("Safari: \(msg)")
                    if ok { spoofedApps.insert(BrowserSpoofer.safariID) }
                }
            }
        }

        // 5. Start periodic re-push (every 3s — catches new tabs, page reloads)
        pushTimer?.invalidate()
        pushTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            guard let self, self.active else { return }
            DispatchQueue.global(qos: .utility).async {
                self.periodicPush()
            }
        }
    }

    /// Periodic silent re-push to existing sessions only (NEVER kills or relaunches anything)
    private func periodicPush() {
        SpoofConfig.write(lat: spoofLat, lon: spoofLon)
        if BrowserSpoofer.isCDPActive {
            BrowserSpoofer.setGeolocation(lat: spoofLat, lon: spoofLon)
        }
    }

    /// Stop spoofing — clears config + simulator + stops timer
    func stopSpoof() {
        active = false
        pushTimer?.invalidate()
        pushTimer = nil
        SpoofConfig.clear()
        SimHelper.clearLocation()
        spoofedApps.removeAll()
        log("Spoof stopped")
    }

    /// Re-apply when coordinates change while active
    func updateIfActive() {
        guard active else { return }
        SpoofConfig.write(lat: spoofLat, lon: spoofLon)
        SimHelper.setLocation(lat: spoofLat, lon: spoofLon)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            if BrowserSpoofer.isCDPActive {
                let (_, msg) = BrowserSpoofer.setGeolocation(lat: spoofLat, lon: spoofLon)
                DispatchQueue.main.async { [self] in log("Updated: \(msg)") }
            }
        }
    }

    // MARK: - Helpers

    private func log(_ msg: String) {
        let ts = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        statusLog.append("[\(ts)] \(msg)")
        // Keep last 50
        if statusLog.count > 50 { statusLog.removeFirst(statusLog.count - 50) }
    }

    private func f(_ v: Double) -> String { String(format: "%.6f", v) }

    // MARK: - GPX Export
    func exportGPX() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.xml]
        panel.nameFieldStringValue = "location.gpx"
        panel.begin { [self] (r: NSApplication.ModalResponse) in
            guard r == .OK, let url = panel.url else { return }
            let gpx = GPXExporter.generate(lat: spoofLat, lon: spoofLon, name: address.isEmpty ? "Spoofed" : address)
            try? gpx.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

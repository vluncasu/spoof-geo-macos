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

    // MARK: - Spoof (multi-method, auto-detect)

    /// Start spoofing — auto-detect all running browsers, relaunch as needed, start timer
    func applySpoof() {
        log("Starting spoof → [\(f(spoofLat)), \(f(spoofLon))]")

        // 1. Config file (for DYLD hook)
        SpoofConfig.write(lat: spoofLat, lon: spoofLon)
        log("Config written → /tmp/spoofgeo_config.json")

        // 2. iOS Simulators
        SimHelper.setLocation(lat: spoofLat, lon: spoofLon)

        // 3. Auto-detect and spoof all running browsers
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            autoSpoofBrowsers(isInitial: true)
        }

        // 4. Start periodic re-push (every 3s — catches new tabs, page reloads)
        pushTimer?.invalidate()
        pushTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            guard let self, self.active else { return }
            DispatchQueue.global(qos: .utility).async {
                self.periodicPush()
            }
        }
    }

    /// Auto-detect running browsers and spoof them
    private func autoSpoofBrowsers(isInitial: Bool) {
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.bundleIdentifier }

        // --- Chromium browsers ---
        let chromiums = running.filter { BrowserSpoofer.isChromium($0) }
        for bid in chromiums {
            // Check if CDP is already active
            if BrowserSpoofer.isCDPActive {
                let (ok, msg) = BrowserSpoofer.setGeolocation(lat: spoofLat, lon: spoofLon)
                DispatchQueue.main.async { [self] in
                    log("Chrome CDP: \(msg)")
                    if ok { spoofedApps.insert(bid) }
                }
            } else if isInitial {
                // Relaunch with debug port
                DispatchQueue.main.async { [self] in log("Relaunching \(bid) with CDP debug port…") }
                let (launchOK, launchMsg) = BrowserSpoofer.launchChromiumWithDebug(bundleID: bid)
                DispatchQueue.main.async { [self] in log("Chrome: \(launchMsg)") }
                if launchOK {
                    // Wait for CDP to come up, then set geolocation
                    Thread.sleep(forTimeInterval: 1.0)
                    let (ok, msg) = BrowserSpoofer.setGeolocation(lat: spoofLat, lon: spoofLon)
                    DispatchQueue.main.async { [self] in
                        log("Chrome CDP: \(msg)")
                        if ok { spoofedApps.insert(bid) }
                    }
                }
            }
        }

        // --- Safari ---
        let hasSafari = running.contains(BrowserSpoofer.safariID)
        if hasSafari {
            let (ok, msg) = BrowserSpoofer.spoofSafari(lat: spoofLat, lon: spoofLon)
            DispatchQueue.main.async { [self] in
                log("Safari: \(msg)")
                if ok { spoofedApps.insert(BrowserSpoofer.safariID) }
            }
        }

        if chromiums.isEmpty && !hasSafari {
            DispatchQueue.main.async { [self] in
                log("No browsers detected — open a browser and it will be auto-spoofed")
            }
        }
    }

    /// Periodic silent re-push (doesn't relaunch, just re-applies to existing sessions)
    private func periodicPush() {
        SpoofConfig.write(lat: spoofLat, lon: spoofLon)
        if BrowserSpoofer.isCDPActive {
            BrowserSpoofer.setGeolocation(lat: spoofLat, lon: spoofLon)
        }
        // Re-check for newly opened browsers
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.bundleIdentifier }

        // Auto-detect new Chrome that wasn't CDP'd yet
        let chromiums = running.filter { BrowserSpoofer.isChromium($0) }
        for bid in chromiums {
            if !spoofedApps.contains(bid) && !BrowserSpoofer.isCDPActive {
                let (launchOK, _) = BrowserSpoofer.launchChromiumWithDebug(bundleID: bid)
                if launchOK {
                    Thread.sleep(forTimeInterval: 1.0)
                    let (ok, msg) = BrowserSpoofer.setGeolocation(lat: spoofLat, lon: spoofLon)
                    DispatchQueue.main.async { [self] in
                        log("Auto-detected Chrome: \(msg)")
                        if ok { spoofedApps.insert(bid) }
                    }
                }
            }
        }

        // Auto-detect newly opened Safari
        if running.contains(BrowserSpoofer.safariID) && !spoofedApps.contains(BrowserSpoofer.safariID) {
            let (ok, msg) = BrowserSpoofer.spoofSafari(lat: spoofLat, lon: spoofLon)
            DispatchQueue.main.async { [self] in
                log("Auto-detected Safari: \(msg)")
                if ok { spoofedApps.insert(BrowserSpoofer.safariID) }
            }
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

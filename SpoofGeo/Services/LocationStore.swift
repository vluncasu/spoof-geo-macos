import Foundation
import CoreLocation
import AppKit
import UniformTypeIdentifiers

class LocationStore: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var spoofLat: Double = 44.4268
    @Published var spoofLon: Double = 26.1025
    @Published var active = false
    @Published var address = ""
    @Published var spoofedApps: Set<String> = []
    @Published var permissionStatus: CLAuthorizationStatus = .notDetermined

    private let clManager = CLLocationManager()
    private let geocoder = CLGeocoder()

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
            guard let p = marks?.first else { self?.address = ""; return }
            let parts = [p.name, p.locality, p.country].compactMap { $0 }
            self?.address = parts.joined(separator: ", ")
        }
    }

    // MARK: - Spoof (multi-method)

    /// Start spoofing — writes config, pushes to simulators and any active CDP sessions
    func applySpoof() {
        SpoofConfig.write(lat: spoofLat, lon: spoofLon)
        SimHelper.setLocation(lat: spoofLat, lon: spoofLon)
        // Push to any active Chromium CDP sessions (silently fails if none)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            BrowserSpoofer.setGeolocation(lat: spoofLat, lon: spoofLon)
        }
    }

    /// Stop spoofing — clears config + simulator
    func stopSpoof() {
        active = false
        SpoofConfig.clear()
        SimHelper.clearLocation()
        spoofedApps.removeAll()
    }

    /// Re-apply when coordinates change while active
    func updateIfActive() {
        guard active else { return }
        applySpoof()
    }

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

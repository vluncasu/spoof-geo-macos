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

    // MARK: - Spoof
    func applySpoof() {
        SimHelper.setLocation(lat: spoofLat, lon: spoofLon)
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

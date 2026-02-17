import Foundation

/// Shared config file at /tmp — the DYLD hook reads this on every CLLocationManager call
enum SpoofConfig {
    static let path = "/tmp/spoofgeo_config.json"

    static func write(lat: Double, lon: Double) {
        let dict: [String: Any] = ["lat": lat, "lon": lon, "ts": Date().timeIntervalSince1970]
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let str = String(data: data, encoding: .utf8)
        else { return }
        try? str.write(toFile: path, atomically: true, encoding: .utf8)
    }

    static func clear() {
        try? FileManager.default.removeItem(atPath: path)
    }

    static func read() -> (Double, Double)? {
        guard let data = FileManager.default.contents(atPath: path),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let lat = dict["lat"] as? Double,
              let lon = dict["lon"] as? Double
        else { return nil }
        return (lat, lon)
    }

    static var isActive: Bool {
        FileManager.default.fileExists(atPath: path)
    }
}

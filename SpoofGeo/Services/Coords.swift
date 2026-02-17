import Foundation

enum Coords {
    /// Parse: [51.507, -0.127] or 51.507, -0.127 or 51.507 -0.127
    static func parse(_ text: String) -> (Double, Double)? {
        let s = text
            .replacingOccurrences(of: "[", with: "")
            .replacingOccurrences(of: "]", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var parts: [String]
        if s.contains(",") {
            parts = s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        } else {
            parts = s.split(separator: " ").map { String($0) }
        }

        guard parts.count == 2,
              let lat = Double(parts[0]),
              let lon = Double(parts[1]),
              (-90...90).contains(lat),
              (-180...180).contains(lon)
        else { return nil }

        return (lat, lon)
    }

    static func format(_ lat: Double, _ lon: Double) -> String {
        "[\(String(format: "%.6f", lat)), \(String(format: "%.6f", lon))]"
    }
}

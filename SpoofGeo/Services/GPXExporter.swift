import Foundation

enum GPXExporter {
    static func generate(lat: Double, lon: Double, name: String = "Spoofed") -> String {
        let ts = ISO8601DateFormatter().string(from: Date())
        let safeName = name
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="SpoofGeo"
             xmlns="http://www.topografix.com/GPX/1/1"
             xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
             xsi:schemaLocation="http://www.topografix.com/GPX/1/1 http://www.topografix.com/GPX/1/1/gpx.xsd">
          <metadata><time>\(ts)</time></metadata>
          <wpt lat="\(String(format: "%.8f", lat))" lon="\(String(format: "%.8f", lon))">
            <name>\(safeName)</name>
            <time>\(ts)</time>
          </wpt>
        </gpx>
        """
    }
}

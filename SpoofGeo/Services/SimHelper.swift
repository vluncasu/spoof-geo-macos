import Foundation

struct SimDevice: Identifiable {
    let id: String
    let name: String
    let state: String
    let runtime: String
}

enum SimHelper {
    static func setLocation(lat: Double, lon: Double) {
        run(["simctl", "location", "booted", "set", "\(lat),\(lon)"])
    }

    static func clearLocation() {
        run(["simctl", "location", "booted", "clear"])
    }

    static func testSimctl(lat: Double, lon: Double) -> (Bool, String) {
        let (code, out, err) = runCapture(["simctl", "location", "booted", "set", "\(lat),\(lon)"])
        if code == 0 {
            return (true, "Location set on booted simulator(s)")
        }
        let msg = err.isEmpty ? (out.isEmpty ? "No booted simulator" : out) : err
        return (false, msg.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func bootedSimulators() -> [SimDevice] {
        let (_, out, _) = runCapture(["simctl", "list", "devices", "--json"])
        guard let data = out.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devs = json["devices"] as? [String: [[String: Any]]]
        else { return [] }

        var result: [SimDevice] = []
        for (runtime, list) in devs {
            let rt = runtime
                .replacingOccurrences(of: "com.apple.CoreSimulator.SimRuntime.", with: "")
                .replacingOccurrences(of: "-", with: " ")
            for d in list {
                guard let name = d["name"] as? String,
                      let udid = d["udid"] as? String,
                      let state = d["state"] as? String,
                      d["isAvailable"] as? Bool == true
                else { continue }
                result.append(SimDevice(id: udid, name: name, state: state, runtime: rt))
            }
        }
        return result.sorted { a, b in
            if a.state == "Booted" && b.state != "Booted" { return true }
            if a.state != "Booted" && b.state == "Booted" { return false }
            return a.name < b.name
        }
    }

    // MARK: - Private

    @discardableResult
    private static func run(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    private static func runCapture(_ args: [String]) -> (Int32, String, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        p.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            return (-1, "", error.localizedDescription)
        }
        let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (p.terminationStatus, out, err)
    }
}

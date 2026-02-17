import Foundation
import AppKit

/// Spoofs browser geolocation:
///  - Chromium (Chrome, Edge, Brave, Arc, Opera, Vivaldi) via Chrome DevTools Protocol
///  - Safari via AppleScript JS injection
enum BrowserSpoofer {

    static let debugPort = 9222

    // MARK: - Known browsers

    static let chromiumIDs: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Dev",
        "com.brave.Browser", "com.brave.Browser.nightly",
        "company.thebrowser.Browser",           // Arc
        "com.operasoftware.Opera", "com.operasoftware.OperaGX",
        "com.vivaldi.Vivaldi",
        "org.chromium.Chromium",
    ]
    static let safariID  = "com.apple.Safari"
    static let firefoxID = "org.mozilla.firefox"

    static func isChromium(_ bid: String) -> Bool { chromiumIDs.contains(bid) }
    static func isSafari (_ bid: String) -> Bool { bid == safariID }
    static func isFirefox(_ bid: String) -> Bool { bid == firefoxID || bid.hasPrefix("org.mozilla.firefox") }
    static func isBrowser(_ bid: String) -> Bool { isChromium(bid) || isSafari(bid) || isFirefox(bid) }

    enum Method: String {
        case cdp     = "CDP"
        case safari  = "JS"
        case firefox = "Limited"
    }

    static func method(for bid: String) -> Method? {
        if isChromium(bid) { return .cdp }
        if isSafari(bid)   { return .safari }
        if isFirefox(bid)  { return .firefox }
        return nil
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // MARK: - Chromium CDP
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

    /// Relaunch a Chromium browser with --remote-debugging-port
    static func launchChromiumWithDebug(bundleID: String) -> (Bool, String) {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return (false, "App not found")
        }

        // Terminate current instance
        killApp(bundleID)
        Thread.sleep(forTimeInterval: 1.5)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", appURL.path, "--args", "--remote-debugging-port=\(debugPort)"]
        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            return (false, "Launch failed: \(error.localizedDescription)")
        }
        Thread.sleep(forTimeInterval: 2.5)
        return (true, "Launched with CDP on port \(debugPort)")
    }

    /// Send Emulation.setGeolocationOverride to all open tabs + grant permission
    @discardableResult
    static func setGeolocation(lat: Double, lon: Double) -> (Bool, String) {
        guard let url = URL(string: "http://localhost:\(debugPort)/json"),
              let data = try? Data(contentsOf: url),
              let tabs = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else {
            return (false, "No CDP connection (port \(debugPort))")
        }

        var count = 0
        for tab in tabs {
            guard let ws = tab["webSocketDebuggerUrl"] as? String,
                  let type = tab["type"] as? String, type == "page"
            else { continue }
            if sendCDPFull(ws: ws, lat: lat, lon: lon) { count += 1 }
        }
        if count > 0 {
            return (true, "Geolocation set on \(count) tab(s)")
        }
        return (false, "No page tabs found")
    }

    /// Check if a CDP session is active
    static var isCDPActive: Bool {
        guard let url = URL(string: "http://localhost:\(debugPort)/json"),
              let _ = try? Data(contentsOf: url) else { return false }
        return true
    }

    /// Get number of open tabs
    static var cdpTabCount: Int {
        guard let url = URL(string: "http://localhost:\(debugPort)/json"),
              let data = try? Data(contentsOf: url),
              let tabs = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return 0 }
        return tabs.filter { ($0["type"] as? String) == "page" }.count
    }

    /// Full CDP sequence: grant permission → set geolocation → optionally reload
    private static func sendCDPFull(ws wsString: String, lat: Double, lon: Double) -> Bool {
        guard let url = URL(string: wsString) else { return false }
        let sem = DispatchSemaphore(value: 0)
        var ok = false

        let task = URLSession.shared.webSocketTask(with: url)
        task.resume()

        // Command 1: Grant geolocation permission
        let grantCmd: [String: Any] = [
            "id": 1,
            "method": "Browser.grantPermissions",
            "params": [
                "permissions": ["geolocation"],
                "origin": "*"
            ]
        ]
        if let d = try? JSONSerialization.data(withJSONObject: grantCmd),
           let s = String(data: d, encoding: .utf8) {
            let sem1 = DispatchSemaphore(value: 0)
            task.send(.string(s)) { _ in sem1.signal() }
            _ = sem1.wait(timeout: .now() + 2)
            // Read response to clear buffer
            task.receive { _ in }
            Thread.sleep(forTimeInterval: 0.1)
        }

        // Command 2: Set geolocation override
        let cmd: [String: Any] = [
            "id": 2,
            "method": "Emulation.setGeolocationOverride",
            "params": ["latitude": lat, "longitude": lon, "accuracy": 1]
        ]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: cmd),
              let json = String(data: jsonData, encoding: .utf8)
        else { task.cancel(with: .goingAway, reason: nil); return false }

        task.send(.string(json)) { err in
            ok = (err == nil)
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 4)
        task.cancel(with: .goingAway, reason: nil)
        return ok
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // MARK: - Safari JS
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

    /// Enable Safari Developer menu + Allow JavaScript from Apple Events via defaults
    @discardableResult
    static func enableSafariJSFromAppleEvents() -> (Bool, String) {
        // 1. Enable developer menu
        shell("/usr/bin/defaults", ["write", "com.apple.Safari", "IncludeDevelopMenu", "-bool", "true"])
        // 2. Enable "Allow JavaScript from Apple Events"
        shell("/usr/bin/defaults", ["write", "com.apple.Safari", "AllowJavaScriptFromAppleEvents", "-bool", "true"])
        // 3. Also enable for newer Safari versions (WebKit config)
        shell("/usr/bin/defaults", ["write", "com.apple.Safari.SandboxBroker", "ShowDevelopMenu", "-bool", "true"])

        // Verify
        let (_, out, _) = shellCapture("/usr/bin/defaults", ["read", "com.apple.Safari", "AllowJavaScriptFromAppleEvents"])
        let enabled = out.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
        if enabled {
            return (true, "Safari JS from Apple Events — enabled")
        }
        return (false, "defaults write succeeded but verify returned: \(out)")
    }

    /// Check if Safari JS from Apple Events is already enabled
    static var isSafariJSEnabled: Bool {
        let (_, out, _) = shellCapture("/usr/bin/defaults", ["read", "com.apple.Safari", "AllowJavaScriptFromAppleEvents"])
        return out.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
    }

    static func spoofSafari(lat: Double, lon: Double) -> (Bool, String) {
        // Auto-enable JS from Apple Events if not already set
        if !isSafariJSEnabled {
            let safariWasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: safariID).isEmpty
            let (ok, msg) = enableSafariJSFromAppleEvents()
            if !ok { return (false, "Cannot enable Safari JS: \(msg)") }

            // Safari must be restarted for the setting to take effect
            if safariWasRunning {
                killApp(safariID)
                Thread.sleep(forTimeInterval: 1.0)
                shell("/usr/bin/open", ["-a", "Safari"])
                Thread.sleep(forTimeInterval: 2.5)
                return spoofSafariJS(lat: lat, lon: lon,
                    note: "Safari restarted to apply 'Allow JS from Apple Events'")
            } else {
                // Safari not running — just open it
                shell("/usr/bin/open", ["-a", "Safari"])
                Thread.sleep(forTimeInterval: 2.5)
                return spoofSafariJS(lat: lat, lon: lon,
                    note: "Safari launched with JS Apple Events enabled")
            }
        }
        return spoofSafariJS(lat: lat, lon: lon, note: nil)
    }

    private static func spoofSafariJS(lat: Double, lon: Double, note: String?) -> (Bool, String) {
        let js = """
        (function(){
        var fc={latitude:\(lat),longitude:\(lon),accuracy:100,altitude:null,altitudeAccuracy:null,heading:null,speed:null};
        var fp={coords:fc,timestamp:Date.now()};
        navigator.geolocation.getCurrentPosition=function(s){setTimeout(function(){s(fp)},100)};
        navigator.geolocation.watchPosition=function(s){setTimeout(function(){s(fp)},100);return 0};
        })();
        """
        let escaped = js.replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: " ")
        let osascript = "tell application \"Safari\" to do JavaScript \"\(escaped)\" in front document"

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", osascript]
        let errPipe = Pipe()
        p.standardError = errPipe
        p.standardOutput = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit() } catch {
            return (false, error.localizedDescription)
        }
        if p.terminationStatus == 0 {
            let extra = note != nil ? " (\(note!))" : ""
            return (true, "JS injected into Safari front tab\(extra)")
        }
        let e = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (false, e.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // MARK: - Helpers
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

    private static func killApp(_ bid: String) {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
        for a in apps { a.terminate() }
        Thread.sleep(forTimeInterval: 0.6)
        let still = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
        for a in still { a.forceTerminate() }
    }

    @discardableResult
    private static func shell(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    private static func shellCapture(_ path: String, _ args: [String]) -> (Int32, String, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do { try p.run(); p.waitUntilExit() } catch {
            return (-1, "", error.localizedDescription)
        }
        let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (p.terminationStatus, out, err)
    }
}

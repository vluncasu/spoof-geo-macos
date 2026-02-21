import Foundation
import AppKit

// MARK: - Browser Geolocation Spoofing Engine
//
// Two independent strategies:
//
// 1. Chromium (Chrome, Edge, Brave, Arc, Opera, Vivaldi)
//    → CDP: Page.addScriptToEvaluateOnNewDocument + Runtime.evaluate
//    → Persists across navigations, does not require persistent WS
//
// 2. Safari
//    → AppleScript "do JavaScript" into all windows/tabs
//    → Requires "Allow JavaScript from Apple Events"

enum BrowserSpoofer {

    static let debugPort = 9222

    // MARK: - Known Browsers

    static let chromiumIDs: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Dev",
        "com.brave.Browser", "com.brave.Browser.nightly",
        "company.thebrowser.Browser",
        "com.operasoftware.Opera", "com.operasoftware.OperaGX",
        "com.vivaldi.Vivaldi",
        "org.chromium.Chromium",
    ]
    static let safariID  = "com.apple.Safari"
    static let firefoxID = "org.mozilla.firefox"

    static func isChromium(_ bid: String) -> Bool { chromiumIDs.contains(bid) }
    static func isSafari (_ bid: String) -> Bool  { bid == safariID }
    static func isFirefox(_ bid: String) -> Bool  { bid == firefoxID || bid.hasPrefix("org.mozilla.firefox") }
    static func isBrowser(_ bid: String) -> Bool  { isChromium(bid) || isSafari(bid) || isFirefox(bid) }

    enum Method: String { case cdp = "CDP"; case safari = "JS"; case firefox = "Limited" }

    static func method(for bid: String) -> Method? {
        if isChromium(bid) { return .cdp }
        if isSafari(bid)   { return .safari }
        if isFirefox(bid)  { return .firefox }
        return nil
    }

    // MARK: - Geolocation Override JavaScript

    /// Generate JS that fully replaces navigator.geolocation + navigator.permissions
    static func geoOverrideJS(lat: Double, lon: Double) -> String {
        return """
        (function(){
            if(window.__geoSpoofApplied) return;
            window.__geoSpoofApplied = true;
            var spoofLat = \(lat), spoofLng = \(lon);
            function makePosition() {
                return {
                    coords: {
                        latitude: spoofLat, longitude: spoofLng,
                        accuracy: 10, altitude: null, altitudeAccuracy: null,
                        heading: null, speed: null
                    },
                    timestamp: Date.now()
                };
            }
            var watchId = 0, watchers = {};
            navigator.geolocation.getCurrentPosition = function(ok, err, opts) {
                if (typeof ok === 'function') setTimeout(function(){ ok(makePosition()); }, 10);
            };
            navigator.geolocation.watchPosition = function(ok, err, opts) {
                var id = ++watchId;
                if (typeof ok === 'function') {
                    setTimeout(function(){ ok(makePosition()); }, 10);
                    watchers[id] = setInterval(function(){ ok(makePosition()); }, 3000);
                }
                return id;
            };
            navigator.geolocation.clearWatch = function(id) {
                if (watchers[id]) { clearInterval(watchers[id]); delete watchers[id]; }
            };
            if (navigator.permissions && navigator.permissions.query) {
                var origQuery = navigator.permissions.query.bind(navigator.permissions);
                navigator.permissions.query = function(desc) {
                    if (desc && desc.name === 'geolocation') {
                        return Promise.resolve({
                            state: 'granted', onchange: null,
                            addEventListener: function(){}, removeEventListener: function(){}
                        });
                    }
                    return origQuery(desc);
                };
            }
        })();
        """
    }

    // MARK: - Chromium CDP

    /// Launch a Chromium browser with --remote-debugging-port (kills existing)
    static func launchChromiumWithDebug(bundleID: String) -> (Bool, String) {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return (false, "App not found for \(bundleID)")
        }
        killApp(bundleID)
        Thread.sleep(forTimeInterval: 1.5)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", appURL.path, "--args",
                        "--remote-debugging-port=\(debugPort)",
                        "--remote-allow-origins=*"]
        do { try p.run(); p.waitUntilExit() }
        catch { return (false, "Launch failed: \(error.localizedDescription)") }

        // Poll for CDP readiness
        for _ in 0..<12 {
            Thread.sleep(forTimeInterval: 0.5)
            if isCDPActive { return (true, "Launched with CDP on port \(debugPort)") }
        }
        return (false, "Launched but CDP not responding on port \(debugPort)")
    }

    /// Check if CDP endpoint is responding
    static var isCDPActive: Bool {
        guard let url = URL(string: "http://localhost:\(debugPort)/json") else { return false }
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        var req = URLRequest(url: url, timeoutInterval: 1.0)
        req.httpMethod = "GET"
        URLSession.shared.dataTask(with: req) { data, _, err in
            ok = (data != nil && err == nil)
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 2)
        return ok
    }

    static var cdpTabCount: Int { getCDPTabs()?.count ?? 0 }

    private static func getCDPTabs() -> [[String: Any]]? {
        guard let url = URL(string: "http://localhost:\(debugPort)/json"),
              let data = try? Data(contentsOf: url),
              let all = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return nil }
        return all.filter { ($0["type"] as? String) == "page" }
    }

    /// Inject geolocation override into all Chrome tabs via CDP
    @discardableResult
    static func setGeolocation(lat: Double, lon: Double, reload: Bool = false) -> (Bool, String) {
        guard let tabs = getCDPTabs(), !tabs.isEmpty else {
            return (false, "No CDP connection (port \(debugPort))")
        }

        let js = geoOverrideJS(lat: lat, lon: lon)
        var count = 0

        for tab in tabs {
            guard let ws = tab["webSocketDebuggerUrl"] as? String else { continue }
            if injectViaCDP(ws: ws, js: js, reload: reload) { count += 1 }
        }

        return count > 0
            ? (true, "Geolocation override injected into \(count) tab(s)")
            : (false, "Failed to inject into any tabs")
    }

    /// Per-tab CDP injection:
    /// 1. Page.addScriptToEvaluateOnNewDocument — survives navigations
    /// 2. Runtime.evaluate — applies to current page right now
    /// 3. Optional Page.reload
    private static func injectViaCDP(ws wsString: String, js: String, reload: Bool) -> Bool {
        guard let url = URL(string: wsString) else { return false }
        let sem = DispatchSemaphore(value: 0)
        var success = false

        let task = URLSession.shared.webSocketTask(with: url)
        task.resume()

        // Escape JS for JSON string
        let jsEsc = js
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")

        let addScriptCmd = "{\"id\":1,\"method\":\"Page.addScriptToEvaluateOnNewDocument\",\"params\":{\"source\":\"\(jsEsc)\"}}"
        let evalCmd      = "{\"id\":2,\"method\":\"Runtime.evaluate\",\"params\":{\"expression\":\"\(jsEsc)\",\"returnByValue\":false}}"
        let reloadCmd    = "{\"id\":3,\"method\":\"Page.reload\",\"params\":{\"ignoreCache\":false}}"

        func send(_ msg: String, then: @escaping (Bool) -> Void) {
            task.send(.string(msg)) { sendErr in
                if sendErr != nil { then(false); return }
                task.receive { result in
                    switch result {
                    case .success(let wsMsg):
                        if case .string(let text) = wsMsg,
                           let d = text.data(using: .utf8),
                           let r = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                           r["error"] != nil { then(false) }
                        else { then(true) }
                    case .failure: then(false)
                    @unknown default: then(false)
                    }
                }
            }
        }

        // Chain: addScript → evaluate → (optional) reload
        send(addScriptCmd) { ok1 in
            guard ok1 else { sem.signal(); return }
            send(evalCmd) { ok2 in
                success = ok2
                if reload && ok2 {
                    send(reloadCmd) { _ in sem.signal() }
                } else {
                    sem.signal()
                }
            }
        }

        _ = sem.wait(timeout: .now() + 10)
        task.cancel(with: .goingAway, reason: nil)
        return success
    }

    // MARK: - Safari JS Injection

    @discardableResult
    static func enableSafariJSFromAppleEvents() -> (Bool, String) {
        shell("/usr/bin/defaults", ["write", "com.apple.Safari", "IncludeDevelopMenu", "-bool", "true"])
        shell("/usr/bin/defaults", ["write", "com.apple.Safari", "AllowJavaScriptFromAppleEvents", "-bool", "true"])
        shell("/usr/bin/defaults", ["write", "com.apple.Safari.SandboxBroker", "ShowDevelopMenu", "-bool", "true"])
        let (_, out, _) = shellCapture("/usr/bin/defaults", ["read", "com.apple.Safari", "AllowJavaScriptFromAppleEvents"])
        let enabled = out.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
        return enabled
            ? (true, "Safari 'Allow JavaScript from Apple Events' is ON")
            : (false, "Could not verify setting (\(out.trimmingCharacters(in: .whitespacesAndNewlines)))")
    }

    static var isSafariJSEnabled: Bool {
        let (_, out, _) = shellCapture("/usr/bin/defaults", ["read", "com.apple.Safari", "AllowJavaScriptFromAppleEvents"])
        return out.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
    }

    /// Spoof Safari — never kills it
    static func spoofSafari(lat: Double, lon: Double) -> (Bool, String) {
        if !isSafariJSEnabled {
            let (ok, msg) = enableSafariJSFromAppleEvents()
            if !ok { return (false, msg) }
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: safariID).isEmpty
            if running {
                return (false, "Enabled 'Allow JS from Apple Events'. Quit & reopen Safari manually, then retry.")
            }
        }
        return spoofSafariAllTabs(lat: lat, lon: lon)
    }

    /// Inject into ALL Safari windows and tabs
    private static func spoofSafariAllTabs(lat: Double, lon: Double) -> (Bool, String) {
        let js = geoOverrideJS(lat: lat, lon: lon)
        let escaped = js.replacingOccurrences(of: "\\", with: "\\\\")
                        .replacingOccurrences(of: "\"", with: "\\\"")
                        .replacingOccurrences(of: "\n", with: "\\n")

        let (_, winOut, _) = shellCapture("/usr/bin/osascript", ["-e",
            "tell application \"Safari\" to return count of windows"])
        let winCount = Int(winOut.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        if winCount == 0 { return (false, "Safari has no open windows") }

        var injected = 0
        for w in 1...winCount {
            let (_, tabOut, _) = shellCapture("/usr/bin/osascript", ["-e",
                "tell application \"Safari\" to return count of tabs of window \(w)"])
            let tabCount = Int(tabOut.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            for t in 1...max(tabCount, 1) {
                let script = "tell application \"Safari\" to do JavaScript \"\(escaped)\" in tab \(t) of window \(w)"
                let (status, _, _) = shellCapture("/usr/bin/osascript", ["-e", script])
                if status == 0 { injected += 1 }
            }
        }

        return injected > 0
            ? (true, "JS injected into \(injected) Safari tab(s)")
            : (false, "Injection failed — check Safari → Develop → 'Allow JavaScript from Apple Events'")
    }

    // MARK: - Helpers

    static func killApp(_ bid: String) {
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
        try? p.run(); p.waitUntilExit()
        return p.terminationStatus
    }

    static func shellCapture(_ path: String, _ args: [String]) -> (Int32, String, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe; p.standardError = errPipe
        do { try p.run(); p.waitUntilExit() } catch {
            return (-1, "", error.localizedDescription)
        }
        let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (p.terminationStatus, out, err)
    }
}

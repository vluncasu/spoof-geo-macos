import Foundation
import AppKit

/// Launches apps with DYLD_INSERT_LIBRARIES pointing to the hook dylib,
/// or relaunches browsers via BrowserSpoofer CDP.
enum AppLauncher {

    /// Launch a native app with the DYLD hook injected
    static func launchWithHook(bundleID: String) -> (Bool, String) {
        guard DylibManager.isCompiled else {
            return (false, "Hook not compiled — build it first (Apps tab → Build Hook)")
        }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return (false, "App not found: \(bundleID)")
        }
        guard let bundle = Bundle(url: appURL), let execURL = bundle.executableURL else {
            return (false, "Cannot resolve executable for \(bundleID)")
        }

        // Kill existing instance
        killApp(bundleID)
        Thread.sleep(forTimeInterval: 1.0)

        // Launch executable directly with DYLD injection
        let proc = Process()
        proc.executableURL = execURL
        var env = ProcessInfo.processInfo.environment
        env["DYLD_INSERT_LIBRARIES"] = DylibManager.dylibURL.path
        proc.environment = env
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
            // Don't waitUntilExit — it's a GUI app
        } catch {
            return (false, "Launch failed: \(error.localizedDescription)")
        }

        Thread.sleep(forTimeInterval: 1.0)
        return (true, "Launched with DYLD hook")
    }

    /// Spoof a browser (detect type and use appropriate method)
    /// For Chromium: uses existing CDP session if available, otherwise offers to launch with debug
    static func spoofBrowser(bundleID: String, lat: Double, lon: Double) -> (Bool, String) {
        if BrowserSpoofer.isChromium(bundleID) {
            // Check if CDP is already active
            if BrowserSpoofer.isCDPActive {
                return BrowserSpoofer.setGeolocation(lat: lat, lon: lon, reload: true)
            }
            // No CDP session — launch with debug (this will close + reopen Chrome WITH the debug port)
            let (launchOK, launchMsg) = BrowserSpoofer.launchChromiumWithDebug(bundleID: bundleID)
            if !launchOK { return (false, launchMsg) }
            // Wait a bit more for CDP to be ready, then set geolocation
            Thread.sleep(forTimeInterval: 1.0)
            return BrowserSpoofer.setGeolocation(lat: lat, lon: lon, reload: true)
        }
        if BrowserSpoofer.isSafari(bundleID) {
            return BrowserSpoofer.spoofSafari(lat: lat, lon: lon)
        }
        if BrowserSpoofer.isFirefox(bundleID) {
            return (false, "Firefox has no remote geolocation API — use about:config geo.provider.testing=true and set geo.wifi.uri")
        }
        return (false, "Unknown browser: \(bundleID)")
    }

    /// Determine the best spoofing method for an app
    static func spoofMethod(bundleID: String, appURL: URL?) -> SpoofMethod {
        if BrowserSpoofer.isChromium(bundleID) { return .cdp }
        if BrowserSpoofer.isSafari(bundleID) { return .safariJS }
        if BrowserSpoofer.isFirefox(bundleID) { return .manual }
        if let url = appURL, DylibManager.canInject(appURL: url) { return .dyld }
        if appURL != nil { return .hardened }
        return .unavailable
    }

    // MARK: - Helpers

    private static func killApp(_ bid: String) {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
        for a in apps { a.terminate() }
        Thread.sleep(forTimeInterval: 0.6)
        let still = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
        for a in still { a.forceTerminate() }
    }
}

// Spoofing method per-app
enum SpoofMethod: String {
    case cdp       = "CDP"        // Chrome DevTools Protocol
    case safariJS  = "JS Inject"  // AppleScript → Safari
    case dyld      = "DYLD Hook"  // DYLD_INSERT_LIBRARIES
    case simctl    = "simctl"     // iOS Simulator
    case manual    = "Manual"     // User must configure (Firefox)
    case hardened  = "Hardened"   // SIP blocks injection
    case unavailable = "N/A"
}

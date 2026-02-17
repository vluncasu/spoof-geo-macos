import Foundation

/// Compiles an Objective-C dylib that swizzles CLLocationManager
/// to return spoofed coordinates from /tmp/spoofgeo_config.json.
/// Used with DYLD_INSERT_LIBRARIES for per-app injection.
enum DylibManager {

    // Obj-C source — runtime swizzling of CLLocationManager
    static let hookSource = """
    #import <Foundation/Foundation.h>
    #import <CoreLocation/CoreLocation.h>
    #import <objc/runtime.h>

    static CLLocationDegrees sg_lat = 0;
    static CLLocationDegrees sg_lon = 0;

    static void sg_load(void) {
        NSData *d = [NSData dataWithContentsOfFile:@"/tmp/spoofgeo_config.json"];
        if (!d) return;
        NSDictionary *c = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
        if (!c) return;
        sg_lat = [c[@"lat"] doubleValue];
        sg_lon = [c[@"lon"] doubleValue];
    }

    static CLLocation *sg_fake(void) {
        return [[CLLocation alloc]
            initWithCoordinate:CLLocationCoordinate2DMake(sg_lat, sg_lon)
            altitude:0 horizontalAccuracy:5 verticalAccuracy:5
            timestamp:[NSDate date]];
    }

    // --- Swizzled: -[CLLocationManager location] ---
    static CLLocation *(*orig_location)(id, SEL);
    static CLLocation *hook_location(id self, SEL _cmd) {
        sg_load();
        return sg_fake();
    }

    // --- Swizzled: -[CLLocationManager startUpdatingLocation] ---
    static void (*orig_startUpdating)(id, SEL);
    static void hook_startUpdating(id self, SEL _cmd) {
        sg_load();
        orig_startUpdating(self, _cmd);
        id delegate = [self delegate];
        if ([delegate respondsToSelector:@selector(locationManager:didUpdateLocations:)]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300*NSEC_PER_MSEC),
                dispatch_get_main_queue(), ^{
                    sg_load();
                    [delegate locationManager:self didUpdateLocations:@[sg_fake()]];
                });
        }
    }

    // --- Swizzled: -[CLLocationManager requestLocation] ---
    static void (*orig_requestLoc)(id, SEL);
    static void hook_requestLoc(id self, SEL _cmd) {
        sg_load();
        id delegate = [self delegate];
        if ([delegate respondsToSelector:@selector(locationManager:didUpdateLocations:)]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200*NSEC_PER_MSEC),
                dispatch_get_main_queue(), ^{
                    sg_load();
                    [delegate locationManager:self didUpdateLocations:@[sg_fake()]];
                });
        }
    }

    __attribute__((constructor))
    static void sg_init(void) {
        sg_load();
        Class cls = [CLLocationManager class];
        Method m;

        m = class_getInstanceMethod(cls, @selector(location));
        orig_location = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)hook_location);

        m = class_getInstanceMethod(cls, @selector(startUpdatingLocation));
        orig_startUpdating = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)hook_startUpdating);

        m = class_getInstanceMethod(cls, @selector(requestLocation));
        if (m) {
            orig_requestLoc = (void *)method_getImplementation(m);
            method_setImplementation(m, (IMP)hook_requestLoc);
        }

        NSLog(@"[SpoofGeo] Hook active — [%f, %f]", sg_lat, sg_lon);
    }
    """

    static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("SpoofGeo")
    }

    static var dylibURL: URL { supportDir.appendingPathComponent("SpoofGeoHook.dylib") }
    static var sourceURL: URL { supportDir.appendingPathComponent("SpoofGeoHook.m") }

    static var isCompiled: Bool {
        FileManager.default.fileExists(atPath: dylibURL.path)
    }

    /// Compile the hook dylib (universal arm64+x86_64)
    static func compile() -> (Bool, String) {
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        do {
            try hookSource.write(to: sourceURL, atomically: true, encoding: .utf8)
        } catch {
            return (false, "Cannot write source: \(error.localizedDescription)")
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        p.arguments = [
            "clang", "-dynamiclib",
            "-framework", "Foundation",
            "-framework", "CoreLocation",
            "-arch", "x86_64", "-arch", "arm64",
            "-mmacosx-version-min=14.0",
            "-o", dylibURL.path,
            sourceURL.path
        ]
        let errPipe = Pipe()
        p.standardError = errPipe
        p.standardOutput = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            return (false, "clang failed: \(error.localizedDescription)")
        }
        if p.terminationStatus == 0 {
            return (true, "Hook compiled → \(dylibURL.path)")
        }
        let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (false, "Compile error: \(err.prefix(300))")
    }

    /// Check if an app binary allows DYLD injection (no hardened runtime or has disable-library-validation)
    static func canInject(appURL: URL) -> Bool {
        guard let bundle = Bundle(url: appURL),
              let exec = bundle.executableURL else { return false }

        // Check codesign flags
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["--display", "--verbose", exec.path]
        let errPipe = Pipe()
        p.standardError = errPipe
        p.standardOutput = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        let flags = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

        // No hardened runtime → injectable
        if !flags.contains("runtime") { return true }

        // Hardened but check for library-validation exception
        let p2 = Process()
        p2.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p2.arguments = ["-d", "--entitlements", ":-", exec.path]
        let outPipe = Pipe()
        p2.standardOutput = outPipe
        p2.standardError = FileHandle.nullDevice
        try? p2.run()
        p2.waitUntilExit()
        let ents = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return ents.contains("disable-library-validation")
    }
}

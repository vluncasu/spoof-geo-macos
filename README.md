# SpoofGeo

macOS geolocation spoofing utility with system-wide and per-app targeting.

## Features

- **Interactive Map** — click to set coordinates, search places by name or `[lat, lon]`
- **Address Autocomplete** — powered by MapKit (`MKLocalSearchCompleter`)
- **3-Tab Interface** — Spoof / Test / Apps
- **Per-App Spoofing** — select running applications to target
- **iOS Simulator** — inject location via `xcrun simctl`
- **Test Page** — verify permissions, real vs spoofed location, distance calculation
- **GPX Export** — save spoofed coordinates for Xcode
- **Copy / Paste** — clipboard support for coordinates

## Requirements

- macOS 14.0 (Sonoma) or later
- Xcode 15+ (for building and simulator access)

## Build

```bash
# Build .app + .dmg
./build_dmg.sh
```

Or build manually:

```bash
xcodebuild -project SpoofGeo.xcodeproj -scheme SpoofGeo -configuration Release build CODE_SIGN_IDENTITY="-"
```

## Coordinate Format

Accepts multiple input formats:

```
[51.507368, -0.127695]
51.507368, -0.127695
51.507368 -0.127695
```

Or search by name: `Universitatea Politehnica Bucuresti`

## Architecture

```
SpoofGeo/
├── SpoofGeoApp.swift        # Entry point
├── Views/
│   ├── MainView.swift        # Tab container (Spoof/Test/Apps)
│   ├── SpoofView.swift       # Map + search + coordinates
│   ├── TestView.swift         # Permissions & location verification
│   └── AppsView.swift         # Per-app targeting
├── Services/
│   ├── LocationStore.swift    # CLLocationManager + state
│   ├── SearchCompleter.swift  # MKLocalSearchCompleter
│   ├── GPXExporter.swift      # GPX generation
│   ├── Coords.swift           # Coordinate parsing
│   └── SimHelper.swift        # xcrun simctl wrapper
└── Assets.xcassets/
```

## How It Works

| Target | Method |
|--------|--------|
| iOS Simulator | `xcrun simctl location booted set <lat>,<lon>` |
| macOS Apps | Per-app tracking via NSWorkspace + SimHelper |
| GPX File | Export for use in Xcode location simulation |

## License

MIT

import SwiftUI
import MapKit

struct SpoofView: View {
    @EnvironmentObject var loc: LocationStore
    @StateObject private var search = SearchCompleter()
    @State private var input = ""
    @State private var cam: MapCameraPosition = .region(
        MKCoordinateRegion(center: .init(latitude: 46.7712, longitude: 23.6236),
                           span: .init(latitudeDelta: 0.04, longitudeDelta: 0.04))
    )
    @State private var showSuggestions = false
    @State private var showLog = true

    var body: some View {
        VStack(spacing: 0) {
            inputBar
            ZStack(alignment: .topLeading) {
                mapView
                if showSuggestions && !search.results.isEmpty {
                    suggestionList
                }
            }
            if showLog && !loc.statusLog.isEmpty {
                logPanel
            }
            bottomBar
        }
        .onChange(of: loc.spoofLat) { _, _ in flyTo(); loc.updateIfActive() }
        .onChange(of: loc.spoofLon) { _, _ in flyTo(); loc.updateIfActive() }
    }

    // MARK: - Input Bar
    private var inputBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .font(.system(size: 12))

            TextField("Search or type [lat, lon]  e.g. [51.507368, -0.127695]", text: $input)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .onSubmit { submit() }
                .onChange(of: input) { _, val in
                    let t = val.trimmingCharacters(in: .whitespaces)
                    if t.isEmpty || looksLikeCoords(t) {
                        showSuggestions = false
                    } else if t.count >= 2 {
                        search.update(t)
                        showSuggestions = true
                    }
                }

            if !input.isEmpty {
                Button { input = ""; showSuggestions = false } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }

            Divider().frame(height: 18)

            Text(coordString)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            Button { copyCoords() } label: {
                Image(systemName: "doc.on.doc").font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .help("Copy coordinates")

            Button { pasteCoords() } label: {
                Image(systemName: "doc.on.clipboard").font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .help("Paste coordinates")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.bar)
    }

    // MARK: - Map
    private var mapView: some View {
        MapReader { proxy in
            Map(position: $cam) {
                Annotation("", coordinate: .init(latitude: loc.spoofLat, longitude: loc.spoofLon)) {
                    pinView
                }
            }
            .mapStyle(.standard(elevation: .realistic))
            .mapControls {
                MapCompass()
                MapScaleView()
                MapZoomStepper()
            }
            .onTapGesture { pt in
                if let c = proxy.convert(pt, from: .local) {
                    loc.spoofLat = c.latitude
                    loc.spoofLon = c.longitude
                    loc.reverseGeocode(c)
                    showSuggestions = false
                }
            }
        }
    }

    private var pinView: some View {
        ZStack {
            Circle()
                .fill(loc.active ? Color.green.opacity(0.15) : Color.blue.opacity(0.12))
                .frame(width: 44, height: 44)
            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(loc.active ? .green : .blue)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
        }
    }

    // MARK: - Suggestions
    private var suggestionList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(search.results.prefix(7).enumerated()), id: \.offset) { _, item in
                    Button { pick(item) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.system(size: 12, weight: .medium))
                            if !item.subtitle.isEmpty {
                                Text(item.subtitle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 10)
                }
            }
        }
        .frame(maxWidth: 380, maxHeight: 220)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
        .padding(.leading, 12)
        .padding(.top, 6)
    }

    // MARK: - Status Log
    private var logPanel: some View {
        VStack(spacing: 0) {
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(loc.statusLog.enumerated()), id: \.offset) { idx, line in
                            Text(line)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(line.contains("error") || line.contains("FAILED") ? .red : .secondary)
                                .textSelection(.enabled)
                                .id(idx)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 80)
                .background(.black.opacity(0.03))
                .onChange(of: loc.statusLog.count) { _, _ in
                    withAnimation { proxy.scrollTo(loc.statusLog.count - 1, anchor: .bottom) }
                }
            }
        }
    }

    // MARK: - Bottom Bar
    private var bottomBar: some View {
        HStack(spacing: 10) {
            if !loc.address.isEmpty {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(loc.address)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button { loc.exportGPX() } label: {
                Label("GPX", systemImage: "square.and.arrow.up")
                    .font(.system(size: 11))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button { showLog.toggle() } label: {
                Image(systemName: showLog ? "text.badge.checkmark" : "text.badge.xmark")
                    .font(.system(size: 11))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(showLog ? "Hide log" : "Show log")

            Button { toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: loc.active ? "stop.fill" : "location.fill")
                    Text(loc.active ? "Stop" : "Start Spoof")
                        .fontWeight(.medium)
                }
                .font(.system(size: 12))
            }
            .buttonStyle(.borderedProminent)
            .tint(loc.active ? .red : .green)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.bar)
    }

    // MARK: - Logic

    private var coordString: String {
        "[\(String(format: "%.6f", loc.spoofLat)), \(String(format: "%.6f", loc.spoofLon))]"
    }

    private func submit() {
        let t = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let (la, lo) = Coords.parse(t) {
            loc.spoofLat = la
            loc.spoofLon = lo
            loc.reverseGeocode(.init(latitude: la, longitude: lo))
            showSuggestions = false
        } else if !t.isEmpty {
            Task {
                if let c = await SearchCompleter.geocode(text: t) {
                    await MainActor.run {
                        loc.spoofLat = c.latitude
                        loc.spoofLon = c.longitude
                        loc.reverseGeocode(c)
                        showSuggestions = false
                    }
                }
            }
        }
    }

    private func pick(_ item: MKLocalSearchCompletion) {
        showSuggestions = false
        input = item.title
        Task {
            let req = MKLocalSearch.Request(completion: item)
            if let resp = try? await MKLocalSearch(request: req).start(),
               let mi = resp.mapItems.first {
                let c = mi.placemark.coordinate
                await MainActor.run {
                    loc.spoofLat = c.latitude
                    loc.spoofLon = c.longitude
                    loc.address = [item.title, item.subtitle].filter { !$0.isEmpty }.joined(separator: ", ")
                }
            }
        }
    }

    private func toggle() {
        if loc.active {
            loc.stopSpoof()
        } else {
            loc.active = true
            loc.applySpoof()
        }
    }

    private func flyTo() {
        withAnimation(.easeInOut(duration: 0.4)) {
            cam = .region(MKCoordinateRegion(
                center: .init(latitude: loc.spoofLat, longitude: loc.spoofLon),
                span: .init(latitudeDelta: 0.015, longitudeDelta: 0.015)))
        }
    }

    private func copyCoords() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(coordString, forType: .string)
    }

    private func pasteCoords() {
        guard let s = NSPasteboard.general.string(forType: .string),
              let (la, lo) = Coords.parse(s) else { return }
        loc.spoofLat = la
        loc.spoofLon = lo
        loc.reverseGeocode(.init(latitude: la, longitude: lo))
    }

    private func looksLikeCoords(_ t: String) -> Bool {
        t.hasPrefix("[") || t.hasPrefix("-") || t.first?.isNumber == true
    }
}

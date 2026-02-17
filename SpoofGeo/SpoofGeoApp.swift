import SwiftUI
import CoreLocation

@main
struct SpoofGeoApp: App {
    @StateObject private var loc = LocationStore()

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(loc)
                .frame(minWidth: 780, minHeight: 520)
                .onAppear { loc.requestPermission() }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 900, height: 620)
    }
}

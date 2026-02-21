import SwiftUI

struct MainView: View {
    @EnvironmentObject var loc: LocationStore
    @State private var tab: Tab = .spoof

    enum Tab: String, CaseIterable {
        case spoof = "Spoof"
        case test = "Test"
        case apps = "Apps"
    }

    var body: some View {
        VStack(spacing: 0) {
            picker
            Divider()
            switch tab {
            case .spoof: SpoofView()
            case .test:  TestView()
            case .apps:  AppsView()
            }
            Divider()
            footer
        }
        .background(.background)
    }

    private var picker: some View {
        HStack {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 240)
            .padding(.vertical, 8)

            Spacer()

            HStack(spacing: 4) {
                Circle()
                    .fill(loc.active ? .green : .gray.opacity(0.3))
                    .frame(width: 7, height: 7)
                Text(loc.active ? "ACTIVE" : "OFF")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(loc.active ? .green : .secondary)
            }
            .padding(.trailing, 4)
        }
        .padding(.horizontal, 16)
    }

    private var footer: some View {
        HStack {
            Spacer()
            Text("Terabitlab")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text("—")
                .font(.system(size: 10))
                .foregroundStyle(.quaternary)
            Link("terabitlab.com", destination: URL(string: "https://terabitlab.com")!)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.blue.opacity(0.7))
            Spacer()
        }
        .padding(.vertical, 5)
        .background(.bar)
    }
}

import SwiftUI

@main
struct HEXWatchApp: App {
    var body: some Scene {
        WindowGroup {
            WatchLabs()
        }
    }
}

private struct WatchLabs: View {
    @AppStorage("experiments.watchKeyboard") private var enabled = false

    var body: some View {
        if enabled {
            Composer(enabled: $enabled)
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    Label("Hex Labs", systemImage: "keyboard")
                        .font(.headline)
                        .foregroundStyle(.teal)
                    Text("Type in English or Khmerism, then share from Hex.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                    Button("Enable keyboard") { enabled = true }
                        .buttonStyle(.borderedProminent)
                        .tint(.teal)
                        .foregroundStyle(.black)
                        .accessibilityIdentifier("enable")
                }
                .scenePadding(.horizontal)
            }
            .defaultScrollAnchor(.center, for: .alignment)
        }
    }
}

#Preview("Labs") {
    WatchLabs()
}

import SwiftUI

struct RootView: View {
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            LibraryView(openPlayer: { tab = 1 })
                .tabItem { Label("Library", systemImage: "film.stack") }.tag(0)
            PlayerScreen()
                .tabItem { Label("Player", systemImage: "play.rectangle") }.tag(1)
            DiagnosticsView()
                .tabItem { Label("Diagnostics", systemImage: "stethoscope") }.tag(2)
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }
}

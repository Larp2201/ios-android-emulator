import SwiftUI

@main
struct DroidLayerApp: App {
    @StateObject private var store = LibraryStore()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    // APKs shared or opened from other apps (Files, Safari downloads, AirDrop).
                    store.handleOpenedURL(url)
                }
        }
    }
}

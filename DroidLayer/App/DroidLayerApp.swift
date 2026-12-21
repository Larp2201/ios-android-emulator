import SwiftUI

@main
struct DroidLayerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = LibraryStore()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .onAppear {
                    // Files delivered through the scene delegate (Open in, share sheet, AirDrop).
                    IncomingFiles.shared.handler = { files in
                        for file in files {
                            store.handleOpenedURL(file.url, source: file.source)
                        }
                    }
                }
                .onOpenURL { url in
                    // Backup route; duplicates are ignored by the import queue.
                    store.handleOpenedURL(url, source: "onOpenURL")
                }
        }
    }
}

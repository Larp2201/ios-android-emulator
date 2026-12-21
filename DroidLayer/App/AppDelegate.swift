import UIKit

struct IncomingFile {
    let url: URL
    let source: String
}

/// Collects files that iOS hands to the app ("Open in DroidLayer", the share sheet, AirDrop)
/// and passes them on once the library is ready. Files that arrive before that are held, not lost.
@MainActor
final class IncomingFiles {
    static let shared = IncomingFiles()

    private var pending: [IncomingFile] = []

    var handler: (@MainActor ([IncomingFile]) -> Void)? {
        didSet { flush() }
    }

    func add(_ urls: [URL], source: String) {
        guard !urls.isEmpty else { return }
        pending.append(contentsOf: urls.map { IncomingFile(url: $0, source: source) })
        flush()
    }

    private func flush() {
        guard let handler, !pending.isEmpty else { return }
        let files = pending
        pending.removeAll()
        handler(files)
    }
}

/// Gives each window scene our own delegate, so document opens are received directly from UIKit
/// instead of relying on SwiftUI's onOpenURL alone.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    /// Cold launch: the app was started by opening a file.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        IncomingFiles.shared.add(connectionOptions.urlContexts.map { $0.url }, source: "launch")
    }

    /// The app was already running when a file was opened.
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        IncomingFiles.shared.add(URLContexts.map { $0.url }, source: "open")
    }
}

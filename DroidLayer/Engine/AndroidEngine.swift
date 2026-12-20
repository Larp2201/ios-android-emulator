import Foundation

/// The runtime that actually runs an APK. The hub talks to it only through this protocol,
/// so the engine from the technical plan can be dropped in later without touching the UI.
protocol AndroidEngine {
    var isAvailable: Bool { get }
    var statusText: String { get }
    func launch(app: InstalledApp, apkURL: URL, settings: AppLaunchSettings) throws
}

enum EngineError: LocalizedError {
    case runtimeNotInstalled
    case notCompatible(String)

    var errorDescription: String? {
        switch self {
        case .runtimeNotInstalled:
            return "The Android runtime that runs APKs isn't built yet. This version of DroidLayer is the hub: it imports, organises and inspects your apps. Launching will work once the engine is added."
        case .notCompatible(let reason):
            return reason
        }
    }
}

/// Placeholder until the real engine exists.
struct UnavailableEngine: AndroidEngine {
    let isAvailable = false
    let statusText = "Not installed"

    func launch(app: InstalledApp, apkURL: URL, settings: AppLaunchSettings) throws {
        guard app.isARMCompatible else {
            throw EngineError.notCompatible("\(app.label) only contains code for \(app.abiText), which can't run on an iPhone.")
        }
        throw EngineError.runtimeNotInstalled
    }
}

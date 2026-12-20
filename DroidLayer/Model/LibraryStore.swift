import Foundation
import SwiftUI
import UIKit

struct ImportBanner: Identifiable, Equatable {
    enum Kind: Equatable { case working, success, failure }
    let id = UUID()
    let kind: Kind
    let message: String
}

/// File locations. Kept outside the main-actor store so background work can use them.
enum LibraryPaths {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("DroidLayer", isDirectory: true)
    }
    static var apks: URL { root.appendingPathComponent("APKs", isDirectory: true) }
    static var icons: URL { root.appendingPathComponent("Icons", isDirectory: true) }
    static var library: URL { root.appendingPathComponent("library.json") }

    static func apk(_ id: UUID) -> URL { apks.appendingPathComponent("\(id.uuidString).apk") }
    static func icon(_ id: UUID) -> URL { icons.appendingPathComponent("\(id.uuidString).png") }
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var apps: [InstalledApp] = []
    @Published var banner: ImportBanner?

    let engine: any AndroidEngine = UnavailableEngine()
    private let iconCache = NSCache<NSString, UIImage>()

    init() {
        let fm = FileManager.default
        try? fm.createDirectory(at: LibraryPaths.apks, withIntermediateDirectories: true)
        try? fm.createDirectory(at: LibraryPaths.icons, withIntermediateDirectories: true)
        load()
    }

    var totalSize: Int64 { apps.reduce(0) { $0 + $1.fileSize } }

    func apkURL(for app: InstalledApp) -> URL { LibraryPaths.apk(app.id) }

    func icon(for app: InstalledApp) -> UIImage? {
        let key = app.id.uuidString as NSString
        if let cached = iconCache.object(forKey: key) { return cached }
        guard let image = UIImage(contentsOfFile: LibraryPaths.icon(app.id).path) else { return nil }
        iconCache.setObject(image, forKey: key)
        return image
    }

    // MARK: - Import

    func importAPK(from url: URL) async {
        showBanner(.working, "Importing \(url.lastPathComponent)…")
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }

        let tempID = UUID()
        do {
            let (info, tempURL) = try await Task.detached(priority: .userInitiated) { () throws -> (APKInfo, URL) in
                let fm = FileManager.default
                let temp = LibraryPaths.apks.appendingPathComponent("\(tempID.uuidString).importing")
                try? fm.removeItem(at: temp)
                try fm.copyItem(at: url, to: temp)
                do {
                    return (try APKInspector.inspect(url: temp), temp)
                } catch {
                    try? fm.removeItem(at: temp)
                    throw error
                }
            }.value
            try finishImport(info: info, tempURL: tempURL)
            if url.path.contains("/Inbox/") {
                try? FileManager.default.removeItem(at: url)
            }
            showBanner(.success, "Added \(info.label)")
        } catch {
            showBanner(.failure, error.localizedDescription)
        }
    }

    private func finishImport(info: APKInfo, tempURL: URL) throws {
        let fm = FileManager.default
        let existingIndex = apps.firstIndex(where: { $0.packageName == info.packageName })
        let id = existingIndex.map { apps[$0].id } ?? UUID()

        let destination = LibraryPaths.apk(id)
        try? fm.removeItem(at: destination)
        try fm.moveItem(at: tempURL, to: destination)

        let iconURL = LibraryPaths.icon(id)
        try? fm.removeItem(at: iconURL)
        if let png = info.iconPNG {
            try? png.write(to: iconURL, options: .atomic)
        }
        iconCache.removeObject(forKey: id.uuidString as NSString)

        var app = InstalledApp(
            id: id,
            packageName: info.packageName,
            label: info.label,
            versionName: info.versionName,
            versionCode: info.versionCode,
            minSdk: info.minSdk,
            targetSdk: info.targetSdk,
            abis: info.abis,
            fileSize: info.fileSize,
            importedAt: Date(),
            lastLaunchedAt: nil,
            settings: AppLaunchSettings()
        )
        if let index = existingIndex {
            // Updating an app keeps its settings and play history.
            app.settings = apps[index].settings
            app.lastLaunchedAt = apps[index].lastLaunchedAt
            apps[index] = app
        } else {
            apps.append(app)
        }
        save()
    }

    // MARK: - Editing

    func updateSettings(_ settings: AppLaunchSettings, for id: UUID) {
        guard let index = apps.firstIndex(where: { $0.id == id }), apps[index].settings != settings else { return }
        apps[index].settings = settings
        save()
    }

    func markLaunched(_ id: UUID) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        apps[index].lastLaunchedAt = Date()
        save()
    }

    func delete(_ app: InstalledApp) {
        try? FileManager.default.removeItem(at: LibraryPaths.apk(app.id))
        try? FileManager.default.removeItem(at: LibraryPaths.icon(app.id))
        iconCache.removeObject(forKey: app.id.uuidString as NSString)
        apps.removeAll { $0.id == app.id }
        save()
    }

    func deleteAll() {
        for app in apps { delete(app) }
    }

    func showError(_ message: String) {
        showBanner(.failure, message)
    }

    // MARK: - Persistence

    private func load() {
        let url = LibraryPaths.library
        guard let data = try? Data(contentsOf: url) else { return }
        do {
            apps = try JSONDecoder().decode([InstalledApp].self, from: data)
        } catch {
            // Keep the unreadable file instead of overwriting it.
            let backup = url.deletingPathExtension().appendingPathExtension("unreadable.json")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: url, to: backup)
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(apps)
            try data.write(to: LibraryPaths.library, options: .atomic)
        } catch {
            showBanner(.failure, "Couldn't save the library: \(error.localizedDescription)")
        }
    }

    private func showBanner(_ kind: ImportBanner.Kind, _ message: String) {
        let banner = ImportBanner(kind: kind, message: message)
        self.banner = banner
        guard kind != .working else { return }
        Task {
            try? await Task.sleep(nanoseconds: kind == .failure ? 5_000_000_000 : 2_500_000_000)
            if self.banner?.id == banner.id {
                withAnimation { self.banner = nil }
            }
        }
    }
}

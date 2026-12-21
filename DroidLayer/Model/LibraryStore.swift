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
    static var importLog: URL { root.appendingPathComponent("import-log.txt") }
    /// The app's folder in the Files app (On My iPhone > DroidLayer).
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    /// Where older iOS versions copy files sent to the app.
    static var inbox: URL { documents.appendingPathComponent("Inbox", isDirectory: true) }
    /// Newer iOS versions copy them to tmp/<bundle id>-Inbox.
    static var temporary: URL { FileManager.default.temporaryDirectory }
    static var failedImports: URL { documents.appendingPathComponent("Failed imports", isDirectory: true) }

    static func apk(_ id: UUID) -> URL { apks.appendingPathComponent("\(id.uuidString).apk") }
    static func icon(_ id: UUID) -> URL { icons.appendingPathComponent("\(id.uuidString).png") }
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var apps: [InstalledApp] = []
    @Published var banner: ImportBanner?
    @Published private(set) var importLog: [String] = []

    private var importQueue: [URL] = []
    private var currentImport: URL?
    private var isDrainingQueue = false

    let engine: any AndroidEngine = UnavailableEngine()
    private let iconCache = NSCache<NSString, UIImage>()

    init() {
        let fm = FileManager.default
        try? fm.createDirectory(at: LibraryPaths.apks, withIntermediateDirectories: true)
        try? fm.createDirectory(at: LibraryPaths.icons, withIntermediateDirectories: true)
        // The Files app hides an app's folder while it's empty, so keep a note in it.
        let note = LibraryPaths.documents.appendingPathComponent("Put APK files here.txt")
        if !fm.fileExists(atPath: note.path) {
            try? "Copy or move .apk files into this folder, then open DroidLayer. They import automatically.\n"
                .write(to: note, atomically: true, encoding: .utf8)
        }
        load()
        loadLog()
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        log("DroidLayer \(version) (build \(build)) started")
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

    // MARK: - Import queue

    /// Queues files for import one at a time. Safe to call with the same file more than once.
    func enqueueImport(_ urls: [URL]) {
        for url in urls {
            let key = Self.key(for: url)
            let alreadyQueued = importQueue.contains { Self.key(for: $0) == key }
            let inProgress = currentImport.map { Self.key(for: $0) == key } ?? false
            if alreadyQueued || inProgress {
                log("Skipped duplicate request for \(url.lastPathComponent)")
                continue
            }
            log("Queued \(url.lastPathComponent)")
            importQueue.append(url)
        }
        guard !isDrainingQueue, !importQueue.isEmpty else { return }
        isDrainingQueue = true
        Task {
            while !importQueue.isEmpty {
                let next = importQueue.removeFirst()
                currentImport = next
                await importAPK(from: next)
                currentImport = nil
            }
            isDrainingQueue = false
        }
    }

    /// Imports APKs waiting anywhere iOS may have put them: the app's folder in the Files app,
    /// Documents/Inbox, or tmp/<bundle id>-Inbox. Runs whenever the app becomes active, so files
    /// are picked up even if the open request itself never arrives.
    func scanForIncomingFiles(reason: String) {
        let fm = FileManager.default
        func regularFiles(in directory: URL) -> [URL] {
            let items = (try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            return items.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        }

        var found = regularFiles(in: LibraryPaths.documents).filter { $0.pathExtension.lowercased() == "apk" }
        found += regularFiles(in: LibraryPaths.inbox)
        let temporaryItems = (try? fm.contentsOfDirectory(
            at: LibraryPaths.temporary,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        for directory in temporaryItems where directory.lastPathComponent.hasSuffix("-Inbox") {
            found += regularFiles(in: directory)
        }

        log("Checked for new files (\(reason)): \(found.count) found")
        if !found.isEmpty {
            enqueueImport(found)
        }
    }

    func handleOpenedURL(_ url: URL, source: String = "onOpenURL") {
        log("Open request via \(source): \(url.path)")
        guard url.isFileURL else {
            log("Ignored: not a file")
            return
        }
        enqueueImport([url])
    }

    private static func key(for url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    // MARK: - Import

    private func importAPK(from url: URL) async {
        log("Importing \(url.lastPathComponent)")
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
            cleanUpSource(url, succeeded: true)
            log("Added \(info.label) (\(info.packageName))")
            showBanner(.success, "Added \(info.label)")
        } catch {
            cleanUpSource(url, succeeded: false)
            log("Failed \(url.lastPathComponent): \(error.localizedDescription)")
            showBanner(.failure, error.localizedDescription)
        }
    }

    /// Removes copies inside DroidLayer's own folders once they're handled, so they aren't imported
    /// again on the next scan. Files elsewhere (your own Files folders, iCloud) are never touched.
    private func cleanUpSource(_ url: URL, succeeded: Bool) {
        let fm = FileManager.default
        let path = Self.key(for: url)
        let inboxRoots = [Self.key(for: LibraryPaths.inbox), Self.key(for: LibraryPaths.temporary)]
        if inboxRoots.contains(where: { path.hasPrefix($0 + "/") }) {
            try? fm.removeItem(at: url)
            return
        }
        guard Self.key(for: url.deletingLastPathComponent()) == Self.key(for: LibraryPaths.documents) else { return }
        if succeeded {
            try? fm.removeItem(at: url)
        } else {
            // Keep failed files where the user can find them, but out of the scan's way.
            try? fm.createDirectory(at: LibraryPaths.failedImports, withIntermediateDirectories: true)
            let destination = LibraryPaths.failedImports.appendingPathComponent(url.lastPathComponent)
            try? fm.removeItem(at: destination)
            try? fm.moveItem(at: url, to: destination)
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
        log("Error: \(message)")
        showBanner(.failure, message)
    }

    // MARK: - Import log

    func log(_ message: String) {
        let stamp = Date().formatted(date: .numeric, time: .standard)
        importLog.append("[\(stamp)] \(message)")
        if importLog.count > 200 {
            importLog.removeFirst(importLog.count - 200)
        }
        try? importLog.joined(separator: "\n").write(to: LibraryPaths.importLog, atomically: true, encoding: .utf8)
    }

    func clearLog() {
        importLog = []
        try? FileManager.default.removeItem(at: LibraryPaths.importLog)
    }

    private func loadLog() {
        guard let text = try? String(contentsOf: LibraryPaths.importLog, encoding: .utf8) else { return }
        importLog = text.split(separator: "\n").map(String.init)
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

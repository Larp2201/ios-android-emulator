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
    /// Where iOS copies files sent to the app with "Open in" / the share sheet.
    static var inbox: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox", isDirectory: true)
    }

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
        load()
        loadLog()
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

    /// Imports anything iOS left in the app's Inbox. Runs whenever the app becomes active, so files
    /// sent with "Open in DroidLayer" are picked up even if the open request itself never arrives.
    func importPendingInboxFiles() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: LibraryPaths.inbox,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let regular = files.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        guard !regular.isEmpty else { return }
        log("Found \(regular.count) file(s) waiting in Inbox")
        enqueueImport(regular)
    }

    func handleOpenedURL(_ url: URL) {
        log("Open request: \(url.path)")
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
            removeIfInInbox(url)
            log("Added \(info.label) (\(info.packageName))")
            showBanner(.success, "Added \(info.label)")
        } catch {
            // Clear failed Inbox files too, or they'd be retried every time the app opens.
            removeIfInInbox(url)
            log("Failed \(url.lastPathComponent): \(error.localizedDescription)")
            showBanner(.failure, error.localizedDescription)
        }
    }

    private func removeIfInInbox(_ url: URL) {
        let inbox = Self.key(for: LibraryPaths.inbox)
        if Self.key(for: url).hasPrefix(inbox + "/") {
            try? FileManager.default.removeItem(at: url)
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

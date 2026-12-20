import Foundation
import UIKit
import ZIPFoundation

struct APKInfo: Sendable {
    var packageName: String
    var label: String
    var versionName: String?
    var versionCode: Int?
    var minSdk: Int?
    var targetSdk: Int?
    var abis: [String]
    var iconPNG: Data?
    var fileSize: Int64
}

enum APKInspectorError: LocalizedError {
    case notAnArchive
    case missingManifest
    case unreadableManifest

    var errorDescription: String? {
        switch self {
        case .notAnArchive: return "That file isn't a valid APK (it couldn't be opened as an archive)."
        case .missingManifest: return "That file has no AndroidManifest.xml, so it isn't an Android app."
        case .unreadableManifest: return "The app's manifest couldn't be read."
        }
    }
}

/// Reads an APK's name, version, SDK levels, native ABIs and launcher icon without running it.
enum APKInspector {
    private static let iconSide: CGFloat = 288

    static func inspect(url: URL) throws -> APKInfo {
        let archive: Archive
        do {
            archive = try Archive(url: url, accessMode: .read, pathEncoding: nil)
        } catch {
            throw APKInspectorError.notAnArchive
        }

        guard let manifestData = try readEntry(archive, path: "AndroidManifest.xml") else {
            throw APKInspectorError.missingManifest
        }
        let elements = BinaryXML.parse(manifestData)
        guard let manifest = elements.first(where: { $0.name == "manifest" }),
              let packageName = manifest.attribute("package")?.string,
              !packageName.isEmpty else {
            throw APKInspectorError.unreadableManifest
        }

        let table = try readEntry(archive, path: "resources.arsc").map { ResourceTable(data: $0) }
        let application = elements.first(where: { $0.name == "application" })
        let usesSdk = elements.first(where: { $0.name == "uses-sdk" })

        // Label
        var label: String?
        if let attr = application?.attribute("label", id: AndroidAttr.label) {
            if let ref = attr.referenceId {
                label = table?.string(for: ref)
            } else {
                label = attr.string
            }
        }
        let cleanLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalLabel = (cleanLabel?.isEmpty == false) ? cleanLabel! : fallbackLabel(for: packageName)

        // Icon: regular icon first, then round icon.
        var iconPNG: Data?
        if let table {
            for attrName in [("icon", AndroidAttr.icon), ("roundIcon", AndroidAttr.roundIcon)] {
                guard iconPNG == nil,
                      let ref = application?.attribute(attrName.0, id: attrName.1)?.referenceId else { continue }
                iconPNG = loadIcon(resId: ref, archive: archive, table: table)
            }
        }

        // Native ABIs (lib/<abi>/*.so). Empty means a pure Java/Kotlin app.
        var abis = Set<String>()
        for entry in archive where entry.type == .file {
            let parts = entry.path.split(separator: "/")
            if parts.count >= 3, parts[0] == "lib" {
                abis.insert(String(parts[1]))
            }
        }

        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attributes?[.size] as? NSNumber)?.int64Value ?? 0

        return APKInfo(
            packageName: packageName,
            label: finalLabel,
            versionName: manifest.attribute("versionName", id: AndroidAttr.versionName)?.string,
            versionCode: manifest.attribute("versionCode", id: AndroidAttr.versionCode)?.intValue,
            minSdk: usesSdk?.attribute("minSdkVersion", id: AndroidAttr.minSdkVersion)?.intValue,
            targetSdk: usesSdk?.attribute("targetSdkVersion", id: AndroidAttr.targetSdkVersion)?.intValue,
            abis: abis.sorted(),
            iconPNG: iconPNG,
            fileSize: fileSize
        )
    }

    // MARK: - Archive

    private static func readEntry(_ archive: Archive, path: String) throws -> Data? {
        guard let entry = archive[path] else { return nil }
        var data = Data()
        _ = try archive.extract(entry, skipCRC32: true) { chunk in
            data.append(chunk)
        }
        return data
    }

    private static func fallbackLabel(for packageName: String) -> String {
        let last = packageName.split(separator: ".").last.map(String.init) ?? packageName
        return last.prefix(1).uppercased() + last.dropFirst()
    }

    // MARK: - Icons

    private enum Layer {
        case color(UIColor)
        case image(UIImage)
    }

    private static func loadIcon(resId: UInt32, archive: Archive, table: ResourceTable) -> Data? {
        for path in table.filePaths(for: resId) {
            if path.lowercased().hasSuffix(".xml") {
                if let image = adaptiveIcon(path: path, archive: archive, table: table) {
                    return image.pngData()
                }
            } else if let data = try? readEntry(archive, path: path), let image = UIImage(data: data) {
                return normalized(image).pngData()
            }
        }
        return nil
    }

    /// Renders an <adaptive-icon> from its foreground and background layers.
    /// Vector drawables aren't rendered; if the foreground is a vector the app gets a letter tile instead.
    private static func adaptiveIcon(path: String, archive: Archive, table: ResourceTable) -> UIImage? {
        guard let data = try? readEntry(archive, path: path) else { return nil }
        let elements = BinaryXML.parse(data)
        guard let root = elements.first, root.name == "adaptive-icon" else { return nil }

        func layer(named name: String) -> Layer? {
            guard let attr = elements.first(where: { $0.name == name })?
                .attribute("drawable", id: AndroidAttr.drawable) else { return nil }
            if let argb = attr.value.argb {
                return .color(color(argb))
            }
            guard let ref = attr.referenceId else { return nil }
            if let argb = table.color(for: ref) {
                return .color(color(argb))
            }
            for layerPath in table.filePaths(for: ref) where !layerPath.lowercased().hasSuffix(".xml") {
                if let bytes = try? readEntry(archive, path: layerPath), let image = UIImage(data: bytes) {
                    return .image(image)
                }
            }
            return nil
        }

        guard let foreground = layer(named: "foreground") else { return nil }
        let background = layer(named: "background") ?? .color(.white)

        // Adaptive layers are 108dp; the visible icon is the centre 72dp.
        let side = iconSide
        let full = side * 1.5
        let rect = CGRect(x: -(full - side) / 2, y: -(full - side) / 2, width: full, height: full)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { context in
            for item in [background, foreground] {
                switch item {
                case .color(let fill):
                    fill.setFill()
                    context.fill(rect)
                case .image(let image):
                    image.draw(in: rect)
                }
            }
        }
    }

    private static func normalized(_ image: UIImage) -> UIImage {
        let side = iconSide
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { _ in
            let size = image.size
            guard size.width > 0, size.height > 0 else { return }
            let scale = min(side / size.width, side / size.height)
            let drawSize = CGSize(width: size.width * scale, height: size.height * scale)
            let origin = CGPoint(x: (side - drawSize.width) / 2, y: (side - drawSize.height) / 2)
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
    }

    private static func color(_ argb: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((argb >> 16) & 0xFF) / 255,
            green: CGFloat((argb >> 8) & 0xFF) / 255,
            blue: CGFloat(argb & 0xFF) / 255,
            alpha: CGFloat((argb >> 24) & 0xFF) / 255
        )
    }
}

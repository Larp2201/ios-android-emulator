import Foundation
import UniformTypeIdentifiers

extension UTType {
    static let apk = UTType(importedAs: "com.android.package-archive", conformingTo: .data)
}

struct AppLaunchSettings: Codable, Hashable {
    var resolutionScale: Double = 1.0
    var fpsCap: Int = 60
    var ramBudgetMB: Int = 2048
    var showNavPill: Bool = true
}

struct InstalledApp: Codable, Identifiable, Hashable {
    let id: UUID
    var packageName: String
    var label: String
    var versionName: String?
    var versionCode: Int?
    var minSdk: Int?
    var targetSdk: Int?
    var abis: [String]
    var fileSize: Int64
    var importedAt: Date
    var lastLaunchedAt: Date?
    var settings: AppLaunchSettings

    var versionText: String {
        if let versionName, !versionName.isEmpty { return "v\(versionName)" }
        if let versionCode { return "build \(versionCode)" }
        return "Unknown version"
    }

    var requiresText: String {
        guard let minSdk else { return "Unknown" }
        return "Android \(AndroidVersions.name(forAPI: minSdk))+"
    }

    var abiText: String {
        abis.isEmpty ? "None (Java/Kotlin only)" : abis.joined(separator: ", ")
    }

    /// iPhones are 64-bit ARM, so apps need arm64-v8a native code, or none at all.
    var isARMCompatible: Bool {
        abis.isEmpty || abis.contains("arm64-v8a")
    }

    var compatibilityText: String {
        if abis.isEmpty { return "Compatible: no native code" }
        if abis.contains("arm64-v8a") { return "Compatible: 64-bit ARM" }
        return "Not compatible: no 64-bit ARM code (\(abiText))"
    }

    var sortDate: Date { lastLaunchedAt ?? importedAt }
}

enum AndroidVersions {
    static func name(forAPI api: Int) -> String {
        switch api {
        case 21: return "5.0"
        case 22: return "5.1"
        case 23: return "6.0"
        case 24: return "7.0"
        case 25: return "7.1"
        case 26: return "8.0"
        case 27: return "8.1"
        case 28: return "9"
        case 29: return "10"
        case 30: return "11"
        case 31: return "12"
        case 32: return "12L"
        case 33: return "13"
        case 34: return "14"
        case 35: return "15"
        case 36: return "16"
        default: return "API \(api)"
        }
    }
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case recent, name, imported

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recent: return "Recently played"
        case .name: return "Name"
        case .imported: return "Recently added"
        }
    }
}

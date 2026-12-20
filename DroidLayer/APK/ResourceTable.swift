import Foundation

/// Minimal reader for an APK's resources.arsc: resolves resource ids to strings, file paths and colours.
/// Entries are looked up on demand instead of decoding the whole table.
final class ResourceTable {
    struct Candidate {
        let language: UInt16
        let density: UInt16
        let value: ResValue
    }

    private struct TypeChunk {
        let offset: Int
        let headerSize: Int
        let flags: UInt8
        let entryCount: Int
        let entriesStart: Int
        let language: UInt16
        let density: UInt16
    }

    private static let chunkTable: UInt16 = 0x0002
    private static let chunkStringPool: UInt16 = 0x0001
    private static let chunkPackage: UInt16 = 0x0200
    private static let chunkType: UInt16 = 0x0201

    private static let flagSparse: UInt8 = 0x01
    private static let flagOffset16: UInt8 = 0x02
    private static let entryFlagComplex: UInt16 = 0x0001
    private static let entryFlagCompact: UInt16 = 0x0008

    private let reader: ByteReader
    private var pool: StringPool?
    /// Key: (package id << 8) | type id
    private var chunks: [UInt16: [TypeChunk]] = [:]

    init(data: Data) {
        reader = ByteReader(data)
        guard reader.u16(0) == ResourceTable.chunkTable, let headerSize = reader.u16(2) else { return }
        var offset = Int(headerSize)
        while offset + 8 <= reader.count {
            guard let type = reader.u16(offset), let size32 = reader.u32(offset + 4) else { break }
            let size = Int(size32)
            guard size >= 8 else { break }
            if type == ResourceTable.chunkStringPool {
                pool = StringPool(reader: reader, start: offset)
            } else if type == ResourceTable.chunkPackage {
                readPackage(at: offset, size: size)
            }
            offset += size
        }
    }

    private func readPackage(at start: Int, size: Int) {
        guard let id32 = reader.u32(start + 8), let headerSize = reader.u16(start + 2) else { return }
        let packageId = UInt8(truncatingIfNeeded: id32)
        let end = min(start + size, reader.count)
        var offset = start + Int(headerSize)
        while offset + 8 <= end {
            guard let type = reader.u16(offset), let size32 = reader.u32(offset + 4) else { break }
            let chunkSize = Int(size32)
            guard chunkSize >= 8 else { break }
            if type == ResourceTable.chunkType {
                readType(at: offset, packageId: packageId)
            }
            offset += chunkSize
        }
    }

    private func readType(at start: Int, packageId: UInt8) {
        guard let headerSize = reader.u16(start + 2),
              let typeId = reader.u8(start + 8),
              let flags = reader.u8(start + 9),
              let entryCount = reader.u32(start + 12),
              let entriesStart = reader.u32(start + 16) else { return }
        // ResTable_config starts at +20: size(4) imsi(4) language(2) country(2) orientation(1) touchscreen(1) density(2)
        let config = start + 20
        let configSize = reader.u32(config) ?? 0
        let language = configSize >= 12 ? (reader.u16(config + 8) ?? 0) : 0
        let density = configSize >= 16 ? (reader.u16(config + 14) ?? 0) : 0
        let chunk = TypeChunk(offset: start, headerSize: Int(headerSize), flags: flags,
                              entryCount: Int(entryCount), entriesStart: Int(entriesStart),
                              language: language, density: density)
        let key = (UInt16(packageId) << 8) | UInt16(typeId)
        chunks[key, default: []].append(chunk)
    }

    // MARK: - Lookup

    func candidates(for resId: UInt32) -> [Candidate] {
        let packageId = UInt16((resId >> 24) & 0xFF)
        let typeId = UInt16((resId >> 16) & 0xFF)
        let entryIndex = Int(resId & 0xFFFF)
        guard let list = chunks[(packageId << 8) | typeId] else { return [] }
        var result: [Candidate] = []
        for chunk in list {
            guard let entryOffset = entryOffset(in: chunk, index: entryIndex),
                  let value = readValue(at: chunk.offset + chunk.entriesStart + entryOffset) else { continue }
            result.append(Candidate(language: chunk.language, density: chunk.density, value: value))
        }
        return result
    }

    private func entryOffset(in chunk: TypeChunk, index: Int) -> Int? {
        let table = chunk.offset + chunk.headerSize
        if chunk.flags & ResourceTable.flagSparse != 0 {
            // Sorted (index, offset / 4) pairs.
            var low = 0
            var high = chunk.entryCount - 1
            while low <= high {
                let mid = (low + high) / 2
                guard let idx = reader.u16(table + mid * 4),
                      let off = reader.u16(table + mid * 4 + 2) else { return nil }
                if Int(idx) == index {
                    return Int(off) * 4
                } else if Int(idx) < index {
                    low = mid + 1
                } else {
                    high = mid - 1
                }
            }
            return nil
        }
        guard index < chunk.entryCount else { return nil }
        if chunk.flags & ResourceTable.flagOffset16 != 0 {
            guard let off = reader.u16(table + index * 2), off != 0xFFFF else { return nil }
            return Int(off) * 4
        }
        guard let off = reader.u32(table + index * 4), off != 0xFFFF_FFFF else { return nil }
        return Int(off)
    }

    private func readValue(at entry: Int) -> ResValue? {
        guard let size = reader.u16(entry), let flags = reader.u16(entry + 2) else { return nil }
        if flags & ResourceTable.entryFlagCompact != 0 {
            guard let data = reader.u32(entry + 4) else { return nil }
            return ResValue(dataType: UInt8(truncatingIfNeeded: flags >> 8), data: data)
        }
        if flags & ResourceTable.entryFlagComplex != 0 {
            return nil // style/array maps are not needed for labels or icons
        }
        let valueStart = entry + Int(size)
        guard let dataType = reader.u8(valueStart + 3), let data = reader.u32(valueStart + 4) else { return nil }
        return ResValue(dataType: dataType, data: data)
    }

    // MARK: - Typed helpers

    /// String value, preferring the default (no language) configuration. Follows references.
    func string(for resId: UInt32, depth: Int = 0) -> String? {
        guard depth < 8 else { return nil }
        let list = candidates(for: resId)
        guard let best = list.first(where: { $0.language == 0 }) ?? list.first else { return nil }
        switch best.value.dataType {
        case ResValue.typeString:
            return pool?.string(at: Int(best.value.data))
        case ResValue.typeReference:
            return string(for: best.value.data, depth: depth + 1)
        default:
            return nil
        }
    }

    /// File paths for a drawable/mipmap resource, highest density first, adaptive (anydpi) XML last.
    func filePaths(for resId: UInt32) -> [String] {
        let ranked = rankedPaths(for: resId, depth: 0)
        let sorted = ranked.enumerated().sorted { lhs, rhs in
            if lhs.element.rank != rhs.element.rank { return lhs.element.rank > rhs.element.rank }
            return lhs.offset < rhs.offset
        }
        var seen = Set<String>()
        var result: [String] = []
        for item in sorted where !seen.contains(item.element.path) {
            seen.insert(item.element.path)
            result.append(item.element.path)
        }
        return result
    }

    private func rankedPaths(for resId: UInt32, depth: Int) -> [(rank: Int, path: String)] {
        guard depth < 8 else { return [] }
        var result: [(rank: Int, path: String)] = []
        for candidate in candidates(for: resId) {
            switch candidate.value.dataType {
            case ResValue.typeString:
                if let path = pool?.string(at: Int(candidate.value.data)) {
                    result.append((ResourceTable.rank(candidate.density), path))
                }
            case ResValue.typeReference:
                result.append(contentsOf: rankedPaths(for: candidate.value.data, depth: depth + 1))
            default:
                break
            }
        }
        return result
    }

    /// ARGB colour for a colour resource. Follows references.
    func color(for resId: UInt32, depth: Int = 0) -> UInt32? {
        guard depth < 8 else { return nil }
        for candidate in candidates(for: resId) {
            if let argb = candidate.value.argb { return argb }
            if candidate.value.dataType == ResValue.typeReference,
               let argb = color(for: candidate.value.data, depth: depth + 1) {
                return argb
            }
        }
        return nil
    }

    private static func rank(_ density: UInt16) -> Int {
        switch density {
        case 0xFFFE: return -1   // anydpi (usually adaptive icon XML)
        case 0, 0xFFFF: return 160 // default / nodpi
        default: return Int(density)
        }
    }
}

import Foundation

/// Bounds-checked little-endian reader. Every read returns nil instead of crashing on bad data.
struct ByteReader {
    let bytes: [UInt8]

    init(_ data: Data) {
        bytes = [UInt8](data)
    }

    var count: Int { bytes.count }

    func u8(_ offset: Int) -> UInt8? {
        guard offset >= 0, offset < bytes.count else { return nil }
        return bytes[offset]
    }

    func u16(_ offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= bytes.count else { return nil }
        let b0 = UInt16(bytes[offset])
        let b1 = UInt16(bytes[offset + 1])
        return b0 | (b1 << 8)
    }

    func u32(_ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        let b0 = UInt32(bytes[offset])
        let b1 = UInt32(bytes[offset + 1]) << 8
        let b2 = UInt32(bytes[offset + 2]) << 16
        let b3 = UInt32(bytes[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    func slice(_ offset: Int, _ length: Int) -> ArraySlice<UInt8>? {
        guard offset >= 0, length >= 0, offset + length <= bytes.count else { return nil }
        return bytes[offset..<(offset + length)]
    }
}

/// A typed value from a binary XML attribute or a resource table entry (Android's Res_value).
struct ResValue: Hashable {
    let dataType: UInt8
    let data: UInt32

    static let typeReference: UInt8 = 0x01
    static let typeString: UInt8 = 0x03
    static let typeIntDec: UInt8 = 0x10
    static let typeIntHex: UInt8 = 0x11
    static let typeIntBoolean: UInt8 = 0x12
    static let typeColorARGB8: UInt8 = 0x1c
    static let typeColorRGB8: UInt8 = 0x1d
    static let typeColorARGB4: UInt8 = 0x1e
    static let typeColorRGB4: UInt8 = 0x1f

    var isColor: Bool { dataType >= ResValue.typeColorARGB8 && dataType <= ResValue.typeColorRGB4 }
    var isInteger: Bool { dataType >= ResValue.typeIntDec && dataType <= ResValue.typeColorRGB4 }

    /// Colour as ARGB. RGB-only types are made fully opaque.
    var argb: UInt32? {
        guard isColor else { return nil }
        if dataType == ResValue.typeColorRGB8 || dataType == ResValue.typeColorRGB4 {
            return data | 0xFF00_0000
        }
        return data
    }
}

/// Android's ResStringPool, decoded lazily.
struct StringPool {
    private let reader: ByteReader
    private let offsets: [Int]
    private let isUTF8: Bool

    init?(reader: ByteReader, start: Int) {
        guard let headerSize = reader.u16(start + 2),
              let count = reader.u32(start + 8),
              let flags = reader.u32(start + 16),
              let stringsStart = reader.u32(start + 20) else { return nil }
        self.reader = reader
        self.isUTF8 = (flags & 0x100) != 0
        let indexStart = start + Int(headerSize)
        let base = start + Int(stringsStart)
        let maxCount = max(0, (reader.count - indexStart) / 4)
        let safeCount = min(Int(count), maxCount)
        var list: [Int] = []
        list.reserveCapacity(safeCount)
        for i in 0..<safeCount {
            guard let offset = reader.u32(indexStart + i * 4) else { break }
            list.append(base + Int(offset))
        }
        self.offsets = list
    }

    var count: Int { offsets.count }

    func string(at index: Int) -> String? {
        guard index >= 0, index < offsets.count else { return nil }
        var p = offsets[index]
        if isUTF8 {
            // UTF-16 length first (skipped), then UTF-8 byte length.
            guard let u0 = reader.u8(p) else { return nil }
            p += (u0 & 0x80) != 0 ? 2 : 1
            guard let c0 = reader.u8(p) else { return nil }
            var length = Int(c0)
            if (c0 & 0x80) != 0 {
                guard let c1 = reader.u8(p + 1) else { return nil }
                length = (Int(c0 & 0x7F) << 8) | Int(c1)
                p += 2
            } else {
                p += 1
            }
            guard let bytes = reader.slice(p, length) else { return nil }
            return String(decoding: bytes, as: UTF8.self)
        } else {
            guard let l0 = reader.u16(p) else { return nil }
            var length = Int(l0)
            p += 2
            if (l0 & 0x8000) != 0 {
                guard let l1 = reader.u16(p) else { return nil }
                length = (Int(l0 & 0x7FFF) << 16) | Int(l1)
                p += 2
            }
            guard p + length * 2 <= reader.count else { return nil }
            var units: [UInt16] = []
            units.reserveCapacity(length)
            for i in 0..<length {
                units.append(reader.u16(p + i * 2) ?? 0)
            }
            return String(decoding: units, as: UTF16.self)
        }
    }
}

import Foundation

struct BinaryXMLAttribute {
    let name: String
    let resourceId: UInt32
    let value: ResValue
    /// The attribute as text, when it is a string.
    let string: String?

    var intValue: Int? {
        if value.isInteger {
            return Int(Int32(bitPattern: value.data))
        }
        if let string, let number = Int(string) {
            return number
        }
        return nil
    }

    var referenceId: UInt32? {
        value.dataType == ResValue.typeReference ? value.data : nil
    }
}

struct BinaryXMLElement {
    let name: String
    let attributes: [BinaryXMLAttribute]

    /// Looks an attribute up by its Android resource id first (survives obfuscated names), then by name.
    func attribute(_ name: String, id: UInt32 = 0) -> BinaryXMLAttribute? {
        if id != 0, let match = attributes.first(where: { $0.resourceId == id }) {
            return match
        }
        return attributes.first(where: { $0.name == name })
    }
}

/// Android attribute resource ids.
enum AndroidAttr {
    static let label: UInt32 = 0x0101_0001
    static let icon: UInt32 = 0x0101_0002
    static let drawable: UInt32 = 0x0101_0199
    static let minSdkVersion: UInt32 = 0x0101_020c
    static let targetSdkVersion: UInt32 = 0x0101_0270
    static let versionCode: UInt32 = 0x0101_021b
    static let versionName: UInt32 = 0x0101_021c
    static let roundIcon: UInt32 = 0x0101_052c
}

/// Parser for Android's compiled binary XML (AndroidManifest.xml and res/*.xml inside an APK).
/// Returns elements in document order as a flat list.
enum BinaryXML {
    private static let chunkXML: UInt16 = 0x0003
    private static let chunkStringPool: UInt16 = 0x0001
    private static let chunkResourceMap: UInt16 = 0x0180
    private static let chunkStartElement: UInt16 = 0x0102

    static func parse(_ data: Data) -> [BinaryXMLElement] {
        let reader = ByteReader(data)
        guard reader.u16(0) == chunkXML, let fileHeaderSize = reader.u16(2) else { return [] }

        var pool: StringPool?
        var resourceMap: [UInt32] = []
        var elements: [BinaryXMLElement] = []
        var offset = Int(fileHeaderSize)

        while offset + 8 <= reader.count {
            guard let type = reader.u16(offset),
                  let headerSize = reader.u16(offset + 2),
                  let size32 = reader.u32(offset + 4) else { break }
            let size = Int(size32)
            guard size >= 8 else { break }

            switch type {
            case chunkStringPool:
                pool = StringPool(reader: reader, start: offset)
            case chunkResourceMap:
                let count = max(0, (size - Int(headerSize)) / 4)
                var map: [UInt32] = []
                map.reserveCapacity(count)
                for i in 0..<count {
                    guard let id = reader.u32(offset + Int(headerSize) + i * 4) else { break }
                    map.append(id)
                }
                resourceMap = map
            case chunkStartElement:
                if let element = parseElement(reader, offset: offset, headerSize: Int(headerSize),
                                              pool: pool, resourceMap: resourceMap) {
                    elements.append(element)
                }
            default:
                break
            }
            offset += size
        }
        return elements
    }

    private static func parseElement(_ r: ByteReader, offset: Int, headerSize: Int,
                                     pool: StringPool?, resourceMap: [UInt32]) -> BinaryXMLElement? {
        let ext = offset + headerSize
        guard let nameIndex = r.u32(ext + 4),
              let attrStart = r.u16(ext + 8),
              let attrSize = r.u16(ext + 10),
              let attrCount = r.u16(ext + 12),
              attrSize >= 20 else { return nil }

        let name = pool?.string(at: Int(nameIndex)) ?? ""
        var attributes: [BinaryXMLAttribute] = []
        attributes.reserveCapacity(Int(attrCount))

        for i in 0..<Int(attrCount) {
            let a = ext + Int(attrStart) + i * Int(attrSize)
            guard let attrNameIndex = r.u32(a + 4),
                  let rawIndex = r.u32(a + 8),
                  let dataType = r.u8(a + 15),
                  let data = r.u32(a + 16) else { break }
            let attrName = pool?.string(at: Int(attrNameIndex)) ?? ""
            let resId = Int(attrNameIndex) < resourceMap.count ? resourceMap[Int(attrNameIndex)] : 0
            let value = ResValue(dataType: dataType, data: data)
            var text: String?
            if dataType == ResValue.typeString {
                text = pool?.string(at: Int(data))
            }
            if text == nil, rawIndex != 0xFFFF_FFFF {
                text = pool?.string(at: Int(rawIndex))
            }
            attributes.append(BinaryXMLAttribute(name: attrName, resourceId: resId, value: value, string: text))
        }
        return BinaryXMLElement(name: name, attributes: attributes)
    }
}

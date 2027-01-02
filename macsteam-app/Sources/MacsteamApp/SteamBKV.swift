// Reader and writer for Steam's binary KeyValues files used by achievement
// schemas (`UserGameStatsSchema_<app>.bin`) and local stats caches
// (`UserGameStats_<account>_<app>.bin`).
//
// The file is a small typed tree: sections, NUL-terminated strings, int32,
// float, uint64 and int64 values. Keeping the whole tree lets an edit change
// achievement bits without disturbing unrelated stats or a section's order.

import Foundation

indirect enum SteamBKVNode: Equatable {
    case section([SteamBKVPair])
    case string(String)
    /// A string value whose bytes are not valid UTF-8 (some Steam schema text
    /// uses legacy single-byte encodings). Keeping the raw bytes lets a parse
    /// and re-encode round-trip without replacing characters.
    case stringBytes(Data)
    case int32(Int32)
    case float(Float)
    case uint64(UInt64)
    case int64(Int64)

    var pairs: [SteamBKVPair]? {
        if case .section(let pairs) = self { return pairs }
        return nil
    }

    var stringValue: String? {
        switch self {
        case .string(let value):
            return value
        case .stringBytes(let data):
            return String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1)
        default:
            return nil
        }
    }

    var int32Value: Int32? {
        if case .int32(let value) = self { return value }
        return nil
    }

    var floatValue: Float? {
        if case .float(let value) = self { return value }
        return nil
    }

    var uint64Value: UInt64? {
        if case .uint64(let value) = self { return value }
        return nil
    }

    var int64Value: Int64? {
        if case .int64(let value) = self { return value }
        return nil
    }

    func child(_ key: String) -> SteamBKVNode? {
        pairs?.first { $0.key == key }?.value
    }

    mutating func setChild(_ key: String, _ value: SteamBKVNode) {
        var children = pairs ?? []
        if let index = children.firstIndex(where: { $0.key == key }) {
            children[index].value = value
        } else {
            children.append(SteamBKVPair(key: key, value: value))
        }
        self = .section(children)
    }

    mutating func removeChild(_ key: String) {
        guard var children = pairs else { return }
        children.removeAll { $0.key == key }
        self = .section(children)
    }
}

struct SteamBKVPair: Equatable {
    var key: String
    var value: SteamBKVNode
}

struct SteamBKVDocument: Equatable {
    var rootName: String
    var root: SteamBKVNode
}

enum SteamBKVError: LocalizedError {
    case empty
    case truncated
    case unsupportedValueType(UInt8)
    case rootIsNotSection
    case nestingTooDeep

    var errorDescription: String? {
        switch self {
        case .empty: "The Steam data file is empty."
        case .truncated: "The Steam data file ended unexpectedly."
        case .unsupportedValueType(let type):
            "The Steam data file uses an unsupported value type (\(type))."
        case .rootIsNotSection: "The Steam data file does not start with a section."
        case .nestingTooDeep: "The Steam data file is nested too deeply to read."
        }
    }
}

enum SteamBKV {
    private static let endType: UInt8 = 8
    private static let sectionDepthLimit = 96

    static func parse(_ data: Data) throws -> SteamBKVDocument {
        guard !data.isEmpty else { throw SteamBKVError.empty }
        let bytes = [UInt8](data)
        var cursor = Cursor(bytes: bytes)
        let type = try cursor.nextByte()
        guard type == 0 else { throw SteamBKVError.rootIsNotSection }
        let rootName = try cursor.readCString()
        let root = try readSectionBody(&cursor, depth: 1)
        return SteamBKVDocument(rootName: rootName, root: root)
    }

    static func encode(_ document: SteamBKVDocument) -> Data {
        var bytes: [UInt8] = []
        writeNode(name: document.rootName, node: document.root, to: &bytes)
        // Steam expects the closing END of the root followed by one extra END.
        bytes.append(endType)
        return Data(bytes)
    }

    private struct Cursor {
        let bytes: [UInt8]
        var offset = 0

        mutating func nextByte() throws -> UInt8 {
            guard offset < bytes.count else { throw SteamBKVError.truncated }
            defer { offset += 1 }
            return bytes[offset]
        }

        mutating func readCStringBytes() throws -> [UInt8] {
            let start = offset
            while offset < bytes.count, bytes[offset] != 0 { offset += 1 }
            guard offset < bytes.count else { throw SteamBKVError.truncated }
            let value = Array(bytes[start..<offset])
            offset += 1
            return value
        }

        mutating func readCString() throws -> String {
            let raw = try readCStringBytes()
            return String(bytes: raw, encoding: .utf8) ?? String(decoding: raw, as: UTF8.self)
        }

        mutating func readStringNode() throws -> SteamBKVNode {
            let raw = try readCStringBytes()
            if let value = String(bytes: raw, encoding: .utf8) {
                return .string(value)
            }
            return .stringBytes(Data(raw))
        }

        mutating func readUInt32() throws -> UInt32 {
            guard offset + 4 <= bytes.count else { throw SteamBKVError.truncated }
            defer { offset += 4 }
            return UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
        }

        mutating func readUInt64() throws -> UInt64 {
            guard offset + 8 <= bytes.count else { throw SteamBKVError.truncated }
            defer { offset += 8 }
            var value: UInt64 = 0
            for index in (0..<8).reversed() {
                value = (value << 8) | UInt64(bytes[offset + index])
            }
            return value
        }
    }

    private static func readSectionBody(_ cursor: inout Cursor,
                                        depth: Int) throws -> SteamBKVNode {
        guard depth <= sectionDepthLimit else { throw SteamBKVError.nestingTooDeep }
        var children: [SteamBKVPair] = []
        while true {
            let type = try cursor.nextByte()
            if type == endType { return .section(children) }
            let key = try cursor.readCString()
            let value: SteamBKVNode
            switch type {
            case 0:
                value = try readSectionBody(&cursor, depth: depth + 1)
            case 1:
                value = try cursor.readStringNode()
            case 2:
                value = .int32(Int32(bitPattern: try cursor.readUInt32()))
            case 3:
                value = .float(Float(bitPattern: try cursor.readUInt32()))
            case 7:
                value = .uint64(try cursor.readUInt64())
            case 10:
                value = .int64(Int64(bitPattern: try cursor.readUInt64()))
            default:
                throw SteamBKVError.unsupportedValueType(type)
            }
            children.append(SteamBKVPair(key: key, value: value))
        }
    }

    private static func writeNode(name: String, node: SteamBKVNode, to bytes: inout [UInt8]) {
        switch node {
        case .section(let children):
            bytes.append(0)
            writeCString(name, to: &bytes)
            for child in children {
                writeNode(name: child.key, node: child.value, to: &bytes)
            }
            bytes.append(endType)
        case .string(let value):
            bytes.append(1)
            writeCString(name, to: &bytes)
            writeCString(value, to: &bytes)
        case .stringBytes(let raw):
            bytes.append(1)
            writeCString(name, to: &bytes)
            bytes.append(contentsOf: raw)
            bytes.append(0)
        case .int32(let value):
            bytes.append(2)
            writeCString(name, to: &bytes)
            writeUInt32(UInt32(bitPattern: value), to: &bytes)
        case .float(let value):
            bytes.append(3)
            writeCString(name, to: &bytes)
            writeUInt32(value.bitPattern, to: &bytes)
        case .uint64(let value):
            bytes.append(7)
            writeCString(name, to: &bytes)
            writeUInt64(value, to: &bytes)
        case .int64(let value):
            bytes.append(10)
            writeCString(name, to: &bytes)
            writeUInt64(UInt64(bitPattern: value), to: &bytes)
        }
    }

    private static func writeCString(_ string: String, to bytes: inout [UInt8]) {
        bytes.append(contentsOf: string.utf8)
        bytes.append(0)
    }

    private static func writeUInt32(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(value & 0xff))
        bytes.append(UInt8((value >> 8) & 0xff))
        bytes.append(UInt8((value >> 16) & 0xff))
        bytes.append(UInt8((value >> 24) & 0xff))
    }

    private static func writeUInt64(_ value: UInt64, to bytes: inout [UInt8]) {
        for shift in stride(from: 0, to: 64, by: 8) {
            bytes.append(UInt8((value >> shift) & 0xff))
        }
    }
}

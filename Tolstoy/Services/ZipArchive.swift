import Compression
import Foundation

/// A minimal ZIP reader for EPUB files: stored and deflated entries, no ZIP64, no encryption.
/// Uses only Apple's Compression framework, so there is no new dependency.
struct ZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private let data: Data
    private(set) var entries: [String: Entry] = [:]

    /// Largest single file we will inflate, to keep a hostile archive from exhausting memory.
    static let maxEntrySize = 64 * 1024 * 1024

    init?(data: Data) {
        self.data = data
        guard let eocd = Self.findEndOfCentralDirectory(in: data),
              let count = data.uint16LE(at: eocd + 10),
              let cdOffset = data.uint32LE(at: eocd + 16) else { return nil }
        var offset = Int(cdOffset)
        for _ in 0..<Int(count) {
            guard data.uint32LE(at: offset) == 0x0201_4b50,
                  let method = data.uint16LE(at: offset + 10),
                  let compressed = data.uint32LE(at: offset + 20),
                  let uncompressed = data.uint32LE(at: offset + 24),
                  let nameLength = data.uint16LE(at: offset + 28),
                  let extraLength = data.uint16LE(at: offset + 30),
                  let commentLength = data.uint16LE(at: offset + 32),
                  let localOffset = data.uint32LE(at: offset + 42) else { return nil }
            let nameStart = offset + 46
            guard nameStart + Int(nameLength) <= data.count else { return nil }
            let nameData = data.subdata(in: nameStart..<nameStart + Int(nameLength))
            let name = String(decoding: nameData, as: UTF8.self)
            entries[name] = Entry(
                name: name, method: method,
                compressedSize: Int(compressed), uncompressedSize: Int(uncompressed),
                localHeaderOffset: Int(localOffset)
            )
            offset = nameStart + Int(nameLength) + Int(extraLength) + Int(commentLength)
        }
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    func extract(_ name: String) -> Data? {
        guard let entry = entries[name], entry.uncompressedSize <= Self.maxEntrySize else { return nil }
        let o = entry.localHeaderOffset
        guard data.uint32LE(at: o) == 0x0403_4b50,
              let nameLength = data.uint16LE(at: o + 26),
              let extraLength = data.uint16LE(at: o + 28) else { return nil }
        let start = o + 30 + Int(nameLength) + Int(extraLength)
        guard start >= 0, start + entry.compressedSize <= data.count else { return nil }
        let compressed = data.subdata(in: start..<start + entry.compressedSize)
        switch entry.method {
        case 0:
            return compressed
        case 8:
            return Self.inflate(compressed, expectedSize: entry.uncompressedSize)
        default:
            return nil
        }
    }

    static func inflate(_ input: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0 else { return Data() }
        var output = Data(count: expectedSize)
        let written = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                      let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, expectedSize, s, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { return nil }
        return output
    }

    private static func findEndOfCentralDirectory(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let lowest = max(0, data.count - 22 - 65_535)
        var i = data.count - 22
        while i >= lowest {
            if data.uint32LE(at: i) == 0x0605_4b50 { return i }
            i -= 1
        }
        return nil
    }
}

extension Data {
    func uint16LE(at offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= count else { return nil }
        let i = startIndex + offset
        return UInt16(self[i]) | UInt16(self[i + 1]) << 8
    }

    func uint32LE(at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= count else { return nil }
        let i = startIndex + offset
        return UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
    }
}

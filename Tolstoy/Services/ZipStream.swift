import Compression
import Foundation

/// Unzips large archives (an audiobook's zip of MP3s) a piece at a time from disk, so a zip of several hundred MB
/// never has to fit in memory. Stored and deflated entries, ZIP64 included; no encryption. On the phone only.
enum ZipStream {
    struct Entry: Equatable {
        let name: String
        let method: UInt16
        let flags: UInt16
        let compressedSize: UInt64
        let uncompressedSize: UInt64
        let localHeaderOffset: UInt64

        var isDirectory: Bool { name.hasSuffix("/") }
        /// The file name alone, without folders inside the zip.
        var fileName: String { (name as NSString).lastPathComponent }
    }

    enum ZipError: LocalizedError {
        case notAZip, encrypted, unsupported, damaged
        var errorDescription: String? {
            switch self {
            case .notAZip: return "This file isn't a zip archive."
            case .encrypted: return "This zip is password-protected."
            case .unsupported: return "This zip uses a kind of compression Tolstoy can't open."
            case .damaged: return "This zip seems to be damaged or incomplete."
            }
        }
    }

    // MARK: Reading the list of entries

    static func entries(of url: URL) throws -> [Entry] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard size >= 22 else { throw ZipError.notAZip }
        let tailLength = min(size, 22 + 65_535 + 20)
        try handle.seek(toOffset: size - tailLength)
        let tail = try handle.read(upToCount: Int(tailLength)) ?? Data()
        guard let eocd = lastIndex(of: 0x0605_4b50, in: tail) else { throw ZipError.notAZip }

        var count = UInt64(tail.uint16LE(at: eocd + 10) ?? 0)
        var cdSize = UInt64(tail.uint32LE(at: eocd + 12) ?? 0)
        var cdOffset = UInt64(tail.uint32LE(at: eocd + 16) ?? 0)

        // ZIP64: a locator sits just before the end record and points at the ZIP64 end record.
        if count == 0xFFFF || cdSize == 0xFFFF_FFFF || cdOffset == 0xFFFF_FFFF,
           eocd >= 20, tail.uint32LE(at: eocd - 20) == 0x0706_4b50,
           let recordOffset = tail.uint64LE(at: eocd - 20 + 8) {
            try handle.seek(toOffset: recordOffset)
            let record = try handle.read(upToCount: 56) ?? Data()
            guard record.uint32LE(at: 0) == 0x0606_4b50,
                  let c = record.uint64LE(at: 32), let s = record.uint64LE(at: 40), let o = record.uint64LE(at: 48) else {
                throw ZipError.damaged
            }
            count = c; cdSize = s; cdOffset = o
        }
        let (cdEnd, overflow) = cdOffset.addingReportingOverflow(cdSize)
        guard !overflow, cdEnd <= size, cdSize < 256 * 1024 * 1024 else { throw ZipError.damaged }
        try handle.seek(toOffset: cdOffset)
        let directory = try handle.read(upToCount: Int(cdSize)) ?? Data()
        return try parseDirectory(directory, count: count)
    }

    static func parseDirectory(_ data: Data, count: UInt64) throws -> [Entry] {
        var entries: [Entry] = []
        var offset = 0
        for _ in 0..<count {
            guard data.uint32LE(at: offset) == 0x0201_4b50,
                  let flags = data.uint16LE(at: offset + 8),
                  let method = data.uint16LE(at: offset + 10),
                  let compressed32 = data.uint32LE(at: offset + 20),
                  let uncompressed32 = data.uint32LE(at: offset + 24),
                  let nameLength = data.uint16LE(at: offset + 28),
                  let extraLength = data.uint16LE(at: offset + 30),
                  let commentLength = data.uint16LE(at: offset + 32),
                  let local32 = data.uint32LE(at: offset + 42) else { throw ZipError.damaged }
            let nameStart = offset + 46
            let extraStart = nameStart + Int(nameLength)
            guard extraStart + Int(extraLength) <= data.count else { throw ZipError.damaged }
            let name = String(decoding: data.subdata(in: nameStart..<extraStart), as: UTF8.self)

            var compressed = UInt64(compressed32), uncompressed = UInt64(uncompressed32), local = UInt64(local32)
            // ZIP64 extra field (id 1) holds whichever sizes didn't fit, in this order.
            var e = extraStart
            while e + 4 <= extraStart + Int(extraLength) {
                guard let id = data.uint16LE(at: e), let length = data.uint16LE(at: e + 2) else { break }
                if id == 0x0001 {
                    var p = e + 4
                    if uncompressed32 == 0xFFFF_FFFF, let v = data.uint64LE(at: p) { uncompressed = v; p += 8 }
                    if compressed32 == 0xFFFF_FFFF, let v = data.uint64LE(at: p) { compressed = v; p += 8 }
                    if local32 == 0xFFFF_FFFF, let v = data.uint64LE(at: p) { local = v }
                }
                e += 4 + Int(length)
            }
            entries.append(Entry(name: name, method: method, flags: flags, compressedSize: compressed,
                                 uncompressedSize: uncompressed, localHeaderOffset: local))
            offset = extraStart + Int(extraLength) + Int(commentLength)
        }
        return entries
    }

    // MARK: Extracting one entry

    /// Writes one entry to `destination`, reading and inflating it in 256 KB pieces.
    static func extract(_ entry: Entry, from url: URL, to destination: URL) throws {
        guard entry.flags & 0x1 == 0 else { throw ZipError.encrypted }
        guard entry.method == 0 || entry.method == 8 else { throw ZipError.unsupported }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        try input.seek(toOffset: entry.localHeaderOffset)
        let header = try input.read(upToCount: 30) ?? Data()
        guard header.uint32LE(at: 0) == 0x0403_4b50,
              let nameLength = header.uint16LE(at: 26), let extraLength = header.uint16LE(at: 28) else { throw ZipError.damaged }
        let (dataStart, overflow) = entry.localHeaderOffset.addingReportingOverflow(30 + UInt64(nameLength) + UInt64(extraLength))
        guard !overflow else { throw ZipError.damaged }
        try input.seek(toOffset: dataStart)

        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        let piece = 256 * 1024
        var remaining = entry.compressedSize
        if entry.method == 0 {
            while remaining > 0 {
                try autoreleasepool {
                    let chunk = try input.read(upToCount: Int(min(UInt64(piece), remaining))) ?? Data()
                    guard !chunk.isEmpty else { throw ZipError.damaged }
                    try output.write(contentsOf: chunk)
                    remaining -= UInt64(chunk.count)
                }
            }
            return
        }

        // Deflate: Apple's COMPRESSION_ZLIB is raw DEFLATE, which is what zip files hold.
        var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!, dst_size: 0,
                                        src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZipError.unsupported
        }
        defer { compression_stream_destroy(&stream) }
        let outBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: piece)
        defer { outBuffer.deallocate() }
        var written: UInt64 = 0
        var finished = false
        while !finished {
            try autoreleasepool {
                let chunk = remaining > 0 ? (try input.read(upToCount: Int(min(UInt64(piece), remaining))) ?? Data()) : Data()
                if remaining > 0 && chunk.isEmpty { throw ZipError.damaged }
                remaining -= UInt64(chunk.count)
                let flags = remaining == 0 ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
                try chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                    stream.src_ptr = raw.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer<UInt8>(bitPattern: 1)!
                    stream.src_size = chunk.count
                    repeat {
                        stream.dst_ptr = outBuffer
                        stream.dst_size = piece
                        let status = compression_stream_process(&stream, flags)
                        let produced = piece - stream.dst_size
                        if produced > 0 {
                            written += UInt64(produced)
                            // Never write more than the entry says it holds: a damaged zip can't fill the phone.
                            guard written <= entry.uncompressedSize else { throw ZipError.damaged }
                            try output.write(contentsOf: Data(bytes: outBuffer, count: produced))
                        }
                        switch status {
                        case COMPRESSION_STATUS_END: finished = true
                        case COMPRESSION_STATUS_OK: break
                        default: throw ZipError.damaged
                        }
                    } while !finished && (stream.src_size > 0 || (flags != 0 && stream.dst_size == 0))
                }
                if remaining == 0 && !finished && chunk.isEmpty { throw ZipError.damaged }
            }
        }
        guard written == entry.uncompressedSize else { throw ZipError.damaged }
    }

    private static func lastIndex(of signature: UInt32, in data: Data) -> Int? {
        var i = data.count - 22
        while i >= 0 {
            if data.uint32LE(at: i) == signature { return i }
            i -= 1
        }
        return nil
    }
}

extension Data {
    func uint64LE(at offset: Int) -> UInt64? {
        guard let low = uint32LE(at: offset), let high = uint32LE(at: offset + 4) else { return nil }
        return UInt64(low) | UInt64(high) << 32
    }
}

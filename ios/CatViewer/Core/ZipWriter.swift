import Foundation
import zlib

/// Pure-Swift PKZIP writer using STORE (method 0) + hardware-accelerated libz IEEE CRC-32.
/// Comic images (JPEG/PNG/WebP/AVIF) are already compressed, so STORE is optimal and streaming-fast.
enum ZipWriter {
    struct EntryInput: Sendable {
        let filename: String
        let fileURL: URL
    }

    private struct CentralRecord {
        let nameBytes: Data
        let crc32: UInt32
        let size: UInt32
        let localOffset: UInt32
    }

    static func crc32(_ data: Data) -> UInt32 {
        guard !data.isEmpty else { return 0 }
        return data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.bindMemory(to: Bytef.self).baseAddress else { return 0 }
            var crc: uLong = zlib.crc32(0, nil, 0)
            var offset = 0
            let total = rawBuf.count
            let chunkMax = Int(uInt.max)
            while offset < total {
                let len = min(total - offset, chunkMax)
                crc = zlib.crc32(crc, base.advanced(by: offset), uInt(len))
                offset += len
            }
            return UInt32(truncatingIfNeeded: crc)
        }
    }

    static func write(entries: [EntryInput], to destinationURL: URL) throws {
        guard entries.count < Int(UInt16.max),
              entries.allSatisfy({ !$0.filename.isEmpty && $0.filename.utf8.count <= Int(UInt16.max) }) else {
            throw CatError("文件数量或名称超出标准 ZIP 上限。")
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        fm.createFile(atPath: destinationURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destinationURL)
        defer { try? handle.close() }

        var records: [CentralRecord] = []
        var offset: UInt64 = 0

        for entry in entries {
            let data = try Data(contentsOf: entry.fileURL, options: .mappedIfSafe)
            guard data.count <= Int(UInt32.max), offset <= UInt64(UInt32.max) else {
                throw CatError("归档文件超出标准 ZIP 体积上限。")
            }
            let nameBytes = Data(entry.filename.utf8)
            let crc = crc32(data)
            let size = UInt32(data.count)
            let localOffset = UInt32(offset)

            var localHeader = Data()
            localHeader.appendLE(UInt32(0x04034B50)) // Local file header signature
            localHeader.appendLE(UInt16(20))         // Version needed (2.0)
            localHeader.appendLE(UInt16(0x0800))     // UTF-8 filename flag
            localHeader.appendLE(UInt16(0))          // Compression method: STORE
            localHeader.appendLE(UInt16(0))          // Mod time
            localHeader.appendLE(UInt16(0))          // Mod date
            localHeader.appendLE(crc)
            localHeader.appendLE(size)
            localHeader.appendLE(size)
            localHeader.appendLE(UInt16(nameBytes.count))
            localHeader.appendLE(UInt16(0))          // Extra length
            localHeader.append(nameBytes)

            try handle.write(contentsOf: localHeader)
            try handle.write(contentsOf: data)
            offset += UInt64(localHeader.count + data.count)

            records.append(CentralRecord(nameBytes: nameBytes, crc32: crc, size: size, localOffset: localOffset))
        }

        let centralSize = records.reduce(UInt64(0)) { $0 + 46 + UInt64($1.nameBytes.count) }
        guard offset + centralSize + 22 < UInt64(UInt32.max) else {
            throw CatError("归档文件超出标准 ZIP 体积上限。")
        }
        let centralOffset = UInt32(offset)
        var centralData = Data()
        for rec in records {
            centralData.appendLE(UInt32(0x02014B50)) // Central directory header signature
            centralData.appendLE(UInt16(20))         // Version made by
            centralData.appendLE(UInt16(20))         // Version needed
            centralData.appendLE(UInt16(0x0800))     // UTF-8 flag
            centralData.appendLE(UInt16(0))          // STORE
            centralData.appendLE(UInt16(0))          // Mod time
            centralData.appendLE(UInt16(0))          // Mod date
            centralData.appendLE(rec.crc32)
            centralData.appendLE(rec.size)
            centralData.appendLE(rec.size)
            centralData.appendLE(UInt16(rec.nameBytes.count))
            centralData.appendLE(UInt16(0))          // Extra length
            centralData.appendLE(UInt16(0))          // Comment length
            centralData.appendLE(UInt16(0))          // Disk number
            centralData.appendLE(UInt16(0))          // Internal attrs
            centralData.appendLE(UInt32(0))          // External attrs
            centralData.appendLE(rec.localOffset)
            centralData.append(rec.nameBytes)
        }
        try handle.write(contentsOf: centralData)

        var eocd = Data()
        eocd.appendLE(UInt32(0x06054B50))           // End of central directory signature
        eocd.appendLE(UInt16(0))                    // Disk number
        eocd.appendLE(UInt16(0))                    // Disk with central dir
        eocd.appendLE(UInt16(records.count))
        eocd.appendLE(UInt16(records.count))
        eocd.appendLE(UInt32(centralData.count))
        eocd.appendLE(centralOffset)
        eocd.appendLE(UInt16(0))                    // Comment length
        try handle.write(contentsOf: eocd)
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}

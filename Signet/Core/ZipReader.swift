import Compression
import Foundation

/// Minimal read-only ZIP reader (stored + deflate, no ZIP64). Enough to read an IPA.
struct ZipReader {
    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let size: Int
        let headerOffset: Int
    }

    enum Failure: LocalizedError {
        case notZip, zip64, corrupt(String), unsupported(UInt16)
        var errorDescription: String? {
            switch self {
            case .notZip: "This file isn't a valid IPA."
            case .zip64: "IPAs larger than 4 GB aren't supported yet."
            case .corrupt(let what): "The IPA is damaged (\(what))."
            case .unsupported(let m): "The IPA uses an unsupported compression method (\(m))."
            }
        }
    }

    let data: Data
    let entries: [Entry]

    init(url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        self.data = data
        guard data.count >= 22 else { throw Failure.notZip }
        // End-of-central-directory record: search backwards past any comment.
        var eocd = -1
        var i = data.count - 22
        let floor = max(0, data.count - 22 - 65_535)
        while i >= floor {
            if data.u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw Failure.notZip }
        let count = Int(data.u16(eocd + 10))
        let cdOffset = Int(data.u32(eocd + 16))
        if count == 0xFFFF || cdOffset == 0xFFFF_FFFF { throw Failure.zip64 }

        var list: [Entry] = []
        list.reserveCapacity(count)
        var p = cdOffset
        for _ in 0..<count {
            guard p + 46 <= data.count, data.u32(p) == 0x0201_4b50 else { throw Failure.corrupt("directory") }
            let nameLen = Int(data.u16(p + 28)), extraLen = Int(data.u16(p + 30)), commentLen = Int(data.u16(p + 32))
            guard p + 46 + nameLen <= data.count else { throw Failure.corrupt("name") }
            let name = String(decoding: data.subdata(in: p + 46..<p + 46 + nameLen), as: UTF8.self)
            list.append(Entry(name: name, method: data.u16(p + 10),
                              compressedSize: Int(data.u32(p + 20)), size: Int(data.u32(p + 24)),
                              headerOffset: Int(data.u32(p + 42))))
            p += 46 + nameLen + extraLen + commentLen
        }
        entries = list
    }

    func read(_ entry: Entry, limit: Int = 32 << 20) throws -> Data {
        guard entry.size <= limit else { throw Failure.corrupt("oversized entry") }
        let h = entry.headerOffset
        guard h + 30 <= data.count, data.u32(h) == 0x0403_4b50 else { throw Failure.corrupt("header") }
        let start = h + 30 + Int(data.u16(h + 26)) + Int(data.u16(h + 28))
        guard start + entry.compressedSize <= data.count else { throw Failure.corrupt("payload") }
        let payload = data.subdata(in: start..<start + entry.compressedSize)
        switch entry.method {
        case 0: return payload
        case 8:
            if entry.size == 0 { return Data() }
            var out = Data(count: entry.size)
            let written = out.withUnsafeMutableBytes { dst in
                payload.withUnsafeBytes { src in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, entry.size,
                                              src.bindMemory(to: UInt8.self).baseAddress!, payload.count,
                                              nil, COMPRESSION_ZLIB)
                }
            }
            guard written == entry.size else { throw Failure.corrupt("inflate") }
            return out
        default: throw Failure.unsupported(entry.method)
        }
    }
}

private extension Data {
    func u16(_ o: Int) -> UInt16 { UInt16(self[startIndex + o]) | UInt16(self[startIndex + o + 1]) << 8 }
    func u32(_ o: Int) -> UInt32 { UInt32(u16(o)) | UInt32(u16(o + 2)) << 16 }
}

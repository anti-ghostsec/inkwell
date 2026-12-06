// A comic book (.cbz: a zip of pictures), read in place, as Inkwell for
// Android reads it. It's never unpacked to storage: each page is unpacked
// in memory when it's shown, and a page that would unpack past 256 MB (a
// "zip bomb") stops there. The pages are its pictures in the order people
// count; the hidden files Macs add are skipped.

import Compression
import CryptoKit
import Foundation

/// Names as people count: "page2" before "page10", capitals or not. Runs of
/// digits compare as numbers (leading zeros don't count); ties fall back to
/// the plain order, so no two different names are ever "the same".
enum Natural {
    static func less(_ a: String, _ b: String) -> Bool { compare(a, b) < 0 }

    static func compare(_ a: String, _ b: String) -> Int {
        let x = Array(a.unicodeScalars), y = Array(b.unicodeScalars)
        func digit(_ c: Unicode.Scalar) -> Bool { c.value >= 48 && c.value <= 57 }
        var i = 0, j = 0
        while i < x.count && j < y.count {
            if digit(x[i]) && digit(y[j]) {
                var ei = i, ej = j
                while ei < x.count && digit(x[ei]) { ei += 1 }
                while ej < y.count && digit(y[ej]) { ej += 1 }
                var si = i, sj = j
                while si < ei && x[si] == "0" { si += 1 }
                while sj < ej && y[sj] == "0" { sj += 1 }
                // More digits is a bigger number; then digit by digit.
                if ei - si != ej - sj { return (ei - si) < (ej - sj) ? -1 : 1 }
                for k in 0..<(ei - si) where x[si + k] != y[sj + k] {
                    return x[si + k].value < y[sj + k].value ? -1 : 1
                }
                i = ei
                j = ej
            } else {
                let l = lower(x[i]), r = lower(y[j])
                if l != r { return l < r ? -1 : 1 }
                i += 1
                j += 1
            }
        }
        let rest = (x.count - i) - (y.count - j)
        if rest != 0 { return rest < 0 ? -1 : 1 }
        return a == b ? 0 : (a < b ? -1 : 1)
    }

    private static func lower(_ c: Unicode.Scalar) -> UInt32 {
        String(c).lowercased().unicodeScalars.first?.value ?? c.value
    }
}

/// Bytes read where they lie: only the parts asked for are ever read.
final class Source {
    private let handle: FileHandle?
    private let bytes: Data?
    let size: UInt64

    init?(url: URL) {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        handle = h
        bytes = nil
        size = h.seekToEndOfFile()
    }

    init(data: Data) {
        handle = nil
        bytes = data
        size = UInt64(data.count)
    }

    deinit { try? handle?.close() }

    func read(_ pos: UInt64, _ len: Int) -> Data? {
        guard len >= 0, pos <= size, UInt64(len) <= size - pos else { return nil }
        if let b = bytes { return b.subdata(in: Int(pos)..<Int(pos) + len) }
        guard let h = handle else { return nil }
        h.seek(toFileOffset: pos)
        let d = h.readData(ofLength: len)
        return d.count == len ? d : nil
    }
}

private extension Data {
    func u16(_ i: Int) -> Int { Int(self[startIndex + i]) | Int(self[startIndex + i + 1]) << 8 }
    func u32(_ i: Int) -> UInt64 { UInt64(u16(i)) | UInt64(u16(i + 2)) << 16 }
    func u64(_ i: Int) -> UInt64 { u32(i) | u32(i + 4) << 32 }
}

final class Cbz {
    struct Page {
        let name: String
        let method: Int
        let compressed: UInt64
        let size: UInt64
        let header: UInt64
        /// The name without the folders inside the comic.
        var title: String { name.split(separator: "/").last.map(String.init) ?? name }
    }

    /// The most one page may unpack to.
    static let maxPageBytes: UInt64 = 256 << 20
    static let pictures: Set<String> = ["png", "jpg", "jpeg", "bmp", "webp", "gif", "avif", "heic", "heif"]

    static func isPicture(_ name: String) -> Bool { pictures.contains((name as NSString).pathExtension.lowercased()) }

    private let src: Source
    let pages: [Page]
    /// What tells this comic from others, whatever it's called or wherever
    /// it is: a SHA-256 of its table of contents and its size. Never stored
    /// as it is (Library keys it first).
    let id: Data

    private init(src: Source, pages: [Page], id: Data) {
        self.src = src
        self.pages = pages
        self.id = id
    }

    /// The comic at `url`, or nil if it isn't a zip with pictures in it.
    static func open(_ url: URL) -> Cbz? {
        guard let s = Source(url: url) else { return nil }
        return parse(s)
    }

    static func open(data: Data) -> Cbz? { parse(Source(data: data)) }

    private static func parse(_ src: Source) -> Cbz? {
        // The end record is in the last 22 bytes, or before a comment of up to 64 KB.
        let tailLen = Int(min(src.size, 65557))
        guard tailLen >= 22, let tail = src.read(src.size - UInt64(tailLen), tailLen) else { return nil }
        var e = tailLen - 22
        while e >= 0 && tail.u32(e) != 0x06054b50 { e -= 1 }
        guard e >= 0 else { return nil }
        var cdSize = tail.u32(e + 12)
        var cdAt = tail.u32(e + 16)
        if cdSize == 0xFFFFFFFF || cdAt == 0xFFFFFFFF {
            // ZIP64 (a comic over 4 GB): the real numbers are in a record the locator points to.
            let loc = e - 20
            guard loc >= 0, tail.u32(loc) == 0x07064b50, let rec = src.read(tail.u64(loc + 8), 56), rec.u32(0) == 0x06064b50 else { return nil }
            cdSize = rec.u64(40)
            cdAt = rec.u64(48)
        }
        guard cdSize <= 64 << 20, cdAt <= src.size, cdSize <= src.size - cdAt, let cd = src.read(cdAt, Int(cdSize)) else { return nil }
        var pages: [Page] = []
        var p = 0
        while p + 46 <= cd.count && cd.u32(p) == 0x02014b50 {
            let flags = cd.u16(p + 8)
            let method = cd.u16(p + 10)
            var compressed = cd.u32(p + 20)
            var size = cd.u32(p + 24)
            let nameLen = cd.u16(p + 28), extraLen = cd.u16(p + 30), commentLen = cd.u16(p + 32)
            var header = cd.u32(p + 42)
            guard p + 46 + nameLen + extraLen <= cd.count else { break }
            let raw = cd.subdata(in: (cd.startIndex + p + 46)..<(cd.startIndex + p + 46 + nameLen))
            let name = (flags & 0x800 != 0 ? String(data: raw, encoding: .utf8) : String(data: raw, encoding: .isoLatin1)) ?? ""
            // ZIP64's own sizes and place, for those too big for the plain fields.
            var x = p + 46 + nameLen
            let xEnd = x + extraLen
            while x + 4 <= xEnd {
                let id = cd.u16(x), len = cd.u16(x + 2)
                let fieldEnd = min(x + 4 + len, xEnd)
                if id == 1 {
                    var f = x + 4
                    if size == 0xFFFFFFFF && f + 8 <= fieldEnd { size = cd.u64(f); f += 8 }
                    if compressed == 0xFFFFFFFF && f + 8 <= fieldEnd { compressed = cd.u64(f); f += 8 }
                    if header == 0xFFFFFFFF && f + 8 <= fieldEnd { header = cd.u64(f) }
                }
                x += 4 + len
            }
            p += 46 + nameLen + extraLen + commentLen
            let base = name.split(separator: "/").last.map(String.init) ?? ""
            let locked = flags & 1 != 0
            // Not folders, nor the hidden "._page.jpg" twins Macs add, nor locked pages.
            if !name.hasSuffix("/") && !base.hasPrefix(".") && !name.hasPrefix("__MACOSX/") && !locked && isPicture(base) {
                pages.append(Page(name: name, method: method, compressed: compressed, size: size, header: header))
            }
        }
        guard !pages.isEmpty else { return nil }
        pages.sort { Natural.less($0.name, $1.name) }
        var hash = SHA256()
        hash.update(data: cd)
        var big = src.size.bigEndian
        hash.update(data: Data(bytes: &big, count: 8))
        return Cbz(src: src, pages: pages, id: Data(hash.finalize()))
    }

    /// One page unpacked in memory: nil if it's damaged, or would unpack past `maxPageBytes`.
    func read(_ page: Page) -> Data? {
        guard page.size <= Self.maxPageBytes, let lh = src.read(page.header, 30), lh.u32(0) == 0x04034b50 else { return nil }
        let data = page.header + 30 + UInt64(lh.u16(26)) + UInt64(lh.u16(28))
        guard data <= src.size, page.compressed <= src.size - data else { return nil }
        switch page.method {
        case 0:
            guard page.compressed <= Self.maxPageBytes else { return nil }
            return src.read(data, Int(page.compressed))
        case 8:
            return inflate(data, page.compressed)
        default:
            return nil
        }
    }

    /// The size a page claims can be a lie: unpacking stops past the cap,
    /// whatever it said.
    private func inflate(_ at: UInt64, _ compressed: UInt64) -> Data? {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        // Apple's ZLIB is raw deflate, as zips have it.
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return nil }
        defer { compression_stream_destroy(stream) }
        let chunk = 64 * 1024
        let output = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { output.deallocate() }
        var out = Data()
        var pos = at
        let end = at + compressed
        var input = Data()
        stream.pointee.src_size = 0
        stream.pointee.dst_ptr = output
        stream.pointee.dst_size = chunk
        while true {
            var flags: Int32 = 0
            if stream.pointee.src_size == 0 {
                let n = Int(min(UInt64(chunk), end - pos))
                if n > 0 {
                    guard let more = src.read(pos, n) else { return nil }
                    pos += UInt64(n)
                    input = more
                } else {
                    input = Data()
                    flags = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)
                }
            }
            let status: compression_status = input.withUnsafeBytes { raw -> compression_status in
                if stream.pointee.src_size == 0 {
                    stream.pointee.src_ptr = raw.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(output)
                    stream.pointee.src_size = raw.count
                } else if let base = raw.bindMemory(to: UInt8.self).baseAddress {
                    // The rest of the same input: where the stream left off in it.
                    stream.pointee.src_ptr = base + (raw.count - stream.pointee.src_size)
                }
                return compression_stream_process(stream, flags)
            }
            let made = chunk - stream.pointee.dst_size
            if made > 0 {
                out.append(output, count: made)
                if UInt64(out.count) > Self.maxPageBytes { return nil }
                stream.pointee.dst_ptr = output
                stream.pointee.dst_size = chunk
            }
            switch status {
            case COMPRESSION_STATUS_END: return out
            case COMPRESSION_STATUS_OK:
                if flags != 0 && made == 0 { return nil }
            default: return nil
            }
        }
    }
}

/// Pictures into a comic book (.cbz), as FerroOS's Files does: stored as
/// they are (pictures are squeezed already), in the order given, each under
/// its name alone, every page dated 1 January 1980 (zip's first day) so no
/// dates from the phone go with it.
enum MakeComic {
    struct Cancelled: Error {}

    /// "Name.cbz", or "Name (2).cbz" and on if that's taken.
    static func freeName(_ taken: Set<String>, _ stem: String) -> String {
        let lower = Set(taken.map { $0.lowercased() })
        var n = 1
        while true {
            let name = n == 1 ? "\(stem).cbz" : "\(stem) (\(n)).cbz"
            if !lower.contains(name.lowercased()) { return name }
            n += 1
        }
    }

    /// A name a file can have: no slashes or other characters folders refuse.
    static func safeStem(_ name: String) -> String {
        let bad = Set("/\\:*?\"<>|")
        var s = String(name.map { bad.contains($0) || $0.isNewline || ($0.asciiValue.map { $0 < 32 } ?? false) ? "_" : $0 })
        s = s.trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst() }
        s = String(s.prefix(120))
        return s.isEmpty ? "Comic" : s
    }

    /// Writes `pages` (name, bytes) into `out` as a comic.
    static func write(to out: FileHandle, _ pages: [(String, () throws -> Data)], cancelled: () -> Bool = { false },
                      progress: (Int) -> Void = { _ in }) throws {
        var central = Data()
        var offset: UInt64 = 0
        var used = Set<String>()
        var count = 0
        func le16(_ v: Int) -> Data { Data([UInt8(v & 0xff), UInt8((v >> 8) & 0xff)]) }
        func le32(_ v: UInt64) -> Data { le16(Int(v & 0xffff)) + le16(Int((v >> 16) & 0xffff)) }
        // 1 January 1980, 00:00: date 0x0021, time 0.
        let time = le16(0), date = le16(0x21)
        for (i, (rawName, read)) in pages.enumerated() {
            if cancelled() { throw Cancelled() }
            let data = try read()
            guard UInt64(data.count) < 0xFFFFFFFF, offset < 0xFFFFFFFF else { throw CocoaError(.fileWriteUnknown) }
            // Two pages can't share a name in one comic.
            var name = rawName.split(separator: "/").last.map(String.init) ?? "page"
            if name.isEmpty { name = "page" }
            if used.contains(name.lowercased()) {
                let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
                var n = 2
                while used.contains("\(stem) (\(n)).\(ext)".lowercased()) { n += 1 }
                name = "\(stem) (\(n)).\(ext)"
            }
            used.insert(name.lowercased())
            let nameBytes = Data(name.utf8)
            let crc = CRC32.of(data)
            let size = le32(UInt64(data.count))
            var local = le32(0x04034b50) + le16(20) + le16(0x800) + le16(0) + time + date
            local += le32(UInt64(crc)) + size + size + le16(nameBytes.count) + le16(0) + nameBytes
            out.write(local)
            out.write(data)
            var entry = le32(0x02014b50) + le16(20) + le16(20) + le16(0x800) + le16(0) + time + date
            entry += le32(UInt64(crc)) + size + size + le16(nameBytes.count) + le16(0) + le16(0) + le16(0) + le16(0)
            entry += le32(0) + le32(offset) + nameBytes
            central += entry
            offset += UInt64(local.count + data.count)
            count += 1
            progress(i + 1)
        }
        guard count < 0xFFFF else { throw CocoaError(.fileWriteUnknown) }
        out.write(central)
        let end = le32(0x06054b50) + le16(0) + le16(0) + le16(count) + le16(count) + le32(UInt64(central.count)) + le32(offset) + le16(0)
        out.write(end)
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func of(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        data.withUnsafeBytes { raw in
            for b in raw.bindMemory(to: UInt8.self) { c = table[Int((c ^ UInt32(b)) & 0xff)] ^ (c >> 8) }
        }
        return c ^ 0xFFFFFFFF
    }
}

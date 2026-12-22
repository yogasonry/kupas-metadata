import Foundation
import ImageIO

struct CleanError: LocalizedError {
    let msg: String
    init(_ m: String) { msg = m }
    var errorDescription: String? { msg }
}

/// Removes metadata at container level. Compressed pixel data is copied untouched.
enum PhotoCleaner {
    static let extensions: Set<String> = ["jpg", "jpeg", "png", "webp", "heic", "heif", "avif"]

    static func clean(_ src: URL, to dst: URL) throws {
        let b = [UInt8](try Data(contentsOf: src))
        guard b.count > 16 else { throw CleanError("File kosong atau rusak") }
        let orient = orientation(Data(b))
        let out: [UInt8]
        if b[0] == 0xFF && b[1] == 0xD8 { out = try jpeg(b, orient) }
        else if Array(b[0..<8]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] { out = try png(b, orient) }
        else if tag(b, 0) == "RIFF" && tag(b, 8) == "WEBP" { out = try webp(b, orient) }
        else if tag(b, 4) == "ftyp" { out = try heif(b) }
        else { throw CleanError("Format foto tidak dikenali") }

        let data = Data(out)
        guard let s1 = size(Data(b)), let s2 = size(data), s1 == s2 else {
            throw CleanError("Hasil tidak lolos pemeriksaan, salinan dibatalkan")
        }
        for m in ["c2pa.claim", "c2pa.assertions", "c2pa.signature", "http://ns.adobe.com/xap/1.0/\0"] {
            if data.range(of: Data(m.utf8)) != nil { throw CleanError("Masih ada metadata tersisa, salinan dibatalkan") }
        }
        try data.write(to: dst, options: .withoutOverwriting)
    }

    // MARK: helpers
    static func tag(_ b: [UInt8], _ i: Int) -> String {
        i >= 0 && i + 4 <= b.count ? String(decoding: b[i..<i+4], as: UTF8.self) : ""
    }
    static func be(_ b: [UInt8], _ i: Int, _ n: Int) throws -> Int {
        guard i >= 0, n <= 8, i + n <= b.count else { throw CleanError("Struktur file rusak") }
        var v: UInt64 = 0
        for k in 0..<n { v = v << 8 | UInt64(b[i+k]) }
        guard v < UInt64(1) << 48 else { throw CleanError("Struktur file rusak") }
        return Int(v)
    }
    static func be32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 255), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)] }

    static func orientation(_ d: Data) -> Int {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] else { return 1 }
        return p[kCGImagePropertyOrientation] as? Int ?? 1
    }
    static func size(_ d: Data) -> [Int]? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil),
              let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        return [i.width, i.height]
    }
    /// Smallest valid TIFF block: orientation only, so the photo is not displayed sideways.
    static func orientationTIFF(_ o: Int) -> [UInt8] {
        [0x4D, 0x4D, 0, 42, 0, 0, 0, 8, 0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, UInt8(o), 0, 0, 0, 0, 0, 0]
    }

    // MARK: JPEG
    static func jpeg(_ b: [UInt8], _ orient: Int) throws -> [UInt8] {
        var out: [UInt8] = [0xFF, 0xD8]; out.reserveCapacity(b.count)
        var i = 2, wroteOrient = orient == 1
        func orientSeg() -> [UInt8] {
            let p = Array("Exif\0\0".utf8) + orientationTIFF(orient)
            return [0xFF, 0xE1, 0, UInt8(p.count + 2)] + p
        }
        while i + 1 < b.count {
            guard b[i] == 0xFF else { throw CleanError("Struktur JPEG rusak") }
            let m = b[i+1]
            if m == 0xFF { i += 1; continue }
            if m == 0xD9 { return out + [0xFF, 0xD9] }          // anything after the end is dropped
            let len = try be(b, i + 2, 2), end = i + 2 + len
            guard len >= 2, end <= b.count else { throw CleanError("Struktur JPEG rusak") }
            let body = b[(i+4)..<end]
            var keep = true
            switch m {
            case 0xE0: keep = body.starts(with: Array("JFIF\0".utf8))
            case 0xE2: keep = body.starts(with: Array("ICC_PROFILE\0".utf8))
            case 0xEE: keep = body.starts(with: Array("Adobe".utf8))
            case 0xE1, 0xE3...0xED, 0xEF, 0xFE: keep = false
            default: break
            }
            if !wroteOrient && m != 0xE0 { out += orientSeg(); wroteOrient = true }
            if keep { out += b[i..<end] }
            i = end
            if m == 0xDA {                                       // compressed scan data
                let start = i
                while i + 1 < b.count, !(b[i] == 0xFF && b[i+1] != 0 && !(0xD0...0xD7).contains(b[i+1]) && b[i+1] != 0xFF) { i += 1 }
                out += b[start..<min(i, b.count)]
            }
        }
        throw CleanError("JPEG tidak lengkap")
    }

    // MARK: PNG
    static let pngKeep: Set<String> = ["IHDR", "PLTE", "IDAT", "IEND", "tRNS", "iCCP", "sRGB", "gAMA", "cHRM", "cICP",
                                       "mDCV", "cLLI", "sBIT", "bKGD", "pHYs", "acTL", "fcTL", "fdAT"]
    static func png(_ b: [UInt8], _ orient: Int) throws -> [UInt8] {
        var out = Array(b[0..<8]); out.reserveCapacity(b.count)
        var i = 8
        while i < b.count {
            let len = try be(b, i, 4), end = i + 12 + len, t = tag(b, i + 4)
            guard end <= b.count else { throw CleanError("Struktur PNG rusak") }
            if pngKeep.contains(t) { out += b[i..<end] }
            if t == "IHDR" && orient != 1 {
                let body = Array("eXIf".utf8) + orientationTIFF(orient)
                out += be32(body.count - 4) + body + be32(Int(crc(body)))
            }
            if t == "IEND" { return out }
            i = end
        }
        throw CleanError("PNG tidak lengkap")
    }
    static func crc(_ d: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for x in d { c ^= UInt32(x); for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 } }
        return ~c
    }

    // MARK: WebP
    static func webp(_ b: [UInt8], _ orient: Int) throws -> [UInt8] {
        func le(_ v: Int) -> [UInt8] { be32(v).reversed() }
        var body = Array("WEBP".utf8), i = 12, extended = false
        while i + 8 <= b.count {
            let len = Int(b[i+4]) | Int(b[i+5]) << 8 | Int(b[i+6]) << 16 | Int(b[i+7]) << 24
            let end = i + 8 + len
            guard end <= b.count else { throw CleanError("Struktur WebP rusak") }
            let t = tag(b, i)
            if ["VP8 ", "VP8L", "VP8X", "ALPH", "ANIM", "ANMF", "ICCP"].contains(t) {
                var c = Array(b[i..<end])
                if t == "VP8X", c.count > 8 {
                    extended = true
                    c[8] &= ~0x0C                                // clear EXIF and XMP flags
                    if orient != 1 { c[8] |= 0x08 }
                }
                body += c
                if len % 2 == 1 { body.append(0) }
            }
            i = end + len % 2
        }
        if extended && orient != 1 {
            let e = orientationTIFF(orient)
            body += Array("EXIF".utf8) + le(e.count) + e
        }
        return Array("RIFF".utf8) + le(body.count) + body
    }

    // MARK: HEIC / HEIF / AVIF — metadata is blanked in place so every offset stays valid
    struct Box { let type: String; let start: Int; let body: Int; let end: Int }
    static func boxes(_ b: [UInt8], _ from: Int, _ to: Int) throws -> [Box] {
        var r: [Box] = [], i = from
        while i + 8 <= to {
            var n = try be(b, i, 4), h = 8
            if n == 1 { n = try be(b, i + 8, 8); h = 16 } else if n == 0 { n = to - i }
            guard n >= h, i + n <= to else { throw CleanError("Struktur HEIC/AVIF rusak") }
            r.append(Box(type: tag(b, i + 4), start: i, body: i + h, end: i + n)); i += n
        }
        return r
    }
    static func heif(_ src: [UInt8]) throws -> [UInt8] {
        var b = src
        func wipe(_ s: Int, _ e: Int) throws {
            guard s >= 0, s <= e, e <= b.count else { throw CleanError("Struktur HEIC/AVIF rusak") }
            for k in s..<e { b[k] = 0 }
        }
        let top = try boxes(src, 0, src.count)
        guard let meta = top.first(where: { $0.type == "meta" }) else { throw CleanError("Varian HEIC/AVIF ini belum didukung") }
        func free(_ x: Box) throws { b.replaceSubrange((x.start+4)..<(x.start+8), with: Array("free".utf8)); try wipe(x.body, x.end) }
        func scrub(_ x: Box) throws {                            // moving AVIF/HEIC: dates and user data
            for y in try boxes(src, x.body, x.end) {
                switch y.type {
                case "udta", "meta", "uuid": try free(y)
                case "mvhd", "tkhd", "mdhd": try wipe(y.body + 4, y.body + (try be(src, y.body, 1) == 1 ? 20 : 12))
                case "trak", "mdia": try scrub(y)
                default: break
                }
            }
        }
        // Phones append private data after the picture (Samsung sefd, motion photos), so only known boxes stay.
        for x in top {
            if !["ftyp", "styp", "meta", "moov", "moof", "mdat", "mfra", "sidx", "ssix", "prft", "wide", "pdin"].contains(x.type) { try free(x) }
            else if x.type == "moov" { try scrub(x) }
        }
        let kids = try boxes(src, meta.body + 4, meta.end)
        var targets = Set<Int>(), exif = Set<Int>()
        if let iinf = kids.first(where: { $0.type == "iinf" }) {
            let first = iinf.body + 4 + (src[iinf.body] == 0 ? 2 : 4)
            for e in try boxes(src, first, iinf.end) where e.type == "infe" {
                let v = src[e.body], w = v == 3 ? 4 : 2
                guard v >= 2 else { continue }
                if ["Exif", "mime", "uri "].contains(tag(src, e.body + 4 + w + 2)) {
                    let id = try be(src, e.body + 4, w)
                    targets.insert(id)
                    if tag(src, e.body + 4 + w + 2) == "Exif" { exif.insert(id) }
                }
            }
        }
        guard !targets.isEmpty else { return b }
        guard let iloc = kids.first(where: { $0.type == "iloc" }) else { throw CleanError("Struktur HEIC/AVIF rusak") }
        let idat = kids.first(where: { $0.type == "idat" })
        var p = iloc.body
        let v = src[p]; p += 4
        func take(_ n: Int) throws -> Int { defer { p += n }; return n == 0 ? 0 : try be(src, p, n) }
        let s1 = try take(1), s2 = try take(1)
        let offN = s1 >> 4, lenN = s1 & 15, baseN = s2 >> 4, idxN = v > 0 ? s2 & 15 : 0
        for _ in 0..<(try take(v < 2 ? 2 : 4)) {
            let id = try take(v < 2 ? 2 : 4)
            let method = v > 0 ? try take(2) & 15 : 0
            _ = try take(2)
            let base = try take(baseN)
            for _ in 0..<(try take(2)) {
                _ = try take(idxN)
                let off = try take(offN), len = try take(lenN)
                guard targets.contains(id) else { continue }
                guard method < 2, len > 0 else { throw CleanError("Varian HEIC/AVIF ini belum didukung") }
                var s = base + off
                if method == 1 { guard let d = idat else { throw CleanError("Struktur HEIC/AVIF rusak") }; s += d.body }
                try wipe(s, s + len)
                // Strict readers reject an all-zero EXIF block, so leave a valid empty one.
                let blank = [0, 0, 0, 0] + orientationTIFF(1)
                if exif.contains(id), len >= blank.count { b.replaceSubrange(s..<(s + blank.count), with: blank) }
                if !exif.contains(id) { for k in s..<(s + len) { b[k] = 0x20 } }
            }
        }
        return b
    }
}

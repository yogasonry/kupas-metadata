import Foundation
import JavaScriptCore

/// What the metadata gives away: traces of AI tools, and other private data.
struct Found: Decodable { let ai: [String]; let data: [String]; let rows: [[String]] }

/// Runs the same engine as the browser and Windows versions (core.js), so no extra software is needed.
enum Engine {
    // Minimal Blob and TextDecoder on top of native file reads. Large files are never loaded whole.
    static let shim = """
    class Blob {
      constructor(parts = [], o = {}) { this.p = []; this.type = o.type || '';
        for (const x of parts) { if (x instanceof Blob) this.p.push(...x.p); else if (x.length) this.p.push({ b: x, n: x.length }); }
        this.size = this.p.reduce((a, x) => a + x.n, 0); }
      static file(n) { const f = new Blob(); f.p = [{ o: 0, n }]; f.size = n; return f; }
      slice(s = 0, e = this.size) { const r = new Blob(); let at = 0; e = Math.min(e, this.size);
        for (const x of this.p) { const a = Math.max(s, at), z = Math.min(e, at + x.n);
          if (a < z) r.p.push(x.b ? { b: x.b.subarray(a - at, z - at), n: z - a } : { o: x.o + a - at, n: z - a });
          at += x.n; if (at >= e) break; }
        r.size = r.p.reduce((a, x) => a + x.n, 0); return r; }
      async arrayBuffer() { if (this.p.length === 1 && !this.p[0].b) return __read(this.p[0].o, this.size);
        const r = new Uint8Array(this.size); let at = 0;
        for (const x of this.p) { r.set(x.b || new Uint8Array(__read(x.o, x.n)), at); at += x.n; } return r.buffer; }
    }
    class TextDecoder { constructor(l) { this.wide = l === 'utf-8'; } decode(u) { return (this.wide ? __utf8 : __latin1)(u.slice()); } }
    function __run(size, name, keep) { MetaClean.clean(Blob.file(size), name, keep).then(o => { for (const x of o.p) x.b ? __bytes(x.b.slice()) : __copy(x.o, x.n); __done(''); }).catch(e => __done(String(e && e.message || e))); }
    function __look(size, name) { MetaClean.inspect(Blob.file(size), name).then(r => { __found(JSON.stringify(r)); __done(''); }).catch(e => __done(String(e && e.message || e))); }
    """

    static func clean(_ src: URL, to dst: URL, keep: [String]) throws {
        guard FileManager.default.createFile(atPath: dst.path, contents: nil) else { throw CleanError("Tidak bisa menulis di folder ini") }
        do { let output = try FileHandle(forWritingTo: dst); defer { try? output.close() }; _ = try run("__run", src, output, keep) }
        catch { try? FileManager.default.removeItem(at: dst); throw error }
    }
    /// Reads photos and videos alike; the file is not changed.
    static func inspect(_ src: URL) throws -> Found { try JSONDecoder().decode(Found.self, from: Data(run("__look", src, nil).utf8)) }

    private static func run(_ job: String, _ src: URL, _ output: FileHandle?, _ keep: [String] = []) throws -> String {
        guard let core = Bundle.main.url(forResource: "core", withExtension: "js"),
              let engine = try? String(contentsOf: core, encoding: .utf8), let ctx = JSContext() else { throw CleanError("Aplikasi tidak lengkap, pasang ulang") }
        let input = try FileHandle(forReadingFrom: src); defer { try? input.close() }
        let size = try input.seekToEnd()
        var problem: String?, ioError: Error?, result = ""

        func load(_ offset: Double, _ count: Double) throws -> Data {
            try input.seek(toOffset: UInt64(offset))
            let d = try input.read(upToCount: Int(count)) ?? Data()
            guard d.count == Int(count) else { throw CleanError("File tidak terbaca lengkap") }
            return d
        }
        func data(_ v: JSValue) -> Data {
            let c = ctx.jsGlobalContextRef, o = JSValueToObject(c, v.jsValueRef, nil), n = JSObjectGetTypedArrayByteLength(c, o, nil)
            guard n > 0, let p = JSObjectGetTypedArrayBytesPtr(c, o, nil) else { return Data() }
            return Data(bytes: p, count: n)
        }
        func stop(_ e: Error) { ioError = ioError ?? e; ctx.exception = JSValue(newErrorFromMessage: e.localizedDescription, in: ctx) }

        func buffer(_ d: Data) -> JSValue? {
            let m = UnsafeMutableRawPointer.allocate(byteCount: max(1, d.count), alignment: 16); d.copyBytes(to: m.assumingMemoryBound(to: UInt8.self), count: d.count)
            return JSValue(jsValueRef: JSObjectMakeArrayBufferWithBytesNoCopy(ctx.jsGlobalContextRef, m, d.count, { p, _ in p?.deallocate() }, nil, nil), in: ctx)
        }
        let read: @convention(block) (Double, Double) -> JSValue? = { o, n in
            autoreleasepool {
                do {
                    return buffer(try load(o, n))
                } catch { stop(error); return nil }
            }
        }
        let latin1: @convention(block) (JSValue) -> String = { v in autoreleasepool { String(data: data(v), encoding: .isoLatin1) ?? "" } }
        let utf8: @convention(block) (JSValue) -> String = { v in autoreleasepool { String(decoding: data(v), as: UTF8.self) } }
        // zlib is raw deflate with a two-byte header and a checksum
        let inflate: @convention(block) (JSValue) -> JSValue? = { v in
            let d = data(v)
            guard d.count > 6, let r = try? (d.subdata(in: 2..<d.count) as NSData).decompressed(using: .zlib) else { ctx.exception = JSValue(newErrorFromMessage: "zlib", in: ctx); return nil }
            return buffer(r as Data)
        }
        let deflate: @convention(block) (JSValue) -> JSValue? = { v in
            let d = data(v); var a: UInt32 = 1, b: UInt32 = 0
            for x in d { a = (a + UInt32(x)) % 65521; b = (b + a) % 65521 }
            guard let r = try? (d as NSData).compressed(using: .zlib) else { ctx.exception = JSValue(newErrorFromMessage: "zlib", in: ctx); return nil }
            let s = b << 16 | a
            return buffer(Data([0x78, 0x9C]) + (r as Data) + Data([24, 16, 8, 0].map { UInt8(s >> $0 & 255) }))
        }
        let bytes: @convention(block) (JSValue) -> Void = { v in autoreleasepool { do { try output?.write(contentsOf: data(v)) } catch { stop(error) } } }
        let copy: @convention(block) (Double, Double) -> Void = { o, n in
            var at = o, left = n
            while left > 0, ioError == nil {
                autoreleasepool {
                    let k = min(left, 8_388_608)
                    do { try output?.write(contentsOf: load(at, k)) } catch { stop(error) }
                    at += k; left -= k
                }
            }
        }
        let done: @convention(block) (String) -> Void = { problem = $0 }, found: @convention(block) (String) -> Void = { result = $0 }
        for (k, f) in [("__read", read as Any), ("__latin1", latin1), ("__utf8", utf8), ("__inflate", inflate), ("__deflate", deflate), ("__bytes", bytes), ("__copy", copy), ("__done", done), ("__found", found)] {
            ctx.setObject(f, forKeyedSubscript: k as NSString)
        }
        ctx.evaluateScript(shim + "\nglobalThis.Blob = Blob; globalThis.TextDecoder = TextDecoder;"); ctx.evaluateScript(engine)
        ctx.objectForKeyedSubscript(job)?.call(withArguments: [Double(size), src.lastPathComponent, keep])

        if let e = ioError { throw e }
        guard let p = problem else { throw CleanError(ctx.exception?.toString() ?? "File gagal diproses") }
        guard p.isEmpty else { throw CleanError(p) }
        return result
    }
}

enum Cleaner {
    static let photos: Set<String> = ["jpg", "jpeg", "png", "webp", "heic", "heif", "avif"], videos: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm"]
    static let extensions = photos.union(videos).union(["gif", "pdf", "mp3", "m4a", "wav", "flac"])
    static func knows(_ u: URL) -> Bool { extensions.contains(u.pathExtension.lowercased()) }
    static func inspect(_ src: URL) throws -> Found {
        guard knows(src) else { throw CleanError("Format tidak didukung") }
        return try Engine.inspect(src)
    }
    /// Writes a clean copy that never replaces anything. `keep` only applies to photos and videos.
    static func clean(_ src: URL, keep: [String] = [], tail: String = "_bersih", into folder: URL? = nil) throws -> (URL, [String]) {
        guard knows(src) else { throw CleanError("Format tidak didukung") }
        let e = src.pathExtension.lowercased(), keep = photos.contains(e) || videos.contains(e) ? keep : []
        let base = src.deletingPathExtension().lastPathComponent, dir = folder ?? src.deletingLastPathComponent()
        var n = 1, dst: URL
        repeat { dst = dir.appendingPathComponent(base + tail + (n == 1 ? "" : "_\(n)")).appendingPathExtension(src.pathExtension); n += 1 } while FileManager.default.fileExists(atPath: dst.path)
        try Engine.clean(src, to: dst, keep: keep)
        if photos.contains(e) || e == "gif", !PhotoCheck.same(src, dst) { try? FileManager.default.removeItem(at: dst); throw CleanError("Hasil tidak lolos pemeriksaan, salinan dibatalkan") }
        return (dst, keep.isEmpty ? [] : (try? inspect(dst).data) ?? [])
    }
}

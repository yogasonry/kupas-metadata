import Foundation
import JavaScriptCore

/// What the metadata gives away: traces of AI tools, and other private data.
struct Found: Decodable { let ai: [String]; let data: [String] }

/// Runs the same engine as the browser and Windows versions (core.js), so no extra software is needed.
enum VideoCleaner {
    static let extensions: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm"]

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
    class TextDecoder { decode(u) { return __latin1(u.slice()); } }
    function __run(size, name) { MetaClean.clean(Blob.file(size), name).then(o => { for (const x of o.p) x.b ? __bytes(x.b.slice()) : __copy(x.o, x.n); __done(''); }).catch(e => __done(String(e && e.message || e))); }
    function __look(size, name) { MetaClean.inspect(Blob.file(size), name).then(r => { __found(JSON.stringify(r)); __done(''); }).catch(e => __done(String(e && e.message || e))); }
    """

    static func clean(_ src: URL, to dst: URL) throws {
        guard FileManager.default.createFile(atPath: dst.path, contents: nil) else { throw CleanError("Tidak bisa menulis di folder ini") }
        do { let output = try FileHandle(forWritingTo: dst); defer { try? output.close() }; _ = try run("__run", src, output) }
        catch { try? FileManager.default.removeItem(at: dst); throw error }
    }
    /// Reads photos and videos alike; the file is not changed.
    static func inspect(_ src: URL) throws -> Found { try JSONDecoder().decode(Found.self, from: Data(run("__look", src, nil).utf8)) }

    private static func run(_ job: String, _ src: URL, _ output: FileHandle?) throws -> String {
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

        let read: @convention(block) (Double, Double) -> JSValue? = { o, n in
            autoreleasepool {
                do {
                    let d = try load(o, n), m = UnsafeMutableRawPointer.allocate(byteCount: max(1, d.count), alignment: 16)
                    d.copyBytes(to: m.assumingMemoryBound(to: UInt8.self), count: d.count)
                    let r = JSObjectMakeArrayBufferWithBytesNoCopy(ctx.jsGlobalContextRef, m, d.count, { p, _ in p?.deallocate() }, nil, nil)
                    return JSValue(jsValueRef: r, in: ctx)
                } catch { stop(error); return nil }
            }
        }
        let latin1: @convention(block) (JSValue) -> String = { v in autoreleasepool { String(data: data(v), encoding: .isoLatin1) ?? "" } }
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
        for (k, f) in [("__read", read as Any), ("__latin1", latin1), ("__bytes", bytes), ("__copy", copy), ("__done", done), ("__found", found)] {
            ctx.setObject(f, forKeyedSubscript: k as NSString)
        }
        ctx.evaluateScript(shim + "\nglobalThis.Blob = Blob; globalThis.TextDecoder = TextDecoder;"); ctx.evaluateScript(engine)
        ctx.objectForKeyedSubscript(job)?.call(withArguments: [Double(size), src.lastPathComponent])

        if let e = ioError { throw e }
        guard let p = problem else { throw CleanError(ctx.exception?.toString() ?? "Video gagal diproses") }
        guard p.isEmpty else { throw CleanError(p) }
        return result
    }
}

enum Cleaner {
    static func isPhoto(_ u: URL) -> Bool { PhotoCleaner.extensions.contains(u.pathExtension.lowercased()) }
    static func isVideo(_ u: URL) -> Bool { VideoCleaner.extensions.contains(u.pathExtension.lowercased()) }
    static func inspect(_ src: URL) throws -> Found {
        guard isPhoto(src) || isVideo(src) else { throw CleanError("Format tidak didukung") }
        return try VideoCleaner.inspect(src)
    }
    static func clean(_ src: URL) throws -> URL {
        let base = src.deletingPathExtension().lastPathComponent, dir = src.deletingLastPathComponent()
        var n = 1, dst: URL
        repeat {
            dst = dir.appendingPathComponent(base + (n == 1 ? "_bersih" : "_bersih_\(n)")).appendingPathExtension(src.pathExtension)
            n += 1
        } while FileManager.default.fileExists(atPath: dst.path)
        if isPhoto(src) { try PhotoCleaner.clean(src, to: dst) }
        else if isVideo(src) { try VideoCleaner.clean(src, to: dst) }
        else { throw CleanError("Format tidak didukung") }
        return dst
    }
}

import Foundation

enum VideoCleaner {
    static let extensions: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm"]
    static var ffmpeg: String? {
        ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    static func clean(_ src: URL, to dst: URL) throws {
        guard let tool = ffmpeg else { throw CleanError("ffmpeg belum terpasang (brew install ffmpeg)") }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["-nostdin", "-v", "error", "-n", "-i", "file:" + src.path, "-map", "0:V:0", "-map", "0:a?",
                       "-map_metadata", "-1", "-map_chapters", "-1", "-c", "copy", "-fflags", "+bitexact",
                       "-flags:v", "+bitexact", "-flags:a", "+bitexact", "file:" + dst.path]
        p.standardError = pipe; p.standardOutput = FileHandle.nullDevice
        try p.run()
        let err = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        func fail(_ m: String) -> CleanError { try? FileManager.default.removeItem(at: dst); return CleanError(m) }
        guard p.terminationStatus == 0 else {
            throw fail(err.split(separator: "\n").last.map(String.init) ?? "ffmpeg gagal")
        }
        let d = try Data(contentsOf: dst, options: .alwaysMapped)
        for m in ["c2pa.claim", "c2pa.assertions", "c2pa.signature"] where d.range(of: Data(m.utf8)) != nil {
            throw fail("Penanda C2PA masih tersisa, salinan dibatalkan")
        }
    }
}

enum Cleaner {
    static func isPhoto(_ u: URL) -> Bool { PhotoCleaner.extensions.contains(u.pathExtension.lowercased()) }
    static func isVideo(_ u: URL) -> Bool { VideoCleaner.extensions.contains(u.pathExtension.lowercased()) }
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

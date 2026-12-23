import AppKit
import CryptoKit

/// Asks GitHub for the newest release when the app opens. Nothing about the user's files is sent.
/// A download is only installed if its size and SHA-256 match what GitHub lists for that release.
@MainActor final class Updater: ObservableObject {
    enum State: Equatable { case none, available, loading(Int), installing, ready, failed }
    static let shared = Updater()
    @Published private(set) var state = State.none
    private(set) var version = ""
    private var url: URL?, size = 0, sum = "", staged: URL?

    private struct Release: Decodable { let tag_name: String; let assets: [Asset] }
    private struct Asset: Decodable { let name: String; let size: Int; let digest: String?; let browser_download_url: String }
    nonisolated private static let file = "Kupas-Metadata-Mac.dmg"
    #if UJI                                                          // test builds only
    private static let latest = ProcessInfo.processInfo.environment["KUPAS_UJI"]!, from = String(latest.dropLast(6))
    #else
    private static let latest = "https://api.github.com/repos/yogasonry/kupas-metadata/releases/latest", from = "https://github.com/yogasonry/kupas-metadata/releases/download/"
    #endif
    private static func number(_ i: URL) -> String { (NSDictionary(contentsOf: i.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String) ?? "0" }
    static var current: String { number(Bundle.main.bundleURL) }
    nonisolated private static func newer(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<3 { let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0; if p != q { return p > q } }
        return false
    }

    private var last = Date.distantPast
    /// Coming back to an app that stayed open: look again if the last time was over an hour ago.
    func checkAgain() async { if Date().timeIntervalSince(last) > 3600 { await check() } }
    /// False means GitHub could not be asked.
    @discardableResult func check() async -> Bool {
        guard state == .none, let u = URL(string: Self.latest) else { return true }
        last = Date()
        var q = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15); q.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (d, r) = try? await URLSession.shared.data(for: q), (r as? HTTPURLResponse)?.statusCode == 200, let release = try? JSONDecoder().decode(Release.self, from: d) else { return false }
        let v = String(release.tag_name.dropFirst())
        guard release.tag_name.range(of: #"^v\d+(\.\d+){1,2}$"#, options: .regularExpression) != nil else { return false }
        guard Self.newer(v, Self.current) else { return true }
        guard let a = release.assets.first(where: { $0.name == Self.file }), let g = a.digest, g.hasPrefix("sha256:"), g.count == 71, a.browser_download_url.hasPrefix(Self.from) else { return false }
        version = v; url = URL(string: a.browser_download_url); size = a.size; sum = String(g.dropFirst(7)); state = .available
        return true
    }

    /// Downloads, checks and unpacks next to the running app. The swap itself waits for `install`.
    func download() async {
        guard state == .available || state == .failed, let url else { return }
        state = .loading(0)
        let size = size, sum = sum, version = version, home = Bundle.main.bundleURL
        do {
            let f = try await Fetch { p in Task { @MainActor in if case .loading(let old) = self.state, p > old { self.state = .loading(p) } } }.file(url)
            defer { try? FileManager.default.removeItem(at: f) }
            state = .installing
            let shown = Date()
            staged = try await Task.detached { try Self.unpack(f, size: size, sum: sum, version: version, home: home) }.value
            let rest = 1.2 - Date().timeIntervalSince(shown)                    // long enough to read why the app is about to close
            if rest > 0 { try? await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000)) }
            state = .ready
        } catch { state = .failed }
    }
    /// A session of its own: the async `download(from:delegate:)` never reports progress.
    private final class Fetch: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        private let tell: @Sendable (Int) -> Void
        private var done: CheckedContinuation<URL, Error>?, result: Result<URL, Error> = .failure(CleanError("HTTP"))
        init(_ t: @escaping @Sendable (Int) -> Void) { tell = t }
        func file(_ u: URL) async throws -> URL {
            let s = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil); defer { s.finishTasksAndInvalidate() }
            return try await withCheckedThrowingContinuation { done = $0; s.downloadTask(with: u).resume() }
        }
        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData n: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite t: Int64) { if t > 0 { tell(Int(w * 100 / t)) } }
        /// The file is gone when this returns, so it is moved first.
        func urlSession(_ s: URLSession, downloadTask d: URLSessionDownloadTask, didFinishDownloadingTo l: URL) {
            guard (d.response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let to = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dmg")
            result = Result { try FileManager.default.moveItem(at: l, to: to); return to }
        }
        func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) { done?.resume(with: e.map { .failure($0) } ?? result); done = nil }
    }
    nonisolated private static func run(_ tool: String, _ a: [String]) throws {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit(); guard p.terminationStatus == 0 else { throw CleanError(tool) }
    }
    nonisolated private static func unpack(_ f: URL, size: Int, sum: String, version: String, home: URL) throws -> URL {
        let d = try Data(contentsOf: f, options: .mappedIfSafe), fm = FileManager.default
        guard d.count == size, SHA256.hash(data: d).map({ String(format: "%02x", $0) }).joined() == sum else { throw CleanError("checksum") }
        // Opened straight from the disk image or Downloads, macOS runs a read-only copy that cannot be replaced.
        guard home.pathExtension == "app", !home.path.contains("/AppTranslocation/"), !home.path.hasPrefix("/Volumes/") else { throw CleanError("lokasi") }
        let w = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: home, create: true), dmg = w.appendingPathComponent(file), disk = w.appendingPathComponent("disk"), app = w.appendingPathComponent("Kupas Metadata.app")
        do {
            try fm.copyItem(at: f, to: dmg)
            try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", disk.path])
            defer { try? run("/usr/bin/hdiutil", ["detach", disk.path, "-force"]) }
            try run("/usr/bin/ditto", [disk.appendingPathComponent("Kupas Metadata.app").path, app.path])
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
            guard let i = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")), i["CFBundleIdentifier"] as? String == "local.bersihkan-metadata", i["CFBundleShortVersionString"] as? String == version else { throw CleanError("isi") }
        } catch { try? fm.removeItem(at: w); throw error }
        try? fm.removeItem(at: dmg)
        return app
    }

    /// The one button for all states: download, then install as soon as no files are listed.
    func proceed() async {
        guard !Store.shared.busy else { return }
        if state == .ready { return install() }
        await download()
        if state == .ready, Store.shared.items.isEmpty { install() }
    }
    /// Swaps the app and opens the new one. The old app stays in place if the swap fails.
    func install() {
        guard state == .ready, let staged else { return }
        let home = Bundle.main.bundleURL
        do {
            _ = try FileManager.default.replaceItemAt(home, withItemAt: staged)
            try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh", String(ProcessInfo.processInfo.processIdentifier), home.path]
            for w in NSApp.windows { w.preventsApplicationTerminationWhenModal = false }      // an open settings sheet would block quitting
            try p.run(); NSApp.terminate(nil)
        } catch { self.staged = nil; try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()); state = .failed }
    }
    /// 0 to 100 while downloading and installing, otherwise nothing.
    var progress: Int? { switch state { case .loading(let p): return p; case .installing: return 100; default: return nil } }
    var text: String {
        switch state {
        case .none: return ""
        case .available: return t("Versi {} sudah ada.", version)
        case .loading(let p): return t("Mengunduh versi {}, {}%", version, "\(p)")
        case .installing: return Store.shared.items.isEmpty ? t("Memasang versi {}. Aplikasi akan dibuka ulang sendiri.", version) : t("Memeriksa versi {}...", version)
        case .ready: return t("Versi {} siap dipasang. Aplikasi akan dibuka ulang.", version)
        case .failed: return t("Versi {} belum berhasil dipasang.", version)
        }
    }
}

import SwiftUI
import UniformTypeIdentifiers

/// The app is written in Indonesian; English comes from the list shared with the web version.
let kamus: [String: String] = Bundle.main.url(forResource: "bahasa", withExtension: "json").flatMap { try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: $0)) } ?? [:]
func t(_ s: String, _ v: String...) -> String {
    var s = UserDefaults.standard.string(forKey: "bahasa") == "en" ? kamus[s] ?? s : s
    for x in v { if let r = s.range(of: "{}") { s.replaceSubrange(r, with: x) } }
    return s
}
func kata(_ s: String) -> String { s.hasPrefix("Kamera ") ? t("Kamera {}", String(s.dropFirst(7))) : t(s) }

/// What to keep, how to name results, and where they go. Stored on this Mac only.
enum Atur {
    static let pilihan = [("lokasi", "Lokasi"), ("kamera", "Kamera"), ("tanggal", "Tanggal"), ("pembuat", "Nama pembuat")]
    private static let d = UserDefaults.standard
    static var simpan: [String] { get { d.stringArray(forKey: "simpan") ?? [] } set { d.set(newValue, forKey: "simpan") } }
    static var akhiran: String { get { d.string(forKey: "akhiran") ?? "_bersih" } set { d.set(newValue, forKey: "akhiran") } }
    static var jumlah: Int { get { d.integer(forKey: "jumlah") } set { d.set(newValue, forKey: "jumlah") } }
    static func folder(_ k: String) -> URL? { d.string(forKey: k).map { URL(fileURLWithPath: $0, isDirectory: true) } }
    static func setFolder(_ k: String, _ u: URL?) { d.set(u?.path, forKey: k) }
}

struct Item: Identifiable {
    enum State { case waiting, checking, ready, working, done(URL), failed(String) }
    let id = UUID()
    let url: URL
    var state: State = .waiting
    var found: Found?
    var kept: [String] = []
    var auto = false                                             // cleaned without waiting for the button
    var folder: URL?
    var isReady: Bool { if case .ready = state { return true }; return false }
    var hasAI: Bool { !(found?.ai.isEmpty ?? true) }
    var traces: String { hasAI ? t("Ada jejak AI: {}", found!.ai.map(kata).joined(separator: ", ")) : t("Nggak ada jejak AI di metadata") }
    var story: String? {
        guard let f = found else { return nil }
        switch state {
        case .failed: return nil
        case .done:
            let gone = (f.ai.isEmpty ? [] : [t("jejak AI ({})", f.ai.map(kata).joined(separator: ", "))]) + f.data.filter { !kept.contains($0) }.map(kata)
            return [gone.isEmpty ? (kept.isEmpty ? t("Nggak ada metadata yang perlu dihapus") : "") : t("Terhapus: {}", gone.joined(separator: ", ")), kept.isEmpty ? "" : t("Masih ada, sesuai pilihanmu: {}", kept.map(kata).joined(separator: ", "))].filter { !$0.isEmpty }.joined(separator: ". ")
        default:
            return traces + (f.data.isEmpty ? "" : ". " + t("Data lain: {}", f.data == ["Data lain"] ? t("catatan software") : f.data.map(kata).joined(separator: ", ")))
        }
    }
}

@MainActor final class Store: ObservableObject {
    static let shared = Store()
    @Published var items: [Item] = []
    @Published private(set) var cleaned = 0
    @Published var settings = false
    @Published var about = false   // settings opened from the version in the footer
    @Published var detail: Item?
    private var running = false
    private var results = Set<URL>()                              // written by this app, so never "new" in the automatic folder

    var busy: Bool { items.contains { switch $0.state { case .waiting, .checking, .working: return true; default: return false } } }
    var ready: [Item] { items.filter(\.isReady) }
    var outputs: [URL] { items.compactMap { if case .done(let u) = $0.state { return u }; return nil } }
    var failures: Int { items.filter { if case .failed = $0.state { return true }; return false }.count }

    func add(_ urls: [URL], auto: Bool = false, into folder: URL? = nil) {
        for u in urls {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
            if isDir.boolValue {
                let kids = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
                items += kids.filter(Cleaner.knows).sorted { $0.lastPathComponent < $1.lastPathComponent }.map { Item(url: $0, auto: auto, folder: folder) }
            } else { items.append(Item(url: u, auto: auto, folder: folder)) }
        }
        check()
    }
    /// Files are only read here; cleaning starts when the user asks for it.
    private func check() {
        guard !running else { return }
        running = true
        Task {
            while let i = items.firstIndex(where: { if case .waiting = $0.state { return true }; return false }) {
                let id = items[i].id, url = items[i].url
                items[i].state = .checking
                let r = await Task.detached { Result { try Cleaner.inspect(url) } }.value
                guard let j = items.firstIndex(where: { $0.id == id }) else { continue }
                switch r {
                case .success(let f): items[j].found = f; items[j].state = .ready
                case .failure(let e): items[j].state = .failed(e.localizedDescription)
                }
            }
            running = false
            let now = ready.filter(\.auto).map(\.id); if !now.isEmpty { clean(now) }
        }
    }
    func cleanAll() { clean(ready.map(\.id)) }
    private func clean(_ ids: [UUID]) {
        guard !running else { return }
        running = true
        let keep = Atur.simpan, tail = Atur.akhiran, home = Atur.folder("folderHasil")
        Task {
            for id in ids {
                guard let i = items.firstIndex(where: { $0.id == id }) else { continue }
                let url = items[i].url, to = items[i].folder ?? home
                items[i].state = .working
                let r = await Task.detached { Result { try Cleaner.clean(url, keep: keep, tail: tail, into: to) } }.value
                guard let j = items.firstIndex(where: { $0.id == id }) else { continue }
                switch r {
                case .success(let (u, kept)): items[j].kept = kept; items[j].state = .done(u); results.insert(u.standardizedFileURL); Atur.jumlah += 1
                case .failure(let e): items[j].state = .failed(e.localizedDescription)
                }
            }
            running = false; cleaned += 1
            check()                                              // files dropped in the meantime
        }
    }
    func pick() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true; p.canChooseDirectories = true
        p.allowedContentTypes = Cleaner.extensions.compactMap { UTType(filenameExtension: $0) }
        p.prompt = t("Periksa")
        if p.runModal() == .OK { add(p.urls) }
    }

    /// Automatic folder: files that arrive while the app is open get a clean copy in the subfolder "Bersih".
    func watch() async {
        var folder: URL?, seen = Set<String>(), sizes: [String: Int] = [:]
        while !Task.isCancelled {
            let now = Atur.folder("folderOtomatis")
            let list = await Task.detached { () -> [String: Int]? in
                guard let now, let l = try? FileManager.default.contentsOfDirectory(at: now, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: .skipsHiddenFiles) else { return nil }
                return Dictionary(l.compactMap { u in guard Cleaner.knows(u), let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), v.isRegularFile == true else { return nil }; return (u.lastPathComponent, v.fileSize ?? 0) }, uniquingKeysWith: { a, _ in a })
            }.value
            if let now, let list {
                if folder != now { folder = now; seen = Set(list.keys); sizes = [:] }      // what was already there is left alone
                seen.formIntersection(list.keys); if running { sizes = [:]; try? await Task.sleep(nanoseconds: 500_000_000); continue }     // a result may be half written
                for u in results where u.deletingLastPathComponent().path == now.standardizedFileURL.path { seen.insert(u.lastPathComponent) }
                let fresh = list.filter { !seen.contains($0.key) }, whole = fresh.filter { $0.value > 0 && sizes[$0.key] == $0.value }.keys.sorted()   // size settled: copying is done
                sizes = fresh
                if !whole.isEmpty {
                    let out = now.appendingPathComponent("Bersih", isDirectory: true); try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                    seen.formUnion(whole); add(whole.map { now.appendingPathComponent($0) }, auto: true, into: out)
                }
            } else if now == nil { folder = nil }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }
}

/// Sogan palette, light and dark.
struct Bar: View {
    let value: Int
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) { Capsule().fill(Tone.ink.opacity(0.16)); Capsule().fill(Tone.accent).frame(width: max(6, g.size.width * CGFloat(value) / 100)) }
        }
        .frame(height: 6).animation(.easeOut(duration: 0.2), value: value)
        .accessibilityElement().accessibilityLabel(t("Kemajuan pembaruan")).accessibilityValue("\(value)%")
    }
}
enum Tone {
    static func pair(_ l: UInt32, _ d: UInt32) -> Color {
        func c(_ v: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(d) : c(l) })
    }
    static let bg = pair(0xCFAE82, 0x251810), paper = pair(0xEFE3CF, 0x35241A), ink = pair(0x2B1A12, 0xE2C79F)
    static let accent = pair(0x2C3A63, 0x475A92), bad = pair(0x961B16, 0xFF9F94), red = pair(0xB3120C, 0xFFA79C)
    static let trace = pair(0xF3DBA0, 0x5E471B), waiting = pair(0xFFFAF0, 0x4A3525), clean = pair(0xD9E2BD, 0x3D4A2C), failed = pair(0xF4D2C4, 0x5A2A22)
    static var line: Color { ink.opacity(0.25) }
}
/// Fonts live in Resources/fonts (SIL Open Font License).
extension Font {
    static func text(_ size: CGFloat) -> Font { .custom("Barlow-Medium", size: size) }
    static func bold(_ size: CGFloat) -> Font { .custom("Barlow-Bold", size: size) }
    static func title(_ size: CGFloat) -> Font { .custom("Bevan-Regular", size: size) }
    static func aksara(_ size: CGFloat) -> Font { .custom("NotoSansBalinese-Regular", size: size) }
}

struct KupasButton: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.bold(15)).padding(.horizontal, 16).padding(.vertical, 9)
            .foregroundStyle(primary ? Color.white : Tone.ink)
            .background(RoundedRectangle(cornerRadius: 5).fill(primary ? Tone.accent : Tone.ink.opacity(c.isPressed ? 0.12 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(primary ? Color.clear : Tone.ink, lineWidth: 2))
            .contentShape(Rectangle())
            .brightness(primary && c.isPressed ? -0.08 : 0).opacity(enabled ? 1 : 0.45)
    }
}

enum Theme: String, CaseIterable {
    case auto, light, dark
    var label: String { self == .auto ? "otomatis" : self == .light ? "terang" : "gelap" }
    var symbol: String { self == .auto ? "circle.lefthalf.filled" : self == .light ? "sun.max" : "moon" }
    var next: Theme { self == .light ? .dark : self == .dark ? .auto : .light }
    var appearance: NSAppearance? { self == .auto ? nil : NSAppearance(named: self == .light ? .aqua : .darkAqua) }
}

struct Row: View {
    let item: Item
    @AppStorage("bahasa") private var lang = "id"
    /// AI traces that are still in the file stand out in red.
    private func line(_ s: String) -> Text {
        guard item.isReady, item.hasAI else { return Text(s).font(.text(13)) }
        let head = item.traces
        return Text(head).font(.bold(13)).foregroundColor(Tone.red) + Text(String(s.dropFirst(head.count))).font(.text(13))
    }
    var body: some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.url.lastPathComponent).font(.bold(14)).lineLimit(1).truncationMode(.middle)
                if let s = item.story { line(s).lineLimit(1).truncationMode(.tail).help(s) }
            }
            Spacer(minLength: 8)
            detail.font(.text(14)).lineLimit(1).fixedSize()
            switch item.state { case .checking, .working: ProgressView().controlSize(.mini); default: EmptyView() }
            if let f = item.found, !f.rows.isEmpty {
                Button { Store.shared.detail = item } label: { Text(t("Detail")) }.buttonStyle(Soft()).accessibilityLabel(t("Detail {}", item.url.lastPathComponent))
            }
            if case .done(let u) = item.state {
                Button { NSWorkspace.shared.activateFileViewerSelecting([u]) } label: { Text(t("Lihat")) }
                    .buttonStyle(Soft()).help(t("Tampilkan di Finder")).accessibilityLabel(t("Tampilkan {} di Finder", u.lastPathComponent))
            }
        }
        .padding(.horizontal, 12).frame(height: 48)
        .background(RoundedRectangle(cornerRadius: 4).fill(tint))
    }
    private var tint: Color {
        switch item.state { case .done: return Tone.clean; case .failed: return Tone.failed; default: return item.hasAI ? Tone.trace : Tone.waiting }
    }
    @ViewBuilder var detail: some View {
        switch item.state {
        case .waiting: Text(t("Menunggu"))
        case .checking: Text(t("Memeriksa…"))
        case .ready: EmptyView()
        case .working: Text(t("Membersihkan…"))
        case .done: Text(t("Bersih"))
        case .failed(let m): Text(t(m)).font(.bold(14)).foregroundColor(Tone.bad)
        }
    }
}

/// The metadata itself, one line per value.
struct DetailView: View {
    let item: Item
    @Environment(\.dismiss) private var dismiss
    @State private var copied = ""
    private var cleaned: Bool { if case .done = item.state { return true }; return false }
    private func copy(_ k: String, _ v: String) -> some View {
        Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(v, forType: .string); copied = v } label: { Text(t(copied == v ? "Disalin" : "Salin")) }.buttonStyle(Soft()).accessibilityLabel(t("Salin") + " " + t(k))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: item.url.lastPathComponent, note: t(cleaned ? "Yang tadi ada di file ini" : "Metadata yang ditemukan")) { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array((item.found?.rows ?? []).enumerated()), id: \.offset) { _, r in
                        let k = r[0], v = r[1], ai = k == "Jejak AI", shown = ai ? v.components(separatedBy: ", ").map(kata).joined(separator: ", ") : v == "Ada" ? t(v) : v
                        Tone.line.frame(height: 1)
                        if v.count > 60 {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack { Text(t(k)).font(.bold(15)); Spacer(); copy(k, v) }
                                ScrollView { Text(shown).font(.text(14)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                                    .frame(maxHeight: 200).fixedSize(horizontal: false, vertical: v.count < 400).background(RoundedRectangle(cornerRadius: 5).fill(Tone.waiting))
                            }.padding(.vertical, 10)
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: 14) {
                                Text(t(k)).font(.bold(15)).frame(width: 150, alignment: .leading)
                                Text(shown).font(ai ? .bold(15) : .text(15)).foregroundColor(ai ? Tone.red : Tone.ink).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                if k == "Lokasi" { copy(k, v) }
                            }.padding(.vertical, 10)
                        }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 18)
            }
        }
        .frame(width: 540).frame(minHeight: 200, idealHeight: min(620, CGFloat(110 + (item.found?.rows.reduce(0) { $0 + ($1[1].count > 60 ? 130 : 42) } ?? 0))), maxHeight: 640)
        .foregroundStyle(Tone.ink).background(Tone.paper)
    }
}
struct SheetHead: View {
    let title: String; var note = ""; let close: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.bold(20)).lineLimit(2).truncationMode(.middle); if !note.isEmpty { Text(note).font(.text(14)) } }
            Spacer()
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).frame(width: 32, height: 32).contentShape(Rectangle()) }.buttonStyle(.plain).keyboardShortcut(.cancelAction).help(t("Tutup")).accessibilityLabel(t("Tutup"))
        }.padding(.leading, 20).padding(.trailing, 14).padding(.vertical, 14)
    }
}
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("bahasa") private var lang = "id"
    @State private var keep = Set(Atur.simpan)
    @State private var tail = Atur.akhiran
    @State private var home = Atur.folder("folderHasil")
    @State private var auto = Atur.folder("folderOtomatis")
    @ObservedObject private var updater = Updater.shared
    @ObservedObject private var store = Store.shared
    @State private var checked = ""
    private func part<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) { Text(t(title)).font(.bold(16)); c() }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 13).overlay(alignment: .top) { Tone.line.frame(height: 1) }
    }
    private func link(_ s: String, _ f: @escaping () -> Void) -> some View { Button(action: f) { Text(t(s)) }.buttonStyle(Soft()) }
    private func choose(_ k: String) -> URL? {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = t("Pilih folder")
        guard p.runModal() == .OK, let u = p.url else { return Atur.folder(k) }
        Atur.setFolder(k, u); return u
    }
    private func path(_ u: URL) -> Text { Text((u.path as NSString).abbreviatingWithTildeInPath) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: t("Pengaturan")) { dismiss() }
            if room < 690 { ScrollViewReader { r in ScrollView { parts.id(0) }.frame(height: max(300, room)).onAppear { if Store.shared.about { DispatchQueue.main.async { r.scrollTo(0, anchor: .bottom) } } } } } else { parts }
        }
        .fixedSize(horizontal: false, vertical: true).frame(width: 560).foregroundStyle(Tone.ink).background(Tone.paper)
    }
    private var room: CGFloat { (NSScreen.main?.visibleFrame.height ?? 800) - 130 }
    private var parts: some View {
            VStack(alignment: .leading, spacing: 0) {
                part("Yang dihapus") {
                    HStack(spacing: 20) {
                        ForEach(Atur.pilihan, id: \.0) { k, name in
                            Toggle(isOn: Binding(get: { !keep.contains(k) }, set: { if $0 { keep.remove(k) } else { keep.insert(k) }; Atur.simpan = Atur.pilihan.map(\.0).filter(keep.contains) })) { Text(t(name)).font(.text(15)) }.toggleStyle(.checkbox).tint(Tone.accent)
                        }
                    }
                    Text(t("Jejak AI, software, dan data lain selalu dihapus.") + " " + t("Pilihan ini untuk foto dan video. GIF, audio, dan PDF selalu dibersihkan semua.")).font(.text(14)).fixedSize(horizontal: false, vertical: true)
                }
                part("Tambahan di nama file") {
                    HStack(spacing: 14) {
                        TextField("", text: $tail).textFieldStyle(.plain).font(.text(15)).padding(.horizontal, 10).frame(width: 190, height: 36)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Tone.waiting)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Tone.ink, lineWidth: 2))
                            .onChange(of: tail) { v in let c = String(v.filter { !"/:\\\n".contains($0) }.prefix(40)); if c != v { tail = c }; Atur.akhiran = c }.accessibilityLabel(t("Tambahan di nama file"))
                        Text(t("Contoh: {}", "foto\(tail).jpg")).font(.text(14)).lineLimit(1)
                    }
                }
                part("Simpan hasil di") {
                    HStack(spacing: 16) {
                        (home.map(path) ?? Text(t("Folder yang sama dengan aslinya"))).font(.text(15)).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                        link("Pilih folder") { home = choose("folderHasil") }
                        if home != nil { link("Pakai awal") { home = nil; Atur.setFolder("folderHasil", nil) } }
                    }
                }
                part("Folder otomatis") {
                    Text(t("File baru di folder ini langsung dibersihkan ke subfolder Bersih, selama aplikasi terbuka.")).font(.text(14)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 16) {
                        (auto.map(path) ?? Text(t("Belum dipilih"))).font(.text(15)).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                        link("Pilih folder") { auto = choose("folderOtomatis") }
                        if auto != nil { link("Matikan") { auto = nil; Atur.setFolder("folderOtomatis", nil) } }
                    }
                }
                part("Bahasa") {
                    Picker("", selection: $lang) { Text("Indonesia").tag("id"); Text("English").tag("en") }.pickerStyle(.radioGroup).horizontalRadioGroupLayout().labelsHidden().font(.text(15)).accessibilityLabel(t("Bahasa"))
                }
                part("Tentang aplikasi") {
                    HStack(spacing: 16) {
                        Text(t("Versi {} untuk {}", Updater.current, "Mac") + (updater.state != .none ? ". " + t("Ada versi baru.") : checked.isEmpty ? "" : ". " + t(checked))).font(.text(15)).frame(maxWidth: .infinity, alignment: .leading)
                        if updater.state != .none { link(updater.state == .ready ? "Pasang" : updater.state == .failed ? "Coba lagi" : "Perbarui") { dismiss(); Task { await updater.proceed() } }.disabled(store.busy || updater.progress != nil) }
                        else { link("Cek versi baru") { checked = "Mengecek..."; Task { checked = await updater.check() ? "Ini sudah yang terbaru." : "Belum bisa mengecek, coba lagi nanti." } }.disabled(checked == "Mengecek...") }
                    }
                    Text(t("Baru di versi ini: proses unduh dan pasang pembaruan sekarang terlihat di bar.")).font(.text(14)).fixedSize(horizontal: false, vertical: true)
                    if Atur.jumlah > 0 { Text(t("Sudah {} file dikupas di perangkat ini.", String(Atur.jumlah)) + " " + t("Hitungan ini cuma tersimpan di sini.")).font(.text(14)) }
                }
            }.padding(.horizontal, 20).padding(.bottom, 20)
    }
}

/// Clickable words in the footer: bold, underlined only under the pointer.
struct Quiet: View {
    let text: String
    @State private var over = false
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.bold(14)).underline(over).padding(.vertical, 3).contentShape(Rectangle()).onHover { over = $0 } }
}

/// The settings icon, drawn like the one in the web version.
struct Sliders: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for (a, b, y) in [(4.0, 13.0, 7.0), (19, 20, 7), (4, 5, 17), (11, 20, 17)] { p.move(to: CGPoint(x: a, y: y)); p.addLine(to: CGPoint(x: b, y: y)) }
        for (x, y) in [(16.0, 7.0), (8, 17)] { p.addEllipse(in: CGRect(x: x - 2.7, y: y - 2.7, width: 5.4, height: 5.4)) }
        return p.applying(CGAffineTransform(scaleX: r.width / 24, y: r.height / 24))
    }
}
/// Small secondary button: a soft fill that darkens under the pointer.
struct Soft: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { Fill(label: c.label, down: c.isPressed) }
    private struct Fill<L: View>: View {
        let label: L, down: Bool
        @State private var over = false
        @Environment(\.isEnabled) private var on
        var body: some View {
            label.font(.bold(14)).padding(.horizontal, 11).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 5).fill(Tone.ink.opacity(down ? 0.24 : over && on ? 0.18 : 0.09))).opacity(on ? 1 : 0.45).contentShape(Rectangle()).onHover { over = $0 }
        }
    }
}
/// Icon button in the top bar; its name shows as a tooltip.
struct Tool: View {
    let symbol: String?
    @State private var over = false
    init(_ symbol: String? = nil) { self.symbol = symbol }
    var body: some View {
        Group { if let symbol { Image(systemName: symbol).font(.system(size: 17, weight: .medium)) } else { Sliders().stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round)).frame(width: 21, height: 21) } }.frame(width: 36, height: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(Tone.ink.opacity(over ? 0.1 : 0))).contentShape(Rectangle()).onHover { over = $0 }
    }
}

struct ContentView: View {
    @ObservedObject var store = Store.shared
    @ObservedObject private var updater = Updater.shared
    @State private var hover = false
    @State private var pointed = false
    @State private var peeled = false
    @State private var peel: Task<Void, Never>?
    @State private var page = 0                    // 0: normal, otherwise which part of the story is told
    @State private var tilt = 0.0
    @State private var invite = false
    /// Easter egg: click the salak and it peels itself and tells why it is a salak.
    private static let tale = [
        ("Kenapa salak Bali?", "Kulitnya bersisik kayak ular, tapi begitu dikupas isinya tetap utuh. Metadata juga gitu: kulitnya dibuang, gambarnya nggak berubah."),
        ("Asalnya dari Karangasem", "Salak Bali yang terkenal datang dari Desa Sibetan, Karangasem. Pohonnya penuh duri, jadi metiknya harus sabar."),
        ("Yang kecil lebih manis", "Di Bali juga ada salak gula pasir. Buahnya lebih kecil dan rasanya manis, makanya namanya gula pasir."),
        ("Cara ngupas salak", "Pencet ujungnya yang lancip sampai kulitnya retak, lalu tarik pelan. Kalau metadata lebih gampang: masukin file, klik Bersihkan."),
        ("Udah, aku malu!", "Kulitku habis kamu kupas. Sekarang giliran fotomu."),
    ]
    private static let tip = "Pencet salaknya buat cari tahu tentang aplikasi ini"
    private func tell(_ n: Int) {
        guard n > 0 || page > 0 else { return }
        peel?.cancel(); page = n; peeled = n > 0
        if n > 1 { wiggle() }
    }
    private func wiggle() {
        guard !still else { return }
        Task { for a in [-9.0, 8, -4, 0] { tilt = a; try? await Task.sleep(nanoseconds: 110_000_000) } }
    }
    @AppStorage("bahasa") private var lang = "id"
    @AppStorage("tampilan") private var theme = Theme.light
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    private static var cache: [String: NSImage] = [:]
    private func art(_ name: String, scale: CGFloat) -> NSImage {
        let key = name + (scheme == .dark ? "-gelap" : "-terang")
        if let i = Self.cache[key] { return i }
        guard let u = Bundle.main.url(forResource: key, withExtension: "png"), let i = NSImage(contentsOf: u), let r = i.representations.first else { return NSImage() }
        i.size = NSSize(width: CGFloat(r.pixelsWide) / scale, height: CGFloat(r.pixelsHigh) / scale); Self.cache[key] = i
        return i
    }
    /// A tiled image repeats at its pixel size, so the scale goes on the image itself.
    private var band: Image {
        guard let c = art("patra", scale: 4).cgImage(forProposedRect: nil, context: nil, hints: nil) else { return Image(nsImage: NSImage()) }
        return Image(decorative: c, scale: CGFloat(c.height) / 34)
    }
    private var compact: Bool { !store.items.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            hero
            band.resizable(resizingMode: .tile).frame(height: 34).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                if updater.state != .none { news }
                if compact {
                    ScrollView { LazyVStack(spacing: 4) { ForEach(store.items) { Row(item: $0) } } }.frame(minHeight: CGFloat(min(store.items.count, 3)) * 52 - 4, maxHeight: CGFloat(min(store.items.count, 5)) * 52 - 4)
                    HStack(spacing: 10) {
                        Text(summary).font(.text(15))
                        Spacer()
                        Button { store.items.removeAll() } label: { Text(t("Kosongkan")) }.buttonStyle(Soft()).disabled(store.busy)
                        if store.outputs.isEmpty || !store.ready.isEmpty {
                            Button(t(store.ready.count > 1 ? "Bersihkan semua" : "Bersihkan")) { store.cleanAll() }.buttonStyle(KupasButton()).disabled(store.busy || store.ready.isEmpty)
                        } else {
                            Button(t("Tampilkan di Finder")) { NSWorkspace.shared.activateFileViewerSelecting(store.outputs) }.buttonStyle(KupasButton())
                        }
                    }.padding(.vertical, 12)
                } else {
                    Text(t("Filemu nggak ke mana-mana. Watermark SynthID nggak bisa dibaca atau dihapus.")).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    Color.clear.frame(height: 10)
                }
                credit.frame(maxWidth: .infinity)
            }
            .font(.text(15)).padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 14).fixedSize(horizontal: false, vertical: !compact)
        }
        .frame(minWidth: 560, minHeight: 600)
        .overlay(alignment: .topTrailing) { tools.ignoresSafeArea(edges: .top) }
        .foregroundStyle(Tone.ink).tint(Tone.ink).background(Tone.paper.ignoresSafeArea())
        .onAppear { NSApp.appearance = theme.appearance }.onChange(of: theme) { NSApp.appearance = $0.appearance }
        .task {
            while !Task.isCancelled {                              // on opening, then every six hours
                await updater.check()
                #if UJI
                await updater.proceed()
                #endif
                try? await Task.sleep(nanoseconds: 21_600_000_000_000)
            }
        }
        .task { await store.watch() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await updater.checkAgain() } }
        .sheet(isPresented: $store.settings, onDismiss: { store.about = false }) { SettingsView() }.sheet(item: $store.detail) { DetailView(item: $0) }
        .onChange(of: compact) { if $0 { tell(0) } }
        .task { try? await Task.sleep(nanoseconds: 2_500_000_000); if page == 0, !compact { wiggle() } }
        .onChange(of: store.cleaned) { _ in if !store.outputs.isEmpty { showPeel() } }
        .dropDestination(for: URL.self) { urls, _ in store.add(urls); return true } isTargeted: { hover = $0 }
    }
    /// New version: one click downloads it, then the app restarts itself. It waits while files are listed.
    private var news: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(updater.text).monospacedDigit()
                if let p = updater.progress { Bar(value: p) }
            }.frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).padding(.trailing, updater.progress == nil ? 0 : 6)
            if updater.state == .failed { Link(t("Unduh manual"), destination: URL(string: "https://kupasmeta.pages.dev")!).buttonStyle(Soft()) }
            if updater.progress == nil { Button(t(updater.state == .ready ? "Pasang" : updater.state == .failed ? "Coba lagi" : "Perbarui")) { Task { await updater.proceed() } }.buttonStyle(KupasButton()).disabled(store.busy) }
        }
        .padding(.leading, 14).padding(8).background(RoundedRectangle(cornerRadius: 5).fill(Tone.waiting)).padding(.bottom, 12)
    }
    /// The salak shows its clean side when files come out clean.
    private func showPeel() {
        page = 0; peel?.cancel(); peeled = true
        peel = Task { try? await Task.sleep(nanoseconds: 6_000_000_000); if !Task.isCancelled { peeled = false } }
    }
    private var summary: String {
        let n = store.ready.count, ai = store.ready.filter(\.hasAI).count
        var s = n > 0 ? (ai > 0 ? t("{} dari {} file ada jejak AI", "\(ai)", "\(n)") : t("Nggak ada jejak AI di metadata")) : t("{} dari {} selesai", "\(store.outputs.count)", "\(store.items.count)")
        if store.failures > 0 { s += ", " + t("{} gagal", "\(store.failures)") }
        return s
    }
    private func fruit(_ name: String, shown: Bool) -> some View {
        Image(nsImage: art(name, scale: 1)).resizable().scaledToFit().opacity(shown ? 1 : 0)
    }
    private var brand: some View {
        VStack(spacing: -4) {
            Text("Kupas Metadata").font(.title(30))
            Text("\u{1B13}\u{1B38}\u{1B27}\u{1B32}\u{1B44}\u{1B2B}\u{1B3E}\u{1B22}\u{1B24}\u{1B22}").font(.aksara(19)).accessibilityHidden(true)
        }.fixedSize()
    }
    private var share: some View {
        ShareLink(item: URL(string: "https://kupasmeta.pages.dev")!, message: Text(t("Hapus lokasi, prompt AI, dan data kamera dari foto dan video. Gratis."))) { Tool("square.and.arrow.up") }
            .buttonStyle(.plain).help(t("Bagikan aplikasi")).accessibilityLabel(t("Bagikan aplikasi"))
    }
    private var look: some View {
        Button { theme = theme.next } label: { Tool(theme.symbol) }
            .buttonStyle(.plain).help(t("Tema: {}", t(theme.label))).accessibilityLabel(t("Tema, sekarang {}", t(theme.label)))
    }
    private var setup: some View {
        Button { store.settings = true } label: { Tool() }.buttonStyle(.plain).help(t("Pengaturan")).accessibilityLabel(t("Pengaturan"))
    }
    private var rule: some View { Rectangle().fill(Tone.ink.opacity(0.35)).frame(width: 1, height: 13).accessibilityHidden(true) }
    private var credit: some View {
        VStack(spacing: 4) {
            brand
            HStack(spacing: 12) {
                Button { store.about = true; store.settings = true } label: { Quiet(t("Versi {}", Updater.current)) }.buttonStyle(.plain).help(t("Tentang aplikasi"))
                rule
                HStack(spacing: 4) {
                    Text(t("Dibuat oleh"))
                    Link(destination: URL(string: "https://www.instagram.com/yogasonry")!) { Quiet("@yogasonry") }.buttonStyle(.plain).help(t("Buka Instagram @yogasonry"))
                }
                rule
                Button { lang = lang == "en" ? "id" : "en" } label: { Quiet(lang == "en" ? "Indonesia" : "English") }.buttonStyle(.plain)
            }.font(.text(14))
        }.fixedSize()
    }
    /// Beside the window buttons, outside the drop area.
    private var tools: some View {
        HStack(spacing: 4) { share; look; setup }.padding(.trailing, 14).frame(height: 38)
    }
    private func salak(_ height: CGFloat) -> some View {
        ZStack { fruit("salak-kupas", shown: peeled); fruit("salak-utuh", shown: !peeled) }
            .frame(height: max(height, 60))
            .scaleEffect(hover ? 1.05 : peeled ? 1.03 : 1).rotationEffect(.degrees(hover ? -5 : tilt))
            .animation(still ? nil : .easeInOut(duration: 0.11), value: tilt)
            .animation(still ? nil : .spring(response: 0.35, dampingFraction: 0.5), value: hover)
            .animation(still ? nil : .spring(response: 0.45, dampingFraction: 0.6), value: peeled)
            .contentShape(Rectangle()).onTapGesture { tell((page + 1) % (Self.tale.count + 1)) }
            .onHover { invite = $0; if $0 { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
            .overlay(alignment: .top) {
                Text(t(Self.tip)).font(.bold(14)).multilineTextAlignment(.center).frame(width: 200).padding(.vertical, 7).padding(.horizontal, 6)
                    .foregroundStyle(Tone.paper).background(RoundedRectangle(cornerRadius: 9).fill(Tone.ink)).fixedSize().offset(y: -4)
                    .opacity(invite && page == 0 && !hover ? 1 : 0).animation(still ? nil : .easeOut(duration: 0.15), value: invite).allowsHitTesting(false)
            }
            .accessibilityElement().accessibilityLabel(t(Self.tip)).accessibilityAddTraits(.isButton).accessibilityAction { tell((page + 1) % (Self.tale.count + 1)) }
    }
    private func prompt(_ height: CGFloat) -> some View {
        VStack(spacing: 12) {
            if page > 0, !hover {
                let tale = Self.tale[page - 1], last = page == Self.tale.count && Atur.jumlah > 0
                Text(t(tale.0)).font(.bold(min(max(height * 0.045, 20), 32))).fixedSize()
                Text(t(tale.1) + (last ? " " + t("Sudah {} file dikupas di perangkat ini.", String(Atur.jumlah)) : "")).font(.text(min(max(height * 0.03, 15), 19))).multilineTextAlignment(.center).frame(maxWidth: 430).fixedSize(horizontal: false, vertical: true).padding(.top, -7)
                if !compact { Text(page < Self.tale.count ? t("Klik salaknya lagi ({}/{})", "\(page)", "\(Self.tale.count)") : t("Klik salaknya buat pakai kulit lagi")).font(.text(14)).opacity(0.8).padding(.top, -5) }
            } else {
            Text(t(hover ? "Lepaskan untuk mengupas" : "Seret file ke sini")).font(.bold(min(max(height * 0.045, 20), 32))).fixedSize()
            if !compact { Text(t("Langsung dicek ada jejak AI atau nggak")).font(.text(min(max(height * 0.031, 15), 20))).fixedSize().padding(.top, -7) }
            Text(t("Foto, video, audio, GIF, dan PDF")).font(.text(min(max(height * 0.028, 14), 18)))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, -7)
            }
            Button(t("Pilih file")) { store.pick() }.buttonStyle(KupasButton())
        }
    }
    /// One big button that takes all the room left: click it to choose files. The whole window accepts drops.
    private var hero: some View {
        GeometryReader { g in
            let h = g.size.height, w = g.size.width
            Group {
                if h < 350 { HStack(spacing: 10) { salak(min(h - 16, w * 0.42)); prompt(h) }.padding(.horizontal, 14) }
                else { VStack(spacing: 4) { salak(min(h - (page > 0 ? 215 : 175), w * 0.8, 620)); prompt(h) } }
            }
            .frame(width: w, height: h)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Tone.paper.opacity(hover || pointed ? 1 : 0.6)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(hover ? Tone.accent : Tone.ink, style: StrokeStyle(lineWidth: 2.5, dash: hover ? [] : [8, 6])))
            .contentShape(Rectangle()).onTapGesture { store.pick() }.onHover { pointed = $0 }
        }
        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 18)
        .frame(minHeight: 230, maxHeight: .infinity).background(Tone.bg.ignoresSafeArea())
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) { Task { @MainActor in Store.shared.add(urls) } }
    func applicationDidFinishLaunching(_ n: Notification) { NSApp.servicesProvider = self; NSUpdateDynamicServices() }
    /// Finder's right-click menu: clean copies appear next to the originals, or in the chosen folder.
    @objc func bersihkan(_ p: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let l = p.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !l.isEmpty else { return }
        Task { @MainActor in Store.shared.add(l, auto: true) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}

@main struct Main {
    static func main() {
        let a = CommandLine.arguments
        if a.count > 2, a[1] == "--check" {
            for f in a.dropFirst(2) { do { let r = try Cleaner.inspect(URL(fileURLWithPath: f)); print("\(f)|\(r.ai.joined(separator: ", "))|\(r.data.joined(separator: ", "))") } catch { print("\(f)|GAGAL|\(error.localizedDescription)") } }
            exit(0)
        }
        if a.count > 2, a[1] == "--clean" {              // same code path without the window
            var bad = false
            for f in a.dropFirst(2) {
                do { print(try Cleaner.clean(URL(fileURLWithPath: f), keep: ProcessInfo.processInfo.environment["KUPAS_SIMPAN"]?.components(separatedBy: ",") ?? []).0.path) } catch { bad = true; print("GAGAL \(f): \(error.localizedDescription)") }
            }
            exit(bad ? 1 : 0)
        }
        CleanApp.main()
    }
}
struct CleanApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        Window("Kupas Metadata", id: "main") { ContentView() }.windowStyle(.hiddenTitleBar).defaultSize(width: 780, height: 740)
            .commands { CommandGroup(replacing: .appSettings) { Button(t("Pengaturan") + "…") { Store.shared.settings = true }.keyboardShortcut(",") } }
    }
}

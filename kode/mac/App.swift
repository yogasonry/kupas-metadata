import SwiftUI
import UniformTypeIdentifiers

struct Item: Identifiable {
    enum State { case waiting, checking, ready, working, done(URL), failed(String) }
    let id = UUID()
    let url: URL
    var state: State = .waiting
    var found: Found?
    var isReady: Bool { if case .ready = state { return true }; return false }
    var hasAI: Bool { !(found?.ai.isEmpty ?? true) }
    var story: String? {
        guard let f = found else { return nil }
        switch state {
        case .failed: return nil
        case .done:
            let all = (f.ai.isEmpty ? [] : ["jejak AI (" + f.ai.joined(separator: ", ") + ")"]) + f.data
            return all.isEmpty ? "Nggak ada metadata yang perlu dihapus" : "Terhapus: " + all.joined(separator: ", ")
        default:
            let ai = f.ai.isEmpty ? "Nggak ada jejak AI di metadata" : "Ada jejak AI: " + f.ai.joined(separator: ", ")
            return f.data.isEmpty ? ai : ai + ". Data lain: " + (f.data == ["Data lain"] ? "catatan software" : f.data.joined(separator: ", "))
        }
    }
}

@MainActor final class Store: ObservableObject {
    static let shared = Store()
    @Published var items: [Item] = []
    @Published private(set) var cleaned = 0
    private var running = false

    var busy: Bool { items.contains { switch $0.state { case .waiting, .checking, .working: return true; default: return false } } }
    var ready: [Item] { items.filter(\.isReady) }
    var outputs: [URL] { items.compactMap { if case .done(let u) = $0.state { return u }; return nil } }
    var failures: Int { items.filter { if case .failed = $0.state { return true }; return false }.count }

    func add(_ urls: [URL]) {
        for u in urls {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
            if isDir.boolValue {
                let kids = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
                items += kids.filter { Cleaner.isPhoto($0) || Cleaner.isVideo($0) }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }.map { Item(url: $0) }
            } else { items.append(Item(url: u)) }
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
        }
    }
    func cleanAll() {
        guard !running else { return }
        running = true
        let ids = ready.map(\.id)
        Task {
            for id in ids {
                guard let i = items.firstIndex(where: { $0.id == id }) else { continue }
                let url = items[i].url
                items[i].state = .working
                let r = await Task.detached { Result { try Cleaner.clean(url) } }.value
                guard let j = items.firstIndex(where: { $0.id == id }) else { continue }
                switch r {
                case .success(let u): items[j].state = .done(u)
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
        p.allowedContentTypes = (PhotoCleaner.extensions.union(VideoCleaner.extensions)).compactMap { UTType(filenameExtension: $0) }
        p.prompt = "Periksa"
        if p.runModal() == .OK { add(p.urls) }
    }
}

/// Sogan palette, light and dark.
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
    /// AI traces that are still in the file stand out in red.
    private func line(_ s: String) -> Text {
        guard item.isReady, item.hasAI, let ai = item.found?.ai else { return Text(s).font(.text(13)) }
        let head = "Ada jejak AI: " + ai.joined(separator: ", ")
        return Text(head).font(.bold(13)).foregroundColor(Tone.red) + Text(String(s.dropFirst(head.count))).font(.text(13))
    }
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.url.lastPathComponent).font(.bold(14)).lineLimit(1).truncationMode(.middle)
                if let s = item.story { line(s).lineLimit(1).truncationMode(.tail).help(s) }
            }
            Spacer(minLength: 8)
            detail.font(.text(14)).lineLimit(1).fixedSize()
            switch item.state { case .checking, .working: ProgressView().controlSize(.mini); default: EmptyView() }
            if case .done(let u) = item.state {
                Button { NSWorkspace.shared.activateFileViewerSelecting([u]) } label: { Text("Lihat").font(.bold(14)).underline() }
                    .buttonStyle(.plain).help("Tampilkan di Finder").accessibilityLabel("Tampilkan \(u.lastPathComponent) di Finder")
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
        case .waiting: Text("Menunggu")
        case .checking: Text("Memeriksa…")
        case .ready: EmptyView()
        case .working: Text("Membersihkan…")
        case .done: Text("Bersih")
        case .failed(let m): Text(m).font(.bold(14)).foregroundColor(Tone.bad)
        }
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
                if compact {
                    ScrollView { LazyVStack(spacing: 4) { ForEach(store.items) { Row(item: $0) } } }.frame(minHeight: CGFloat(min(store.items.count, 3)) * 52 - 4, maxHeight: CGFloat(min(store.items.count, 5)) * 52 - 4)
                    HStack(spacing: 10) {
                        Text(summary).font(.text(15))
                        Spacer()
                        Button { store.items.removeAll() } label: { Text("Kosongkan").font(.bold(14)).underline() }.buttonStyle(.plain).disabled(store.busy).padding(.trailing, 8)
                        if store.outputs.isEmpty || !store.ready.isEmpty {
                            Button(store.ready.count > 1 ? "Bersihkan semua" : "Bersihkan") { store.cleanAll() }.buttonStyle(KupasButton()).disabled(store.busy || store.ready.isEmpty)
                        } else {
                            Button("Tampilkan di Finder") { NSWorkspace.shared.activateFileViewerSelecting(store.outputs) }.buttonStyle(KupasButton())
                        }
                    }.padding(.vertical, 12)
                } else {
                    if updater.state != .none { news }
                    Text("Filemu nggak ke mana-mana. Watermark SynthID nggak bisa dibaca atau dihapus.").multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    Color.clear.frame(height: 10)
                }
                footer
            }
            .font(.text(15)).padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 14).fixedSize(horizontal: false, vertical: !compact)
        }
        .frame(minWidth: 560, minHeight: 600)
        .foregroundStyle(Tone.ink).tint(Tone.ink).background(Tone.paper.ignoresSafeArea())
        .onAppear { NSApp.appearance = theme.appearance }.onChange(of: theme) { NSApp.appearance = $0.appearance }
        .task {
            await updater.check()
            #if UJI
            await update()
            #endif
        }
        .onChange(of: compact) { if $0 { tell(0) } }
        .task { try? await Task.sleep(nanoseconds: 2_500_000_000); if page == 0, !compact { wiggle() } }
        .onChange(of: store.cleaned) { _ in if !store.outputs.isEmpty { showPeel() } }
        .dropDestination(for: URL.self) { urls, _ in store.add(urls); return true } isTargeted: { hover = $0 }
    }
    /// New version: one click downloads it, then the app restarts itself. It waits while files are listed.
    private var news: some View {
        HStack(spacing: 12) {
            Text(updater.text).frame(maxWidth: .infinity, alignment: .leading)
            if updater.state == .failed { Link("Unduh manual", destination: URL(string: "https://kupasmeta.pages.dev")!).font(.bold(14)).underline() }
            if case .loading = updater.state { ProgressView().controlSize(.small).padding(.trailing, 8).frame(height: 36) }
            else { Button(updater.state == .ready ? "Pasang" : updater.state == .failed ? "Coba lagi" : "Perbarui") { Task { await update() } }.buttonStyle(KupasButton()) }
        }
        .padding(.leading, 14).padding(8).background(RoundedRectangle(cornerRadius: 5).fill(Tone.waiting)).padding(.bottom, 12)
    }
    private func update() async {
        await updater.download()
        if updater.state == .ready, !compact { updater.install() }
    }
    /// The salak shows its clean side when files come out clean.
    private func showPeel() {
        page = 0; peel?.cancel(); peeled = true
        peel = Task { try? await Task.sleep(nanoseconds: 6_000_000_000); if !Task.isCancelled { peeled = false } }
    }
    private var summary: String {
        let n = store.ready.count, ai = store.ready.filter(\.hasAI).count
        var s = n > 0 ? (ai > 0 ? "\(ai) dari \(n) file ada jejak AI" : "Nggak ada jejak AI di metadata") : "\(store.outputs.count) dari \(store.items.count) selesai"
        if store.failures > 0 { s += ", \(store.failures) gagal" }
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
    private func label(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 9) { Image(systemName: symbol).font(.system(size: 23, weight: .medium)); Text(text).font(.bold(16)) }
            .frame(height: 40).contentShape(Rectangle())
    }
    private var share: some View {
        ShareLink(item: URL(string: "https://kupasmeta.pages.dev")!, message: Text("Hapus lokasi, prompt AI, dan data kamera dari foto dan video. Gratis.")) { label("square.and.arrow.up", "Bagikan aplikasi") }
            .buttonStyle(.plain).help("Bagikan tautan Kupas Metadata")
    }
    private var look: some View {
        Button { theme = theme.next } label: { label(theme.symbol, "Tema") }
            .buttonStyle(.plain).help("Tema: \(theme.label)").accessibilityLabel("Tema, sekarang \(theme.label)")
    }
    private var credit: some View {
        VStack(spacing: 4) {
            brand
            HStack(spacing: 0) {
                Text("Dibuat oleh ")
                Link(destination: URL(string: "https://www.instagram.com/yogasonry")!) { Text("@yogasonry").underline() }.help("Buka Instagram @yogasonry")
                Text(", 2026")
            }.font(.text(14))
        }.fixedSize()
    }
    /// Share on the left, theme on the right; narrow windows put them under the name.
    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 0) {
                share.frame(width: 178, alignment: .leading); Spacer(minLength: 8); credit; Spacer(minLength: 8); look.frame(width: 178, alignment: .trailing)
            }
            VStack(spacing: 4) { credit; HStack { share; Spacer(minLength: 8); look } }
        }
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
                Text(Self.tip).font(.bold(14)).multilineTextAlignment(.center).frame(width: 200).padding(.vertical, 7).padding(.horizontal, 6)
                    .foregroundStyle(Tone.paper).background(RoundedRectangle(cornerRadius: 9).fill(Tone.ink)).fixedSize().offset(y: -4)
                    .opacity(invite && page == 0 && !hover ? 1 : 0).animation(still ? nil : .easeOut(duration: 0.15), value: invite).allowsHitTesting(false)
            }
            .accessibilityElement().accessibilityLabel(Self.tip).accessibilityAddTraits(.isButton).accessibilityAction { tell((page + 1) % (Self.tale.count + 1)) }
    }
    private func prompt(_ height: CGFloat) -> some View {
        VStack(spacing: 12) {
            if page > 0, !hover {
                let t = Self.tale[page - 1]
                Text(t.0).font(.bold(min(max(height * 0.045, 20), 32))).fixedSize()
                Text(t.1).font(.text(min(max(height * 0.03, 15), 19))).multilineTextAlignment(.center).frame(maxWidth: 430).fixedSize(horizontal: false, vertical: true).padding(.top, -7)
                if !compact { Text(page < Self.tale.count ? "Klik salaknya lagi (\(page)/\(Self.tale.count))" : "Klik salaknya buat pakai kulit lagi").font(.text(14)).opacity(0.8).padding(.top, -5) }
            } else {
            Text(hover ? "Lepaskan untuk mengupas" : "Seret foto atau video ke sini").font(.bold(min(max(height * 0.045, 20), 32))).fixedSize()
            if !compact { Text("Langsung dicek ada jejak AI atau nggak").font(.text(min(max(height * 0.031, 15), 20))).fixedSize().padding(.top, -7) }
            Text("JPG, PNG, WebP, HEIC, AVIF,\u{00A0}MP4, MOV, M4V, MKV, WebM").font(.text(min(max(height * 0.028, 14), 18)))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, -7)
            }
            Button("Pilih file") { store.pick() }.buttonStyle(KupasButton())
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
                do { print(try Cleaner.clean(URL(fileURLWithPath: f)).path) } catch { bad = true; print("GAGAL \(f): \(error.localizedDescription)") }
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
    }
}

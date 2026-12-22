import SwiftUI
import UniformTypeIdentifiers

struct Item: Identifiable {
    enum State { case waiting, working, done(URL), failed(String) }
    let id = UUID()
    let url: URL
    var state: State = .waiting
}

@MainActor final class Store: ObservableObject {
    static let shared = Store()
    @Published var items: [Item] = []
    private var running = false

    var busy: Bool { items.contains { if case .waiting = $0.state { return true }; if case .working = $0.state { return true }; return false } }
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
        run()
    }
    private func run() {
        guard !running else { return }
        running = true
        Task {
            while let i = items.firstIndex(where: { if case .waiting = $0.state { return true }; return false }) {
                let id = items[i].id, url = items[i].url
                items[i].state = .working
                let r = await Task.detached { Result { try Cleaner.clean(url) } }.value
                guard let j = items.firstIndex(where: { $0.id == id }) else { continue }
                switch r {
                case .success(let u): items[j].state = .done(u)
                case .failure(let e): items[j].state = .failed(e.localizedDescription)
                }
            }
            running = false
        }
    }
    func pick() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true; p.canChooseDirectories = true
        p.allowedContentTypes = (PhotoCleaner.extensions.union(VideoCleaner.extensions)).compactMap { UTType(filenameExtension: $0) }
        p.prompt = "Bersihkan"
        if p.runModal() == .OK { add(p.urls) }
    }
}

/// Salak palette, light and dark.
enum Tone {
    static func pair(_ l: UInt32, _ d: UInt32) -> Color {
        func c(_ v: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(d) : c(l) })
    }
    static let bg = pair(0xE6F5DD, 0x12211A), card = pair(0xFBFFF8, 0x1B3025), text = pair(0x2B1208, 0xF4F1E6), dim = pair(0x5C4637, 0xB9C4B4)
    static let soft = pair(0xD3ECC6, 0x24402F), line = pair(0xBFDCAE, 0x35563F), accent = pair(0x7A3110, 0xFFB98A)
    static let button = pair(0x8A3A16, 0xA84C1F), ink = pair(0x4A1D0C, 0x0A130E), ok = pair(0x1D6B35, 0x8FDC9F), bad = pair(0xA81F1F, 0xFF9A8F)
}

struct SalakButton: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.body.weight(.semibold)).padding(.horizontal, 15).padding(.vertical, 7)
            .foregroundStyle(primary ? Color.white : Tone.text)
            .background(RoundedRectangle(cornerRadius: 10).fill(primary ? Tone.button : Tone.card)
                .shadow(color: primary ? Tone.ink : .clear, radius: 0, y: c.isPressed ? 1 : 3))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(primary ? Color.clear : Tone.line))
            .offset(y: c.isPressed ? 2 : 0).opacity(enabled ? 1 : 0.5)
    }
}

enum Theme: String, CaseIterable {
    case auto, light, dark
    var label: String { self == .auto ? "Otomatis" : self == .light ? "Terang" : "Gelap" }
    var appearance: NSAppearance? { self == .auto ? nil : NSAppearance(named: self == .light ? .aqua : .darkAqua) }
}

struct Row: View {
    let item: Item
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: Cleaner.isVideo(item.url) ? "film" : "photo").font(.title3).foregroundStyle(Tone.accent).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                detail.font(.caption).foregroundStyle(Tone.dim).lineLimit(2)
            }
            Spacer(minLength: 8)
            status
        }.padding(.vertical, 5)
    }
    @ViewBuilder var detail: some View {
        switch item.state {
        case .waiting: Text("Menunggu")
        case .working: Text("Membersihkan…")
        case .done(let u): Text("Tersimpan sebagai \(u.lastPathComponent)").truncationMode(.middle)
        case .failed(let m): Text(m).foregroundColor(Tone.bad)
        }
    }
    @ViewBuilder var status: some View {
        switch item.state {
        case .waiting: Image(systemName: "clock").foregroundStyle(.tertiary)
        case .working: ProgressView().controlSize(.small)
        case .done(let u):
            Button { NSWorkspace.shared.activateFileViewerSelecting([u]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help("Tampilkan di Finder").accessibilityLabel("Tampilkan di Finder")
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Tone.ok).accessibilityLabel("Selesai")
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tone.bad).accessibilityLabel("Gagal")
        }
    }
}

struct ContentView: View {
    @ObservedObject var store = Store.shared
    @State private var hover = false
    @AppStorage("tema") private var theme = Theme.auto
    static let salak = Bundle.main.url(forResource: "salak", withExtension: "png").flatMap { NSImage(contentsOf: $0) } ?? NSImage()
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Bersihkan Metadata").font(.system(.title2, design: .rounded).weight(.heavy))
                Spacer()
                Picker("Tema", selection: $theme) { ForEach(Theme.allCases, id: \.self) { Text($0.label) } }.pickerStyle(.menu).fixedSize()
            }
            drop
            if !store.items.isEmpty {
                List(store.items) { Row(item: $0) }
                    .listStyle(.inset).scrollContentBackground(.hidden).background(Tone.card)
                    .clipShape(RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Tone.line))
                HStack {
                    Text(summary).font(.callout).foregroundStyle(Tone.dim)
                    Spacer()
                    Button("Kosongkan daftar") { store.items.removeAll() }.buttonStyle(SalakButton(primary: false)).disabled(store.busy)
                    Button("Tampilkan di Finder") { NSWorkspace.shared.activateFileViewerSelecting(store.outputs) }
                        .buttonStyle(SalakButton()).disabled(store.outputs.isEmpty)
                }
            }
            HStack(spacing: 4) {
                Text("Dibuat oleh").foregroundStyle(Tone.dim)
                Link("@yogasonry", destination: URL(string: "https://www.instagram.com/yogasonry")!).foregroundStyle(Tone.accent).help("Buka Instagram @yogasonry")
            }.font(.caption)
        }
        .padding(18)
        .frame(minWidth: 480, minHeight: 480)
        .foregroundStyle(Tone.text).tint(Tone.accent).background(Tone.bg.ignoresSafeArea())
        .onAppear { NSApp.appearance = theme.appearance }.onChange(of: theme) { NSApp.appearance = $0.appearance }
        .dropDestination(for: URL.self) { urls, _ in store.add(urls); return true } isTargeted: { hover = $0 }
    }
    var summary: String {
        var s = "\(store.outputs.count) dari \(store.items.count) selesai"
        if store.failures > 0 { s += ", \(store.failures) gagal" }
        return s
    }
    var drop: some View {
        let compact = !store.items.isEmpty
        let layout = compact ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 12))
        return layout {
            Image(nsImage: Self.salak).resizable().scaledToFit().frame(height: compact ? 92 : 170)
                .rotationEffect(.degrees(hover ? 8 : 0)).scaleEffect(hover ? 1.08 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.35), value: hover).accessibilityHidden(true)
            VStack(alignment: compact ? .leading : .center, spacing: 10) {
                Text(hover ? "Lepaskan untuk mengupas" : "Seret foto atau video ke sini").font(.system(compact ? .title3 : .title2, design: .rounded).weight(.bold))
                if !compact {
                    Text("JPG, PNG, WebP, HEIC, AVIF, MP4, MOV, M4V, MKV, WebM\nFile asli tidak diubah. Salinan bersih disimpan di folder yang sama.")
                        .font(.callout).foregroundStyle(Tone.dim).multilineTextAlignment(.center)
                }
                Button("Pilih file…") { store.pick() }.buttonStyle(SalakButton())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: compact ? 130 : .infinity)
        .background(RoundedRectangle(cornerRadius: 22).fill(hover ? Tone.line : Tone.soft))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Tone.accent, style: StrokeStyle(lineWidth: 2.5, dash: hover ? [] : [8, 6])))
        .animation(.easeOut(duration: 0.15), value: hover)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) { Task { @MainActor in Store.shared.add(urls) } }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}

@main struct Main {
    static func main() {
        let a = CommandLine.arguments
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
        Window("Bersihkan Metadata", id: "main") { ContentView() }.defaultSize(width: 600, height: 580)
    }
}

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

struct Row: View {
    let item: Item
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: Cleaner.isVideo(item.url) ? "film" : "photo").font(.title3).foregroundStyle(.secondary).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                detail.font(.caption).foregroundStyle(.secondary).lineLimit(2)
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
        case .failed(let m): Text(m).foregroundColor(.red)
        }
    }
    @ViewBuilder var status: some View {
        switch item.state {
        case .waiting: Image(systemName: "clock").foregroundStyle(.tertiary)
        case .working: ProgressView().controlSize(.small)
        case .done(let u):
            Button { NSWorkspace.shared.activateFileViewerSelecting([u]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help("Tampilkan di Finder").accessibilityLabel("Tampilkan di Finder")
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Selesai")
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).accessibilityLabel("Gagal")
        }
    }
}

struct ContentView: View {
    @ObservedObject var store = Store.shared
    @State private var hover = false
    var body: some View {
        VStack(spacing: 14) {
            drop
            if !store.items.isEmpty {
                List(store.items) { Row(item: $0) }
                    .listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 10))
                HStack {
                    Text(summary).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Kosongkan daftar") { store.items.removeAll() }.disabled(store.busy)
                    Button("Tampilkan di Finder") { NSWorkspace.shared.activateFileViewerSelecting(store.outputs) }
                        .buttonStyle(.borderedProminent).disabled(store.outputs.isEmpty)
                }
            }
            HStack(spacing: 4) {
                Text("Dibuat oleh").foregroundStyle(.secondary)
                Link("@yogasonry", destination: URL(string: "https://www.instagram.com/yogasonry")!).help("Buka Instagram @yogasonry")
            }.font(.caption)
        }
        .padding(18)
        .frame(minWidth: 480, minHeight: 440)
        .dropDestination(for: URL.self) { urls, _ in store.add(urls); return true } isTargeted: { hover = $0 }
    }
    var summary: String {
        var s = "\(store.outputs.count) dari \(store.items.count) selesai"
        if store.failures > 0 { s += ", \(store.failures) gagal" }
        return s
    }
    var drop: some View {
        let compact = !store.items.isEmpty
        return VStack(spacing: compact ? 6 : 12) {
            Image(systemName: "square.and.arrow.down").font(.system(size: compact ? 24 : 44, weight: .light)).foregroundStyle(Color.accentColor)
            Text(hover ? "Lepaskan untuk membersihkan" : "Seret foto atau video ke sini").font(compact ? .headline : .title2.weight(.semibold))
            if !compact {
                Text("JPG, PNG, WebP, HEIC, AVIF, MP4, MOV, M4V, MKV, WebM\nFile asli tidak diubah. Salinan bersih disimpan di folder yang sama.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button("Pilih file…") { store.pick() }.padding(.top, compact ? 0 : 4)
        }
        .frame(maxWidth: .infinity, maxHeight: compact ? 120 : .infinity)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor.opacity(hover ? 0.14 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor.opacity(hover ? 1 : 0.45), style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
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
        Window("Bersihkan Metadata", id: "main") { ContentView() }.defaultSize(width: 560, height: 520)
    }
}

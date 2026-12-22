import SwiftUI
@MainActor func go() {
    let v = ZStack {
        RoundedRectangle(cornerRadius: 185, style: .continuous).fill(LinearGradient(colors: [Color(red: 0.16, green: 0.52, blue: 0.96), Color(red: 0.05, green: 0.27, blue: 0.70)], startPoint: .top, endPoint: .bottom)).frame(width: 824, height: 824)
        Image(systemName: "photo.on.rectangle.angled").font(.system(size: 400)).foregroundStyle(.white)
    }.frame(width: 1024, height: 1024)
    let c = ImageRenderer(content: v).cgImage!
    try! NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
MainActor.assumeIsolated { go() }

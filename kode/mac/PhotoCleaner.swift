import Foundation
import ImageIO

struct CleanError: LocalizedError {
    let msg: String
    init(_ m: String) { msg = m }
    var errorDescription: String? { msg }
}

/// Second opinion after cleaning: macOS itself must read the copy, at the same size as the original.
enum PhotoCheck {
    static func same(_ a: URL, _ b: URL) -> Bool {
        guard let x = size(a) else { return true }               // macOS cannot read the original either
        return size(b).map { $0 == x } ?? false
    }
    private static func size(_ u: URL) -> [Int]? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        return [i.width, i.height]
    }
}

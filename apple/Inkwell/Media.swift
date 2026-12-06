// Pictures, as Inkwell shows them: decoded at a size iOS can draw (very
// large photos are scaled down), turned the right way up, and small ones
// for folders made in memory only.

import ImageIO
import MobileCoreServices
import UIKit
import UniformTypeIdentifiers

enum Media {
    /// What `bytes` show, no bigger than `max` pixels on a side.
    static func image(_ bytes: Data, max: Int = 4096) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
        return image(src, max: max)
    }

    static func image(_ url: URL, max: Int = 4096) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return image(src, max: max)
    }

    private static func image(_ src: CGImageSource, max: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Width and height as the file has them (before turning).
    static func size(_ bytes: Data) -> CGSize? {
        guard let src = CGImageSourceCreateWithData(bytes as CFData, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return CGSize(width: w, height: h)
    }

    /// `image` as a file: a JPEG if `name` was one, else a PNG. Only the
    /// pixels: no location, camera or other details from the original.
    static func encode(_ image: UIImage, like name: String) -> (Data, String)? {
        guard let cg = image.cgImage else { return nil }
        let png = !["jpg", "jpeg"].contains((name as NSString).pathExtension.lowercased())
        let type = (png ? UTType.png : UTType.jpeg).identifier as CFString
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type, 1, nil) else { return nil }
        let props: [CFString: Any] = png ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.92]
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (out as Data, png ? "png" : "jpg")
    }

    static func isComic(_ url: URL) -> Bool { url.pathExtension.lowercased() == "cbz" }
    static func isPicture(_ url: URL) -> Bool { Cbz.isPicture(url.lastPathComponent) }

    /// Small pictures for folders, kept in memory only.
    static let thumbs = NSCache<NSURL, UIImage>()

    static func thumbnail(_ url: URL, _ done: @escaping (UIImage?) -> Void) {
        if let t = thumbs.object(forKey: url as NSURL) { return done(t) }
        DispatchQueue.global(qos: .userInitiated).async {
            var image: UIImage?
            if isComic(url) {
                // A comic shows its cover.
                if let c = Cbz.open(url), let first = c.pages.first, let bytes = c.read(first) { image = Media.image(bytes, max: 320) }
            } else {
                image = Media.image(url, max: 320)
            }
            if let i = image { thumbs.setObject(i, forKey: url as NSURL) }
            DispatchQueue.main.async { done(image) }
        }
    }

    /// Where pictures handed to another app go: a copy of just that one,
    /// cleared at the next start.
    static let shareDir = FileManager.default.temporaryDirectory.appendingPathComponent("share")

    static func clearShared() {
        try? FileManager.default.removeItem(at: shareDir)
    }

    static func shareCopy(_ bytes: Data, name: String) -> URL? {
        try? FileManager.default.createDirectory(at: shareDir, withIntermediateDirectories: true)
        let dir = shareDir.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let u = dir.appendingPathComponent(name.isEmpty ? "picture" : name)
        return (try? bytes.write(to: u, options: .completeFileProtection)) != nil ? u : nil
    }
}

/// A file or folder iOS lets Inkwell read: while it's in use, its leave is held.
final class Access {
    let url: URL
    private let held: Bool
    init(_ url: URL) {
        self.url = url
        held = url.startAccessingSecurityScopedResource()
    }
    deinit { if held { url.stopAccessingSecurityScopedResource() } }
}

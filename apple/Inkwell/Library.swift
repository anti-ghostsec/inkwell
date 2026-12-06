// What Inkwell keeps, on this device only (never in backups): your
// choices, the folders you added, and (only as you chose) your page in
// comics, by scrambled fingerprint or with Continue reading. As Inkwell for
// Android keeps it.

import CryptoKit
import Foundation
import Security

/// A comic you've read in, and where you got to. `bookmark` is iOS's lasting
/// leave to open it again.
struct Reading {
    let bookmark: Data
    let name: String
    let page: Int
    let pages: Int
}

/// A folder you added: iOS lets Inkwell read in it until you remove it.
struct Folder {
    let bookmark: Data
    let name: String
}

enum Memory: String {
    /// Nothing.
    case off
    /// Your page (and manga or not) in each comic, under a scrambled
    /// fingerprint of the comic only: no names, no addresses, no dates.
    case place
    /// That, and Continue reading: each comic's name and where it is.
    case list
}

final class Library {
    static let shared = Library()

    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }()
    private var obj: [String: Any]

    private init() {
        obj = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    private func save() {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
        // Kept off iCloud and iTunes backups and device transfers.
        var u = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? u.setResourceValues(values)
    }

    private func bool(_ key: String, _ fallback: Bool) -> Bool { obj[key] as? Bool ?? fallback }
    private func set(_ key: String, _ value: Any?) {
        obj[key] = value
        save()
    }

    /// Comics: one whole page to a screen, rather than each page as wide as the screen.
    var wholePages: Bool {
        get { bool("whole_pages", true) }
        set { set("whole_pages", newValue) }
    }

    /// Covered when you leave Inkwell, so the app switcher shows nothing of it.
    var hidden: Bool {
        get { bool("private", true) }
        set { set("private", newValue) }
    }

    var keepScreenOn: Bool {
        get { bool("keep_screen_on", true) }
        set { set("keep_screen_on", newValue) }
    }

    var barsOffComics: Bool {
        get { bool("bars_off", false) }
        set { set("bars_off", newValue) }
    }

    var barsOffPictures: Bool {
        get { bool("bars_off_pictures", false) }
        set { set("bars_off_pictures", newValue) }
    }

    /// nil until you've been asked; nothing is kept until then.
    var memory: Memory? {
        get { (obj["memory"] as? String).flatMap(Memory.init) }
        set {
            obj["memory"] = newValue?.rawValue
            if newValue != .list { obj["reading"] = nil }
            if newValue == nil || newValue == .off { obj["places"] = nil }
            save()
        }
    }

    private var keeps: Bool { memory == .place || memory == .list }

    /// The key fingerprints are scrambled with: random, made on this
    /// device, never leaving it.
    private func key() -> SymmetricKey {
        if let s = obj["place_key"] as? String, let d = Data(base64Encoded: s) { return SymmetricKey(data: d) }
        var d = Data(count: 32)
        _ = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        set("place_key", d.base64EncodedString())
        return SymmetricKey(data: d)
    }

    /// A comic's id, keyed: what's stored instead of its name.
    private func mark(_ id: Data) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: id, using: key())
        return Data(mac).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private var places: [[String: Any]] { obj["places"] as? [[String: Any]] ?? [] }

    func placeOf(_ id: Data) -> Int? {
        guard keeps else { return nil }
        let m = mark(id)
        return places.first { $0["m"] as? String == m }?["p"] as? Int
    }

    /// Keeps your page in the comic (the latest first, the last 500 only).
    func setPlace(_ id: Data, _ page: Int, rtl: Bool? = nil) {
        guard keeps else { return }
        let m = mark(id)
        let old = places.first { $0["m"] as? String == m }
        var entry: [String: Any] = ["m": m, "p": page]
        if let r = rtl ?? old?["r"] as? Bool { entry["r"] = r }
        set("places", Array(([entry] + places.filter { $0["m"] as? String != m }).prefix(500)))
    }

    /// Read right to left (manga): off until you choose; a comic you
    /// haven't chosen for goes the way you chose last.
    func rightToLeft(_ id: Data?) -> Bool {
        let last = bool("rtl_last", false)
        guard let id = id, keeps else { return last }
        let m = mark(id)
        return places.first { $0["m"] as? String == m }?["r"] as? Bool ?? last
    }

    func setRightToLeft(_ id: Data?, _ page: Int, _ on: Bool) {
        set("rtl_last", on)
        if let id = id { setPlace(id, page, rtl: on) }
    }

    // ---- Continue reading ----

    func reading() -> [Reading] {
        (obj["reading"] as? [[String: Any]] ?? []).compactMap { o in
            guard let b = (o["b"] as? String).flatMap({ Data(base64Encoded: $0) }) else { return nil }
            return Reading(bookmark: b, name: o["name"] as? String ?? "", page: o["page"] as? Int ?? 0, pages: o["pages"] as? Int ?? 0)
        }
    }

    /// Where you are in a comic; the newest first, only the last 50. No
    /// dates or times, only the order. Only with Continue reading.
    func setReading(_ url: URL, name: String, page: Int, pages: Int) {
        guard memory == .list, let b = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        let list = reading().filter { !same($0.bookmark, url) }
        let entry: [String: Any] = ["b": b.base64EncodedString(), "name": name, "page": page, "pages": pages]
        set("reading", [entry] + list.prefix(49).map { ["b": $0.bookmark.base64EncodedString(), "name": $0.name, "page": $0.page, "pages": $0.pages] })
    }

    func forget(_ r: Reading) {
        let list = reading().filter { $0.bookmark != r.bookmark }
        set("reading", list.map { ["b": $0.bookmark.base64EncodedString(), "name": $0.name, "page": $0.page, "pages": $0.pages] })
    }

    private func same(_ bookmark: Data, _ url: URL) -> Bool {
        var stale = false
        return (try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale))?.standardizedFileURL == url.standardizedFileURL
    }

    // ---- folders ----

    func folders() -> [Folder] {
        (obj["folders"] as? [[String: Any]] ?? []).compactMap { o in
            guard let b = (o["b"] as? String).flatMap({ Data(base64Encoded: $0) }) else { return nil }
            return Folder(bookmark: b, name: o["name"] as? String ?? "")
        }.sorted { Natural.less($0.name, $1.name) }
    }

    func addFolder(_ url: URL) {
        guard let b = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        let list = folders().filter { !same($0.bookmark, url) }.map { ["b": $0.bookmark.base64EncodedString(), "name": $0.name] }
        set("folders", list + [["b": b.base64EncodedString(), "name": url.lastPathComponent]])
    }

    func removeFolder(_ f: Folder) {
        set("folders", folders().filter { $0.bookmark != f.bookmark }.map { ["b": $0.bookmark.base64EncodedString(), "name": $0.name] })
    }

    static func resolve(_ bookmark: Data) -> URL? {
        var stale = false
        return try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    }
}

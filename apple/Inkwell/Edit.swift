// Inkwell for iOS: Edit, as on FerroOS and Android. Drag to draw a box, then
// Crop to it or Black it out (what was under it is gone from the copy, not
// hidden); turn the picture a quarter either way; Undo step by step. Save
// writes a new file next to the original ("photo-edited.jpg"), with only
// the pixels: no location, camera or other details. The original is never
// changed.

import UIKit

final class EditViewController: UIViewController, UIDocumentPickerDelegate {
    private var image: UIImage
    private let name: String
    private let beside: URL?
    private let done: (URL?) -> Void
    private var undo: [UIImage] = []
    private var savedAt = 0
    private var savedURL: URL?

    private let imageView = UIImageView()
    private let boxView = UIView()
    private var box: CGRect?
    private var dragFrom: CGPoint?

    /// How much Undo keeps, as on FerroOS.
    private static let maxUndoBytes = 256 << 20

    init(image: UIImage, name: String, beside: URL?, done: @escaping (URL?) -> Void) {
        self.image = Self.flat(image)
        self.name = name
        self.beside = beside
        self.done = done
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        overrideUserInterfaceStyle = .dark
        imageView.contentMode = .scaleAspectFit
        imageView.image = image
        imageView.isUserInteractionEnabled = true
        boxView.layer.borderColor = UIColor.systemYellow.cgColor
        boxView.layer.borderWidth = 2
        boxView.backgroundColor = UIColor.systemYellow.withAlphaComponent(0.15)
        boxView.isHidden = true
        imageView.addSubview(boxView)
        imageView.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(drag(_:))))

        var rows: [UIStackView] = []
        for row in [[("Crop", "crop"), ("Black out", "black"), ("Undo", "undo")],
                    [("⟲", "left"), ("⟳", "right"), ("Save", "save"), ("Done", "done")]] {
            let line = UIStackView(arrangedSubviews: row.map { t, key in
                let b = UIButton(type: .system)
                b.setTitle(t, for: .normal)
                b.titleLabel?.font = .systemFont(ofSize: 17)
                b.accessibilityLabel = key == "left" ? "Turn left" : key == "right" ? "Turn right" : t
                b.addAction(UIAction { [weak self] _ in self?.act(key) }, for: .touchUpInside)
                return b
            })
            line.distribution = .fillEqually
            rows.append(line)
        }
        let bar = UIStackView(arrangedSubviews: rows)
        bar.axis = .vertical
        bar.spacing = 4
        bar.backgroundColor = UIColor(white: 0.08, alpha: 1)
        bar.isLayoutMarginsRelativeArrangement = true
        bar.layoutMargins = UIEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        for v in [imageView, bar] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: g.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: g.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: g.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: g.bottomAnchor),
        ])
    }

    /// Drawn at its own pixels, the right way up.
    private static func flat(_ i: UIImage) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: i.size.width * i.scale, height: i.size.height * i.scale), format: f).image { _ in
            i.draw(in: CGRect(origin: .zero, size: CGSize(width: i.size.width * i.scale, height: i.size.height * i.scale)))
        }
    }

    /// Where the picture is drawn in the image view (it's fitted inside it).
    private var drawn: CGRect {
        let b = imageView.bounds
        let s = min(b.width / image.size.width, b.height / image.size.height)
        let w = image.size.width * s, h = image.size.height * s
        return CGRect(x: (b.width - w) / 2, y: (b.height - h) / 2, width: w, height: h)
    }

    @objc private func drag(_ g: UIPanGestureRecognizer) {
        let d = drawn
        let p = g.location(in: imageView)
        let clamped = CGPoint(x: min(max(p.x, d.minX), d.maxX), y: min(max(p.y, d.minY), d.maxY))
        switch g.state {
        case .began: dragFrom = clamped
        case .changed, .ended:
            guard let from = dragFrom else { return }
            let r = CGRect(x: min(from.x, clamped.x), y: min(from.y, clamped.y), width: abs(clamped.x - from.x), height: abs(clamped.y - from.y))
            boxView.frame = r
            boxView.isHidden = r.width < 2 || r.height < 2
            // In the picture's own pixels.
            let s = image.size.width / d.width
            box = boxView.isHidden ? nil : CGRect(x: (r.minX - d.minX) * s, y: (r.minY - d.minY) * s, width: r.width * s, height: r.height * s).integral
        default: break
        }
    }

    private func push(_ next: UIImage) {
        undo.append(image)
        image = next
        imageView.image = next
        box = nil
        boxView.isHidden = true
        // Undo keeps so much; the oldest steps go past it (one is always kept).
        func bytes(_ i: UIImage) -> Int { Int(i.size.width * i.size.height * 4) }
        while undo.reduce(0, { $0 + bytes($1) }) > Self.maxUndoBytes && undo.count > 1 {
            undo.removeFirst()
            savedAt -= 1
        }
    }

    private func render(_ size: CGSize, _ draw: (CGContext) -> Void) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = false
        return UIGraphicsImageRenderer(size: size, format: f).image { draw($0.cgContext) }
    }

    private func act(_ key: String) {
        switch key {
        case "crop":
            guard let r = box?.intersection(CGRect(origin: .zero, size: image.size)), r.width >= 1, r.height >= 1 else { return hint() }
            let src = image
            push(render(r.size) { _ in src.draw(at: CGPoint(x: -r.minX, y: -r.minY)) })
        case "black":
            guard let r = box?.intersection(CGRect(origin: .zero, size: image.size)), r.width >= 1, r.height >= 1 else { return hint() }
            let src = image
            push(render(src.size) { c in
                src.draw(at: .zero)
                c.setFillColor(UIColor.black.cgColor)
                c.fill(r)
            })
        case "left", "right":
            let src = image
            let size = CGSize(width: src.size.height, height: src.size.width)
            push(render(size) { c in
                c.translateBy(x: size.width / 2, y: size.height / 2)
                c.rotate(by: key == "right" ? .pi / 2 : -.pi / 2)
                src.draw(at: CGPoint(x: -src.size.width / 2, y: -src.size.height / 2))
            })
        case "undo":
            guard let last = undo.popLast() else { return }
            image = last
            imageView.image = last
            box = nil
            boxView.isHidden = true
        case "save":
            save()
        default:
            finish()
        }
    }

    private func hint() {
        let a = UIAlertController(title: nil, message: "Drag across the picture to draw a box first.", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }

    private func save() {
        guard let encoded = Media.encode(image, like: name) else { return }
        let (data, ext) = encoded
        let stem = (name as NSString).deletingPathExtension
        let fileName = "\(stem)-edited.\(ext)"
        if let dir = beside?.deletingLastPathComponent() {
            // Beside the original, under a name not taken yet.
            let fm = FileManager.default
            var target = dir.appendingPathComponent(fileName)
            var n = 2
            while fm.fileExists(atPath: target.path) {
                target = dir.appendingPathComponent("\(stem)-edited (\(n)).\(ext)")
                n += 1
            }
            if (try? data.write(to: target, options: .withoutOverwriting)) != nil {
                savedURL = target
                savedAt = undo.count
                return say("Saved as “\(target.lastPathComponent)”")
            }
        }
        // Not beside it (a page of a comic, or a folder iOS won't let
        // Inkwell write in): wherever you choose.
        guard let copy = Media.shareCopy(data, name: fileName) else { return }
        let p = UIDocumentPickerViewController(forExporting: [copy], asCopy: true)
        p.delegate = self
        present(p, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        savedAt = undo.count
        say("Saved")
    }

    private func say(_ text: String) {
        let a = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }

    private func finish() {
        guard savedAt != undo.count else {
            dismiss(animated: true) { self.done(self.savedURL) }
            return
        }
        let a = UIAlertController(title: nil, message: "Leave without saving your changes?", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Keep editing", style: .cancel))
        a.addAction(UIAlertAction(title: "Leave", style: .destructive) { [weak self] _ in
            self?.dismiss(animated: true) { self?.done(self?.savedURL) }
        })
        present(a, animated: true)
    }
}

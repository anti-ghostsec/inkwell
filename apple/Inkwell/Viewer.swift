// Inkwell for iOS: the viewer, for a comic's pages or a folder's pictures,
// as on Android. Swipe for the next page (right to left for manga, kept for
// each comic); pinch or double-tap to zoom; tap to show or hide the bars
// (the page slider, and Edit, Share, Delete and More); hold for the menu.

import UIKit
import UniformTypeIdentifiers

/// What the viewer shows: a comic's pages, or pictures.
enum Pages {
    case comic(Cbz, URL)
    case pictures([URL])

    var count: Int {
        switch self {
        case .comic(let c, _): return c.pages.count
        case .pictures(let p): return p.count
        }
    }

    func bytes(_ i: Int) -> Data? {
        switch self {
        case .comic(let c, _): return c.read(c.pages[i])
        case .pictures(let p): return try? Data(contentsOf: p[i])
        }
    }

    func name(_ i: Int) -> String {
        switch self {
        case .comic(let c, _): return c.pages[i].title
        case .pictures(let p): return p[i].lastPathComponent
        }
    }

    var isComic: Bool { if case .comic = self { return true } else { return false } }
}

final class ViewerViewController: UIViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate, UIDocumentPickerDelegate {
    private var pages: Pages = .pictures([])
    private var opening: URL?
    private var startAt = 0
    private var access: [Access] = []
    private var index = 0
    private var rtl = false
    private var barsShown = true
    private var slideshow: Timer?

    private let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal, options: [.interPageSpacing: 12])
    private let top = UIView()
    private let bottom = UIView()
    private let titleLabel = UILabel()
    private let pageLabel = UILabel()
    private let slider = UISlider()
    private let moreButton = UIButton(type: .system)
    private let message = UILabel()

    /// A comic or a picture from the home screen or another app.
    init(url: URL, folderAccess: Access? = nil) {
        opening = url
        if let a = folderAccess { access.append(a) }
        super.init(nibName: nil, bundle: nil)
    }

    /// A folder's pictures, from `at`.
    init(pictures: [URL], at: Int, folderAccess: Access?) {
        pages = .pictures(pictures)
        startAt = at
        if let a = folderAccess { access.append(a) }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { !barsShown }
    override var prefersHomeIndicatorAutoHidden: Bool { !barsShown }
    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        overrideUserInterfaceStyle = .dark
        addChild(pager)
        pager.view.frame = view.bounds
        pager.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(pager.view)
        pager.didMove(toParent: self)
        pager.dataSource = self
        pager.delegate = self
        buildBars()

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        view.addGestureRecognizer(tap)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        view.addGestureRecognizer(hold)

        message.textColor = .lightGray
        message.textAlignment = .center
        message.numberOfLines = 0
        message.frame = view.bounds.insetBy(dx: 30, dy: 100)
        message.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(message, belowSubview: top)

        if let u = opening { open(u) } else { start() }
        UIApplication.shared.isIdleTimerDisabled = Library.shared.keepScreenOn
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        slideshow?.invalidate()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func open(_ url: URL) {
        access.append(Access(url))
        message.text = "Opening…"
        DispatchQueue.global(qos: .userInitiated).async {
            let comic = Media.isComic(url) ? Cbz.open(url) : nil
            let picture = comic == nil && Media.image(url, max: 64) != nil
            DispatchQueue.main.async {
                self.message.text = nil
                if let c = comic {
                    self.pages = .comic(c, url)
                    self.askMemory { self.startComic(c, url) }
                } else if picture {
                    self.pages = .pictures([url])
                    self.start()
                } else {
                    self.message.text = "This isn't a picture, or a comic\nInkwell can read (.cbz)"
                }
            }
        }
    }

    private func startComic(_ c: Cbz, _ url: URL) {
        rtl = Library.shared.rightToLeft(c.id)
        if let p = Library.shared.placeOf(c.id), p < c.pages.count {
            startAt = p
            if p > 0 { toast("Page \(p + 1) of \(c.pages.count), where you left off") }
        }
        start()
    }

    private func start() {
        guard pages.count > 0 else { message.text = "Nothing to show"; return }
        index = min(max(0, startAt), pages.count - 1)
        slider.minimumValue = 0
        slider.maximumValue = Float(max(0, pages.count - 1))
        slider.isHidden = pages.count < 2
        show(index, animated: false)
        let barsOff = pages.isComic ? Library.shared.barsOffComics : Library.shared.barsOffPictures
        setBars(!barsOff)
    }

    // ---- remembering your page ----

    private func askMemory(_ then: @escaping () -> Void) {
        guard Library.shared.memory == nil else { return then() }
        let a = UIAlertController(title: "Remember your page in comics", message: "Page only: kept under a scrambled fingerprint of the comic, with no names, addresses or dates.\n\nAnd list: also listed under Continue reading (with names).\n\nNothing: nothing is kept.", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Page only", style: .default) { _ in Library.shared.memory = .place; then() })
        a.addAction(UIAlertAction(title: "And list", style: .default) { _ in Library.shared.memory = .list; then() })
        a.addAction(UIAlertAction(title: "Nothing", style: .cancel) { _ in Library.shared.memory = .off; then() })
        present(a, animated: true)
    }

    private func remember() {
        guard case .comic(let c, let url) = pages else { return }
        Library.shared.setPlace(c.id, index)
        Library.shared.setReading(url, name: url.deletingPathExtension().lastPathComponent, page: index, pages: c.pages.count)
    }

    // ---- pages ----

    private func page(_ i: Int) -> ZoomPage {
        let whole = pages.isComic ? Library.shared.wholePages : true
        return ZoomPage(index: i, whole: whole) { [pages] in pages.bytes(i) }
    }

    private func show(_ i: Int, animated: Bool, forward: Bool = true) {
        guard i >= 0, i < pages.count else { return }
        let dir: UIPageViewController.NavigationDirection = (forward != rtl) ? .forward : .reverse
        pager.setViewControllers([page(i)], direction: dir, animated: animated)
        changed(to: i)
    }

    private func changed(to i: Int) {
        index = i
        slider.value = Float(i)
        pageLabel.text = "\(i + 1) / \(pages.count)"
        titleLabel.text = {
            switch pages {
            case .comic(_, let u): return u.deletingPathExtension().lastPathComponent
            case .pictures: return pages.name(i)
            }
        }()
        remember()
    }

    func pageViewController(_ pvc: UIPageViewController, viewControllerBefore vc: UIViewController) -> UIViewController? {
        guard let p = vc as? ZoomPage else { return nil }
        let i = rtl ? p.index + 1 : p.index - 1
        return i >= 0 && i < pages.count ? page(i) : nil
    }

    func pageViewController(_ pvc: UIPageViewController, viewControllerAfter vc: UIViewController) -> UIViewController? {
        guard let p = vc as? ZoomPage else { return nil }
        let i = rtl ? p.index - 1 : p.index + 1
        return i >= 0 && i < pages.count ? page(i) : nil
    }

    func pageViewController(_ pvc: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController],
                            transitionCompleted completed: Bool) {
        if completed, let p = pvc.viewControllers?.first as? ZoomPage { changed(to: p.index) }
    }

    private func next() {
        if index + 1 < pages.count { show(index + 1, animated: true) } else { toast("That's the last one") }
    }

    private func previous() {
        if index > 0 { show(index - 1, animated: true, forward: false) } else { toast("That's the first one") }
    }

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(keyRight)),
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(keyLeft)),
            UIKeyCommand(input: " ", modifierFlags: [], action: #selector(keyNext)),
            UIKeyCommand(input: UIKeyCommand.inputPageDown, modifierFlags: [], action: #selector(keyNext)),
            UIKeyCommand(input: UIKeyCommand.inputPageUp, modifierFlags: [], action: #selector(keyPrevious)),
            UIKeyCommand(input: "e", modifierFlags: [], action: #selector(edit)),
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(close)),
        ]
    }

    @objc private func keyRight() { rtl ? previous() : next() }
    @objc private func keyLeft() { rtl ? next() : previous() }
    @objc private func keyNext() { next() }
    @objc private func keyPrevious() { previous() }

    // ---- the bars ----

    private func buildBars() {
        for b in [top, bottom] {
            b.backgroundColor = UIColor(white: 0.08, alpha: 0.88)
            b.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(b)
        }
        let back = UIButton(type: .system)
        back.setImage(UIImage(systemName: "chevron.backward"), for: .normal)
        back.accessibilityLabel = "Back"
        back.addTarget(self, action: #selector(close), for: .touchUpInside)
        titleLabel.textColor = .white
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        moreButton.setImage(UIImage(systemName: "ellipsis.circle"), for: .normal)
        moreButton.accessibilityLabel = "Menu"
        moreButton.showsMenuAsPrimaryAction = true
        refreshMenu()
        let topRow = UIStackView(arrangedSubviews: [back, titleLabel, moreButton])
        topRow.spacing = 12
        topRow.alignment = .center
        back.setContentHuggingPriority(.required, for: .horizontal)
        moreButton.setContentHuggingPriority(.required, for: .horizontal)

        pageLabel.textColor = .lightGray
        pageLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        slider.addTarget(self, action: #selector(slid), for: .valueChanged)
        let sliderRow = UIStackView(arrangedSubviews: [pageLabel, slider])
        sliderRow.spacing = 10
        pageLabel.setContentHuggingPriority(.required, for: .horizontal)
        let actions = UIStackView(arrangedSubviews: [
            barButton("Edit", "crop", #selector(edit)),
            barButton("Share", "square.and.arrow.up", #selector(shareCurrent)),
            barButton("Delete", "trash", #selector(deleteCurrent)),
        ])
        actions.distribution = .fillEqually
        let bottomColumn = UIStackView(arrangedSubviews: [sliderRow, actions])
        bottomColumn.axis = .vertical
        bottomColumn.spacing = 6
        for v in [topRow, bottomColumn] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        top.addSubview(topRow)
        bottom.addSubview(bottomColumn)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: view.topAnchor),
            top.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            top.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topRow.topAnchor.constraint(equalTo: g.topAnchor, constant: 4),
            topRow.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12),
            topRow.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            topRow.bottomAnchor.constraint(equalTo: top.bottomAnchor, constant: -8),
            topRow.heightAnchor.constraint(equalToConstant: 36),
            bottom.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottom.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottom.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bottomColumn.topAnchor.constraint(equalTo: bottom.topAnchor, constant: 8),
            bottomColumn.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 14),
            bottomColumn.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -14),
            bottomColumn.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -6),
        ])
    }

    private func barButton(_ title: String, _ symbol: String, _ action: Selector) -> UIButton {
        let b = UIButton(type: .system)
        b.setImage(UIImage(systemName: symbol), for: .normal)
        b.setTitle(" " + title, for: .normal)
        b.tintColor = .white
        b.addTarget(self, action: action, for: .touchUpInside)
        return b
    }

    private func setBars(_ shown: Bool) {
        barsShown = shown
        UIView.animate(withDuration: 0.2) {
            self.top.alpha = shown ? 1 : 0
            self.bottom.alpha = shown ? 1 : 0
        }
        top.isUserInteractionEnabled = shown
        bottom.isUserInteractionEnabled = shown
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }

    @objc private func tapped() {
        if slideshow != nil { return stopSlideshow() }
        let barsOff = pages.isComic ? Library.shared.barsOffComics : Library.shared.barsOffPictures
        if barsOff && !barsShown { return toast("Hold a page for the menu") }
        setBars(!barsShown)
    }

    @objc private func held(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, pages.count > 0 else { return }
        let a = UIAlertController(title: pages.name(index), message: nil, preferredStyle: .actionSheet)
        for item in menuActions() {
            a.addAction(UIAlertAction(title: item.0, style: .default) { _ in item.1() })
        }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        a.popoverPresentationController?.sourceView = view
        a.popoverPresentationController?.sourceRect = CGRect(origin: g.location(in: view), size: .zero)
        present(a, animated: true)
    }

    @objc private func slid() {
        let i = Int(slider.value.rounded())
        if i != index { show(i, animated: false, forward: i > index) }
    }

    @objc private func close() {
        remember()
        dismiss(animated: true)
    }

    // ---- the menu ----

    private func refreshMenu() {
        if #available(iOS 15.0, *) {
            moreButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
                done(self?.menuActions().map { t in UIAction(title: t.0, state: t.2 ? .on : .off) { _ in DispatchQueue.main.async(execute: t.1) } } ?? [])
            }])
        } else {
            moreButton.menu = UIMenu(children: menuActions().map { t in UIAction(title: t.0, state: t.2 ? .on : .off) { [weak self] _ in t.1(); self?.refreshMenu() } })
        }
    }

    /// (label, what it does, ticked)
    private func menuActions() -> [(String, () -> Void, Bool)] {
        guard pages.count > 0 else { return [] }
        let lib = Library.shared
        let comic = pages.isComic
        var items: [(String, () -> Void, Bool)] = [
            ("Share", { [weak self] in self?.shareCurrent() }, false),
            (comic ? "Edit this page" : "Edit", { [weak self] in self?.edit() }, false),
            ("Save a copy…", { [weak self] in self?.saveCopy() }, false),
        ]
        if !comic { items.append(("Delete", { [weak self] in self?.deleteCurrent() }, false)) }
        items += [
            ("Slideshow", { [weak self] in self?.startSlideshow() }, false),
            ("Details", { [weak self] in self?.details() }, false),
        ]
        if comic {
            items.append(("Whole pages (one to a screen)", { [weak self] in lib.wholePages.toggle(); self?.show(self?.index ?? 0, animated: false) }, lib.wholePages))
            items.append(("Right to left (manga)", { [weak self] in self?.toggleRtl() }, rtl))
            items.append(("Remember my page…", { [weak self] in self?.chooseMemory() }, false))
            items.append(("Keep the bars hidden in comics (hold a page for this menu)", { lib.barsOffComics.toggle() }, lib.barsOffComics))
        } else {
            items.append(("Keep the bars hidden for pictures (hold one for this menu)", { lib.barsOffPictures.toggle() }, lib.barsOffPictures))
        }
        items += [
            ("Keep the screen on", { lib.keepScreenOn.toggle(); UIApplication.shared.isIdleTimerDisabled = lib.keepScreenOn }, lib.keepScreenOn),
            ("Hide from the app switcher", { lib.hidden.toggle() }, lib.hidden),
        ]
        return items
    }

    private func toggleRtl() {
        rtl.toggle()
        if case .comic(let c, _) = pages { Library.shared.setRightToLeft(c.id, index, rtl) }
        show(index, animated: false)
    }

    private func chooseMemory() {
        let a = UIAlertController(title: "Remember your page in comics", message: nil, preferredStyle: .actionSheet)
        let now = Library.shared.memory
        for (m, label) in [(Memory.place, "Page only (a scrambled fingerprint, no names)"),
                           (Memory.list, "Page, and list under Continue reading (with names)"),
                           (Memory.off, "Nothing")] {
            a.addAction(UIAlertAction(title: (m == now ? "✓ " : "") + label, style: .default) { [weak self] _ in
                Library.shared.memory = m
                self?.toast(m == .off ? "Inkwell keeps nothing about what you read"
                    : m == .place ? "Your page is kept by fingerprint only" : "Your page is kept, and listed under Continue reading")
                self?.remember()
            })
        }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        a.popoverPresentationController?.sourceView = moreButton
        present(a, animated: true)
    }

    private func startSlideshow() {
        setBars(false)
        toast("Slideshow: tap to stop")
        slideshow = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if self.index + 1 < self.pages.count { self.show(self.index + 1, animated: true) } else { self.stopSlideshow() }
        }
    }

    private func stopSlideshow() {
        slideshow?.invalidate()
        slideshow = nil
    }

    private func details() {
        var lines: [String] = []
        let bytes = pages.bytes(index)
        switch pages {
        case .comic(let c, let u):
            lines.append("Comic: \(u.lastPathComponent)")
            lines.append("Page \(index + 1) of \(c.pages.count): \(c.pages[index].name)")
            lines.append("In: \(u.deletingLastPathComponent().lastPathComponent)")
        case .pictures(let list):
            let u = list[index]
            lines.append(u.lastPathComponent)
            lines.append("In: \(u.deletingLastPathComponent().lastPathComponent)")
        }
        if let b = bytes {
            if let s = Media.size(b) { lines.append("\(Int(s.width)) × \(Int(s.height)) pixels") }
            lines.append(ByteCountFormatter.string(fromByteCount: Int64(b.count), countStyle: .file))
        }
        let a = UIAlertController(title: "Details", message: lines.joined(separator: "\n"), preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }

    // ---- handing on, saving, deleting ----

    @objc private func shareCurrent() {
        guard pages.count > 0, let b = pages.bytes(index), let copy = Media.shareCopy(b, name: pages.name(index)) else {
            return toast("Couldn't get the picture ready")
        }
        let s = UIActivityViewController(activityItems: [copy], applicationActivities: nil)
        s.popoverPresentationController?.sourceView = bottom
        present(s, animated: true)
    }

    private func saveCopy() {
        guard let b = pages.bytes(index), let copy = Media.shareCopy(b, name: pages.name(index)) else {
            return toast("Couldn't get the picture ready")
        }
        export(copy)
    }

    func export(_ file: URL) {
        let p = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        p.delegate = self
        present(p, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        toast("Saved")
    }

    @objc private func deleteCurrent() {
        guard case .pictures(var list) = pages, index < list.count else {
            return toast("Pages of a comic can't be deleted")
        }
        let u = list[index]
        let a = UIAlertController(title: nil, message: "Delete “\(u.lastPathComponent)” for good? It can't be undone.", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        a.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            do {
                try FileManager.default.removeItem(at: u)
            } catch {
                return self.toast("Couldn't delete it: \(error.localizedDescription)")
            }
            Media.thumbs.removeObject(forKey: u as NSURL)
            list.remove(at: self.index)
            self.pages = .pictures(list)
            if list.isEmpty { return self.dismiss(animated: true) }
            self.slider.maximumValue = Float(max(0, list.count - 1))
            self.show(min(self.index, list.count - 1), animated: false)
        })
        present(a, animated: true)
    }

    @objc private func edit() {
        guard pages.count > 0, let b = pages.bytes(index), let image = Media.image(b, max: 8192) else { return toast("Couldn't read the picture") }
        let name = pages.name(index)
        var beside: URL?
        if case .pictures(let list) = pages { beside = list[index] }
        let e = EditViewController(image: image, name: name, beside: beside) { [weak self] saved in
            guard let self = self, let saved = saved else { return }
            // A new picture beside the old one: shown in the list after it.
            if case .pictures(var list) = self.pages, saved.deletingLastPathComponent() == list[self.index].deletingLastPathComponent() {
                list.insert(saved, at: self.index + 1)
                self.pages = .pictures(list)
                self.slider.maximumValue = Float(list.count - 1)
                self.show(self.index + 1, animated: false)
            }
        }
        e.modalPresentationStyle = .fullScreen
        present(e, animated: true)
    }

    func toast(_ text: String) {
        let l = UILabel()
        l.text = "  \(text)  "
        l.textColor = .white
        l.backgroundColor = UIColor(white: 0.2, alpha: 0.92)
        l.font = .systemFont(ofSize: 14)
        l.layer.cornerRadius = 8
        l.clipsToBounds = true
        l.numberOfLines = 0
        l.textAlignment = .center
        l.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(l)
        NSLayoutConstraint.activate([
            l.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            l.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
            l.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
            l.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -110),
        ])
        UIView.animate(withDuration: 0.3, delay: 2.5, options: []) { l.alpha = 0 } completion: { _ in l.removeFromSuperview() }
    }
}

/// One page: shown whole (or as wide as the screen), pinch or double-tap to zoom.
final class ZoomPage: UIViewController, UIScrollViewDelegate {
    let index: Int
    private let whole: Bool
    private let load: () -> Data?
    private let scroll = UIScrollView()
    private let imageView = UIImageView()

    init(index: Int, whole: Bool, load: @escaping () -> Data?) {
        self.index = index
        self.whole = whole
        self.load = load
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.delegate = self
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.decelerationRate = .fast
        view.addSubview(scroll)
        scroll.addSubview(imageView)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        double.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(double)
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.color = .gray
        spinner.center = view.center
        spinner.autoresizingMask = [.flexibleTopMargin, .flexibleBottomMargin, .flexibleLeftMargin, .flexibleRightMargin]
        view.addSubview(spinner)
        spinner.startAnimating()
        let load = self.load
        DispatchQueue.global(qos: .userInitiated).async {
            let image = load().flatMap { Media.image($0) }
            DispatchQueue.main.async {
                spinner.removeFromSuperview()
                guard let image = image else {
                    let l = UILabel(frame: self.view.bounds)
                    l.text = "This page couldn't be read"
                    l.textColor = .gray
                    l.textAlignment = .center
                    self.view.addSubview(l)
                    return
                }
                self.imageView.image = image
                self.imageView.frame = CGRect(origin: .zero, size: image.size)
                self.scroll.contentSize = image.size
                self.fit()
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fit()
    }

    private var fitted: CGSize = .zero

    private func fit() {
        guard let image = imageView.image, scroll.bounds.width > 0, fitted != scroll.bounds.size else { return }
        fitted = scroll.bounds.size
        let sw = scroll.bounds.width / image.size.width, sh = scroll.bounds.height / image.size.height
        let base = whole ? min(sw, sh) : sw
        scroll.minimumZoomScale = min(base, min(sw, sh))
        scroll.maximumZoomScale = max(base * 4, 1)
        scroll.zoomScale = base
        scroll.contentOffset = .zero
        center()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }

    /// Smaller than the screen: in the middle of it.
    private func center() {
        let w = max(0, (scroll.bounds.width - imageView.frame.width) / 2)
        let h = max(0, (scroll.bounds.height - imageView.frame.height) / 2)
        scroll.contentInset = UIEdgeInsets(top: h, left: w, bottom: h, right: w)
    }

    @objc private func doubleTapped(_ g: UITapGestureRecognizer) {
        let base = scroll.minimumZoomScale
        if scroll.zoomScale > base * 1.05 && !(abs(scroll.zoomScale - scroll.bounds.width / (imageView.image?.size.width ?? 1)) < 0.001 && !whole) {
            scroll.setZoomScale(whole ? base : scroll.bounds.width / (imageView.image?.size.width ?? 1), animated: true)
        } else {
            let to = min(scroll.maximumZoomScale, scroll.zoomScale * 2.5)
            let p = g.location(in: imageView)
            let size = CGSize(width: scroll.bounds.width / to, height: scroll.bounds.height / to)
            scroll.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}

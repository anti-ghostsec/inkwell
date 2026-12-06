// Inkwell for iOS: the home screen (Open a file, Add a folder, Continue
// reading, Folders) and a folder's grid, as on Android.

import UIKit
import UniformTypeIdentifiers

final class HomeViewController: UITableViewController, UIDocumentPickerDelegate {
    private var reading: [Reading] = []
    private var folders: [Folder] = []
    private var pickingFolder = false

    init() { super.init(style: .insetGrouped) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Inkwell"
        navigationController?.navigationBar.prefersLargeTitles = true
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reading = Library.shared.reading()
        folders = Library.shared.folders()
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 3 }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 1: return reading.isEmpty ? nil : "Continue reading"
        case 2: return folders.isEmpty ? nil : "Folders"
        default: return nil
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 2 else { return nil }
        if reading.isEmpty && folders.isEmpty {
            return "Open a picture or a comic book (.cbz), or add a folder of them.\n\nInkwell doesn't use the internet, and sees only the files and folders you choose."
        }
        return "Swipe a comic or folder to remove it."
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        [2, reading.count, folders.count][section]
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let c = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        c.detailTextLabel?.textColor = .secondaryLabel
        switch indexPath.section {
        case 0:
            c.textLabel?.text = indexPath.row == 0 ? "Open a file" : "Add a folder"
            c.imageView?.image = UIImage(systemName: indexPath.row == 0 ? "doc" : "folder.badge.plus")
        case 1:
            let r = reading[indexPath.row]
            c.textLabel?.text = r.name
            c.detailTextLabel?.text = "Page \(r.page + 1) of \(r.pages)"
            c.imageView?.image = UIImage(systemName: "book")
        default:
            c.textLabel?.text = folders[indexPath.row].name
            c.imageView?.image = UIImage(systemName: "folder")
            c.accessoryType = .disclosureIndicator
        }
        return c
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch indexPath.section {
        case 0: pick(folder: indexPath.row == 1)
        case 1:
            let r = reading[indexPath.row]
            guard let u = Library.resolve(r.bookmark) else { return gone(r) }
            open(u)
        default:
            let f = folders[indexPath.row]
            guard let u = Library.resolve(f.bookmark) else {
                return say("Inkwell can't look in this folder any more. Remove it and add it again.")
            }
            navigationController?.pushViewController(FolderViewController(url: u, root: u), animated: true)
        }
    }

    override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool { indexPath.section > 0 }

    override func tableView(_ tableView: UITableView, titleForDeleteConfirmationButtonForRowAt indexPath: IndexPath) -> String? { "Remove" }

    override func tableView(_ tableView: UITableView, commit style: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        if indexPath.section == 1 { Library.shared.forget(reading[indexPath.row]) } else { Library.shared.removeFolder(folders[indexPath.row]) }
        viewWillAppear(false)
    }

    private func gone(_ r: Reading) {
        let a = UIAlertController(title: nil, message: "iOS no longer lets Inkwell see “\(r.name)”. Find it again, or add the folder it's in.", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Not now", style: .cancel))
        a.addAction(UIAlertAction(title: "Remove", style: .destructive) { [weak self] _ in
            Library.shared.forget(r)
            self?.viewWillAppear(false)
        })
        present(a, animated: true)
    }

    func say(_ text: String) {
        let a = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }

    // ---- iOS's own picker: Inkwell sees only what you choose there ----

    private func pick(folder: Bool) {
        pickingFolder = folder
        let types: [UTType] = folder ? [.folder] : [.image, UTType(filenameExtension: "cbz") ?? .zip, .zip]
        let p = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
        p.delegate = self
        p.allowsMultipleSelection = false
        present(p, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let u = urls.first else { return }
        if pickingFolder {
            let access = Access(u)
            Library.shared.addFolder(u)
            _ = access
            viewWillAppear(false)
            navigationController?.pushViewController(FolderViewController(url: u, root: u), animated: true)
        } else {
            open(u)
        }
    }

    /// A comic or picture, from here or from another app ("Open in").
    func open(_ url: URL) {
        navigationController?.popToRootViewController(animated: false)
        let v = ViewerViewController(url: url)
        v.modalPresentationStyle = .fullScreen
        present(v, animated: true)
    }
}

// ---- a folder ----

final class FolderViewController: UICollectionViewController {
    private let url: URL
    private let root: URL
    private var access: Access?
    private var folders: [URL] = []
    private var items: [URL] = []
    private var picking = false
    private var picked = Set<URL>()

    init(url: URL, root: URL) {
        self.url = url
        self.root = root
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: 108, height: 140)
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 12
        layout.sectionInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        super.init(collectionViewLayout: layout)
        title = url.lastPathComponent
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .systemBackground
        collectionView.register(Cell.self, forCellWithReuseIdentifier: "c")
        collectionView.allowsMultipleSelection = false
        access = Access(root)
        load()
    }

    private func load() {
        let fm = FileManager.default
        let list = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        func isDir(_ u: URL) -> Bool { (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        folders = list.filter(isDir).sorted { Natural.less($0.lastPathComponent, $1.lastPathComponent) }
        let files = list.filter { !isDir($0) && (Media.isComic($0) || Media.isPicture($0)) }
        // Comics first, then pictures, each as people count.
        items = files.filter(Media.isComic).sorted { Natural.less($0.lastPathComponent, $1.lastPathComponent) }
            + files.filter(Media.isPicture).sorted { Natural.less($0.lastPathComponent, $1.lastPathComponent) }
        collectionView.reloadData()
        updateButtons()
        if folders.isEmpty && items.isEmpty {
            let l = UILabel()
            l.text = list.isEmpty && (try? fm.contentsOfDirectory(atPath: url.path)) == nil
                ? "Inkwell can't look in this folder any more. Remove it and add it again." : "No pictures or comics here."
            l.textColor = .secondaryLabel
            l.textAlignment = .center
            l.numberOfLines = 0
            collectionView.backgroundView = l
        }
    }

    private var pictures: [URL] { items.filter(Media.isPicture) }

    private func updateButtons() {
        if picking {
            navigationItem.rightBarButtonItems = [
                UIBarButtonItem(title: "Cancel", style: .plain, target: self, action: #selector(stopPicking)),
                UIBarButtonItem(title: "Make a comic of \(picked.count) picked", style: .done, target: self, action: #selector(makePicked)),
            ]
            navigationItem.rightBarButtonItems?[1].isEnabled = !picked.isEmpty
        } else if !pictures.isEmpty {
            let all = UIAction(title: "Make a comic (.cbz) of \(pictures.count) picture\(pictures.count == 1 ? "" : "s")") { [weak self] _ in
                guard let self = self else { return }
                self.make(self.pictures, stem: self.url.lastPathComponent, into: self.url == self.root ? self.url : self.url.deletingLastPathComponent())
            }
            let some = UIAction(title: "Pick pictures…") { [weak self] _ in self?.startPicking() }
            navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Make a comic", image: nil, primaryAction: nil, menu: UIMenu(children: [all, some]))
        } else {
            navigationItem.rightBarButtonItems = []
        }
    }

    private func startPicking() {
        picking = true
        picked.removeAll()
        updateButtons()
        collectionView.reloadData()
    }

    @objc private func stopPicking() {
        picking = false
        picked.removeAll()
        updateButtons()
        collectionView.reloadData()
    }

    @objc private func makePicked() {
        let chosen = pictures.filter { picked.contains($0) }
        stopPicking()
        make(chosen, stem: url.lastPathComponent, into: url)
    }

    /// The pictures into "Name.cbz", beside the folder (inside it, for the
    /// folder you added itself). Made under a hidden name first, then
    /// renamed, so a half-made comic is never seen.
    private func make(_ pics: [URL], stem: String, into dir: URL) {
        guard !pics.isEmpty else { return }
        let fm = FileManager.default
        let taken = Set((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
        let name = MakeComic.freeName(taken, MakeComic.safeStem(stem))
        let wait = UIAlertController(title: "Making “\(name)”…", message: "", preferredStyle: .alert)
        var cancelled = false
        wait.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in cancelled = true })
        present(wait, animated: true)
        let work = dir.appendingPathComponent(".inkwell-\(Int(Date().timeIntervalSince1970)).cbz")
        let total = pics.count
        DispatchQueue.global(qos: .userInitiated).async {
            var why: String?
            do {
                guard fm.createFile(atPath: work.path, contents: nil), let out = try? FileHandle(forWritingTo: work) else {
                    throw CocoaError(.fileWriteNoPermission)
                }
                defer { try? out.close() }
                let pages: [(String, () throws -> Data)] = pics.map { u in (u.lastPathComponent, { try Data(contentsOf: u) }) }
                try MakeComic.write(to: out, pages, cancelled: { cancelled }) { n in
                    DispatchQueue.main.async { wait.message = "\(n) of \(total) pictures" }
                }
                try fm.moveItem(at: work, to: dir.appendingPathComponent(name))
            } catch is MakeComic.Cancelled {
                try? fm.removeItem(at: work)
                why = ""
            } catch {
                try? fm.removeItem(at: work)
                why = error.localizedDescription
            }
            DispatchQueue.main.async {
                wait.dismiss(animated: true) {
                    if let w = why {
                        if !w.isEmpty { self.say("Couldn't make the comic: \(w)") }
                    } else {
                        self.say("Made “\(name)” (\(total) picture\(total == 1 ? "" : "s"))")
                        self.load()
                    }
                }
            }
        }
    }

    private func say(_ text: String) {
        let a = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }

    override func numberOfSections(in collectionView: UICollectionView) -> Int { 1 }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        folders.count + items.count
    }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let c = collectionView.dequeueReusableCell(withReuseIdentifier: "c", for: indexPath) as! Cell
        if indexPath.item < folders.count {
            let f = folders[indexPath.item]
            c.show(name: f.lastPathComponent, image: UIImage(systemName: "folder.fill"), symbol: true, picked: false)
            return c
        }
        let u = items[indexPath.item - folders.count]
        c.show(name: u.lastPathComponent, image: nil, symbol: false, picked: picking && picked.contains(u))
        c.url = u
        Media.thumbnail(u) { [weak c] image in
            guard let c = c, c.url == u else { return }
            c.show(name: u.lastPathComponent, image: image ?? UIImage(systemName: "photo"), symbol: image == nil,
                   picked: self.picking && self.picked.contains(u))
        }
        return c
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        if indexPath.item < folders.count {
            navigationController?.pushViewController(FolderViewController(url: folders[indexPath.item], root: root), animated: true)
            return
        }
        let u = items[indexPath.item - folders.count]
        if picking {
            guard Media.isPicture(u) else { return }
            if picked.contains(u) { picked.remove(u) } else { picked.insert(u) }
            collectionView.reloadItems(at: [indexPath])
            updateButtons()
            return
        }
        let v: ViewerViewController
        if Media.isComic(u) {
            v = ViewerViewController(url: u, folderAccess: access)
        } else {
            // Swipe through all the pictures in the folder.
            v = ViewerViewController(pictures: pictures, at: pictures.firstIndex(of: u) ?? 0, folderAccess: access)
        }
        v.modalPresentationStyle = .fullScreen
        present(v, animated: true)
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath,
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard indexPath.item < folders.count else { return nil }
        let f = folders[indexPath.item]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: [UIAction(title: "Make a comic (.cbz) of its pictures", image: UIImage(systemName: "book")) { [weak self] _ in
                let fm = FileManager.default
                let list = (try? fm.contentsOfDirectory(at: f, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                let pics = list.filter(Media.isPicture).sorted { Natural.less($0.lastPathComponent, $1.lastPathComponent) }
                guard !pics.isEmpty else { self?.say("There are no pictures in “\(f.lastPathComponent)”"); return }
                self?.make(pics, stem: f.lastPathComponent, into: self?.url ?? f)
            }])
        }
    }

    final class Cell: UICollectionViewCell {
        private let image = UIImageView()
        private let name = UILabel()
        private let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
        var url: URL?

        override init(frame: CGRect) {
            super.init(frame: frame)
            image.contentMode = .scaleAspectFill
            image.clipsToBounds = true
            image.layer.cornerRadius = 6
            image.backgroundColor = .secondarySystemBackground
            name.font = .systemFont(ofSize: 12)
            name.numberOfLines = 2
            name.textAlignment = .center
            check.tintColor = .systemBlue
            for v in [image, name, check] as [UIView] {
                v.translatesAutoresizingMaskIntoConstraints = false
                contentView.addSubview(v)
            }
            NSLayoutConstraint.activate([
                image.topAnchor.constraint(equalTo: contentView.topAnchor),
                image.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                image.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                image.heightAnchor.constraint(equalTo: contentView.widthAnchor),
                name.topAnchor.constraint(equalTo: image.bottomAnchor, constant: 4),
                name.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                name.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                check.topAnchor.constraint(equalTo: image.topAnchor, constant: 4),
                check.trailingAnchor.constraint(equalTo: image.trailingAnchor, constant: -4),
            ])
        }

        required init?(coder: NSCoder) { fatalError() }

        func show(name text: String, image img: UIImage?, symbol: Bool, picked: Bool) {
            name.text = text
            image.image = img
            image.contentMode = symbol ? .scaleAspectFit : .scaleAspectFill
            image.tintColor = .systemGray
            check.isHidden = !picked
        }
    }
}

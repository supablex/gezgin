import Cocoa
import Quartz
import UniformTypeIdentifiers

// MARK: - Model

final class FileItem {
    let url: URL
    let name: String
    let isFolder: Bool
    let isPackage: Bool
    let isHidden: Bool
    let size: Int64
    let modified: Date?
    let kind: String
    let ext: String
    var icon: NSImage?

    init(url: URL, isFolder: Bool, isPackage: Bool, isHidden: Bool, size: Int64, modified: Date?, kind: String, ext: String) {
        self.url = url
        self.name = url.lastPathComponent
        self.isFolder = isFolder
        self.isPackage = isPackage
        self.isHidden = isHidden
        self.size = size
        self.modified = modified
        self.kind = kind
        self.ext = ext
    }
}

enum SortKey: String { case name, date, kind, size }

enum Loader {
    static let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey, .isHiddenKey, .isSymbolicLinkKey]

    static func load(_ dir: URL, showHidden: Bool) throws -> [FileItem] {
        let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: showHidden ? [] : [.skipsHiddenFiles])
        let keySet = Set(keys)
        let folderKind = UTType.folder.localizedDescription ?? "Klasör"
        var kinds: [String: String] = [:]
        return urls.map { url in
            let v = try? url.resourceValues(forKeys: keySet)
            var isDir = v?.isDirectory ?? false
            var isPkg = v?.isPackage ?? false
            if v?.isSymbolicLink == true {
                let r = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                isDir = r?.isDirectory ?? false
                isPkg = r?.isPackage ?? false
            }
            let folder = isDir && !isPkg
            let ext = folder ? "" : url.pathExtension.lowercased()
            let kind: String
            if folder {
                kind = folderKind
            } else if let k = kinds[ext] {
                kind = k
            } else {
                let k = ext.isEmpty ? "Belge" : (UTType(filenameExtension: ext)?.localizedDescription ?? "\(ext.uppercased()) dosyası")
                kinds[ext] = k
                kind = k
            }
            return FileItem(url: url, isFolder: folder, isPackage: isPkg, isHidden: v?.isHidden ?? false,
                            size: Int64(v?.fileSize ?? 0), modified: v?.contentModificationDate, kind: kind, ext: ext)
        }
    }

    static func sort(_ items: [FileItem], key: SortKey, ascending: Bool) -> [FileItem] {
        items.sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }
            let r: ComparisonResult
            switch key {
            case .name: r = a.name.localizedStandardCompare(b.name)
            case .kind: r = a.kind.localizedStandardCompare(b.kind)
            case .date: r = (a.modified ?? .distantPast).compare(b.modified ?? .distantPast)
            case .size: r = a.size == b.size ? .orderedSame : (a.size < b.size ? .orderedAscending : .orderedDescending)
            }
            if r == .orderedSame { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            return ascending ? r == .orderedAscending : r == .orderedDescending
        }
    }

    static func freeSpace(_ url: URL) -> String {
        guard let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) else { return "" }
        if let c = v.volumeAvailableCapacityForImportantUsage, c > 0 { return Fmt.size(c) }
        if let c = v.volumeAvailableCapacity { return Fmt.size(Int64(c)) }
        return ""
    }
}

enum Fmt {
    static let date: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()
    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

@MainActor enum Icons {
    static var byExt: [String: NSImage] = [:]

    static func icon(for item: FileItem) -> NSImage {
        if let i = item.icon { return i }
        let img: NSImage
        if item.isFolder || item.isPackage || item.ext.isEmpty {
            img = NSWorkspace.shared.icon(forFile: item.url.path)
        } else if let cached = byExt[item.ext] {
            img = cached
        } else {
            img = NSWorkspace.shared.icon(for: UTType(filenameExtension: item.ext) ?? .data)
            byExt[item.ext] = img
        }
        img.size = NSSize(width: 16, height: 16)
        item.icon = img
        return img
    }
}

extension Notification.Name {
    static let gezginHidden = Notification.Name("GezginHiddenChanged")
    static let gezginSidebar = Notification.Name("GezginSidebarChanged")
    static let gezginClipboard = Notification.Name("GezginClipboardChanged")
}

enum Prefs {
    static var showHidden: Bool {
        get { UserDefaults.standard.bool(forKey: "ShowHidden") }
        set {
            UserDefaults.standard.set(newValue, forKey: "ShowHidden")
            NotificationCenter.default.post(name: .gezginHidden, object: nil)
        }
    }
    static var pins: [String] {
        get { UserDefaults.standard.stringArray(forKey: "Pinned") ?? [] }
        set {
            UserDefaults.standard.set(newValue, forKey: "Pinned")
            NotificationCenter.default.post(name: .gezginSidebar, object: nil)
        }
    }
}

@MainActor enum FileClipboard {
    private static var cutCount = -1
    private static var cutPaths: Set<String> = []

    static func write(_ urls: [URL], cut: Bool) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls.map { $0 as NSURL })
        cutCount = cut ? pb.changeCount : -1
        cutPaths = cut ? Set(urls.map(\.path)) : []
        NotificationCenter.default.post(name: .gezginClipboard, object: nil)
    }

    static var isCut: Bool { cutCount == NSPasteboard.general.changeCount }
    static func isCutItem(_ path: String) -> Bool { !cutPaths.isEmpty && isCut && cutPaths.contains(path) }

    static func clearCut() {
        cutCount = -1
        cutPaths = []
        NotificationCenter.default.post(name: .gezginClipboard, object: nil)
    }

    static func read(_ pb: NSPasteboard = .general) -> [URL] {
        pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    static var hasFiles: Bool {
        NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }
}

enum FileOps {
    static let queue = DispatchQueue(label: "gezgin.fileops", qos: .userInitiated)

    static func available(in dir: URL, base: String, ext: String) -> URL {
        var i = 1
        while true {
            let name = (i == 1 ? base : "\(base) (\(i))") + (ext.isEmpty ? "" : ".\(ext)")
            let url = dir.appendingPathComponent(name)
            if (try? FileManager.default.attributesOfItem(atPath: url.path)) == nil { return url }
            i += 1
        }
    }

    static func transfer(_ sources: [URL], to dest: URL, move: Bool, done: @escaping @MainActor ([URL], [String]) -> Void) {
        let destPath = dest.standardizedFileURL.path
        queue.async {
            let fm = FileManager.default
            var result: [URL] = []
            var errors: [String] = []
            for raw in sources {
                let src = raw.standardizedFileURL
                let name = src.lastPathComponent
                if move && src.deletingLastPathComponent().path == destPath { continue }
                if destPath == src.path || destPath.hasPrefix(src.path + "/") {
                    errors.append("\(name): Klasör kendi içine taşınamaz veya kopyalanamaz.")
                    continue
                }
                var target = dest.appendingPathComponent(name)
                if (try? fm.attributesOfItem(atPath: target.path)) != nil {
                    let rv = try? src.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                    let plainDir = rv?.isDirectory == true && rv?.isPackage != true
                    let ext = plainDir ? "" : src.pathExtension
                    let base = ext.isEmpty ? name : src.deletingPathExtension().lastPathComponent
                    target = available(in: dest, base: base + " - Kopya", ext: ext)
                }
                do {
                    if move { try fm.moveItem(at: src, to: target) } else { try fm.copyItem(at: src, to: target) }
                    result.append(target)
                } catch {
                    errors.append("\(name): \(error.localizedDescription)")
                }
            }
            DispatchQueue.main.async { done(result, errors) }
        }
    }
}

final class DirWatcher {
    private let source: DispatchSourceFileSystemObject

    init?(url: URL, handler: @escaping () -> Void) {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .link], queue: .main)
        source.setEventHandler(handler: handler)
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit { source.cancel() }
}

// MARK: - Sidebar

struct SidebarEntry {
    let title: String
    let url: URL?
    let symbol: String
    var pinned = false
    var isHeader: Bool { url == nil }

    static func header(_ title: String) -> SidebarEntry { SidebarEntry(title: title, url: nil, symbol: "") }

    static func place(_ url: URL, _ symbol: String, pinned: Bool = false) -> SidebarEntry {
        SidebarEntry(title: FileManager.default.displayName(atPath: url.path), url: url, symbol: symbol, pinned: pinned)
    }

    static func all() -> [SidebarEntry] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var list: [SidebarEntry] = [.header("Hızlı Erişim"), .place(home, "house")]
        let standard: [(FileManager.SearchPathDirectory, FileManager.SearchPathDomainMask, String)] = [
            (.desktopDirectory, .userDomainMask, "menubar.dock.rectangle"),
            (.documentDirectory, .userDomainMask, "doc"),
            (.downloadsDirectory, .userDomainMask, "arrow.down.circle"),
            (.applicationDirectory, .localDomainMask, "square.grid.2x2"),
            (.picturesDirectory, .userDomainMask, "photo"),
            (.musicDirectory, .userDomainMask, "music.note"),
            (.moviesDirectory, .userDomainMask, "film"),
        ]
        for (dir, domain, symbol) in standard {
            if let u = fm.urls(for: dir, in: domain).first { list.append(.place(u, symbol)) }
        }
        let icloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if fm.fileExists(atPath: icloud.path) {
            list.append(SidebarEntry(title: "iCloud Drive", url: icloud, symbol: "icloud"))
        }
        let pins = Prefs.pins
        if !pins.isEmpty {
            list.append(.header("Sabitlenenler"))
            for p in pins { list.append(.place(URL(fileURLWithPath: p), "folder", pinned: true)) }
        }
        list.append(.header("Konumlar"))
        let vols = fm.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeLocalizedNameKey], options: [.skipHiddenVolumes]) ?? []
        for v in vols {
            let name = (try? v.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName ?? v.lastPathComponent
            list.append(SidebarEntry(title: name, url: v, symbol: v.path == "/" ? "internaldrive" : "externaldrive"))
        }
        return list
    }
}

// MARK: - Views

final class FileTableView: NSTableView {
    var keyHandler: ((NSEvent) -> Bool)?
    private var lastTypeSelect = Date.distantPast

    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        let chars = event.charactersIgnoringModifiers ?? ""
        // Space shortly after typing belongs to type-select (e.g. "rapor 2"), not Quick Look.
        if plain, chars == " ", Date().timeIntervalSince(lastTypeSelect) < 1 {
            lastTypeSelect = Date()
            super.keyDown(with: event)
            return
        }
        if plain, let c = chars.unicodeScalars.first, CharacterSet.alphanumerics.union(.punctuationCharacters).contains(c) {
            lastTypeSelect = Date()
        }
        if keyHandler?(event) != true { super.keyDown(with: event) }
    }
}

private func symbol(_ name: String, size: CGFloat = 14) -> NSImage {
    let img = NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage()
    return img.withSymbolConfiguration(.init(pointSize: size, weight: .regular)) ?? img
}

// MARK: - Browser window

final class BrowserController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate,
    NSMenuDelegate, NSTextFieldDelegate, NSMenuItemValidation, QLPreviewPanelDataSource, QLPreviewPanelDelegate {

    private(set) var current: URL
    private var backStack: [URL] = []
    private var forwardStack: [URL] = []
    private var all: [FileItem] = []
    private var items: [FileItem] = []
    private var sortKey: SortKey = .name
    private var ascending = true
    private var generation = 0
    private var watcher: DirWatcher?
    private var reloadWork: DispatchWorkItem?
    private var pendingSelect: Set<String> = []
    private var pendingRename: String?
    private var loadError: String?
    private var freeSpace = ""
    private var busy = 0
    private var sidebarEntries: [SidebarEntry] = []
    private var syncingSidebar = false
    private var renaming: (field: NSTextField, item: FileItem)?
    private var renameCancelled = false

    private let table = FileTableView()
    private let sidebar = NSTableView()
    private let split = NSSplitView()
    private let pathControl = NSPathControl()
    private let pathField = NSTextField()
    private let searchField = NSSearchField()
    private let statusLeft = NSTextField(labelWithString: "")
    private let statusRight = NSTextField(labelWithString: "")
    private var backButton: NSButton!
    private var forwardButton: NSButton!
    private var upButton: NSButton!
    private var hiddenButton: NSButton!

    var onClose: ((BrowserController) -> Void)?

    init(url: URL) {
        current = url
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 640),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.minSize = NSSize(width: 640, height: 360)
        w.tabbingIdentifier = "Gezgin"
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        buildUI()
        reloadSidebar()

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(hiddenChanged), name: .gezginHidden, object: nil)
        nc.addObserver(self, selector: #selector(reloadSidebar), name: .gezginSidebar, object: nil)
        nc.addObserver(self, selector: #selector(clipboardChanged), name: .gezginClipboard, object: nil)
        let wnc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            wnc.addObserver(self, selector: #selector(volumesChanged), name: name, object: nil)
        }
        navigate(to: url, record: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { NSWorkspace.shared.notificationCenter.removeObserver(self) }

    // MARK: UI

    private func makeButton(_ name: String, _ tip: String, _ action: Selector) -> NSButton {
        let b = NSButton(image: symbol(name), target: self, action: action)
        b.isBordered = false
        b.toolTip = tip
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 26).isActive = true
        b.heightAnchor.constraint(equalToConstant: 24).isActive = true
        b.setContentHuggingPriority(.required, for: .horizontal)
        return b
    }

    private func buildUI() {
        guard let window else { return }
        let content = NSView()
        window.contentView = content

        backButton = makeButton("chevron.left", "Geri (⌘← veya ⌫)", #selector(goBack(_:)))
        forwardButton = makeButton("chevron.right", "İleri (⌘→)", #selector(goForward(_:)))
        upButton = makeButton("arrow.up", "Üst klasör (⌘↑)", #selector(goUp(_:)))
        let refreshButton = makeButton("arrow.clockwise", "Yenile (⌘R)", #selector(refresh(_:)))
        let newFolderButton = makeButton("folder.badge.plus", "Yeni klasör (⇧⌘N)", #selector(newFolder(_:)))
        hiddenButton = makeButton(Prefs.showHidden ? "eye" : "eye.slash", "Gizli dosyaları göster/gizle (⇧⌘,)", #selector(toggleHidden(_:)))

        let pathBox = NSBox()
        pathBox.boxType = .custom
        pathBox.titlePosition = .noTitle
        pathBox.cornerRadius = 5
        pathBox.borderWidth = 1
        pathBox.borderColor = .separatorColor
        pathBox.fillColor = .controlBackgroundColor
        pathBox.contentViewMargins = .zero
        pathBox.translatesAutoresizingMaskIntoConstraints = false
        pathBox.heightAnchor.constraint(equalToConstant: 26).isActive = true
        pathBox.setContentHuggingPriority(.init(1), for: .horizontal)
        pathBox.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        pathControl.pathStyle = .standard
        pathControl.focusRingType = .none
        pathControl.target = self
        pathControl.action = #selector(pathClicked(_:))
        pathControl.toolTip = "Düzenlemek için boş alana tıklayın veya ⌘L"
        pathControl.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        pathField.isBordered = false
        pathField.drawsBackground = false
        pathField.focusRingType = .none
        pathField.isHidden = true
        pathField.placeholderString = "Konum yazın ve Enter'a basın"
        pathField.delegate = self
        pathField.target = self
        pathField.action = #selector(pathEntered(_:))
        pathField.lineBreakMode = .byTruncatingHead
        pathField.cell?.isScrollable = true
        pathField.cell?.wraps = false
        (pathField.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false

        if let box = pathBox.contentView {
            for v in [pathControl, pathField] as [NSView] {
                v.translatesAutoresizingMaskIntoConstraints = false
                box.addSubview(v)
            }
            NSLayoutConstraint.activate([
                pathControl.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 4),
                pathControl.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -4),
                pathControl.centerYAnchor.constraint(equalTo: box.centerYAnchor),
                pathField.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 6),
                pathField.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -6),
                pathField.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            ])
        }

        searchField.placeholderString = "Bu klasörde ara"
        searchField.target = self
        searchField.action = #selector(searchChanged(_:))
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.widthAnchor.constraint(equalToConstant: 210).isActive = true

        let top = NSStackView(views: [backButton, forwardButton, upButton, refreshButton, pathBox, searchField, newFolderButton, hiddenButton])
        top.orientation = .horizontal
        top.spacing = 6
        top.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)

        // Sidebar
        sidebar.style = .sourceList
        sidebar.headerView = nil
        sidebar.addTableColumn(NSTableColumn(identifier: .init("side")))
        sidebar.rowHeight = 24
        sidebar.floatsGroupRows = false
        sidebar.dataSource = self
        sidebar.delegate = self
        let sideMenu = NSMenu()
        sideMenu.delegate = self
        sidebar.menu = sideMenu
        let sideScroll = NSScrollView()
        sideScroll.documentView = sidebar
        sideScroll.hasVerticalScroller = true
        sideScroll.autohidesScrollers = true
        sideScroll.drawsBackground = false
        sideScroll.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true

        // File list
        table.style = .fullWidth
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 22
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        for (id, title, width) in [("name", "Ad", 360.0), ("date", "Değiştirilme Tarihi", 150.0), ("kind", "Tür", 170.0), ("size", "Boyut", 90.0)] {
            let col = NSTableColumn(identifier: .init(id))
            col.title = title
            col.width = width
            col.minWidth = 60
            col.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            if id == "size" { col.headerCell.alignment = .right }
            table.addTableColumn(col)
        }
        table.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]
        table.autosaveName = "GezginColumns"
        table.autosaveTableColumns = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(tableDoubleClicked(_:))
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
        table.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: false)
        table.keyHandler = { [weak self] e in self?.handleKey(e) ?? false }
        let tableScroll = NSScrollView()
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.hasHorizontalScroller = true
        tableScroll.autohidesScrollers = true

        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(sideScroll)
        split.addArrangedSubview(tableScroll)
        split.setHoldingPriority(.init(260), forSubviewAt: 0)
        split.setHoldingPriority(.init(250), forSubviewAt: 1)
        split.autosaveName = "GezginSplit"

        // Status bar
        for l in [statusLeft, statusRight] {
            l.font = .systemFont(ofSize: 11)
            l.textColor = .secondaryLabelColor
            l.lineBreakMode = .byTruncatingTail
        }
        statusLeft.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let status = NSStackView()
        status.orientation = .horizontal
        status.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        status.addView(statusLeft, in: .leading)
        status.addView(statusRight, in: .trailing)

        let sep1 = NSBox(), sep2 = NSBox()
        sep1.boxType = .separator
        sep2.boxType = .separator
        for v in [top, sep1, split, sep2, status] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            sep1.topAnchor.constraint(equalTo: top.bottomAnchor),
            sep1.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sep1.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            split.topAnchor.constraint(equalTo: sep1.bottomAnchor),
            split.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            sep2.topAnchor.constraint(equalTo: split.bottomAnchor),
            sep2.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sep2.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            status.topAnchor.constraint(equalTo: sep2.bottomAnchor),
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            status.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    func didShow() {
        if UserDefaults.standard.object(forKey: "NSSplitView Subview Frames GezginSplit") == nil {
            window?.layoutIfNeeded()
            split.setPosition(190, ofDividerAt: 0)
        }
        window?.makeFirstResponder(table)
    }

    private func makeCell(_ id: NSUserInterfaceItemIdentifier, image: Bool) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = id
        let tf = NSTextField(labelWithString: "")
        tf.lineBreakMode = id.rawValue == "name" ? .byTruncatingMiddle : .byTruncatingTail
        tf.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(tf)
        cell.textField = tf
        var cons = [tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                    tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)]
        if image {
            let iv = NSImageView()
            iv.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(iv)
            cell.imageView = iv
            cons += [iv.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                     iv.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                     iv.widthAnchor.constraint(equalToConstant: 16),
                     iv.heightAnchor.constraint(equalToConstant: 16),
                     tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6)]
        } else {
            cons.append(tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2))
        }
        NSLayoutConstraint.activate(cons)
        if id.rawValue == "size" { tf.alignment = .right }
        if ["date", "kind", "size"].contains(id.rawValue) { tf.textColor = .secondaryLabelColor }
        return cell
    }

    // MARK: Navigation

    func navigate(to target: URL, record: Bool = true, select: URL? = nil) {
        if renaming != nil { window?.makeFirstResponder(table) }
        let url = target.standardizedFileURL.resolvingSymlinksInPath()
        if record && url.path != current.path {
            backStack.append(current)
            if backStack.count > 200 { backStack.removeFirst() }
            forwardStack.removeAll()
        }
        current = url
        searchField.stringValue = ""
        pendingSelect = select.map { [$0.standardizedFileURL.path] } ?? []
        watcher = DirWatcher(url: url) { [weak self] in self?.scheduleReload() }
        window?.title = FileManager.default.displayName(atPath: url.path)
        window?.representedURL = url
        pathControl.url = url
        backButton.isEnabled = !backStack.isEmpty
        forwardButton.isEnabled = !forwardStack.isEmpty
        upButton.isEnabled = url.path != "/"
        syncSidebar()
        all = []
        items = []
        table.reloadData()
        reload(fresh: true)
        if window?.firstResponder !== pathField.currentEditor() { window?.makeFirstResponder(table) }
    }

    private func scheduleReload() {
        reloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reload() }
        reloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func reload(fresh: Bool = false) {
        if renaming != nil { scheduleReload(); return }
        generation += 1
        let gen = generation, dir = current, hidden = Prefs.showHidden, key = sortKey, asc = ascending
        if !fresh && pendingSelect.isEmpty { pendingSelect = Set(selectedItems.map(\.url.path)) }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var list: [FileItem] = []
            var err: String?
            do { list = Loader.sort(try Loader.load(dir, showHidden: hidden), key: key, ascending: asc) }
            catch { err = (error as NSError).localizedDescription }
            let free = Loader.freeSpace(dir)
            DispatchQueue.main.async {
                guard let self, gen == self.generation else { return }
                self.all = (key == self.sortKey && asc == self.ascending) ? list : Loader.sort(list, key: self.sortKey, ascending: self.ascending)
                self.loadError = err
                self.freeSpace = free
                self.applyFilter()
                self.reselect(self.pendingSelect)
                self.pendingSelect = []
                if fresh && self.table.selectedRowIndexes.isEmpty && !self.items.isEmpty { self.table.scrollRowToVisible(0) }
                if let r = self.pendingRename, let i = self.items.firstIndex(where: { $0.url.path == r }) {
                    self.pendingRename = nil
                    self.table.selectRowIndexes([i], byExtendingSelection: false)
                    self.beginRename(row: i)
                }
                self.updateStatus()
            }
        }
    }

    private func applyFilter() {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        items = q.isEmpty ? all : all.filter {
            $0.name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], locale: .current) != nil
        }
        table.reloadData()
    }

    private func reselect(_ paths: Set<String>) {
        guard !paths.isEmpty else { return }
        let idx = IndexSet(items.indices.filter { paths.contains(items[$0].url.path) })
        table.selectRowIndexes(idx, byExtendingSelection: false)
        if let first = idx.first { table.scrollRowToVisible(first) }
    }

    private var selectedItems: [FileItem] {
        table.selectedRowIndexes.compactMap { $0 < items.count ? items[$0] : nil }
    }

    private var isEditingText: Bool { window?.firstResponder is NSText }

    private func updateStatus() {
        if let e = loadError {
            statusLeft.stringValue = "Klasör açılamadı: \(e)"
        } else {
            var s = "\(items.count) öğe"
            if items.count != all.count { s += " (toplam \(all.count))" }
            let sel = selectedItems
            if !sel.isEmpty {
                s += "   |   \(sel.count) öğe seçildi"
                let bytes = sel.reduce(Int64(0)) { $0 + ($1.isFolder ? 0 : $1.size) }
                if bytes > 0 { s += ", \(Fmt.size(bytes))" }
            }
            if busy > 0 { s += "   |   İşlem sürüyor…" }
            statusLeft.stringValue = s
        }
        statusRight.stringValue = freeSpace.isEmpty ? "" : "\(freeSpace) boş"
    }

    @objc func goBack(_ sender: Any?) {
        guard let url = backStack.popLast() else { return }
        let prev = current
        forwardStack.append(prev)
        navigate(to: url, record: false, select: prev)
    }

    @objc func goForward(_ sender: Any?) {
        guard let url = forwardStack.popLast() else { return }
        backStack.append(current)
        navigate(to: url, record: false)
    }

    @objc func goUp(_ sender: Any?) {
        guard current.path != "/" else { return }
        navigate(to: current.deletingLastPathComponent(), select: current)
    }

    @objc func goPlace(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { navigate(to: url) }
    }

    @objc func refresh(_ sender: Any?) { reload() }

    @objc func toggleHidden(_ sender: Any?) { Prefs.showHidden.toggle() }

    @objc private func hiddenChanged() {
        hiddenButton.image = symbol(Prefs.showHidden ? "eye" : "eye.slash")
        reload()
    }

    @objc private func clipboardChanged() {
        table.enumerateAvailableRowViews { rowView, row in
            guard row < self.items.count else { return }
            let item = self.items[row]
            let alpha: CGFloat = (item.isHidden || FileClipboard.isCutItem(item.url.path)) ? 0.5 : 1
            for i in 0..<rowView.numberOfColumns { (rowView.view(atColumn: i) as? NSView)?.alphaValue = alpha }
        }
    }

    @objc private func volumesChanged() {
        reloadSidebar()
        if !FileManager.default.fileExists(atPath: current.path) {
            navigate(to: FileManager.default.homeDirectoryForCurrentUser)
        }
    }

    @objc func reloadSidebar() {
        sidebarEntries = SidebarEntry.all()
        sidebar.reloadData()
        syncSidebar()
    }

    private func syncSidebar() {
        syncingSidebar = true
        defer { syncingSidebar = false }
        if let i = sidebarEntries.firstIndex(where: { $0.url?.standardizedFileURL.path == current.path }) {
            sidebar.selectRowIndexes([i], byExtendingSelection: false)
        } else {
            sidebar.deselectAll(nil)
        }
    }

    @objc private func searchChanged(_ sender: Any?) {
        applyFilter()
        updateStatus()
    }

    @objc func focusSearch(_ sender: Any?) { window?.makeFirstResponder(searchField) }

    // MARK: Path bar

    @objc func editPath(_ sender: Any?) { showPathField(true) }

    private func showPathField(_ show: Bool) {
        pathField.isHidden = !show
        pathControl.isHidden = show
        if show {
            pathField.stringValue = current.path
            window?.makeFirstResponder(pathField)
            pathField.currentEditor()?.selectAll(nil)
        }
    }

    @objc private func pathClicked(_ sender: NSPathControl) {
        if let url = sender.clickedPathItem?.url { navigate(to: url) } else { showPathField(true) }
    }

    @objc private func pathEntered(_ sender: NSTextField) {
        let text = (sender.stringValue.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        guard !text.isEmpty else { return }
        let url = URL(fileURLWithPath: text)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { NSSound.beep(); return }
        showPathField(false)
        if isDir.boolValue { navigate(to: url) } else { navigate(to: url.deletingLastPathComponent(), select: url) }
    }

    // MARK: Actions

    private func open(_ list: [FileItem], newTab: Bool = false) {
        guard !list.isEmpty else { return }
        let folders = list.filter(\.isFolder)
        for f in list where !f.isFolder { NSWorkspace.shared.open(f.url) }
        if newTab || folders.count > 1 {
            for f in folders { AppDelegate.shared.newBrowser(f.url, tabOf: window) }
        } else if let f = folders.first {
            navigate(to: f.url)
        }
    }

    @objc func openSelected(_ sender: Any?) { open(selectedItems) }

    @objc func openInNewTab(_ sender: Any?) { open(selectedItems.filter(\.isFolder), newTab: true) }

    @objc private func openURLInNewTab(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { AppDelegate.shared.newBrowser(url, tabOf: window) }
    }

    @objc private func openWith(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(selectedItems.map(\.url), withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func tableDoubleClicked(_ sender: Any?) {
        let row = table.clickedRow
        guard row >= 0, row < items.count else { return }
        let list = table.selectedRowIndexes.contains(row) ? selectedItems : [items[row]]
        open(list, newTab: NSEvent.modifierFlags.contains(.command))
    }

    override func newWindowForTab(_ sender: Any?) {
        AppDelegate.shared.newBrowser(current, tabOf: window)
    }

    @objc func newTab(_ sender: Any?) { newWindowForTab(sender) }

    @objc func cut(_ sender: Any?) {
        let urls = selectedItems.map(\.url)
        if !urls.isEmpty { FileClipboard.write(urls, cut: true) }
    }

    @objc func copy(_ sender: Any?) {
        let urls = selectedItems.map(\.url)
        if !urls.isEmpty { FileClipboard.write(urls, cut: false) }
    }

    @objc func paste(_ sender: Any?) {
        let urls = FileClipboard.read()
        guard !urls.isEmpty else { return }
        let move = FileClipboard.isCut
        runTransfer(urls, to: current, move: move)
        if move { FileClipboard.clearCut() }
    }

    @objc func copyPath(_ sender: Any?) {
        let sel = selectedItems.map(\.url.path)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString((sel.isEmpty ? [current.path] : sel).joined(separator: "\n"), forType: .string)
    }

    private func runTransfer(_ urls: [URL], to dest: URL, move: Bool) {
        busy += 1
        updateStatus()
        FileOps.transfer(urls, to: dest, move: move) { [weak self] done, errors in
            guard let self else { return }
            self.busy -= 1
            if dest.standardizedFileURL.path == self.current.path {
                self.pendingSelect = Set(done.map(\.path))
                self.reload()
            } else {
                self.updateStatus()
            }
            if !errors.isEmpty { self.showError(errors.joined(separator: "\n")) }
        }
    }

    @objc func moveToTrash(_ sender: Any?) {
        let urls = selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.recycle(urls) { [weak self] _, error in
            DispatchQueue.main.async {
                if let error {
                    self?.showError("\(error.localizedDescription)\n\nÇöp kutusu olmayan disklerde \"Kalıcı Olarak Sil\" (⌥⌘⌫) kullanın.")
                }
                self?.reload()
            }
        }
    }

    @objc func deletePermanently(_ sender: Any?) {
        let urls = selectedItems.map(\.url)
        guard !urls.isEmpty, let window else { return }
        let alert = NSAlert()
        alert.messageText = urls.count == 1 ? "\"\(urls[0].lastPathComponent)\" kalıcı olarak silinsin mi?" : "\(urls.count) öğe kalıcı olarak silinsin mi?"
        alert.informativeText = "Bu işlem geri alınamaz."
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Sil")
        alert.addButton(withTitle: "Vazgeç")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.busy += 1
            self.updateStatus()
            FileOps.queue.async { [weak self] in
                var errors: [String] = []
                for u in urls {
                    do { try FileManager.default.removeItem(at: u) } catch { errors.append("\(u.lastPathComponent): \(error.localizedDescription)") }
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.busy -= 1
                    self.reload()
                    if !errors.isEmpty { self.showError(errors.joined(separator: "\n")) }
                }
            }
        }
    }

    @objc func newFolder(_ sender: Any?) {
        let url = FileOps.available(in: current, base: "Yeni Klasör", ext: "")
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            if !searchField.stringValue.isEmpty { searchField.stringValue = "" }
            pendingRename = url.path
            reload()
        } catch {
            showError(error.localizedDescription)
        }
    }

    @objc func rename(_ sender: Any?) {
        guard table.selectedRowIndexes.count == 1 else { return }
        beginRename(row: table.selectedRow)
    }

    private func beginRename(row: Int) {
        let col = table.column(withIdentifier: .init("name"))
        guard row >= 0, row < items.count, col >= 0 else { return }
        table.scrollRowToVisible(row)
        guard let cell = table.view(atColumn: col, row: row, makeIfNecessary: true) as? NSTableCellView,
              let tf = cell.textField else { return }
        let item = items[row]
        renaming = (tf, item)
        renameCancelled = false
        tf.isEditable = true
        tf.drawsBackground = true
        tf.backgroundColor = .textBackgroundColor
        tf.delegate = self
        window?.makeFirstResponder(tf)
        let name = item.name as NSString
        let length = item.isFolder ? name.length : (name.deletingPathExtension as NSString).length
        tf.currentEditor()?.selectedRange = NSRange(location: 0, length: length)
    }

    private func finishRename(_ tf: NSTextField, item: FileItem) {
        renaming = nil
        tf.isEditable = false
        tf.drawsBackground = false
        tf.delegate = nil
        let newName = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { window?.makeFirstResponder(table) }
        guard !renameCancelled, !newName.isEmpty, newName != item.name else {
            tf.stringValue = item.name
            return
        }
        if newName.contains("/") || newName.contains(":") {
            tf.stringValue = item.name
            showError("Ad \"/\" veya \":\" karakteri içeremez.")
            return
        }
        let dir = item.url.deletingLastPathComponent()
        let dest = dir.appendingPathComponent(newName)
        do {
            if newName.lowercased() == item.name.lowercased() {
                let temp = dir.appendingPathComponent(".gezgin-\(UUID().uuidString)")
                try FileManager.default.moveItem(at: item.url, to: temp)
                try FileManager.default.moveItem(at: temp, to: dest)
            } else {
                try FileManager.default.moveItem(at: item.url, to: dest)
            }
            pendingSelect = [dest.path]
            reload()
        } catch {
            tf.stringValue = item.name
            showError(error.localizedDescription)
        }
    }

    @objc func pinSelected(_ sender: Any?) {
        let folders = selectedItems.filter(\.isFolder).map(\.url.path)
        var pins = Prefs.pins
        for p in (folders.isEmpty ? [current.path] : folders) where !pins.contains(p) { pins.append(p) }
        Prefs.pins = pins
    }

    @objc private func unpin(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        Prefs.pins = Prefs.pins.filter { $0 != path }
    }

    @objc func revealInFinder(_ sender: Any?) {
        let sel = selectedItems
        let folder = (sel.count == 1 && sel[0].isFolder) ? sel[0].url : current
        // Target Finder explicitly; the file-viewer APIs would route back to Gezgin when it is the default viewer.
        guard let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") else { return }
        NSWorkspace.shared.open([folder], withApplicationAt: finder, configuration: NSWorkspace.OpenConfiguration())
    }

    @objc func openInTerminal(_ sender: Any?) {
        let sel = selectedItems
        let dir = (sel.count == 1 && sel[0].isFolder) ? sel[0].url : current
        let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
            ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([dir], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "İşlem tamamlanamadı"
        alert.informativeText = message
        alert.alertStyle = .warning
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (e.keyCode, mods) {
        case (36, []), (76, []): openSelected(nil)                   // Return / Enter
        case (36, .command), (76, .command): openInNewTab(nil)
        case (125, .command): openSelected(nil)                      // ⌘↓
        case (123, .command): goBack(nil)                            // ⌘←
        case (124, .command): goForward(nil)                         // ⌘→
        case (51, []): goBack(nil)                                   // ⌫
        case (51, .command), (117, []): moveToTrash(nil)             // ⌘⌫ / forward delete
        case (51, [.command, .option]): deletePermanently(nil)
        case (120, _): rename(nil)                                   // F2
        case (43, [.command, .shift]): toggleHidden(nil)             // ⇧⌘, on layouts where ⇧, isn't ","
        case (49, []): toggleQuickLook()                             // space
        default: return false
        }
        return true
    }

    // MARK: Menu validation

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let editing = isEditingText
        let hasSelection = !editing && table.numberOfSelectedRows > 0
        switch item.action {
        case #selector(goBack(_:)): return !backStack.isEmpty
        case #selector(goForward(_:)): return !forwardStack.isEmpty
        case #selector(goUp(_:)): return !editing && current.path != "/"
        case #selector(cut(_:)), #selector(copy(_:)), #selector(moveToTrash(_:)),
             #selector(deletePermanently(_:)), #selector(openSelected(_:)):
            return hasSelection
        case #selector(rename(_:)): return hasSelection && table.numberOfSelectedRows == 1
        case #selector(openInNewTab(_:)): return hasSelection && selectedItems.contains(where: \.isFolder)
        case #selector(paste(_:)): return !editing && FileClipboard.hasFiles
        case #selector(newFolder(_:)), #selector(pinSelected(_:)), #selector(copyPath(_:)): return !editing
        case #selector(toggleHidden(_:)):
            item.state = Prefs.showHidden ? .on : .off
            return true
        default: return true
        }
    }

    // MARK: Context menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, _ object: Any? = nil, to m: NSMenu = menu) {
            let mi = m.addItem(withTitle: title, action: action, keyEquivalent: "")
            mi.target = self
            mi.representedObject = object
        }

        if menu === sidebar.menu {
            let row = sidebar.clickedRow
            guard row >= 0, row < sidebarEntries.count, let url = sidebarEntries[row].url else { return }
            add("Yeni Sekmede Aç", #selector(openURLInNewTab(_:)), url)
            if sidebarEntries[row].pinned { add("Kenar Çubuğundan Kaldır", #selector(unpin(_:)), url.path) }
            return
        }

        let row = table.clickedRow
        if row >= 0 {
            if !table.selectedRowIndexes.contains(row) { table.selectRowIndexes([row], byExtendingSelection: false) }
        } else {
            table.deselectAll(nil)
        }
        let sel = selectedItems

        if sel.isEmpty {
            add("Yeni Klasör", #selector(newFolder(_:)))
            add("Yapıştır", #selector(paste(_:)))
            menu.addItem(.separator())
            add("Yenile", #selector(refresh(_:)))
            add("Gizli Dosyaları Göster", #selector(toggleHidden(_:)))
            menu.addItem(.separator())
            add("Yolu Kopyala", #selector(copyPath(_:)))
            add("Kenar Çubuğuna Sabitle", #selector(pinSelected(_:)))
            add("Terminalde Aç", #selector(openInTerminal(_:)))
            add("Finder'da Göster", #selector(revealInFinder(_:)))
            return
        }

        add("Aç", #selector(openSelected(_:)))
        if sel.contains(where: \.isFolder) { add("Yeni Sekmede Aç", #selector(openInNewTab(_:))) }
        if sel.count == 1, !sel[0].isFolder {
            let apps = NSWorkspace.shared.urlsForApplications(toOpen: sel[0].url)
            if !apps.isEmpty {
                let sub = NSMenu()
                for app in apps.prefix(20) {
                    add(FileManager.default.displayName(atPath: app.path), #selector(openWith(_:)), app, to: sub)
                    let icon = NSWorkspace.shared.icon(forFile: app.path)
                    icon.size = NSSize(width: 16, height: 16)
                    sub.items.last?.image = icon
                }
                let parent = menu.addItem(withTitle: "Birlikte Aç", action: nil, keyEquivalent: "")
                parent.submenu = sub
            }
        }
        menu.addItem(.separator())
        add("Kes", #selector(cut(_:)))
        add("Kopyala", #selector(copy(_:)))
        add("Yolu Kopyala", #selector(copyPath(_:)))
        menu.addItem(.separator())
        if sel.count == 1 { add("Yeniden Adlandır", #selector(rename(_:))) }
        add("Çöp Kutusuna Taşı", #selector(moveToTrash(_:)))
        add("Kalıcı Olarak Sil…", #selector(deletePermanently(_:)))
        menu.addItem(.separator())
        if sel.allSatisfy(\.isFolder) { add("Kenar Çubuğuna Sabitle", #selector(pinSelected(_:))) }
        if sel.count == 1, sel[0].isFolder { add("Terminalde Aç", #selector(openInTerminal(_:))) }
        add("Finder'da Göster", #selector(revealInFinder(_:)))
    }

    // MARK: Table data source & delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === sidebar ? sidebarEntries.count : items.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === sidebar {
            let e = sidebarEntries[row]
            let id = NSUserInterfaceItemIdentifier(e.isHeader ? "sideHeader" : "sideItem")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? makeCell(id, image: !e.isHeader)
            cell.textField?.stringValue = e.title
            if e.isHeader {
                cell.textField?.font = .boldSystemFont(ofSize: 11)
                cell.textField?.textColor = .secondaryLabelColor
            } else {
                cell.imageView?.image = symbol(e.symbol, size: 13)
                cell.imageView?.contentTintColor = .controlAccentColor
                cell.toolTip = e.url?.path
            }
            return cell
        }
        guard let col = tableColumn, row < items.count else { return nil }
        let item = items[row]
        let cell = (tableView.makeView(withIdentifier: col.identifier, owner: self) as? NSTableCellView)
            ?? makeCell(col.identifier, image: col.identifier.rawValue == "name")
        switch col.identifier.rawValue {
        case "name":
            cell.textField?.stringValue = item.name
            cell.imageView?.image = Icons.icon(for: item)
        case "date":
            cell.textField?.stringValue = item.modified.map { Fmt.date.string(from: $0) } ?? ""
        case "kind":
            cell.textField?.stringValue = item.kind
        default:
            cell.textField?.stringValue = item.isFolder ? "" : Fmt.size(item.size)
        }
        cell.alphaValue = (item.isHidden || FileClipboard.isCutItem(item.url.path)) ? 0.5 : 1
        return cell
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        tableView === sidebar && sidebarEntries[row].isHeader
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        tableView !== sidebar || !sidebarEntries[row].isHeader
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tv = notification.object as? NSTableView else { return }
        if tv === sidebar {
            guard !syncingSidebar, sidebar.selectedRow >= 0, let url = sidebarEntries[sidebar.selectedRow].url else { return }
            navigate(to: url)
        } else {
            updateStatus()
            if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
                panel.reloadData()
            }
        }
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard tableView === table, let d = tableView.sortDescriptors.first, let key = SortKey(rawValue: d.key ?? "") else { return }
        sortKey = key
        ascending = d.ascending
        let sel = Set(selectedItems.map(\.url.path))
        all = Loader.sort(all, key: key, ascending: ascending)
        applyFilter()
        reselect(sel)
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        if tableView === sidebar { return sidebarEntries[row].title }
        return tableColumn?.identifier.rawValue == "name" ? items[row].name : nil
    }

    // MARK: Drag & drop

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        tableView === table && row < items.count ? items[row].url as NSURL : nil
    }

    private func dropTarget(row: Int, operation: NSTableView.DropOperation) -> URL? {
        if operation == .on, row >= 0, row < items.count, items[row].isFolder { return items[row].url }
        return nil
    }

    private func dragOperation(_ info: NSDraggingInfo, urls: [URL], dest: URL) -> NSDragOperation {
        let destPath = dest.standardizedFileURL.path
        guard !urls.isEmpty, !urls.contains(where: { $0.standardizedFileURL.path == destPath }) else { return [] }
        let mask = info.draggingSourceOperationMask
        if mask == .copy { return .copy }
        let canMove = mask.contains(.move) || mask.contains(.generic)
        if canMove && urls.allSatisfy({ $0.standardizedFileURL.deletingLastPathComponent().path == destPath }) { return [] }
        func volume(_ u: URL) -> NSObject? {
            (try? u.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        }
        let sameVolume = volume(urls[0]).map { $0.isEqual(volume(dest)) } ?? false
        return canMove && sameVolume ? .move : .copy
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard tableView === table else { return [] }
        let folder = dropTarget(row: row, operation: dropOperation)
        if folder == nil { tableView.setDropRow(-1, dropOperation: .on) }
        return dragOperation(info, urls: FileClipboard.read(info.draggingPasteboard), dest: folder ?? current)
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        let dest = dropTarget(row: row, operation: dropOperation) ?? current
        let urls = FileClipboard.read(info.draggingPasteboard)
        let op = dragOperation(info, urls: urls, dest: dest)
        guard !op.isEmpty else { return false }
        runTransfer(urls, to: dest, move: op == .move)
        return true
    }

    // MARK: Text editing (rename + path field)

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let tf = obj.object as? NSTextField else { return }
        if tf === pathField {
            showPathField(false)
        } else if let r = renaming, r.field === tf {
            finishRename(tf, item: r.item)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        if control === pathField {
            window?.makeFirstResponder(table)
            return true
        }
        if let r = renaming, control === r.field {
            renameCancelled = true
            window?.makeFirstResponder(table)
            return true
        }
        return false
    }

    // MARK: Quick Look

    private func toggleQuickLook() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists() && panel.isVisible {
            panel.orderOut(nil)
        } else if !selectedItems.isEmpty {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { selectedItems.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        let sel = selectedItems
        return index < sel.count ? sel[index].url as NSURL : nil
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown else { return false }
        table.keyDown(with: event)
        return true
    }

    // MARK: Window

    func windowWillClose(_ notification: Notification) {
        watcher = nil
        reloadWork?.cancel()
        onClose?(self)
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate!
    private var browsers: [BrowserController] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        buildMenu()
        var start = FileManager.default.homeDirectoryForCurrentUser
        if CommandLine.arguments.count > 1 {
            var isDir: ObjCBool = false
            let path = (CommandLine.arguments[1] as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                start = URL(fileURLWithPath: path)
            }
        }
        // Deferred so folders passed via Launch Services (application(_:open:)) replace the default window.
        DispatchQueue.main.async {
            if self.browsers.isEmpty { self.newBrowser(start, tabOf: nil) }
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            let folder = isDir.boolValue ? url : url.deletingLastPathComponent()
            let parent = browsers.isEmpty ? nil : (NSApp.mainWindow ?? browsers.last?.window)
            let b = newBrowser(folder, tabOf: parent)
            if !isDir.boolValue { b.navigate(to: folder, record: false, select: url) }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func makeDefaultFolderApp(_ sender: Any?) {
        setFileViewer(Bundle.main.bundleIdentifier, name: "Gezgin")
    }

    @objc func restoreFinder(_ sender: Any?) {
        setFileViewer(nil, name: "Finder")
    }

    // macOS rejects changing the public.folder handler (-50), so use the global file-viewer preference like Path Finder/ForkLift.
    private func setFileViewer(_ bundleID: String?, name: String) {
        CFPreferencesSetValue("NSFileViewer" as CFString, bundleID as CFString?, kCFPreferencesAnyApplication,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let ok = CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let alert = NSAlert()
        if ok {
            alert.messageText = "Klasör görüntüleyici: \(name)"
            alert.informativeText = bundleID == nil
                ? "Diğer uygulamalardaki \"Finder'da Göster\" komutları yeniden Finder'ı açacak."
                : "Diğer uygulamalardaki \"Finder'da Göster / Klasörde Göster\" komutları artık Gezgin'i açar. Değişikliğin tüm uygulamalara yansıması için onları yeniden başlatmanız gerekebilir."
        } else {
            alert.messageText = "Ayar kaydedilemedi"
            alert.alertStyle = .warning
        }
        alert.runModal()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { newBrowser(FileManager.default.homeDirectoryForCurrentUser, tabOf: nil) }
        return true
    }

    @discardableResult
    func newBrowser(_ url: URL, tabOf parent: NSWindow?) -> BrowserController {
        let b = BrowserController(url: url)
        b.onClose = { [weak self] c in self?.browsers.removeAll { $0 === c } }
        browsers.append(b)
        guard let w = b.window else { return b }
        if let parent {
            parent.addTabbedWindow(w, ordered: .above)
            w.makeKeyAndOrderFront(nil)
        } else if browsers.count == 1 {
            if !w.setFrameUsingName("GezginWindow") { w.center() }
            w.setFrameAutosaveName("GezginWindow")
            b.showWindow(nil)
        } else {
            if let key = NSApp.keyWindow { w.setFrameTopLeftPoint(key.cascadeTopLeft(from: NSPoint(x: key.frame.minX, y: key.frame.maxY))) }
            b.showWindow(nil)
        }
        b.didShow()
        return b
    }

    @objc func newWindow(_ sender: Any?) {
        let current = (NSApp.keyWindow?.windowController as? BrowserController)?.current
        newBrowser(current ?? FileManager.default.homeDirectoryForCurrentUser, tabOf: nil)
    }

    private func buildMenu() {
        let main = NSMenu()
        func item(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, place: URL? = nil) -> NSMenuItem {
            let mi = NSMenuItem(title: title, action: action, keyEquivalent: key)
            mi.keyEquivalentModifierMask = mods
            mi.representedObject = place
            return mi
        }
        @discardableResult
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            let holder = NSMenuItem()
            holder.submenu = m
            main.addItem(holder)
            return m
        }
        let fm = FileManager.default
        func dir(_ d: FileManager.SearchPathDirectory, _ domain: FileManager.SearchPathDomainMask = .userDomainMask) -> URL? {
            fm.urls(for: d, in: domain).first
        }
        let up = String(utf16CodeUnits: [unichar(NSUpArrowFunctionKey)], count: 1)
        let backspace = "\u{8}"

        submenu("Gezgin", [
            item("Gezgin Hakkında", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Gezgin'i Varsayılan Klasör Görüntüleyici Yap", #selector(makeDefaultFolderApp(_:))),
            item("Varsayılanı Finder'a Geri Döndür", #selector(restoreFinder(_:))),
            .separator(),
            item("Gezgin'i Gizle", #selector(NSApplication.hide(_:)), "h"),
            item("Diğerlerini Gizle", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Tümünü Göster", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Gezgin'den Çık", #selector(NSApplication.terminate(_:)), "q"),
        ])
        submenu("Dosya", [
            item("Yeni Pencere", #selector(newWindow(_:)), "n"),
            // ⌘T is taken by the user's OCR app.
            item("Yeni Sekme", #selector(BrowserController.newTab(_:)), "t", [.command, .option]),
            item("Yeni Klasör", #selector(BrowserController.newFolder(_:)), "n", [.command, .shift]),
            .separator(),
            item("Aç", #selector(BrowserController.openSelected(_:)), "o"),
            item("Yeni Sekmede Aç", #selector(BrowserController.openInNewTab(_:))),
            .separator(),
            item("Yeniden Adlandır (F2)", #selector(BrowserController.rename(_:))),
            item("Çöp Kutusuna Taşı", #selector(BrowserController.moveToTrash(_:)), backspace),
            item("Kalıcı Olarak Sil…", #selector(BrowserController.deletePermanently(_:)), backspace, [.command, .option]),
            .separator(),
            item("Kenar Çubuğuna Sabitle", #selector(BrowserController.pinSelected(_:))),
            item("Finder'da Göster", #selector(BrowserController.revealInFinder(_:))),
            item("Terminalde Aç", #selector(BrowserController.openInTerminal(_:))),
            .separator(),
            item("Kapat", #selector(NSWindow.performClose(_:)), "w"),
        ])
        submenu("Düzen", [
            item("Geri Al", Selector(("undo:")), "z"),
            item("Yinele", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Kes", #selector(NSText.cut(_:)), "x"),
            item("Kopyala", #selector(NSText.copy(_:)), "c"),
            item("Yapıştır", #selector(NSText.paste(_:)), "v"),
            item("Tümünü Seç", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            item("Yolu Kopyala", #selector(BrowserController.copyPath(_:)), "c", [.command, .option]),
            item("Ara", #selector(BrowserController.focusSearch(_:)), "f"),
        ])
        submenu("Görünüm", [
            item("Gizli Dosyaları Göster", #selector(BrowserController.toggleHidden(_:)), ",", [.command, .shift]),
            item("Yenile", #selector(BrowserController.refresh(_:)), "r"),
            .separator(),
            item("Tam Ekran", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        let places: [(String, URL?, String, NSEvent.ModifierFlags)] = [
            ("Ev", fm.homeDirectoryForCurrentUser, "h", [.command, .shift]),
            ("Masaüstü", dir(.desktopDirectory), "d", [.command, .shift]),
            ("Belgeler", dir(.documentDirectory), "o", [.command, .shift]),
            ("İndirilenler", dir(.downloadsDirectory), "l", [.command, .option]),
            ("Uygulamalar", dir(.applicationDirectory, .localDomainMask), "a", [.command, .shift]),
            ("Bilgisayar", URL(fileURLWithPath: "/"), "c", [.command, .shift]),
        ]
        submenu("Git", [
            item("Geri", #selector(BrowserController.goBack(_:)), "["),
            item("İleri", #selector(BrowserController.goForward(_:)), "]"),
            item("Üst Klasör", #selector(BrowserController.goUp(_:)), up),
            .separator(),
        ] + places.compactMap { title, url, key, mods in
            url.map { item(title, #selector(BrowserController.goPlace(_:)), key, mods, place: $0) }
        } + [
            .separator(),
            item("Klasöre Git…", #selector(BrowserController.editPath(_:)), "l"),
            item("Klasöre Git…", #selector(BrowserController.editPath(_:)), "g", [.command, .shift]),
        ])
        let windowMenu = submenu("Pencere", [
            item("Küçült", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Büyüt", #selector(NSWindow.performZoom(_:))),
            .separator(),
            item("Tümünü Öne Getir", #selector(NSApplication.arrangeInFront(_:))),
        ])
        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }
}

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.regular)
application.run()

import AppKit
import Carbon
import QuartzCore
import ImageIO

struct Tile: Codable, Equatable {
    var id: String
    var name: String
    var paths: [String]
    var folder: Bool
}

struct GridLayout: Equatable {
    let columns: Int
    let rows: Int
    let width: CGFloat
    var capacity: Int { columns * rows }
    static func isWideDisplay(points: NSSize, millimeters: NSSize) -> Bool {
        guard points.height > 0 else { return false }
        let aspect = points.width / points.height
        let diagonal = hypot(millimeters.width, millimeters.height) / 25.4
        if diagonal > 0 { return (45...54).contains(diagonal) && aspect >= 2.8 }
        // Some display adapters do not report physical dimensions.
        return aspect >= 3 && points.width >= 2560
    }
    static func make(size: NSSize, wide: Bool) -> GridLayout {
        let rows = size.height < 700 ? 4 : 5
        if wide {
            let columns = max(12, min(18, Int((size.width / max(1, size.height) * 4.5).rounded())))
            return GridLayout(columns: columns, rows: rows, width: max(1, size.width * 0.91))
        }
        let columns = size.width < 1000 ? 6 : 7
        return GridLayout(columns: columns, rows: rows, width: min(size.width-120, max(CGFloat(columns)*155, size.height*1.45)))
    }
}

final class Library {
    var tiles: [Tile] = []
    let stateURL: URL
    var names: [String: String] = [:]
    var icons: [String: NSImage] = [:]
    private let iconQueue = DispatchQueue(label: "local.launchpad.icons", qos: .userInitiated)
    private var pendingIcons = Set<String>()
    var onIconReady: (() -> Void)?
    private lazy var placeholder = NSImage(systemSymbolName: "app", accessibilityDescription: nil)!
    init(stateURL: URL? = nil) {
        self.stateURL = stateURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LaunchpadClassico/layout.json")
        if let data = try? Data(contentsOf: self.stateURL), let saved = try? JSONDecoder().decode([Tile].self, from: data) { tiles = saved }
    }
    func save() {
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(tiles) { try? data.write(to: stateURL, options: .atomic) }
    }
    func name(_ path: String) -> String {
        if let name = names[path] { return name }
        let bundle = Bundle(path: path)
        let name = (bundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? (bundle?.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? (bundle?.localizedInfoDictionary?["CFBundleName"] as? String)
            ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        names[path] = name
        return name
    }
    func icon(_ path: String) -> NSImage {
        if let image = icons[path] { return image }
        if pendingIcons.insert(path).inserted {
            iconQueue.async {
                let original = NSWorkspace.shared.icon(forFile: path)
                original.size = NSSize(width: 128, height: 128)
                var rect = NSRect(x: 0, y: 0, width: 128, height: 128)
                let bitmap = original.cgImage(forProposedRect: &rect, context: nil, hints: nil)
                let image = bitmap.map { NSImage(cgImage: $0, size: NSSize(width: 128, height: 128)) } ?? original
                DispatchQueue.main.async {
                    self.icons[path] = image
                    self.pendingIcons.remove(path)
                    self.onIconReady?()
                }
            }
        }
        return placeholder
    }
    static func discover() -> [(String, String)] {
        let fm = FileManager.default
        let roots = ["/Applications", "/System/Applications", "/System/Cryptexes/App/System/Applications", "/System/Library/CoreServices/Applications", NSHomeDirectory() + "/Applications"]
        var found: [String: String] = [:]
        for root in roots {
            guard let walker = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            while let url = walker.nextObject() as? URL {
                if url.pathExtension.lowercased() == "app" {
                    walker.skipDescendants()
                    guard url.standardizedFileURL.path != Bundle.main.bundleURL.standardizedFileURL.path else { continue }
                    let bundle = Bundle(url: url)
                    let info = bundle?.infoDictionary
                    if (info?["LSBackgroundOnly"] as? Bool) == true { continue }
                    let name = (bundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
                        ?? (info?["CFBundleDisplayName"] as? String)
                        ?? (bundle?.localizedInfoDictionary?["CFBundleName"] as? String)
                        ?? url.deletingPathExtension().lastPathComponent
                    found[url.path] = name
                } else if url.pathComponents.count - URL(fileURLWithPath: root).pathComponents.count > 3 { walker.skipDescendants() }
            }
        }
        return found.map { ($0.key, $0.value) }
    }
    func applyDiscovered(_ applications: [(String, String)]) {
        let found = Set(applications.map { $0.0 })
        for (path, name) in applications { names[path] = name }
        tiles = tiles.compactMap { old in
            var tile = old
            tile.paths = tile.paths.filter { found.contains($0) }
            if !tile.folder, let path = tile.paths.first { tile.name = name(path) }
            return tile.paths.isEmpty ? nil : tile
        }
        let existing = Set(tiles.flatMap(\.paths))
        let added = found.subtracting(existing).sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
        tiles += added.map { Tile(id: UUID().uuidString, name: name($0), paths: [$0], folder: false) }
        save()
    }
    func refresh() { applyDiscovered(Self.discover()) }
    func move(_ id: String, toPage page: Int, capacity: Int) {
        guard let i = tiles.firstIndex(where: { $0.id == id }) else { return }
        let tile = tiles.remove(at: i)
        tiles.insert(tile, at: min(tiles.count, max(0, page * capacity)))
        save()
    }
    func merge(source: String, target: String) {
        guard source != target, let a = tiles.firstIndex(where: {$0.id == source}), let b = tiles.firstIndex(where: {$0.id == target}), !tiles[a].folder else { return }
        let moving = tiles[a]
        tiles[b].paths += moving.paths
        if !tiles[b].folder { tiles[b].folder = true; tiles[b].name = "Pasta" }
        tiles.removeAll { $0.id == source }
        save()
    }
    func reorder(source: String, target: String) {
        guard source != target, let a = tiles.firstIndex(where: {$0.id == source}) else { return }
        let moving = tiles.remove(at: a)
        let b = tiles.firstIndex(where: {$0.id == target}) ?? tiles.count
        tiles.insert(moving, at: b)
        save()
    }
}

final class LauncherWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class FolderTitleField: NSTextField {
    var onRename: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        if isEditable { super.mouseDown(with: event) }
        else { onRename?() }
    }
    override func accessibilityPerformPress() -> Bool { onRename?(); return true }
}

final class FolderDropPreview: NSView {
    private var miniatures: [NSImageView] = []
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    init(frame: NSRect, images: [NSImage], existingFolder: Bool, animated: Bool) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.27).cgColor
        layer?.cornerRadius = 21
        layer?.borderWidth = 1.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.52).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.25; layer?.shadowRadius = 10
        for (i, image) in images.prefix(9).enumerated() {
            let view = NSImageView(); view.image = image; view.imageScaling = .scaleProportionallyUpOrDown
            view.frame = existingFolder ? miniatureFrame(i) : bounds.insetBy(dx: 6, dy: 6)
            if !existingFolder && i > 0 { view.alphaValue = 0.25 }
            addSubview(view); miniatures.append(view)
        }
        alphaValue = animated ? 0 : 1
        if !animated {
            for (i, view) in miniatures.enumerated() { view.frame = miniatureFrame(i); view.alphaValue = 1 }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    func appear(animated: Bool) {
        guard animated else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            self.animator().alphaValue = 1
            for (i, view) in miniatures.enumerated() {
                view.animator().frame = miniatureFrame(i); view.animator().alphaValue = 1
            }
        }
    }
    func updateImages(_ images: [NSImage]) {
        for (view, image) in zip(miniatures, images) { view.image = image }
    }
    private func miniatureFrame(_ index: Int) -> NSRect {
        let gap: CGFloat = 5, inset: CGFloat = 13
        let side = max(8, (bounds.width-inset*2-gap*2)/3)
        return NSRect(x: inset+CGFloat(index%3)*(side+gap), y: inset+CGFloat(index/3)*(side+gap), width: side, height: side)
    }
}

final class TileView: NSView {
    var tile: Tile
    unowned let host: LauncherView
    var selected = false { didSet { needsDisplay = true } }
    var startPoint = NSPoint.zero
    var dragging = false
    var originalFrame = NSRect.zero
    private var pressedFolderName = false
    private(set) var folderDropPreview: FolderDropPreview?
    private var previewIncoming: Tile?
    var iconRect: NSRect {
        let side = min(CGFloat(128), bounds.height-34)
        return NSRect(x: (bounds.width-side)/2, y: 4, width: side, height: side)
    }
    var labelRect: NSRect { NSRect(x: 2, y: iconRect.height+12, width: bounds.width-4, height: 20) }
    var folderDropRect: NSRect { iconRect.insetBy(dx: 8, dy: 4) }
    func isFolderName(at point: NSPoint) -> Bool {
        guard tile.folder else { return false }
        let width = min(labelRect.width, (tile.name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width+14)
        return NSRect(x: bounds.midX-width/2, y: labelRect.minY-3, width: width, height: labelRect.height+6).contains(point)
    }
    func showFolderPreview(incoming: Tile) {
        guard folderDropPreview == nil else { return }
        let paths = tile.paths + incoming.paths
        let images = paths.prefix(9).map { host.library.icon($0) }
        let preview = FolderDropPreview(frame: iconRect.insetBy(dx: 1, dy: 1), images: images, existingFolder: tile.folder, animated: host.shouldAnimate)
        previewIncoming = incoming
        folderDropPreview = preview; addSubview(preview); preview.appear(animated: host.shouldAnimate); needsDisplay = true
    }
    func hideFolderPreview() {
        guard let preview = folderDropPreview else { return }
        folderDropPreview = nil; previewIncoming = nil; needsDisplay = true
        if host.shouldAnimate {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.1; preview.animator().alphaValue = 0
            }, completionHandler: { preview.removeFromSuperview() })
        } else { preview.removeFromSuperview() }
    }
    func refreshFolderPreviewImages() {
        guard let incoming = previewIncoming else { return }
        folderDropPreview?.updateImages((tile.paths+incoming.paths).prefix(9).map { host.library.icon($0) })
    }
    func animateFolderCreated() {
        guard host.shouldAnimate else { return }
        alphaValue = 0.55
        NSAnimationContext.runAnimationGroup { context in context.duration = 0.18; self.animator().alphaValue = 1 }
    }
    init(tile: Tile, host: LauncherView) {
        self.tile = tile; self.host = host
        super.init(frame: .zero)
        toolTip = tile.folder ? tile.name : tile.paths.first
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(tile.name)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func accessibilityPerformPress() -> Bool { host.activate(tile); return true }
    override func draw(_ dirtyRect: NSRect) {
        let side = min(CGFloat(128), bounds.height - 34)
        let iconRect = NSRect(x: (bounds.width-side)/2, y: 4, width: side, height: side)
        if selected {
            NSColor.white.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 15, yRadius: 15).fill()
        }
        if folderDropPreview != nil {
            // The animated preview draws the folder while the original app shrinks into it.
        } else if tile.folder {
            NSColor.white.withAlphaComponent(0.24).setFill()
            NSBezierPath(roundedRect: iconRect.insetBy(dx: 6, dy: 6), xRadius: 19, yRadius: 19).fill()
            let mini = (side - 30)/3
            for (i, path) in tile.paths.prefix(9).enumerated() {
                let r = NSRect(x: iconRect.minX+15+CGFloat(i%3)*mini, y: iconRect.minY+15+CGFloat(i/3)*mini, width: mini-2, height: mini-2)
                host.library.icon(path).draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        } else if let path = tile.paths.first {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.3); shadow.shadowBlurRadius = 5; shadow.shadowOffset = NSSize(width: 0, height: -2); shadow.set()
            host.library.icon(path).draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
            NSGraphicsContext.restoreGraphicsState()
        }
        let style = NSMutableParagraphStyle(); style.alignment = .center; style.lineBreakMode = .byTruncatingTail
        let shadow = NSShadow(); shadow.shadowColor = .black; shadow.shadowBlurRadius = 3; shadow.shadowOffset = NSSize(width: 0, height: -1)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white, .paragraphStyle: style, .shadow: shadow]
        let label = folderDropPreview != nil && !tile.folder ? "Criar pasta" : tile.name
        (label as NSString).draw(in: labelRect, withAttributes: attrs)
    }
    override func mouseDown(with event: NSEvent) {
        startPoint = event.locationInWindow; originalFrame = frame; dragging = false
        pressedFolderName = isFolderName(at: convert(event.locationInWindow, from: nil))
    }
    override func mouseDragged(with event: NSEvent) {
        guard host.search.stringValue.isEmpty, host.folderID == nil else { return }
        let dx = event.locationInWindow.x-startPoint.x, dy = event.locationInWindow.y-startPoint.y
        if hypot(dx, dy) > 6 {
            if !dragging { dragging = true; host.beginIconDrag(self) }
            alphaValue = 0.7
            frame.origin = NSPoint(x: originalFrame.minX+dx, y: originalFrame.minY-dy)
            host.updateIconDrag(at: host.convert(event.locationInWindow, from: nil))
        }
    }
    override func mouseUp(with event: NSEvent) {
        if dragging {
            alphaValue = 1; dragging = false
            host.endIconDrag(at: host.convert(event.locationInWindow, from: nil))
        } else if pressedFolderName && isFolderName(at: convert(event.locationInWindow, from: nil)) {
            host.beginFolderRename(tile.id)
        } else { host.activate(tile) }
        pressedFolderName = false
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        if tile.folder {
            menu.addItem(withTitle: "Renomear pasta…", action: #selector(renameFolder), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Desfazer pasta", action: #selector(dissolveFolder), keyEquivalent: "").target = self
        } else {
            menu.addItem(withTitle: "Mostrar no Finder", action: #selector(reveal), keyEquivalent: "").target = self
            if host.folderID != nil { menu.addItem(withTitle: "Retirar da pasta", action: #selector(extract), keyEquivalent: "").target = self }
        }
        return menu
    }
    @objc func renameFolder() { host.rename(tile.id) }
    @objc func dissolveFolder() { host.dissolve(tile.id) }
    @objc func extract() { host.extract(tile.paths[0]) }
    @objc func reveal() { NSWorkspace.shared.activateFileViewerSelecting(tile.paths.map {URL(fileURLWithPath: $0)}); host.dismiss() }
}

final class LauncherView: NSView, NSSearchFieldDelegate {
    let library: Library
    let search = NSSearchField()
    let folderTitle = FolderTitleField(labelWithString: "")
    let footer = NSTextField(labelWithString: "")
    var tileViews: [TileView] = []
    var page = 0
    var folderID: String?
    var selection = -1
    var dots: [NSButton] = []
    var scrollSum: CGFloat = 0
    var lastScroll = Date.distantPast
    var lastScrollInput = Date.distantPast
    var dismiss: () -> Void = {}
    private var backgroundStart: NSPoint?
    private var backgroundDragging = false
    private var suppressBackgroundClick = false
    private(set) var renamingFolderID: String?
    private var endingFolderRename = false
    private var startingFolderRename = false
    private var folderHoverTimer: Timer?
    private var folderHoverCandidateID: String?
    private(set) var folderDropTargetID: String?
    var shouldAnimate: Bool { animationsEnabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var pageDragOffset: CGFloat = 0
    private var previewTiles: [TileView] = []
    private var previewDirection = 0
    private var pageTransition = false
    private var gestureGeneration = 0
    var gestureInProgress: Bool { backgroundStart != nil || activeDraggedTile != nil || pageTransition || renamingFolderID != nil }
    var animationsEnabled = true
    var activeDraggedTile: TileView?
    private var iconOriginPage = 0
    private var edgeDirection = 0
    private var edgeTimer: Timer?
    var pageDragThreshold: CGFloat { min(160, max(65, bounds.width * 0.06)) }
    var usesWideGrid = false
    var gridLayout: GridLayout { GridLayout.make(size: bounds.size, wide: usesWideGrid) }
    var capacity: Int { gridLayout.capacity }
    var columns: Int { gridLayout.columns }
    var rows: Int { gridLayout.rows }
    var matching: [Tile] {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            return library.tiles.flatMap(\.paths).filter { library.name($0).localizedStandardContains(query) }.map { Tile(id: $0, name: library.name($0), paths: [$0], folder: false) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        if let id = folderID, let folder = library.tiles.first(where: {$0.id == id}) { return folder.paths.map {Tile(id: $0, name: library.name($0), paths: [$0], folder: false)} }
        return library.tiles
    }
    var pageCount: Int { max(1, Int(ceil(Double(matching.count)/Double(capacity)))) }
    init(library: Library) {
        self.library = library
        super.init(frame: .zero)
        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)
        search.placeholderString = "Buscar"
        search.font = NSFont.systemFont(ofSize: 16)
        search.focusRingType = .none
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.setAccessibilityLabel("Buscar aplicativos")
        addSubview(search)
        folderTitle.font = NSFont.systemFont(ofSize: 27, weight: .medium)
        folderTitle.textColor = .white; folderTitle.alignment = .center
        folderTitle.delegate = self; folderTitle.focusRingType = .none
        folderTitle.isBezeled = false; folderTitle.isEditable = false; folderTitle.isSelectable = false
        folderTitle.toolTip = "Clique no nome para renomear a pasta"
        folderTitle.onRename = { [weak self] in
            guard let self = self, let id = self.folderID else { return }
            self.beginFolderRename(id)
        }
        folderTitle.setAccessibilityLabel("Nome da pasta. Clique para renomear")
        addSubview(folderTitle)
        footer.font = NSFont.systemFont(ofSize: 11)
        footer.textColor = NSColor.white.withAlphaComponent(0.65); footer.alignment = .center
        addSubview(footer)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func layout() { super.layout(); arrange() }
    func reload() {
        clearFolderHover()
        page = min(page, pageCount-1)
        selection = -1
        tileViews.filter { $0 !== activeDraggedTile }.forEach {$0.removeFromSuperview()}
        let visible = Array(matching.dropFirst(page*capacity).prefix(capacity))
        tileViews = visible.filter { $0.id != activeDraggedTile?.tile.id }.map {TileView(tile: $0, host: self)}
        tileViews.forEach {addSubview($0)}
        if let dragged = activeDraggedTile { addSubview(dragged, positioned: .above, relativeTo: nil) }
        dots.forEach {$0.removeFromSuperview()}; dots = []
        for index in 0..<pageCount {
            let button = NSButton(title: "●", target: self, action: #selector(goPage(_:)))
            button.tag = index; button.isBordered = false; button.font = NSFont.systemFont(ofSize: 10)
            button.contentTintColor = index == page ? .white : NSColor.white.withAlphaComponent(0.35)
            button.setAccessibilityLabel("Página \(index+1) de \(pageCount)")
            addSubview(button); dots.append(button)
        }
        if renamingFolderID == nil { folderTitle.stringValue = folderID.flatMap { id in library.tiles.first(where: {$0.id == id})?.name } ?? "" }
        folderTitle.isHidden = folderID == nil
        footer.stringValue = matching.isEmpty ? "Nenhum aplicativo encontrado" : "⌃⌥L para abrir  ·  Esc para fechar  ·  Arraste um app sobre outro para criar uma pasta"
        arrange()
    }
    func arrange() {
        search.frame = NSRect(x: (bounds.width-280)/2, y: 34, width: 280, height: 30)
        let titleWidth = min(max(120, bounds.width-80), max(220, min(640, (folderTitle.stringValue as NSString).size(withAttributes: [.font: folderTitle.font!]).width+48)))
        folderTitle.frame = NSRect(x: bounds.midX-titleWidth/2, y: 79, width: titleWidth, height: 38)
        let gridWidth = gridLayout.width
        let cellWidth = gridWidth/CGFloat(columns)
        let top: CGFloat = folderID == nil ? 110 : 135
        let gridHeight = max(CGFloat(200), bounds.height-top-95)
        let cellHeight = min(CGFloat(200), gridHeight/CGFloat(rows))
        let yOffset = top + max(0,(gridHeight-cellHeight*CGFloat(rows))/2)
        for (index, tile) in tileViews.enumerated() {
            tile.frame = NSRect(x: (bounds.width-gridWidth)/2+CGFloat(index%columns)*cellWidth+pageDragOffset, y: yOffset+CGFloat(index/columns)*cellHeight, width: cellWidth, height: min(166,cellHeight-5))
        }
        for (index, tile) in previewTiles.enumerated() {
            tile.frame = NSRect(x: (bounds.width-gridWidth)/2+CGFloat(index%columns)*cellWidth+pageDragOffset+CGFloat(previewDirection)*bounds.width, y: yOffset+CGFloat(index/columns)*cellHeight, width: cellWidth, height: min(166,cellHeight-5))
        }
        for (index, dot) in dots.enumerated() { dot.frame = NSRect(x: bounds.midX-CGFloat(dots.count)*12+CGFloat(index)*24, y: bounds.height-67, width: 24, height: 24) }
        footer.frame = NSRect(x: 20, y: bounds.height-32, width: bounds.width-40, height: 18)
    }
    func controlTextDidChange(_ obj: Notification) {
        guard (obj.object as? NSControl) === search else { return }
        page = 0; reload()
    }
    func controlTextDidEndEditing(_ obj: Notification) {
        if (obj.object as? NSControl) === folderTitle { endFolderRename(commit: true, focusSearch: false) }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if control === folderTitle {
            switch NSStringFromSelector(selector) {
            case "insertNewline:": endFolderRename(commit: true); return true
            case "cancelOperation:": endFolderRename(commit: false); return true
            default: return false
            }
        }
        switch NSStringFromSelector(selector) {
        case "cancelOperation:": escape(); return true
        case "insertNewline:": if !tileViews.isEmpty { activate(tileViews[max(0,selection)].tile) }; return true
        case "moveDown:": select(selection < 0 ? 0 : selection+columns); return true
        case "moveUp:": select(selection-columns); return true
        case "moveLeft:": if textView.string.isEmpty { navigate(-1); return true }; return false
        case "moveRight:": if textView.string.isEmpty { navigate(1); return true }; return false
        default: return false
        }
    }
    func select(_ index: Int) {
        guard !tileViews.isEmpty else { return }
        selection = max(0,min(tileViews.count-1,index))
        for (i, tile) in tileViews.enumerated() { tile.selected = i == selection }
    }
    func navigate(_ delta: Int) { guard !pageTransition else { return }; let next = max(0,min(pageCount-1,page+delta)); if next != page { page = next; reload() } }
    @objc func goPage(_ sender: NSButton) { page = sender.tag; reload() }
    override func scrollWheel(with event: NSEvent) {
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        if Date().timeIntervalSince(lastScrollInput) > 0.3 { scrollSum = 0 }
        lastScrollInput = Date()
        scrollSum += delta
        if abs(scrollSum) > (event.hasPreciseScrollingDeltas ? 45 : 8), Date().timeIntervalSince(lastScroll) > 0.45 {
            navigate(scrollSum < 0 ? 1 : -1); scrollSum = 0; lastScroll = Date()
        }
    }
    // A background press becomes a click only on mouse-up, so dragging can navigate.
    override func mouseDown(with event: NSEvent) {
        guard !pageTransition else { return }
        suppressBackgroundClick = renamingFolderID != nil
        if suppressBackgroundClick { endFolderRename(commit: true) }
        backgroundStart = convert(event.locationInWindow, from: nil)
        backgroundDragging = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = backgroundStart, !pageTransition else { return }
        let point = convert(event.locationInWindow, from: nil)
        let dx = point.x - start.x
        if abs(dx) > 6 { backgroundDragging = true; updatePageDrag(dx) }
    }
    override func mouseUp(with event: NSEvent) {
        guard let start = backgroundStart, !pageTransition else { return }
        backgroundStart = nil
        if backgroundDragging {
            let dx = convert(event.locationInWindow, from: nil).x - start.x
            updatePageDrag(dx)
            finishPageDrag()
        } else if !suppressBackgroundClick { escape() }
        suppressBackgroundClick = false; backgroundDragging = false
    }
    func updatePageDrag(_ dx: CGFloat) {
        let direction = dx < 0 ? 1 : -1
        let available = page + direction >= 0 && page + direction < pageCount
        if previewDirection != direction {
            previewTiles.forEach { $0.removeFromSuperview() }; previewTiles = []
            previewDirection = direction
            if available {
                previewTiles = matching.dropFirst((page+direction)*capacity).prefix(capacity).map { TileView(tile: $0, host: self) }
                previewTiles.forEach { addSubview($0) }
            }
        }
        pageDragOffset = available ? dx : dx * 0.18
        arrange()
    }
    func finishPageDrag() {
        let next = page + previewDirection
        let shouldChange = abs(pageDragOffset) >= pageDragThreshold && next >= 0 && next < pageCount
        let finalOffset = shouldChange ? -CGFloat(previewDirection) * bounds.width : 0
        pageTransition = true
        let shift = finalOffset - pageDragOffset
        let generation = gestureGeneration
        let complete = {
            guard generation == self.gestureGeneration else { return }
            if shouldChange { self.page = next }
            self.previewTiles.forEach { $0.removeFromSuperview() }; self.previewTiles = []
            self.previewDirection = 0; self.pageDragOffset = 0; self.pageTransition = false
            self.reload()
        }
        guard animationsEnabled else { complete(); return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = shouldChange ? 0.16 : 0.1
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for tile in tileViews + previewTiles {
                tile.animator().setFrameOrigin(NSPoint(x: tile.frame.minX+shift, y: tile.frame.minY))
            }
        }, completionHandler: complete)
    }
    func redrawIcons() {
        (tileViews + previewTiles).forEach { $0.needsDisplay = true; $0.refreshFolderPreviewImages() }
        activeDraggedTile?.needsDisplay = true
    }
    func cancelDragging() {
        let wasDragging = gestureInProgress || !previewTiles.isEmpty
        gestureGeneration += 1; pageTransition = false
        backgroundStart = nil; backgroundDragging = false
        edgeTimer?.invalidate(); edgeTimer = nil; edgeDirection = 0
        clearFolderHover()
        activeDraggedTile?.removeFromSuperview(); activeDraggedTile = nil
        previewTiles.forEach { $0.removeFromSuperview() }; previewTiles = []
        previewDirection = 0; pageDragOffset = 0
        if wasDragging { reload() }
    }
    func beginIconDrag(_ tile: TileView) {
        endFolderRename(commit: true)
        activeDraggedTile = tile; iconOriginPage = page
        addSubview(tile, positioned: .above, relativeTo: nil)
    }
    func updateIconDrag(at point: NSPoint) {
        updateFolderHover(at: point)
        activeDraggedTile?.alphaValue = folderDropTargetID == nil ? 0.7 : 0.25
        let band = max(CGFloat(70), min(160, bounds.width * 0.08))
        let direction = point.x < band ? -1 : (point.x > bounds.width-band ? 1 : 0)
        guard direction != edgeDirection else { return }
        edgeTimer?.invalidate(); edgeTimer = nil; edgeDirection = direction
        guard direction != 0 else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.advanceIconDragAtEdge() }
        // Drag events use the event-tracking run loop; default-mode timers stall here.
        RunLoop.main.add(timer, forMode: .common)
        edgeTimer = timer
    }
    func advanceIconDragAtEdge() {
        guard activeDraggedTile != nil, edgeDirection != 0 else { return }
        navigate(edgeDirection)
    }
    func folderTarget(at point: NSPoint) -> TileView? {
        guard let dragged = activeDraggedTile, !dragged.tile.folder else { return nil }
        return tileViews.first { target in
            target !== dragged && target.tile.id != dragged.tile.id && target.folderDropRect.offsetBy(dx: target.frame.minX, dy: target.frame.minY).contains(point)
        }
    }
    func updateFolderHover(at point: NSPoint) {
        let target = folderTarget(at: point)
        guard target?.tile.id != folderHoverCandidateID else { return }
        clearFolderHover()
        guard let target = target, let dragged = activeDraggedTile else { return }
        folderHoverCandidateID = target.tile.id
        let timer = Timer(timeInterval: 0.25, repeats: false) { [weak self, weak target, weak dragged] _ in
            guard let self = self, let target = target, let dragged = dragged,
                  self.activeDraggedTile === dragged, self.folderHoverCandidateID == target.tile.id,
                  target.superview === self else { return }
            self.folderDropTargetID = target.tile.id
            target.showFolderPreview(incoming: dragged.tile)
            dragged.alphaValue = 0.25
        }
        folderHoverTimer = timer; RunLoop.main.add(timer, forMode: .common)
    }
    func clearFolderHover() {
        folderHoverTimer?.invalidate(); folderHoverTimer = nil
        folderHoverCandidateID = nil; folderDropTargetID = nil
        tileViews.forEach { $0.hideFolderPreview() }
        activeDraggedTile?.alphaValue = 0.7
    }
    func endIconDrag(at point: NSPoint) {
        edgeTimer?.invalidate(); edgeTimer = nil; edgeDirection = 0
        guard let dragged = activeDraggedTile else { return }
        var createdFolderID: String?
        if let target = tileViews.first(where: { $0 !== dragged && $0.tile.id != dragged.tile.id && $0.frame.contains(point) }) {
            if folderTarget(at: point) === target && folderDropTargetID == target.tile.id {
                library.merge(source: dragged.tile.id, target: target.tile.id)
                createdFolderID = target.tile.id
            } else { library.reorder(source: dragged.tile.id, target: target.tile.id) }
        } else if page != iconOriginPage {
            library.move(dragged.tile.id, toPage: page, capacity: capacity)
        }
        clearFolderHover()
        activeDraggedTile = nil; dragged.removeFromSuperview(); reload()
        if let id = createdFolderID { tileViews.first { $0.tile.id == id }?.animateFolderCreated() }
    }
    func escape() {
        if renamingFolderID != nil { endFolderRename(commit: false); return }
        cancelDragging()
        if !search.stringValue.isEmpty { search.stringValue = ""; page = 0; reload() }
        else if folderID != nil { folderID = nil; page = 0; reload() }
        else { dismiss() }
    }
    func activate(_ tile: Tile) {
        endFolderRename(commit: true)
        if tile.folder { folderID = tile.id; page = 0; reload(); return }
        guard let path = tile.paths.first else { return }
        dismiss()
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error = error { DispatchQueue.main.async { let alert = NSAlert(error: error); alert.runModal() } }
        }
    }
    func rename(_ id: String) { beginFolderRename(id) }
    func beginFolderRename(_ id: String) {
        guard let tile = library.tiles.first(where: { $0.id == id && $0.folder }) else { return }
        if renamingFolderID == id { folderTitle.currentEditor()?.selectAll(nil); return }
        endFolderRename(commit: true)
        folderID = id; page = 0; search.stringValue = ""; reload()
        startingFolderRename = true
        defer { startingFolderRename = false }
        renamingFolderID = id
        folderTitle.stringValue = tile.name; folderTitle.isEditable = true; folderTitle.isSelectable = true
        folderTitle.drawsBackground = true; folderTitle.backgroundColor = NSColor.white.withAlphaComponent(0.12)
        window?.makeFirstResponder(folderTitle); folderTitle.currentEditor()?.selectAll(nil)
    }
    func endFolderRename(commit: Bool, focusSearch: Bool = true) {
        guard !startingFolderRename, !endingFolderRename, let id = renamingFolderID else { return }
        endingFolderRename = true; renamingFolderID = nil
        let value = folderTitle.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = library.tiles.firstIndex(where: { $0.id == id && $0.folder }) {
            if commit && !value.isEmpty && library.tiles[index].name != value {
                library.tiles[index].name = value; library.save()
            }
            folderTitle.stringValue = library.tiles[index].name
        }
        folderTitle.isEditable = false; folderTitle.isSelectable = false; folderTitle.drawsBackground = false
        if focusSearch { window?.makeFirstResponder(search) }
        endingFolderRename = false
        reload()
    }
    func dissolve(_ id: String) {
        guard let i = library.tiles.firstIndex(where: {$0.id == id}) else { return }
        let tiles = library.tiles.remove(at: i).paths.map {Tile(id: UUID().uuidString,name: library.name($0),paths: [$0],folder: false)}
        library.tiles.insert(contentsOf: tiles,at: i); library.save(); folderID = nil; page = 0; reload()
    }
    func extract(_ path: String) {
        guard let id = folderID, let i = library.tiles.firstIndex(where: {$0.id == id}) else { return }
        library.tiles[i].paths.removeAll {$0 == path}
        library.tiles.append(Tile(id: UUID().uuidString,name: library.name(path),paths: [path],folder: false))
        if library.tiles[i].paths.isEmpty { library.tiles.remove(at: i); folderID = nil }
        library.save(); reload()
    }

}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let library = Library(stateURL: CommandLine.arguments.contains("--ui-test") ? FileManager.default.temporaryDirectory.appendingPathComponent("launchpad-ui-\(UUID().uuidString)/layout.json") : nil)
    var window: LauncherWindow!
    var launcher: LauncherView!
    var statusItem: NSStatusItem!
    var hotKey: EventHotKeyRef?
    var keyMonitor: Any?
    var resignObserver: NSObjectProtocol?
    var alertActive = false
    var container: NSView!
    var backdrop: NSImageView!
    var backgroundKey = ""
    let backgroundQueue = DispatchQueue(label: "local.launchpad.wallpaper", qos: .utility)
    let discoveryQueue = DispatchQueue(label: "local.launchpad.discovery", qos: .userInitiated)
    var refreshInProgress = false
    var presentationTimes: [Double] = []
    var backgroundBuildCount = 0
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let menu = NSMenu(); let root = NSMenuItem(); let appMenu = NSMenu()
        appMenu.addItem(withTitle:"Como usar…",action:#selector(help),keyEquivalent:",").target = self
        appMenu.addItem(withTitle:"Atualizar aplicativos",action:#selector(refresh),keyEquivalent:"r").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"Encerrar Launchpad Clássico",action:#selector(quit),keyEquivalent:"q").target = self
        root.submenu = appMenu; menu.addItem(root); NSApp.mainMenu = menu
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName:"square.grid.3x3.fill",accessibilityDescription:"Launchpad Clássico")
        let statusMenu = NSMenu()
        statusMenu.addItem(withTitle:"Abrir Launchpad       ⌃⌥L",action:#selector(show),keyEquivalent:"").target = self
        statusMenu.addItem(withTitle:"Atualizar aplicativos",action:#selector(refresh),keyEquivalent:"").target = self
        statusMenu.addItem(withTitle:"Como usar…",action:#selector(help),keyEquivalent:"").target = self
        statusMenu.addItem(.separator()); statusMenu.addItem(withTitle:"Encerrar",action:#selector(quit),keyEquivalent:"").target = self
        statusItem.menu = statusMenu
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _,_,_ in
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.toggle() }; return noErr
        }, 1, &eventType, nil, nil)
        let keyStatus = RegisterEventHotKey(UInt32(kVK_ANSI_L),UInt32(controlKey | optionKey),EventHotKeyID(signature:0x4C50434C,id:1),GetApplicationEventTarget(),0,&hotKey)
        if keyStatus != noErr { NSLog("Atalho indisponível: %d",keyStatus) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self = self, self.window?.isVisible == true else { return event }
            if self.alertActive || NSApp.modalWindow != nil { return event }
            if event.keyCode == 53 { self.launcher.escape(); return nil }
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "r" { self.refresh(); return nil }
            return event
        }
        show()
        refresh()

    }
    func verifyAnimatedFolderPreview(completion: @escaping () -> Void) {
        let saved = library.tiles
        launcher.folderID = nil; launcher.page = 0; launcher.search.stringValue = ""; launcher.reload()
        launcher.animationsEnabled = true
        let source = launcher.tileViews.first { !$0.tile.folder }!
        let target = launcher.tileViews.first { !$0.tile.folder && $0 !== source }!
        func mouse(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: launcher.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func center(_ tile: TileView) -> NSPoint { tile.convert(NSPoint(x: tile.iconRect.midX, y: tile.iconRect.midY), to: launcher) }
        func capture(_ view: NSView, name: String) {
            guard let index = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > index+1 else { return }
            window.displayIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let url = URL(fileURLWithPath: CommandLine.arguments[index+1]).deletingLastPathComponent().appendingPathComponent(name)
            if let data = bitmap.representation(using: .png, properties: [:]) { try? data.write(to: url) }
        }
        source.mouseDown(with: mouse(.leftMouseDown, at: center(source)))
        source.mouseDragged(with: mouse(.leftMouseDragged, at: center(target)))
        DispatchQueue.main.asyncAfter(deadline: .now()+0.6) {
            precondition(self.launcher.folderDropTargetID == target.tile.id, "Animated hover must become ready")
            let preview = target.folderDropPreview!
            precondition(preview.alphaValue == 1 && preview.window != nil)
            let icons = preview.subviews.compactMap { $0 as? NSImageView }
            precondition(icons.count == 2 && icons.allSatisfy { $0.frame.width < preview.bounds.width/2 }, "Animation must shrink both apps into the folder")
            capture(target, name: "folder-preview.png")
            source.mouseUp(with: mouse(.leftMouseUp, at: center(target)))
            self.launcher.beginFolderRename(target.tile.id)
            DispatchQueue.main.asyncAfter(deadline: .now()+0.25) {
                precondition(self.launcher.renamingFolderID == target.tile.id && self.launcher.folderTitle.currentEditor() != nil, "Inline title must have a live text editor")
                capture(self.launcher, name: "folder-name-editing.png")
                self.launcher.endFolderRename(commit: false); self.launcher.cancelDragging()
                self.library.tiles = saved; self.library.save()
                self.launcher.folderID = nil; self.launcher.page = 0; self.launcher.reload(); self.launcher.animationsEnabled = false
                print("PASS live animation: folder preview appears in the window, both icons shrink into miniatures, and clicking its title gives keyboard focus to the editor")
                completion()
            }
        }
    }

    func verifyFolderInteractions() {
        let original = library.tiles
        let originalDismiss = launcher.dismiss
        var dismissed = false
        launcher.dismiss = { dismissed = true }
        defer {
            launcher.endFolderRename(commit: false)
            launcher.cancelDragging()
            library.tiles = original; library.save()
            launcher.search.stringValue = ""; launcher.folderID = nil; launcher.page = 0; launcher.reload()
            launcher.dismiss = originalDismiss
        }
        func reset() {
            launcher.endFolderRename(commit: false); launcher.cancelDragging()
            library.tiles = original; library.save()
            launcher.search.stringValue = ""; launcher.folderID = nil; launcher.page = 0; launcher.reload()
        }
        func mouse(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: launcher.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func point(_ view: TileView, label: Bool = false) -> NSPoint {
            let rect = label ? view.labelRect : view.iconRect
            return view.convert(NSPoint(x: rect.midX, y: rect.midY), to: launcher)
        }
        func click(_ view: TileView, label: Bool = false) {
            let at = point(view, label: label)
            view.mouseDown(with: mouse(.leftMouseDown, at)); view.mouseUp(with: mouse(.leftMouseUp, at))
        }
        func hold(_ seconds: TimeInterval) {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline { _ = RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.015)) }
        }
        func begin(_ source: TileView, over target: TileView) {
            source.mouseDown(with: mouse(.leftMouseDown, point(source)))
            source.mouseDragged(with: mouse(.leftMouseDragged, point(target)))
        }
        let a = original[0].id, b = original[1].id
        library.merge(source: a, target: b); launcher.reload()
        let folder = launcher.tileViews.first { $0.tile.id == b }!
        click(folder, label: true)
        precondition(launcher.renamingFolderID == b && launcher.folderTitle.isEditable && !dismissed, "Clicking a folder name must start inline editing")
        launcher.folderTitle.stringValue = "  Produtividade  "
        launcher.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: launcher.folderTitle))
        let editor = (launcher.folderTitle.currentEditor() as? NSTextView) ?? NSTextView()
        _ = launcher.control(launcher.folderTitle, textView: editor, doCommandBy: NSSelectorFromString("insertNewline:"))
        precondition(library.tiles.first { $0.id == b }!.name == "Produtividade" && launcher.renamingFolderID == nil)
        precondition(Library(stateURL: library.stateURL).tiles.first { $0.id == b }!.name == "Produtividade", "Inline rename must persist")
        launcher.folderTitle.mouseDown(with: mouse(.leftMouseDown, NSPoint(x: launcher.folderTitle.frame.midX, y: launcher.folderTitle.frame.midY)))
        precondition(launcher.renamingFolderID == b, "The open folder title must also be clickable")
        launcher.folderTitle.stringValue = "Cancelar alteração"; launcher.escape()
        precondition(library.tiles.first { $0.id == b }!.name == "Produtividade" && launcher.folderID == b && !dismissed, "Escape must cancel editing without closing the folder")
        launcher.beginFolderRename(b); launcher.folderTitle.stringValue = " \n "
        launcher.endFolderRename(commit: true)
        precondition(library.tiles.first { $0.id == b }!.name == "Produtividade", "Empty names must preserve the old name")
        launcher.beginFolderRename(b); launcher.folderTitle.stringValue = "Trabalho"
        launcher.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: launcher.folderTitle))
        precondition(library.tiles.first { $0.id == b }!.name == "Trabalho", "Focus loss must save a valid name")
        launcher.beginFolderRename(b); launcher.folderTitle.stringValue = "Projetos"
        let emptyPoint = NSPoint(x: launcher.bounds.width-20, y: 100)
        launcher.mouseDown(with: mouse(.leftMouseDown, emptyPoint)); launcher.mouseUp(with: mouse(.leftMouseUp, emptyPoint))
        precondition(launcher.folderID == b && launcher.renamingFolderID == nil && !dismissed, "An outside click must finish editing and keep the folder open")
        launcher.folderID = nil; launcher.reload()
        click(launcher.tileViews.first { $0.tile.id == b }!)
        precondition(launcher.folderID == b && launcher.renamingFolderID == nil, "Clicking the folder icon must simply open it")
        print("PASS rename: name clicks in grid and folder, Enter saves, Escape cancels, empty names rejected, focus loss and outside click save, persistence, folder icon still opens")
        reset()
        var source = launcher.tileViews[0], target = launcher.tileViews[1]
        let sourceID = source.tile.id, targetID = target.tile.id
        begin(source, over: target); hold(0.08)
        precondition(launcher.folderDropTargetID == nil, "A brief crossing must not create a folder")
        hold(0.32)
        precondition(launcher.folderDropTargetID == targetID && target.folderDropPreview != nil, "Holding an app must reveal the animated folder preview")
        precondition(library.tiles.count == original.count, "Preview must not change the layout before dropping")
        source.mouseUp(with: mouse(.leftMouseUp, point(target)))
        precondition(library.tiles.count == original.count-1 && !library.tiles.contains { $0.id == sourceID })
        precondition(library.tiles.first { $0.id == targetID }!.paths.count == 2, "Dropping on the armed preview must create a folder")
        reset()
        source = launcher.tileViews[0]; target = launcher.tileViews[1]
        begin(source, over: target); hold(0.32)
        let away = NSPoint(x: launcher.bounds.midX, y: launcher.bounds.height-85)
        source.mouseDragged(with: mouse(.leftMouseDragged, away))
        precondition(launcher.folderDropTargetID == nil && target.folderDropPreview == nil, "Leaving the target must remove its preview")
        source.mouseUp(with: mouse(.leftMouseUp, away))
        precondition(library.tiles == original, "Cancelled hover must preserve the original layout")
        reset()
        source = launcher.tileViews[0]; target = launcher.tileViews[1]
        let nextTarget = launcher.tileViews[2]
        begin(source, over: target)
        source.mouseDragged(with: mouse(.leftMouseDragged, point(nextTarget))); hold(0.32)
        precondition(launcher.folderDropTargetID == nextTarget.tile.id && target.folderDropPreview == nil && nextTarget.folderDropPreview != nil, "Only the current hover target may animate")
        launcher.cancelDragging(); hold(0.3)
        precondition(launcher.folderDropTargetID == nil && library.tiles == original, "Cancel must invalidate pending hover timers")
        reset()
        source = launcher.tileViews[0]; target = launcher.tileViews[1]
        begin(source, over: target); source.mouseUp(with: mouse(.leftMouseUp, point(target)))
        precondition(library.tiles.count == original.count && !library.tiles.contains { $0.folder }, "Dropping before the preview must reorder rather than accidentally group")
        reset()
        library.merge(source: a, target: b); launcher.reload()
        source = launcher.tileViews.first { !$0.tile.folder }!
        target = launcher.tileViews.first { $0.tile.id == b }!
        begin(source, over: target); hold(0.32)
        precondition(target.folderDropPreview != nil)
        source.mouseUp(with: mouse(.leftMouseUp, point(target)))
        precondition(library.tiles.first { $0.id == b }!.paths.count == 3, "Preview also accepts apps into existing folders")
        launcher.reload()
        source = launcher.tileViews.first { $0.tile.id == b }!
        target = launcher.tileViews.first { !$0.tile.folder }!
        begin(source, over: target); hold(0.32)
        precondition(launcher.folderDropTargetID == nil && target.folderDropPreview == nil, "Folders must not offer unsupported nested-folder creation")
        launcher.cancelDragging()
        print("PASS folder preview: dwell in event-tracking mode, two-app creation, cancel on leave, retargeting, cancelled timer, quick-drop reorder, add to existing folder, nested-folder protection")
    }

    func runUITest() {
        precondition(!library.tiles.isEmpty, "Application discovery failed")
        precondition(!launcher.tileViews.isEmpty, "Grid is empty")
        let count = library.tiles.count
        let savedSize = launcher.frame.size
        let savedWide = launcher.usesWideGrid
        for (size, wide, columns, rows) in [
            (NSSize(width: 5120, height: 1440), true, 16, 5),
            (NSSize(width: 1440, height: 900), false, 7, 5),
            (NSSize(width: 1920, height: 1080), false, 7, 5),
            (NSSize(width: 900, height: 650), false, 6, 4)
        ] {
            launcher.setFrameSize(size); launcher.usesWideGrid = wide; launcher.page = 0; launcher.reload()
            precondition(launcher.columns == columns && launcher.rows == rows)
            precondition(launcher.tileViews.count == min(count, columns*rows))
            let firstRow = Array(launcher.tileViews.prefix(columns))
            precondition(firstRow.allSatisfy { launcher.bounds.contains($0.frame) }, "Icons must stay inside the display")
            for i in 1..<firstRow.count { precondition(firstRow[i-1].frame.maxX <= firstRow[i].frame.minX+0.01, "Icons must not overlap") }
            if wide {
                precondition(firstRow.last!.frame.maxX-firstRow.first!.frame.minX >= size.width*0.9, "Wide grid must use the screen width")
                launcher.navigate(1)
                precondition(launcher.tileViews.first?.tile.id == library.tiles[columns*rows].id, "Page boundary must use wide-grid capacity")
            }
        }
        launcher.setFrameSize(savedSize); launcher.usesWideGrid = savedWide; launcher.page = 0; launcher.reload()
        print("PASS layouts: 49-inch 5120×1440 = 16×5, >90% width; standard 1440×900 and 1920×1080 = 7×5; compact = 6×4; pagination adapts without changing app order")
        if launcher.pageCount > 1 {
            launcher.navigate(1)
            precondition(launcher.page == 1)
            launcher.navigate(-1)
            precondition(launcher.page == 0)
        }
        launcher.search.stringValue = "Safari"
        launcher.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: launcher.search))
        precondition(!launcher.matching.isEmpty && launcher.matching.allSatisfy { $0.name.localizedStandardContains("Safari") })
        launcher.search.stringValue = "__nenhum_app_9381__"
        launcher.reload()
        precondition(launcher.tileViews.isEmpty)
        launcher.escape()
        precondition(launcher.search.stringValue.isEmpty && !launcher.tileViews.isEmpty)
        if library.tiles.count >= 2 {
            let source = library.tiles[0].id, target = library.tiles[1].id
            library.merge(source: source, target: target)
            launcher.reload()
            let folder = library.tiles.first { $0.id == target }!
            launcher.activate(folder)
            precondition(launcher.folderID == target && launcher.matching.count == 2)
            launcher.extract(folder.paths.last!)
            precondition(launcher.matching.count == 1)
            launcher.dissolve(target)
            precondition(library.tiles.count == count)
        }
        verifyFolderInteractions()
        launcher.page = 0; launcher.reload()
        var dismissed = false
        let originalDismiss = launcher.dismiss
        launcher.dismiss = { dismissed = true }
        func mouse(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: launcher.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let start = NSPoint(x: launcher.bounds.width-12, y: launcher.bounds.midY)
        let end = NSPoint(x: start.x-launcher.pageDragThreshold-40, y: start.y)
        launcher.mouseDown(with: mouse(.leftMouseDown, start))
        precondition(!dismissed, "Background mouse-down must not dismiss the launcher")
        launcher.mouseDragged(with: mouse(.leftMouseDragged, end))
        launcher.mouseUp(with: mouse(.leftMouseUp, end))
        precondition(launcher.page == 1 && !dismissed, "Background drag must advance a page")
        let leftStart = NSPoint(x: 12, y: launcher.bounds.midY)
        let rightEnd = NSPoint(x: leftStart.x+launcher.pageDragThreshold+40, y: leftStart.y)
        launcher.mouseDown(with: mouse(.leftMouseDown, leftStart))
        launcher.mouseDragged(with: mouse(.leftMouseDragged, rightEnd))
        launcher.mouseUp(with: mouse(.leftMouseUp, rightEnd))
        precondition(launcher.page == 0, "Background drag must go back a page")
        launcher.mouseDown(with: mouse(.leftMouseDown, leftStart))
        launcher.mouseDragged(with: mouse(.leftMouseDragged, rightEnd))
        launcher.mouseUp(with: mouse(.leftMouseUp, rightEnd))
        precondition(launcher.page == 0, "Dragging beyond the first page must stay on it")
        let shortEnd = NSPoint(x: start.x-20, y: start.y)
        launcher.mouseDown(with: mouse(.leftMouseDown, start))
        launcher.mouseDragged(with: mouse(.leftMouseDragged, shortEnd))
        launcher.mouseUp(with: mouse(.leftMouseUp, shortEnd))
        precondition(launcher.page == 0 && !dismissed, "Short drags must snap back")
        for direction in [1, -1] {
            let dragged = launcher.tileViews[0]
            let id = dragged.tile.id
            let origin = NSPoint(x: dragged.frame.midX, y: dragged.frame.midY)
            let edge = NSPoint(x: direction > 0 ? launcher.bounds.width-8 : 8, y: origin.y)
            dragged.mouseDown(with: mouse(.leftMouseDown, origin))
            dragged.mouseDragged(with: mouse(.leftMouseDragged, edge))
            let targetPage = launcher.page + direction
            let deadline = Date().addingTimeInterval(1.2)
            while launcher.page != targetPage && Date() < deadline {
                RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.05))
            }
            precondition(launcher.page == targetPage, "Edge timer must turn pages while mouse is held in tracking mode")
            precondition(launcher.activeDraggedTile === dragged && dragged.superview === launcher, "Dragged icon must survive page replacement")
            dragged.mouseUp(with: mouse(.leftMouseUp, edge))
            let index = library.tiles.firstIndex { $0.id == id }!
            precondition(index / launcher.capacity == targetPage, "Icon must land on the destination page")
            precondition(library.tiles.count == count && Set(library.tiles.map(\.id)).count == count, "Drag must preserve every app exactly once")
        }
        func finishChecks() {
        launcher.animationsEnabled = false
        launcher.mouseDown(with: mouse(.leftMouseDown, start))
        launcher.mouseUp(with: mouse(.leftMouseUp, start))
        precondition(dismissed, "A background click must still dismiss")
        launcher.dismiss = originalDismiss
        launcher.page = 0; launcher.reload()
        let hierarchy = window.contentView!
        let backdropCount = backgroundBuildCount
        let tileIdentities = launcher.tileViews.map(ObjectIdentifier.init)
        var timings: [Double] = []
        for _ in 0..<12 {
            window.orderOut(nil)
            let began = CACurrentMediaTime()
            show(); window.displayIfNeeded()
            timings.append((CACurrentMediaTime()-began)*1000)
        }
        precondition(window.contentView === hierarchy, "Reopen must reuse the view hierarchy")
        precondition(launcher.tileViews.map(ObjectIdentifier.init) == tileIdentities, "Reopen must reuse icon views")
        precondition(backgroundBuildCount == backdropCount, "Reopen must not regenerate wallpaper")
        let ordered = timings.sorted()
        print(String(format: "PERF: reopen including display median %.1f ms, max %.1f ms (12 runs)", ordered[ordered.count/2], ordered.last!))
        print("PASS gestures: mouse-driven page drag both directions, first-page boundary, short-drag snapback, click dismissal, icon edge timer in event-tracking mode both directions, cross-page drop without lost or duplicated apps, animation completion and cancellation")
        launcher.page = 0; launcher.reload()
        window.contentView?.layoutSubtreeIfNeeded()
        if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]), let index = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > index+1 {
                try? data.write(to: URL(fileURLWithPath: CommandLine.arguments[index+1]))
            }
        }
        print("PASS UI: \(count) apps discovered; grid, pagination, search, empty results, escape, folder navigation, extraction and dissolution")
        try? FileManager.default.removeItem(at: library.stateURL.deletingLastPathComponent())
        NSApp.terminate(nil)
        }
        launcher.animationsEnabled = true
        launcher.mouseDown(with: mouse(.leftMouseDown, start))
        launcher.mouseDragged(with: mouse(.leftMouseDragged, end))
        launcher.mouseUp(with: mouse(.leftMouseUp, end))
        // Animation completions run on the main queue; yield instead of polling it.
        DispatchQueue.main.asyncAfter(deadline: .now()+0.4) {
            precondition(self.launcher.page == 1 && !self.launcher.gestureInProgress, "Animated page transition must complete")
            self.launcher.page = 0; self.launcher.reload()
            self.launcher.mouseDown(with: mouse(.leftMouseDown, start))
            self.launcher.mouseDragged(with: mouse(.leftMouseDragged, end))
            self.launcher.mouseUp(with: mouse(.leftMouseUp, end))
            self.launcher.cancelDragging()
            DispatchQueue.main.asyncAfter(deadline: .now()+0.3) {
                precondition(self.launcher.page == 0 && !self.launcher.gestureInProgress, "Cancelled animation must not change pages later")
                self.verifyAnimatedFolderPreview(completion: finishChecks)
            }
        }
    }
    func applicationDidResignActive(_ notification: Notification) {
        if !alertActive && NSApp.modalWindow == nil { launcher?.endFolderRename(commit: true, focusSearch: false); launcher?.cancelDragging(); window?.orderOut(nil) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication,hasVisibleWindows flag: Bool) -> Bool { show(); return true }
    func toggle() { if window?.isVisible == true { hide() } else { show() } }
    @objc func show() {
        let began = CACurrentMediaTime()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: {$0.frame.contains(mouse)}) ?? NSScreen.main ?? NSScreen.screens[0]
        let isNew = window == nil
        if isNew {
            window = LauncherWindow(contentRect:screen.frame,styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false; window.level = .statusBar
            window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false
            container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size)); container.wantsLayer = true
            container.layer?.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 1).cgColor
            let effect = NSVisualEffectView(frame: container.bounds)
            effect.material = .fullScreenUI; effect.blendingMode = .behindWindow; effect.state = .active
            effect.autoresizingMask = [.width, .height]; container.addSubview(effect)
            backdrop = NSImageView(frame: container.bounds); backdrop.imageScaling = .scaleAxesIndependently
            backdrop.autoresizingMask = [.width, .height]; container.addSubview(backdrop)
            let tint = NSView(frame: container.bounds); tint.wantsLayer = true
            tint.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.28).cgColor
            tint.autoresizingMask = [.width, .height]; container.addSubview(tint)
            launcher = LauncherView(library: library); launcher.dismiss = { [weak self] in self?.hide() }
            launcher.frame = container.bounds; launcher.autoresizingMask = [.width, .height]
            launcher.animationsEnabled = !CommandLine.arguments.contains("--ui-test")
            container.addSubview(launcher); window.contentView = container
            library.onIconReady = { [weak self] in
                self?.launcher.redrawIcons()
            }
        }
        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        let usesWideGrid = GridLayout.isWideDisplay(points: screen.frame.size, millimeters: CGDisplayScreenSize(displayID))
        let gridChanged = launcher.usesWideGrid != usesWideGrid
        launcher.usesWideGrid = usesWideGrid
        let resized = window.frame != screen.frame
        if resized { window.setFrame(screen.frame, display: false) }
        let needsReset = !launcher.search.stringValue.isEmpty || launcher.folderID != nil || launcher.page != 0
        if needsReset {
            launcher.search.stringValue = ""; launcher.folderID = nil; launcher.page = 0
        }
        if isNew || resized || needsReset || gridChanged { launcher.reload() }
        NSApp.activate(ignoringOtherApps: true)
        window.alphaValue = 1
        window.makeKeyAndOrderFront(nil); window.makeFirstResponder(launcher.search)
        updateBackground(for: screen)
        presentationTimes.append((CACurrentMediaTime()-began)*1000)
    }
    func updateBackground(for screen: NSScreen) {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return }
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let key = "\(screen.frame)-\(url.path)-\(modified)"
        guard key != backgroundKey else { return }
        backgroundKey = key; backgroundBuildCount += 1
        // Decode a thumbnail first; never materialize a full-resolution TIFF on the UI thread.
        backgroundQueue.async {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1200,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { return }
            let ci = CIImage(cgImage: cg)
            let filtered = ci.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 20]).cropped(to: ci.extent)
            guard let rendered = CIContext().createCGImage(filtered, from: filtered.extent) else { return }
            DispatchQueue.main.async {
                guard self.backgroundKey == key else { return }
                self.backdrop.image = NSImage(cgImage: rendered, size: NSSize(width: rendered.width, height: rendered.height))
            }
        }
    }
    func hide() { launcher?.endFolderRename(commit: true, focusSearch: false); launcher?.cancelDragging(); window?.orderOut(nil); NSApp.hide(nil) }
    @objc func refresh() {
        guard !refreshInProgress else { return }
        refreshInProgress = true
        discoveryQueue.async {
            let applications = Library.discover()
            DispatchQueue.main.async {
                self.finishRefresh(applications)
            }
        }
    }
    func finishRefresh(_ applications: [(String, String)]) {
        if launcher.gestureInProgress {
            DispatchQueue.main.asyncAfter(deadline: .now()+0.25) { self.finishRefresh(applications) }
            return
        }
        library.applyDiscovered(applications)
        refreshInProgress = false; launcher.reload()
        if CommandLine.arguments.contains("--ui-test") {
            DispatchQueue.main.asyncAfter(deadline: .now()+0.8) { self.runUITest() }
        }
    }
    @objc func help() {
        alertActive = true
        let alert = NSAlert(); alert.messageText = "Launchpad Clássico"
        alert.informativeText = "Clique em um app para abrir. Digite para buscar e pressione Enter para abrir o resultado.\n\nArraste uma área vazia da tela para os lados para mudar de página. Também é possível usar dois dedos ou clicar nos pontos. Arraste um app para o centro de outro e aguarde a prévia animada da pasta antes de soltar; solte perto da borda de outro ícone para reordenar. Mantenha um ícone junto à borda direita ou esquerda: a página vira sem soltar o mouse. Depois solte onde deseja colocá-lo.\n\nClique no nome da pasta, na grade ou dentro dela, para editar. Enter salva; Esc cancela. O botão direito continua permitindo renomear ou desfazer. Dentro dela, o botão direito permite retirar um app.\n\n⌃⌥L abre e fecha o Launchpad. Esc volta ou fecha. ⌘R atualiza os apps.\n\nPara manter no Dock: botão direito no ícone → Opções → Manter no Dock. O gesto original de pinça do macOS não é configurado por este app."
        alert.addButton(withTitle:"Entendi"); alert.runModal(); alertActive = false
    }
    @objc func quit() { NSApp.terminate(nil) }
}

func selfTest() {
    let ultra = NSSize(width: 5120, height: 1440)
    let physical = NSSize(width: 1204, height: 339)
    precondition(GridLayout.isWideDisplay(points: ultra, millimeters: physical))
    precondition(GridLayout.isWideDisplay(points: NSSize(width: 2560, height: 720), millimeters: physical))
    precondition(!GridLayout.isWideDisplay(points: NSSize(width: 2560, height: 1440), millimeters: NSSize(width: 597, height: 336)))
    precondition(!GridLayout.isWideDisplay(points: NSSize(width: 3440, height: 1440), millimeters: NSSize(width: 797, height: 334)))
    precondition(GridLayout.make(size: ultra, wide: true).capacity == 80)
    for size in [NSSize(width: 1440, height: 900), NSSize(width: 1920, height: 1080), NSSize(width: 900, height: 650)] {
        let layout = GridLayout.make(size: size, wide: false)
        let columns = size.width < 1000 ? 6 : 7
        precondition(layout.columns == columns && layout.rows == (size.height < 700 ? 4 : 5))
        precondition(layout.width == min(size.width-120, max(CGFloat(columns)*155, size.height*1.45)))
    }
    print("PASS display detection and unchanged standard layouts")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("launchpad-test-\(UUID().uuidString)/layout.json")
    let library = Library(stateURL:url)
    library.tiles = [Tile(id:"a",name:"A",paths:["/A.app"],folder:false),Tile(id:"b",name:"B",paths:["/B.app"],folder:false),Tile(id:"c",name:"C",paths:["/C.app"],folder:false)]
    library.merge(source:"a",target:"b")
    precondition(library.tiles.count == 2 && library.tiles[0].folder && library.tiles[0].paths == ["/B.app","/A.app"])
    library.reorder(source:"c",target:"b")
    precondition(library.tiles[0].id == "c")
    library.save()
    let restored = Library(stateURL:url)
    precondition(restored.tiles == library.tiles)
    library.merge(source:"b",target:"c")
    precondition(library.tiles.count == 2,"Folders cannot be nested")
    try? FileManager.default.removeItem(at:url.deletingLastPathComponent())
    print("PASS: folder creation, ordering, persistence, nested-folder protection")
}
if CommandLine.arguments.contains("--self-test") { selfTest() }
else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}

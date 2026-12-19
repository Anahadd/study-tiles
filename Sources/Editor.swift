import Cocoa
import SwiftUI

enum Start {
    case new, capture
    case existing(UUID)
    case manage
}
final class Studio: ObservableObject {
    @Published var layouts: [Layout]
    @Published var draft: Layout
    @Published var displays: [Display]
    @Published var choices: [Candidate]
    @Published var pageIndex = 0
    @Published var selected = 0
    @Published var checked = Set<UUID>()
    @Published var capture = false { didSet { checked.removeAll() } }
    @Published var deleting = false
    @Published var error = ""
    @Published var changed = false
    @Published var allDisplays = false
    var targets: [Display] {
        var ds = displays.filter { $0.online }
        for page in draft.pages where !ds.contains(where: { $0.id == page.id }) {
            ds.append(
                displays.first { $0.id == page.id }
                    ?? Display(id: page.id, frame: CGRect(x: 0, y: 0, width: 16, height: 9), online: false))
        }
        return ds
    }
    var localChoices: [Candidate] { choices.filter { owner($0.frame, displays) == current.id } }
    var multi: Bool { draft.scoped().pages.count > 1 }
    var applyAll: Bool { multi && allDisplays }
    func pick(_ d: Display) {
        if d.id == current.id { return }
        if let i = draft.pages.firstIndex(where: { $0.id == d.id }) {
            selectPage(i)
            return
        }
        draft.pages.append(Self.blank(d).pages[0])
        selectPage(draft.pages.count - 1)
    }
    @Published var trusted: Bool
    var current: Page { draft.pages[pageIndex] }
    var applyTarget: Layout { draft.scoped(to: applyAll ? nil : current.id) }
    var display: Display {
        displays.first { $0.id == current.id }
            ?? Display(id: current.id, frame: CGRect(x: 0, y: 0, width: 16, height: 9), online: false)
    }
    var existing: Bool { layouts.contains { $0.id == draft.id } }
    var validation: String {
        if draft.cleanName.isEmpty { return "Give this layout a name." }
        if layouts.contains(where: {
            $0.id != draft.id && $0.name.localizedCaseInsensitiveCompare(draft.cleanName) == .orderedSame
        }) {
            return "That name is in use."
        }
        if draft.count == 0 { return "Choose at least one window." }
        return ""
    }
    static func blank(_ d: Display) -> Layout {
        Layout(
            name: Layout.nextName(library),
            pages: [Page(id: d.id, tiles: (d.portrait ? Pattern.twoRows : Pattern.study).tiles())])
    }
    init(_ initial: Start) {
        let ds = Display.available()
        displays = ds
        draft = Self.blank(ds[0])
        layouts = library
        choices = enumerateWindows()
        trusted = testing || AXIsProcessTrusted()
        switch initial {
        case .existing(let id): if let l = library.first(where: { $0.id == id }) { draft = l.connected(ds) }
        case .manage: if let l = library.first { draft = l.connected(ds) }
        case .capture: capture = trusted
        default: break
        }
    }
    func refresh() {
        trusted = testing || AXIsProcessTrusted()
        displays = Display.available()
        choices = enumerateWindows()
    }
    func canLeave() -> Bool {
        if !changed { return true }
        let a = NSAlert()
        a.messageText = "Discard unsaved changes?"
        a.addButton(withTitle: "Keep Editing")
        a.addButton(withTitle: "Discard")
        return a.runModal() == .alertSecondButtonReturn
    }
    func load(_ l: Layout, copy: Bool = false) {
        guard canLeave() else { return }
        pageIndex = 0
        selected = 0
        error = ""
        allDisplays = false
        draft = l.connected(displays)
        if copy {
            draft.id = UUID()
            var name = l.name + " copy"
            var index = 2
            while layouts.contains(where: { $0.name == name }) {
                name = l.name + " copy " + String(index)
                index += 1
            }
            draft.name = name
            draft.shortcut = ""
        }
        changed = copy
    }
    func selectPage(_ i: Int) {
        selected = 0
        pageIndex = i
        allDisplays = false
        error = ""
    }
    func removeDisplay() {
        let i = pageIndex
        selectPage(0)
        draft.pages.remove(at: i)
        changed = true
    }
    func setTiles(_ tiles: [Tile]) {
        selected = 0
        draft.pages[pageIndex].tiles = tiles
        changed = true
    }
    func switchPattern(_ p: Pattern) {
        if current.tiles.dropFirst(p.boxes.count).contains(where: { $0.window != nil }) {
            let a = NSAlert()
            a.messageText = "Use fewer tiles?"
            a.informativeText =
                "Extra assignments will be removed from this draft. Your windows will stay open."
            a.addButton(withTitle: "Cancel")
            a.addButton(withTitle: "Use Template")
            if a.runModal() != .alertSecondButtonReturn { return }
        }
        setTiles(p.tiles(current.tiles))
    }
    func assign(_ window: WindowRef?, _ i: Int) {
        let old = current.tiles[i].window
        var pages = draft.pages
        if let w = window {
            for pi in pages.indices {
                for ti in pages[pi].tiles.indices {
                    guard let other = pages[pi].tiles[ti].window else { continue }
                    if same(other, w) || (resolve(other, in: choices).map { same($0.ref, w) } ?? false) {
                        pages[pi].tiles[ti].window = old
                    }
                }
            }
        }
        pages[pageIndex].tiles[i].window = window
        draft.pages = pages
        selected = i
        changed = true
    }
    func captureWindows(_ items: [Candidate]) {
        let selectedItems = items.sorted { a, b in
            if a.frame.minY.rounded() == b.frame.minY.rounded() { return a.frame.minX < b.frame.minX }
            return a.frame.minY < b.frame.minY
        }
        let tiles = selectedItems.compactMap { Tile.capture($0.frame, in: display.frame, window: $0.ref) }
        if tiles.isEmpty { return }
        setTiles(tiles.map { Tile(box: $0.box) })
        for (i, t) in tiles.enumerated() { assign(t.window, i) }
        selected = 0
        capture = false
    }
    func save(apply: Bool) {
        guard validation.isEmpty else { return }
        var l = draft.scoped()
        l.name = l.cleanName
        var target = applyTarget
        target.name = l.name
        guard !apply || !target.pages.isEmpty else { return }
        var next = layouts
        if let i = next.firstIndex(where: { $0.id == l.id }) { next[i] = l } else { next.append(l) }
        do {
            try updateLibrary(next)
            layouts = next
            changed = false
            error = ""
            if apply {
                editorWindow?.close()
                DispatchQueue.main.async { applyLayout(target) }
            } else {
                editorWindow?.close()
            }
        } catch { self.error = error.localizedDescription }
    }
    func remove() {
        let next = layouts.filter { $0.id != draft.id }
        do {
            try updateLibrary(next)
            layouts = next
            changed = false
            load(next.first ?? Self.blank(displays[0]))
        } catch { self.error = error.localizedDescription }
    }
    func adjust(_ field: Int, _ percent: Double) {
        guard percent.isFinite else { return }
        var box = current.tiles[selected].box
        let v = percent / 100
        switch field {
        case 0: box.origin.x = min(max(0, v), 1 - box.width)
        case 1: box.origin.y = min(max(0, v), 1 - box.height)
        case 2: box.size.width = min(max(0.05, v), 1 - box.minX)
        default: box.size.height = min(max(0.05, v), 1 - box.minY)
        }
        draft.pages[pageIndex].tiles[selected].box = box
        changed = true
    }
    func split(_ rows: Bool) {
        let old = current.tiles[selected]
        var a = old
        var b = Tile(box: old.box)
        if rows {
            a.box.size.height /= 2
            b.box.size.height /= 2
            b.box.origin.y = a.box.maxY
        } else {
            a.box.size.width /= 2
            b.box.size.width /= 2
            b.box.origin.x = a.box.maxX
        }
        draft.pages[pageIndex].tiles.replaceSubrange(selected...selected, with: [a, b])
        changed = true
    }
}

// MARK: - Look and motion

let editorBackground = NSColor(red: 0.106, green: 0.110, blue: 0.122, alpha: 1)

private typealias LocalState = SwiftUI.State<Bool>
private typealias SlotState = SwiftUI.State<Int?>

private enum Look {
    static let base = Color(nsColor: editorBackground)
    static let well = Color(red: 0.071, green: 0.075, blue: 0.082)
    static let card = Color(red: 0.137, green: 0.141, blue: 0.157)
    static let raised = Color(red: 0.165, green: 0.169, blue: 0.184)
    static let line = Color.white.opacity(0.08)
    static let primary = Color.white.opacity(0.92)
    static let secondary = Color.white.opacity(0.56)
    static let tertiary = Color.white.opacity(0.34)
    static let accent = Color(red: 0.553, green: 0.643, blue: 1)
    static let onAccent = Color(red: 0.063, green: 0.067, blue: 0.086)
}

private struct Motion {
    let reduce: Bool
    var morph: Animation? { reduce ? nil : Animation.spring(response: 0.34, dampingFraction: 0.86) }
    var snap: Animation? { reduce ? nil : Animation.snappy(duration: 0.22) }
    var swap: Animation { reduce ? Animation.easeOut(duration: 0.18) : Animation.snappy(duration: 0.22) }
    var fade: Animation { Animation.easeOut(duration: 0.18) }
    var pop: AnyTransition {
        reduce ? AnyTransition.opacity : AnyTransition.scale(scale: 0.6).combined(with: .opacity)
    }
    var tile: AnyTransition {
        reduce ? AnyTransition.opacity : AnyTransition.scale(scale: 0.94).combined(with: .opacity)
    }
    var tools: AnyTransition {
        reduce
            ? AnyTransition.opacity
            : AnyTransition.scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity)
    }
}

// MARK: - Tile content

private var iconCache = [String: NSImage]()

private func appIcon(_ bundle: String) -> NSImage? {
    if let cached = iconCache[bundle] { return cached }
    guard !bundle.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
        return nil
    }
    let image = NSWorkspace.shared.icon(forFile: url.path)
    iconCache[bundle] = image
    return image
}

private func located(_ ref: WindowRef?, _ s: Studio) -> Candidate? {
    guard let ref, let found = resolve(ref, in: s.choices), owner(found.frame, s.displays) == s.current.id
    else { return nil }
    return found
}

private func parts(_ c: Candidate) -> (name: String, detail: String) {
    let label = String(c.label.prefix(85))
    let name = c.ref.name
    guard !name.isEmpty, label.hasPrefix(name) else { return (label, "") }
    let rest = label.dropFirst(name.count).trimmingCharacters(in: .whitespaces)
    guard rest.hasPrefix("·") else { return (name, rest) }
    return (name, String(rest.dropFirst()).trimmingCharacters(in: .whitespaces))
}

private struct TileInfo {
    enum Kind { case empty, window, blank, missing }
    var kind: Kind
    var bundle = ""
    var name = "Choose window"
    var detail = ""
    var help = "Choose window"
    var iconKey: String { "\(kind)" + bundle }
    var textKey: String { "\(kind)" + name + "\n" + detail }
}

private func describe(_ tile: Tile, _ s: Studio) -> TileInfo {
    guard let ref = tile.window else { return TileInfo(kind: .empty) }
    if ref.isBlankDia {
        return TileInfo(
            kind: .blank, bundle: ref.app, name: "Blank Dia Tab", detail: "New window on apply",
            help: "Blank Dia Tab")
    }
    if let found = located(ref, s) {
        let p = parts(found)
        return TileInfo(kind: .window, bundle: found.ref.app, name: p.name, detail: p.detail, help: found.label)
    }
    return TileInfo(
        kind: .missing, bundle: ref.app, name: ref.name, detail: "Closed or on another display",
        help: "Closed or on another display · " + ref.label)
}

private enum Density {
    case large, medium, narrow, small, tiny
    init(_ size: CGSize) {
        if size.width >= 88 && size.height >= 92 {
            self = .large
        } else if size.width >= 110 && size.height >= 34 {
            self = .medium
        } else if size.width >= 52 && size.height >= 60 {
            self = .narrow
        } else if size.width >= 24 && size.height >= 24 {
            self = .small
        } else {
            self = .tiny
        }
    }
}

// Tile rectangles inside the display: a 4 pt margin and 4 pt gutters, so tile corners stay concentric.
private func place(_ box: CGRect, in size: CGSize) -> CGRect {
    let w = max(0, size.width - 4)
    let h = max(0, size.height - 4)
    return CGRect(
        x: 4 + box.minX * w, y: 4 + box.minY * h,
        width: max(1, box.width * w - 4), height: max(1, box.height * h - 4))
}

// Popovers open over the neighbouring tiles, away from the dock on the display's bottom edge.
private func popoverEdge(_ box: CGRect, portrait: Bool) -> Edge {
    if portrait || box.width < 0.7 { return box.midX < 0.5 ? .trailing : .leading }
    return box.midY > 0.5 ? .top : .bottom
}

private struct AppIcon: View {
    let bundle: String
    let size: CGFloat
    var fallback = "macwindow"

    var body: some View {
        if let image = appIcon(bundle) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay {
                    Image(systemName: fallback)
                        .font(.system(size: size * 0.4, weight: .medium))
                        .foregroundStyle(Look.secondary)
                }
                .frame(width: size * 0.84, height: size * 0.84)
                .frame(width: size, height: size)
        }
    }
}

private struct TileFace: View {
    let info: TileInfo
    let index: Int
    let density: Density
    let numbered: Bool
    let selected: Bool
    let hover: Bool
    let motion: Motion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        ZStack {
            shape.fill(info.kind == .empty ? Color.white.opacity(hover ? 0.04 : 0.02) : Look.card)
            if selected { shape.fill(Look.accent.opacity(0.08)) }
            outline(shape)
            content
        }
        .overlay(alignment: .topLeading) { indexLabel }
        .contentShape(shape)
    }

    @ViewBuilder private func outline(_ shape: RoundedRectangle) -> some View {
        switch info.kind {
        case .empty:
            shape.strokeBorder(
                Color.white.opacity(hover ? 0.3 : 0.16), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        case .missing:
            shape.strokeBorder(Color.orange.opacity(0.4), lineWidth: 1)
        case .window, .blank:
            shape.strokeBorder(Color.white.opacity(hover ? 0.14 : 0.08), lineWidth: 1)
        }
    }

    @ViewBuilder private var content: some View {
        switch density {
        case .large:
            VStack(spacing: 8) {
                glyph(32)
                labels(.center)
            }
            .padding(.horizontal, 10)
        case .medium:
            HStack(spacing: 8) {
                glyph(22)
                labels(.leading)
            }
            .padding(.horizontal, 10)
        case .narrow:
            VStack(spacing: 6) {
                glyph(24)
                if info.kind != .empty {
                    Text(info.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(Look.primary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 6)
        case .small:
            glyph(18)
        case .tiny:
            EmptyView()
        }
    }

    private func labels(_ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(info.name)
                .font(.system(size: 12, weight: info.kind == .empty ? .medium : .semibold))
                .foregroundStyle(info.kind == .empty && !hover ? Look.secondary : Look.primary)
                .lineLimit(1)
            if !info.detail.isEmpty {
                Text(info.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(info.kind == .missing ? Color.orange : Look.secondary)
                    .lineLimit(info.kind == .missing ? 2 : 1)
                    .truncationMode(.middle)
                    .multilineTextAlignment(alignment == .center ? .center : .leading)
            }
        }
        .id(info.textKey)
        .transition(.opacity)
    }

    private func glyph(_ size: CGFloat) -> some View {
        Group {
            switch info.kind {
            case .empty:
                Image(systemName: "plus")
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(hover ? Look.primary : Look.secondary)
                    .frame(width: size * 0.78, height: size * 0.78)
                    .overlay { Circle().strokeBorder(Color.white.opacity(hover ? 0.34 : 0.2), lineWidth: 1) }
            case .missing:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: size * 0.6))
                    .foregroundStyle(Color.orange)
            case .window:
                AppIcon(bundle: info.bundle, size: size)
            case .blank:
                AppIcon(bundle: info.bundle, size: size, fallback: "plus.rectangle.on.rectangle")
            }
        }
        .frame(width: size, height: size)
        .id(info.iconKey)
        .transition(motion.pop)
    }

    @ViewBuilder private var indexLabel: some View {
        if numbered {
            Text(String(index + 1))
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(selected ? Look.accent : Look.tertiary)
                .padding(.leading, 7)
                .padding(.top, 5)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Tiles on the canvas

private struct ToolButton: View {
    let symbol: String
    let tip: String
    let action: () -> Void
    @LocalState private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(hover && enabled ? Look.primary : Look.secondary)
                .frame(width: 24, height: 24)
                .background(hover && enabled ? Color.white.opacity(0.1) : Color.clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.4)
        .onHover { hover = $0 }
        .help(tip)
        .accessibilityLabel(tip)
    }
}

private struct TileTools: View {
    let box: CGRect
    let split: (Bool) -> Void
    let adjust: () -> Void

    var body: some View {
        ViewThatFits {
            HStack(spacing: 0) { buttons }
            VStack(spacing: 0) { buttons }
            ToolButton(symbol: "slider.horizontal.3", tip: "Adjust size and position", action: adjust)
        }
        .padding(1)
        .background(Look.raised, in: Capsule(style: .continuous))
        .overlay { Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1) }
        .shadow(color: Color.black.opacity(0.4), radius: 8, y: 2)
    }

    @ViewBuilder private var buttons: some View {
        ToolButton(symbol: "rectangle.split.2x1", tip: "Split side by side") { split(false) }
            .disabled(box.width < 0.15)
        ToolButton(symbol: "rectangle.split.1x2", tip: "Split top and bottom") { split(true) }
            .disabled(box.height < 0.15)
        ToolButton(symbol: "slider.horizontal.3", tip: "Adjust size and position", action: adjust)
    }
}

private struct TileCard: View {
    @ObservedObject var s: Studio
    let index: Int
    let size: CGSize
    @Binding var picking: Bool
    @Binding var adjusting: Bool
    let tap: () -> Void
    let assign: (WindowRef?) -> Void
    let split: (Bool) -> Void
    let adjust: () -> Void
    let remove: () -> Void
    @LocalState private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var tile: Tile? { s.current.tiles.indices.contains(index) ? s.current.tiles[index] : nil }
    private var box: CGRect { tile?.box ?? .zero }
    private var selected: Bool { s.selected == index }
    private var showTools: Bool { selected && (hover || picking || adjusting) && Density(size) != .tiny }

    private func spoken(_ info: TileInfo) -> String {
        let title = "Tile " + String(index + 1) + ", " + info.name
        return info.detail.isEmpty ? title : title + ", " + info.detail
    }

    var body: some View {
        let motion = Motion(reduce: reduce)
        let info = tile.map { describe($0, s) } ?? TileInfo(kind: .empty)
        let density = Density(size)
        let numbered = density == .large || (density == .medium && size.height >= 56)
        let edge = popoverEdge(box, portrait: s.display.portrait)
        Button(action: tap) {
            TileFace(
                info: info, index: index, density: density, numbered: numbered, selected: selected,
                hover: hover, motion: motion)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $picking, attachmentAnchor: .rect(.bounds), arrowEdge: edge) {
            WindowPicker(s: s, index: index, choose: assign)
        }
        .background {
            Color.clear.popover(isPresented: $adjusting, attachmentAnchor: .rect(.bounds), arrowEdge: edge) {
                TileInspector(s: s, split: split, remove: remove)
            }
        }
        .overlay(alignment: .topTrailing) {
            if showTools {
                TileTools(box: box, split: split, adjust: adjust).padding(5).transition(motion.tools)
            }
        }
        .onHover { hover = $0 }
        .animation(motion.snap, value: showTools)
        .contextMenu {
            Button("Choose Window…", action: tap)
            Button("Adjust Size and Position…", action: adjust)
            Button("Split Side by Side") { split(false) }.disabled(box.width < 0.15)
            Button("Split Top and Bottom") { split(true) }.disabled(box.height < 0.15)
            Divider()
            Button("Remove Tile", action: remove).disabled(s.current.tiles.count < 2)
        }
        .help(info.help)
        .accessibilityLabel(spoken(info))
        .accessibilityHint("Choose a window for this tile")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: "Adjust size and position", adjust)
        .accessibilityAction(named: "Split side by side") { split(false) }
        .accessibilityAction(named: "Split top and bottom") { split(true) }
    }
}

private struct Stage: View {
    @ObservedObject var s: Studio
    let ns: Namespace.ID
    @Binding var picking: Int?
    @Binding var adjusting: Int?
    let tap: (Int) -> Void
    let assign: (WindowRef?, Int) -> Void
    let split: (Int, Bool) -> Void
    let adjust: (Int) -> Void
    let remove: (Int) -> Void
    let choose: (Pattern) -> Void
    let capture: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var ratio: CGFloat {
        let f = s.display.frame
        return max(0.25, min(4, f.width / max(1, f.height)))
    }

    private func shown(_ i: Int, _ slot: Binding<Int?>) -> Binding<Bool> {
        Binding(
            get: { slot.wrappedValue == i },
            set: { if !$0 && slot.wrappedValue == i { slot.wrappedValue = nil } })
    }

    var body: some View {
        screen
            .aspectRatio(ratio, contentMode: .fit)
            .overlay(alignment: .bottom) {
                PatternDock(s: s, ns: ns, choose: choose, capture: capture).offset(y: 16)
            }
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var screen: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return GeometryReader { g in
            ZStack(alignment: .topLeading) {
                ForEach(Array(s.current.tiles.enumerated()), id: \.element.id) { i, t in
                    let f = place(t.box, in: g.size)
                    card(i, f.size)
                        .frame(width: f.width, height: f.height)
                        .transition(Motion(reduce: reduce).tile)
                        .position(x: f.midX, y: f.midY)
                }
                ring(in: g.size)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        .background(Look.well, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.white.opacity(0.06), lineWidth: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(s.display.name + " layout")
    }

    private func card(_ i: Int, _ size: CGSize) -> some View {
        TileCard(
            s: s, index: i, size: size, picking: shown(i, $picking), adjusting: shown(i, $adjusting),
            tap: { tap(i) }, assign: { assign($0, i) }, split: { split(i, $0) }, adjust: { adjust(i) },
            remove: { remove(i) })
    }

    @ViewBuilder private func ring(in size: CGSize) -> some View {
        if s.current.tiles.indices.contains(s.selected) {
            let f = place(s.current.tiles[s.selected].box, in: size)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Look.accent, lineWidth: 1.5)
                .frame(width: f.width, height: f.height)
                .position(x: f.midX, y: f.midY)
                .allowsHitTesting(false)
                .id(s.current.id)
                .transition(.opacity)
        }
    }
}

// MARK: - Popovers

private enum RowIcon {
    case app(String)
    case symbol(String)
}

private struct MenuRule: View {
    var body: some View {
        Rectangle().fill(Look.line).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 4)
    }
}

private struct PickerRow: View {
    let icon: RowIcon
    let title: String
    let detail: String
    let checked: Bool
    let action: () -> Void
    @LocalState private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                iconView.frame(width: 16, height: 16)
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Look.primary)
                    .lineLimit(1).layoutPriority(1)
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 12)).foregroundStyle(Look.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 6)
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Look.accent).opacity(checked ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                hover ? Color.white.opacity(0.08) : Color.clear,
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(detail.isEmpty ? title : title + ", " + detail)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    @ViewBuilder private var iconView: some View {
        switch icon {
        case .app(let bundle):
            AppIcon(bundle: bundle, size: 16)
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 11, weight: .medium)).foregroundStyle(Look.secondary)
        }
    }
}

private struct WindowPicker: View {
    @ObservedObject var s: Studio
    let index: Int
    let choose: (WindowRef?) -> Void

    var body: some View {
        let current: WindowRef? = s.current.tiles.indices.contains(index) ? s.current.tiles[index].window : nil
        let found = located(current, s)
        VStack(alignment: .leading, spacing: 0) {
            if s.localChoices.isEmpty {
                Text(s.trusted ? "No windows on this display" : "Window access required")
                    .font(.system(size: 11)).foregroundStyle(Look.secondary)
                    .padding(.horizontal, 8).frame(height: 26)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(s.localChoices) { c in
                            let p = parts(c)
                            PickerRow(icon: .app(c.ref.app), title: p.name, detail: p.detail, checked: found?.id == c.id) {
                                choose(c.ref)
                            }
                        }
                    }
                }
                .frame(height: min(CGFloat(s.localChoices.count), 8) * 26)
            }
            MenuRule()
            PickerRow(
                icon: .symbol("plus.rectangle.on.rectangle"), title: "Blank Dia Tab", detail: "",
                checked: current?.isBlankDia == true
            ) { choose(.blankDia) }
            PickerRow(icon: .symbol("circle.slash"), title: "Leave Empty", detail: "", checked: false) {
                choose(nil)
            }
            MenuRule()
            PickerRow(icon: .symbol("arrow.clockwise"), title: "Refresh Windows", detail: "", checked: false) {
                s.refresh()
            }
        }
        .padding(5)
        .frame(width: 264)
    }
}

private struct TileInspector: View {
    @ObservedObject var s: Studio
    let split: (Bool) -> Void
    let remove: () -> Void

    var body: some View {
        if s.current.tiles.indices.contains(s.selected) {
            form(s.current.tiles[s.selected].box)
        }
    }

    private func form(_ box: CGRect) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tile " + String(s.selected + 1)).font(.system(size: 12, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                ForEach(0..<4, id: \.self) { i in
                    let value = [box.minX, box.minY, box.width, box.height][i] * 100
                    GridRow {
                        Text(["Left", "Top", "Width", "Height"][i]).font(.system(size: 11))
                            .foregroundStyle(Look.secondary)
                        TextField(
                            "", value: Binding<Double>(get: { Double(value) }, set: { s.adjust(i, $0) }),
                            format: .number.precision(.fractionLength(0...1))
                        )
                        .font(.system(size: 11).monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 52)
                        Text("%").font(.system(size: 11)).foregroundStyle(Look.secondary)
                        Stepper(
                            "", onIncrement: { s.adjust(i, value + 1) },
                            onDecrement: { s.adjust(i, value - 1) }
                        ).labelsHidden()
                    }
                }
            }
            Divider()
            HStack {
                Menu("Split") {
                    Button("Side by Side") { split(false) }.disabled(box.width < 0.15)
                    Button("Top and Bottom") { split(true) }.disabled(box.height < 0.15)
                }
                .fixedSize()
                Spacer()
                Button("Remove", action: remove).disabled(s.current.tiles.count < 2)
            }
        }
        .controlSize(.small)
        .padding(12)
        .frame(width: 216)
    }
}

// MARK: - Dock

private struct PatternGlyph: View {
    let pattern: Pattern
    let portrait: Bool

    var body: some View {
        let size = portrait ? CGSize(width: 11, height: 17) : CGSize(width: 19, height: 12)
        ZStack(alignment: .topLeading) {
            ForEach(Array(pattern.boxes.enumerated()), id: \.offset) { _, b in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .frame(width: max(1, b.width * size.width - 1.5), height: max(1, b.height * size.height - 1.5))
                    .offset(x: b.minX * size.width + 0.75, y: b.minY * size.height + 0.75)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

private struct DockGlyph: View {
    let pattern: Pattern
    let portrait: Bool
    let selected: Bool
    let ns: Namespace.ID
    let action: () -> Void
    @LocalState private var hover = false

    var body: some View {
        Button(action: action) {
            PatternGlyph(pattern: pattern, portrait: portrait)
                .foregroundStyle(selected ? Look.accent : (hover ? Look.primary : Look.secondary))
                .frame(width: 28, height: 24)
                .background {
                    if selected {
                        Capsule(style: .continuous).fill(Look.accent.opacity(0.18))
                            .matchedGeometryEffect(id: "pattern", in: ns)
                    } else if hover {
                        Capsule(style: .continuous).fill(Color.white.opacity(0.07))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(pattern.rawValue)
        .accessibilityLabel(pattern.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct DockTool: View {
    let symbol: String
    let name: String
    let tip: String
    var key: KeyEquivalent? = nil
    let action: () -> Void
    @LocalState private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hover && enabled ? Look.primary : Look.secondary)
                .frame(width: 28, height: 24)
                .background(
                    hover && enabled ? Color.white.opacity(0.08) : Color.clear, in: Capsule(style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key.map { KeyboardShortcut($0) })
        .opacity(enabled ? 1 : 0.4)
        .onHover { hover = $0 }
        .help(tip)
        .accessibilityLabel(name)
    }
}

private struct PatternDock: View {
    @ObservedObject var s: Studio
    let ns: Namespace.ID
    let choose: (Pattern) -> Void
    let capture: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Pattern.allCases) { p in
                DockGlyph(pattern: p, portrait: s.display.portrait, selected: s.current.pattern == p, ns: ns) {
                    choose(p)
                }
            }
            Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 16).padding(.horizontal, 5)
            DockTool(
                symbol: "viewfinder", name: "Capture", tip: "Capture windows on " + s.display.name, action: capture
            )
            .disabled(!s.trusted || !s.display.online)
            DockTool(symbol: "arrow.clockwise", name: "Refresh windows", tip: "Refresh windows  ⌘R", key: "r") {
                s.refresh()
            }
        }
        .padding(4)
        .background(Look.raised, in: Capsule(style: .continuous))
        .overlay { Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1) }
        .shadow(color: Color.black.opacity(0.45), radius: 14, y: 6)
    }
}

// MARK: - Header and footer

private struct TitleField: View {
    @ObservedObject var s: Studio
    var renaming: FocusState<Bool>.Binding

    private var name: Binding<String> {
        Binding(
            get: { s.draft.name },
            set: {
                s.draft.name = String($0.prefix(52))
                s.error = ""
                s.changed = true
            })
    }

    var body: some View {
        let editing = renaming.wrappedValue
        Text(s.draft.name.isEmpty ? "Layout name" : s.draft.name)
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(1)
            .padding(.trailing, editing ? 14 : 2)
            .hidden()
            .overlay(alignment: .leading) {
                TextField("Layout name", text: name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Look.primary)
                    .focused(renaming)
                    .onSubmit { renaming.wrappedValue = false }
                    .accessibilityLabel("Layout name")
            }
            .frame(height: 26)
            .help("Click to rename")
    }
}

private struct DisplaySegment: View {
    let display: Display
    let selected: Bool
    let ns: Namespace.ID
    let action: () -> Void
    @LocalState private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: display.portrait ? "rectangle.portrait" : "display")
                    .font(.system(size: 11, weight: .medium))
                Text(display.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                if !display.online {
                    Image(systemName: "bolt.slash").font(.system(size: 9, weight: .semibold))
                }
            }
            .foregroundStyle(selected || hover ? Look.primary : Look.secondary)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background {
                if selected {
                    Capsule(style: .continuous).fill(Color.white.opacity(0.11))
                        .matchedGeometryEffect(id: "display", in: ns)
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(display.online ? "Edit " + display.name : "Display disconnected")
        .accessibilityLabel(display.online ? display.name : display.name + ", offline")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct DisplaySwitch: View {
    @ObservedObject var s: Studio
    let ns: Namespace.ID
    let pick: (Display) -> Void

    private var target: Binding<String> {
        Binding(
            get: { s.current.id },
            set: { id in if let d = s.targets.first(where: { $0.id == id }) { pick(d) } })
    }

    var body: some View {
        if s.targets.count > 2 {
            Picker("Display", selection: target) {
                ForEach(s.targets) { d in Text(d.name + (d.online ? "" : " · Offline")).tag(d.id) }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 160)
        } else {
            HStack(spacing: 0) {
                ForEach(s.targets) { d in
                    DisplaySegment(display: d, selected: d.id == s.current.id, ns: ns) { pick(d) }
                }
            }
            .padding(2)
            .background(Color.white.opacity(0.04), in: Capsule(style: .continuous))
            .overlay { Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1) }
        }
    }
}

private struct Keycap: View {
    let text: String
    let empty: Bool

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .tracking(empty ? 0 : 1)
            .foregroundStyle(empty ? Look.secondary : Look.primary)
            .contentTransition(.opacity)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(
                LinearGradient(
                    colors: [Color.white.opacity(0.11), Color.white.opacity(0.05)], startPoint: .top,
                    endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.5), radius: 0, y: 1)
            .frame(height: 24)
            .contentShape(Rectangle())
    }
}

private struct ShortcutChip: View {
    @ObservedObject var s: Studio
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var key: Binding<String> {
        Binding(
            get: { s.draft.shortcut },
            set: { value in
                withAnimation(Motion(reduce: reduce).swap) {
                    s.draft.shortcut = value
                    s.error = ""
                    s.changed = true
                }
            })
    }

    var body: some View {
        let empty = s.draft.shortcut.isEmpty
        Menu {
            Picker("Shortcut", selection: key) {
                Text("No shortcut").tag("")
                ForEach(letterCodes.keys.sorted(), id: \.self) { letter in
                    Text("⌃⌥⌘ " + letter).tag(letter).disabled(
                        s.layouts.contains { $0.id != s.draft.id && $0.shortcut == letter })
                }
            }
            .pickerStyle(.inline)
        } label: {
            Keycap(text: empty ? "Add shortcut" : "⌃⌥⌘" + s.draft.shortcut, empty: empty)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Set layout shortcut")
        .accessibilityLabel(empty ? "Shortcut, none" : "Shortcut, Control Option Command " + s.draft.shortcut)
    }
}

// Apply confirms on press: the checkmark is drawn while the button is held and the save runs on release,
// so feedback never delays Studio.save, which closes the editor in the same turn.
private struct ApplyStyle: ButtonStyle {
    let lit: Bool
    func makeBody(configuration: Configuration) -> some View {
        ApplyFace(lit: lit, pressed: configuration.isPressed)
    }
}

private struct ApplyFace: View {
    let lit: Bool
    let pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let motion = Motion(reduce: reduce)
        ZStack {
            if lit && pressed {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).transition(motion.pop)
            } else {
                Text("Apply").font(.system(size: 12, weight: .semibold)).transition(.opacity)
            }
        }
        .foregroundStyle(lit ? Look.onAccent : Color.white.opacity(0.32))
        .frame(width: 68, height: 26)
        .background(lit ? Look.accent : Color.white.opacity(0.07), in: Capsule(style: .continuous))
        .contentShape(Capsule(style: .continuous))
        .animation(motion.swap, value: pressed)
    }
}

private struct CapsuleLabel: View {
    let text: String
    var prominent = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let lit = prominent && enabled
        Text(text)
            .font(.system(size: 12, weight: prominent ? .semibold : .medium))
            .foregroundStyle(lit ? Look.onAccent : (enabled ? Look.primary : Color.white.opacity(0.32)))
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(lit ? Look.accent : Color.white.opacity(0.07), in: Capsule(style: .continuous))
            .contentShape(Capsule(style: .continuous))
    }
}

// MARK: - Capture sheet

struct CaptureView: View {
    @ObservedObject var s: Studio

    var candidates: [Candidate] {
        s.localChoices.filter { c in
            let f = c.frame.intersection(s.display.frame)
            return f.width > 40 && f.height > 40
                && f.width * f.height >= c.frame.width * c.frame.height * 0.45
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Capture " + s.display.name).font(.system(size: 13, weight: .semibold))
                Text(
                    "Select the windows to remember at their current sizes and positions. This replaces the tiles on this display."
                )
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if candidates.isEmpty {
                Text("No resizable windows found. Open a window on this display and refresh.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(candidates) { c in row(c) }
                    }
                    .padding(4)
                }
                .frame(height: 180)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            HStack(spacing: 8) {
                Button {
                    s.refresh()
                    s.checked.removeAll()
                } label: {
                    CapsuleLabel(text: "Refresh")
                }
                Spacer()
                Button {
                    s.capture = false
                } label: {
                    CapsuleLabel(text: "Cancel")
                }
                .keyboardShortcut(.cancelAction)
                Button {
                    s.captureWindows(candidates.filter { s.checked.contains($0.id) })
                } label: {
                    CapsuleLabel(text: "Capture " + String(s.checked.count), prominent: true)
                }
                .disabled(s.checked.isEmpty).keyboardShortcut(.defaultAction)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .frame(width: 420)
        .background(Look.base)
    }

    private func row(_ c: Candidate) -> some View {
        Toggle(
            isOn: Binding(
                get: { s.checked.contains(c.id) },
                set: { if $0 { s.checked.insert(c.id) } else { s.checked.remove(c.id) } })
        ) {
            HStack(spacing: 8) {
                AppIcon(bundle: c.ref.app, size: 16)
                Text(c.label).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text("\(Int(c.frame.width)) × \(Int(c.frame.height))")
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.checkbox)
        .padding(.horizontal, 8)
        .frame(height: 26)
        .help(c.label)
    }
}

// MARK: - Editor

struct StudioView: View {
    @ObservedObject var s: Studio
    @FocusState private var renaming: Bool
    @Namespace private var ns
    @SlotState private var picking: Int? = nil
    @SlotState private var adjusting: Int? = nil
    @LocalState private var titleHover = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var motion: Motion { Motion(reduce: reduce) }
    private var ready: Bool {
        guard s.trusted && s.validation.isEmpty else { return false }
        let online = Set(s.displays.filter { $0.online }.map(\.id))
        return s.applyTarget.pages.contains { online.contains($0.id) }
    }
    private var warning: String {
        if !s.error.isEmpty { return s.error }
        if !s.display.online && !s.applyAll { return "Display offline" }
        if s.draft.count > 0 && !s.applyAll && !s.current.configured && !s.multi {
            return "Choose a window on " + s.display.name
        }
        if s.draft.count > 0 || s.draft.cleanName.isEmpty { return s.validation }
        return ""
    }
    private var applyHelp: String {
        if s.draft.count == 0 { return "Choose a window to enable Apply" }
        return s.applyAll ? "Save and apply all displays" : "Save and apply to " + s.display.name + " only"
    }

    private func closePopovers() {
        picking = nil
        adjusting = nil
    }
    private func newLayout() {
        closePopovers()
        withAnimation(motion.morph) { s.load(Studio.blank(s.display.online ? s.display : s.displays[0])) }
    }
    private func switchTo(_ l: Layout) {
        closePopovers()
        withAnimation(motion.morph) { s.load(l) }
    }
    private func pick(_ d: Display) {
        closePopovers()
        withAnimation(motion.morph) { s.pick(d) }
    }
    private func choose(_ p: Pattern) {
        closePopovers()
        let before = s.current.tiles.map(\.id)
        withAnimation(motion.morph) {
            s.switchPattern(p)
            // Reuse each position's tile ID so SwiftUI morphs the tiles into the new pattern instead of replacing them.
            var tiles = s.current.tiles
            guard let first = tiles.first, !before.contains(first.id) else { return }
            for i in tiles.indices where i < before.count { tiles[i].id = before[i] }
            s.draft.pages[s.pageIndex].tiles = tiles
        }
    }
    private func tap(_ i: Int) {
        adjusting = nil
        withAnimation(motion.snap) { s.selected = i }
        picking = i
    }
    private func assign(_ ref: WindowRef?, _ i: Int) {
        picking = nil
        withAnimation(motion.swap) { s.assign(ref, i) }
    }
    private func split(_ i: Int, _ rows: Bool) {
        guard s.current.tiles.indices.contains(i) else { return }
        let box = s.current.tiles[i].box
        guard (rows ? box.height : box.width) >= 0.15 else { return }
        withAnimation(motion.morph) {
            s.selected = i
            s.split(rows)
        }
    }
    private func adjust(_ i: Int) {
        picking = nil
        s.selected = i
        adjusting = i
    }
    private func remove(_ i: Int) {
        guard s.current.tiles.count > 1, s.current.tiles.indices.contains(i) else { return }
        closePopovers()
        withAnimation(motion.morph) {
            var tiles = s.current.tiles
            tiles.remove(at: i)
            s.setTiles(tiles)
        }
    }
    private func capture() {
        closePopovers()
        s.refresh()
        if s.trusted && s.display.online { s.capture = true }
    }

    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                TitleField(s: s, renaming: $renaming)
                layoutsMenu
            }
            .padding(.leading, 6)
            .background(
                Color.white.opacity(renaming ? 0.07 : (titleHover ? 0.05 : 0)),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .padding(.leading, -6)
            .onHover { titleHover = $0 }
            Spacer(minLength: 12)
            DisplaySwitch(s: s, ns: ns, pick: pick).fixedSize()
        }
        .frame(height: 28)
    }

    private var layoutsMenu: some View {
        Menu {
            layoutItems
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Look.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Layouts")
        .help("Switch, rename or delete layouts")
    }

    @ViewBuilder private var layoutItems: some View {
        Button("New Layout", action: newLayout).keyboardShortcut("n")
        if !s.layouts.isEmpty {
            Divider()
            ForEach(s.layouts) { l in
                Button {
                    switchTo(l)
                } label: {
                    let caption = l.name + (l.shortcut.isEmpty ? "" : "    ⌃⌥⌘" + l.shortcut)
                    if l.id == s.draft.id {
                        Label(caption, systemImage: "checkmark")
                    } else {
                        Text(caption)
                    }
                }
            }
        }
        Divider()
        Button("Rename") { renaming = true }
        Button("Duplicate") { s.load(s.draft, copy: true) }.disabled(!s.existing)
        Button("Save Without Applying") { s.save(apply: false) }.keyboardShortcut("s").disabled(
            !s.validation.isEmpty)
        if s.draft.pages.count > 1 && s.current.configured {
            Divider()
            Button("Remove " + s.display.name + " from Layout") {
                closePopovers()
                withAnimation(motion.morph) { s.removeDisplay() }
            }
        }
        if s.existing {
            Divider()
            Button("Delete Layout…", role: .destructive) { s.deleting = true }
        }
    }

    @ViewBuilder private var status: some View {
        if !warning.isEmpty {
            Text(warning)
                .font(.system(size: 11))
                .foregroundStyle(s.error.isEmpty ? Look.secondary : Color.orange)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
                .help(warning)
                .id(warning)
                .transition(.opacity)
        } else if s.multi && s.trusted {
            Toggle("All displays", isOn: $s.allDisplays)
                .toggleStyle(.checkbox)
                .font(.system(size: 11))
                .controlSize(.small)
                .help("Off applies only to " + s.display.name)
                .transition(.opacity)
        }
    }

    @ViewBuilder private var primary: some View {
        if !s.trusted {
            Button {
                access()
            } label: {
                CapsuleLabel(text: "Allow window access…", prominent: true)
            }
            .buttonStyle(.plain)
            .help("Open Device Control and Data Access")
        } else {
            Button("Apply") { s.save(apply: true) }
                .buttonStyle(ApplyStyle(lit: ready))
                .keyboardShortcut(.defaultAction)
                .disabled(!ready)
                .help(applyHelp)
                .accessibilityLabel("Apply")
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            ShortcutChip(s: s)
            Spacer(minLength: 8)
            status
            primary
        }
        .frame(height: 28)
        .animation(motion.fade, value: warning)
        .animation(motion.fade, value: ready)
    }

    var body: some View {
        VStack(spacing: 8) {
            header
            Stage(
                s: s, ns: ns, picking: $picking, adjusting: $adjusting, tap: tap, assign: assign, split: split,
                adjust: adjust, remove: remove, choose: choose, capture: capture)
            footer
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 14)
        .frame(minWidth: 540, minHeight: 340)
        .background(Look.base)
        .preferredColorScheme(.dark)
        .tint(Look.accent)
        .onChange(of: s.draft.id) { _, _ in closePopovers() }
        .onChange(of: s.pageIndex) { _, _ in closePopovers() }
        .onChange(of: s.current.tiles.count) { _, _ in closePopovers() }
        .sheet(isPresented: $s.capture) { CaptureView(s: s) }
        .alert("Delete “\(s.draft.name)”?", isPresented: $s.deleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { s.remove() }
        } message: {
            Text("Your windows will stay open.")
        }
    }
}

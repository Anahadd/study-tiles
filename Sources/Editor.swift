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
        deleting = false
        draft = l.connected(displays)
        if copy {
            draft.id = UUID()
            var name = l.cleanName + " copy"
            var index = 2
            while layouts.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                name = l.cleanName + " copy " + String(index)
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
        var old = current.tiles[i].window
        var pages = draft.pages
        if let w = window {
            func holds(_ other: WindowRef?) -> Bool {
                guard let other else { return false }
                return same(other, w) || (resolve(other, in: choices).map { same($0.ref, w) } ?? false)
            }
            if holds(old) { old = nil }
            for pi in pages.indices {
                for ti in pages[pi].tiles.indices where holds(pages[pi].tiles[ti].window) {
                    pages[pi].tiles[ti].window = pi == pageIndex ? old : nil
                    if pi == pageIndex { old = nil }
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
private typealias LocalState = SwiftUI.State<Bool>
private typealias LocalCount = SwiftUI.State<Int>
private typealias LocalChrome = SwiftUI.State<TitleChrome>
private let fieldNames: [String] = ["Left", "Top", "Width", "Height"]

private struct Motion {
    var reduce = false
    var morph: Animation? { reduce ? nil : .snappy(duration: 0.3) }
    var glide: Animation? { reduce ? nil : .snappy(duration: 0.24) }
    var fade: Animation { .easeOut(duration: reduce ? 0.12 : 0.2) }
    var row: AnyTransition {
        reduce ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: -6)), removal: .opacity)
    }
    var swap: AnyTransition { reduce ? .opacity : .opacity.combined(with: .scale(scale: 0.6)) }
    var status: AnyTransition { reduce ? .opacity : .opacity.combined(with: .offset(y: 4)) }
    var roll: ContentTransition { reduce ? .opacity : .numericText() }
    // A display switch swaps the preview and the rows as one change: the old page leaves fast, the new one fades in.
    var page: AnyTransition {
        if reduce { return .opacity }
        return .asymmetric(
            insertion: AnyTransition.opacity.animation(.easeOut(duration: 0.2).delay(0.06)),
            removal: AnyTransition.opacity.animation(.easeOut(duration: 0.08)))
    }
}

private func wash(_ amount: Double) -> some ShapeStyle { HierarchicalShapeStyle.quaternary.opacity(amount) }

private let icons = NSCache<NSString, NSImage>()

private func appIcon(_ bundle: String) -> NSImage? {
    if bundle.isEmpty { return nil }
    if let cached = icons.object(forKey: bundle as NSString) { return cached }
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
    let image = NSWorkspace.shared.icon(forFile: url.path)
    icons.setObject(image, forKey: bundle as NSString)
    return image
}

private struct Face {
    var name = ""
    var detail = ""
    var app = ""
    var missing = false
    var blank = false
    var short: String { blank ? "New tab" : name }
    var label: String {
        if name.isEmpty { return "Choose window" }
        return detail.isEmpty ? name : name + "  ·  " + detail
    }
}

// Borderless control look: secondary text, a fill on hover and a stronger fill while pressed.
private struct Quiet: ViewModifier {
    var padding: CGFloat = 7
    var pressed = false
    @LocalState private var hover = false
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View {
        content.font(.system(size: 12)).foregroundStyle(tone).padding(.horizontal, padding)
            .frame(minWidth: 24, minHeight: 24)
            .background(wash(level), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle()).onHover { hover = $0 }.animation(.easeOut(duration: 0.12), value: hover)
    }
    private var tone: HierarchicalShapeStyle {
        if !enabled { return .tertiary }
        return hover || pressed ? .primary : .secondary
    }
    private var level: Double {
        if !enabled { return 0 }
        if pressed { return 1 }
        return hover ? 0.6 : 0
    }
}

private struct QuietStyle: ButtonStyle {
    var padding: CGFloat = 7
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(Quiet(padding: padding, pressed: configuration.isPressed))
    }
}

private struct Hover: ViewModifier {
    var radius: CGFloat = 6
    @LocalState private var on = false
    func body(content: Content) -> some View {
        content.background(wash(on ? 0.45 : 0), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .onHover { on = $0 }.animation(.easeOut(duration: 0.12), value: on)
    }
}

private struct Thumb: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(nsColor: .controlColor))
            .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.14), radius: 1, y: 0.5).padding(2)
    }
}

// A pattern drawn in the current display's orientation.
private struct Glyph: View {
    let boxes: [CGRect]
    var portrait = false
    var body: some View {
        let size: CGSize = portrait ? CGSize(width: 11, height: 16) : CGSize(width: 18, height: 12)
        return Canvas { context, area in
            for b in boxes {
                let r = CGRect(
                    x: b.minX * area.width + 0.75, y: b.minY * area.height + 0.75,
                    width: max(1, b.width * area.width - 1.5), height: max(1, b.height * area.height - 1.5))
                context.fill(Path(roundedRect: r, cornerRadius: 1.5), with: .foreground)
            }
        }.frame(width: size.width, height: size.height).accessibilityHidden(true)
    }
}

private struct PatternSegment: View {
    let pattern: Pattern
    let selected: Bool
    let portrait: Bool
    let space: Namespace.ID
    let action: () -> Void
    @LocalState private var hover = false
    var body: some View {
        let traits: AccessibilityTraits = selected ? .isSelected : []
        return Button(action: action) {
            Glyph(boxes: pattern.boxes, portrait: portrait).foregroundStyle(tone)
                .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24).background {
                    if selected { Thumb().matchedGeometryEffect(id: "pattern", in: space) }
                }.contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }.animation(.easeOut(duration: 0.12), value: hover)
        .help(pattern.rawValue).accessibilityLabel(pattern.rawValue).accessibilityAddTraits(traits)
    }
    private var tone: HierarchicalShapeStyle { selected || hover ? .primary : .secondary }
}

private struct DisplaySegment: View {
    let display: Display
    let selected: Bool
    let used: Bool
    let space: Namespace.ID
    let action: () -> Void
    @LocalState private var hover = false
    var body: some View {
        let traits: AccessibilityTraits = selected ? .isSelected : []
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: display.portrait ? "rectangle.portrait" : "display").font(.system(size: 11))
                Text(display.name).lineLimit(1)
                if used {
                    Circle().frame(width: 4, height: 4)
                }
                if !display.online {
                    Image(systemName: "bolt.slash").font(.system(size: 10))
                }
            }.font(.system(size: 12)).foregroundStyle(tone).padding(.horizontal, 10).frame(height: 24)
            .background {
                if selected { Thumb().matchedGeometryEffect(id: "display", in: space) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }.animation(.easeOut(duration: 0.12), value: hover)
        .help(display.online ? "Edit " + display.name : "Display disconnected")
        .accessibilityLabel(spoken).accessibilityAddTraits(traits)
    }
    private var spoken: String {
        let name = display.online ? display.name : display.name + ", offline"
        return used ? name + ", in this layout" : name
    }
    private var tone: HierarchicalShapeStyle {
        if !display.online { return .tertiary }
        return selected || hover ? .primary : .secondary
    }
}

private struct FaceIcon: View {
    let face: Face
    let size: CGFloat
    var body: some View {
        if face.missing {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: size * 0.72))
                .foregroundStyle(.orange).frame(width: size, height: size)
        } else if let image = appIcon(face.app) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            Image(systemName: face.blank ? "plus.rectangle" : "macwindow").font(.system(size: size * 0.72))
                .foregroundStyle(.secondary).frame(width: size, height: size)
        }
    }
}

private struct TileCell: View {
    let face: Face
    let number: Int
    let selected: Bool
    let size: CGSize
    let motion: Motion
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(fill)
            content.padding(3)
        }.geometryGroup()
    }
    private var fill: AnyShapeStyle {
        if selected { return AnyShapeStyle(Color.accentColor.opacity(0.2)) }
        return scheme == .dark ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Color.white)
    }
    @ViewBuilder private var content: some View {
        if face.name.isEmpty {
            Text(String(number)).font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                .transition(motion.swap)
        } else {
            VStack(spacing: 3) {
                FaceIcon(face: face, size: 18).id(face.app + (face.missing ? "!" : "")).transition(motion.swap)
                if size.width >= 44 && size.height >= 40 {
                    Text(face.short).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        .contentTransition(.opacity)
                }
            }.transition(motion.swap)
        }
    }
}

// What a tile can do besides choosing a window: the context menu and VoiceOver share these.
private struct TileActions {
    let choose: (Int) -> Void
    let inspect: (Int) -> Void
    let split: (Int, Bool) -> Void
    let remove: (Int) -> Void
}

private struct TileAccess: ViewModifier {
    let index: Int
    let spoken: String
    let selected: Bool
    let actions: TileActions
    func body(content: Content) -> some View {
        let traits: AccessibilityTraits = selected ? [.isButton, .isSelected] : .isButton
        return content.accessibilityElement(children: .ignore).accessibilityLabel(spoken)
            .accessibilityAddTraits(traits).accessibilityAction { actions.choose(index) }
            .accessibilityAction(named: "Adjust") { actions.inspect(index) }
            .accessibilityAction(named: "Split Side by Side") { actions.split(index, false) }
            .accessibilityAction(named: "Split Top and Bottom") { actions.split(index, true) }
            .accessibilityAction(named: "Remove Tile") { actions.remove(index) }
    }
}

private struct TileMap<Items: View>: View {
    let boxes: [CGRect]
    let faces: [Face]
    let selected: Int
    let motion: Motion
    let actions: TileActions
    let menu: (Int) -> Items
    var body: some View {
        GeometryReader { g in
            let frames = boxes.map { place($0, g.size) }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(wash(0.6))
                ForEach(frames.indices, id: \.self) { i in
                    cell(i, frames[i])
                }
                if frames.indices.contains(selected) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                        .frame(width: frames[selected].width, height: frames[selected].height)
                        .position(x: frames[selected].midX, y: frames[selected].midY).allowsHitTesting(false)
                }
            }.clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }.animation(motion.morph, value: boxes).animation(motion.glide, value: selected)
    }
    private func cell(_ i: Int, _ r: CGRect) -> some View {
        let face: Face = i < faces.count ? faces[i] : Face()
        let spoken: String = "Tile " + String(i + 1) + ", " + face.label
        return TileCell(face: face, number: i + 1, selected: i == selected, size: r.size, motion: motion)
            .frame(width: r.width, height: r.height).contentShape(Rectangle())
            .onTapGesture { actions.choose(i) }.contextMenu { menu(i) }
            .modifier(TileAccess(index: i, spoken: spoken, selected: i == selected, actions: actions))
            .position(x: r.midX, y: r.midY)
    }
    private func place(_ b: CGRect, _ size: CGSize) -> CGRect {
        let pad: CGFloat = 3
        let gap: CGFloat = 3
        let w = max(0, size.width - pad * 2)
        let h = max(0, size.height - pad * 2)
        return CGRect(
            x: pad + b.minX * w + gap / 2, y: pad + b.minY * h + gap / 2,
            width: max(2, b.width * w - gap), height: max(2, b.height * h - gap))
    }
}

private struct RowLabel: View {
    let face: Face
    let motion: Motion
    var body: some View {
        HStack(spacing: 6) {
            if !face.name.isEmpty {
                FaceIcon(face: face, size: 16).id(face.app + (face.missing ? "!" : "")).transition(motion.swap)
                    .accessibilityHidden(true)
            }
            title.contentTransition(.opacity).animation(motion.fade, value: face.label)
            Spacer(minLength: 4)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .medium))
                .foregroundStyle(.tertiary).accessibilityHidden(true)
        }.font(.system(size: 13)).frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        .contentShape(Rectangle())
    }
    @ViewBuilder private var title: some View {
        if face.name.isEmpty {
            Text("Choose window").foregroundStyle(.secondary)
        } else {
            HStack(spacing: 5) {
                Text(face.name)
                    .foregroundStyle(
                        face.missing ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.primary)
                    .layoutPriority(1)
                if !face.detail.isEmpty {
                    Text(face.detail).foregroundStyle(.secondary).truncationMode(.middle)
                }
            }.lineLimit(1)
        }
    }
}

struct CaptureView: View {
    @ObservedObject var s: Studio
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var candidates: [Candidate] {
        s.localChoices.filter { c in
            let f = c.frame.intersection(s.display.frame)
            return f.width > 40 && f.height > 40
                && f.width * f.height >= c.frame.width * c.frame.height * 0.45
        }
    }
    @ViewBuilder private var list: some View {
        if candidates.isEmpty {
            Text("No resizable windows found. Open a window on this display and refresh.")
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 132)
                .background(wash(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(candidates) { c in
                        Toggle(
                            isOn: Binding(
                                get: { s.checked.contains(c.id) },
                                set: { if $0 { s.checked.insert(c.id) } else { s.checked.remove(c.id) } })
                        ) {
                            HStack(spacing: 8) {
                                Text(c.label).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 4)
                                Text("\(Int(c.frame.width)) × \(Int(c.frame.height))")
                                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }.toggleStyle(.checkbox).frame(height: 24).help(c.label)
                    }
                }.padding(.horizontal, 10).padding(.vertical, 6)
            }.frame(height: 132)
            .background(wash(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Capture " + s.display.name).font(.system(size: 13, weight: .semibold))
                Text(
                    "Select the windows to remember at their current sizes and positions. This replaces the tiles on this display."
                ).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            list
            HStack(spacing: 8) {
                Button("Refresh") {
                    s.refresh()
                    s.checked.removeAll()
                }
                Spacer()
                Button("Cancel") { s.capture = false }.keyboardShortcut(.cancelAction)
                Button {
                    s.captureWindows(candidates.filter { s.checked.contains($0.id) })
                } label: {
                    Text("Capture \(s.checked.count)")
                        .contentTransition(reduceMotion ? .opacity : .numericText())
                }.keyboardShortcut(.defaultAction).disabled(s.checked.isEmpty)
            }.animation(.easeOut(duration: 0.2), value: s.checked.count)
        }.padding(16).frame(width: 400)
    }
}

struct StudioView: View {
    @ObservedObject var s: Studio
    @FocusState private var renaming: Bool
    @LocalState private var editing = false
    @LocalState private var inspector = false
    @LocalState private var nameHover = false
    @LocalCount private var captureTick = 0
    @LocalCount private var refreshTick = 0
    @LocalChrome private var chrome = TitleChrome()
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motion: Motion { Motion(reduce: reduceMotion) }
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
    // Return applies the layout, except while the name is being edited: there it only ends editing.
    private var returnKey: KeyboardShortcut? { editing ? nil : .defaultAction }
    private func newLayout() {
        withAnimation(motion.morph) { s.load(Studio.blank(s.display.online ? s.display : s.displays[0])) }
    }
    private func face(_ t: Tile) -> Face {
        guard let ref = t.window else { return Face() }
        if ref.isBlankDia { return Face(name: "Blank Dia Tab", app: ref.app, blank: true) }
        guard let c = resolve(ref, in: s.choices), owner(c.frame, s.displays) == s.current.id else {
            let name = ref.name.isEmpty ? "Window" : ref.name
            return Face(name: name, detail: ref.title, app: ref.app, missing: true)
        }
        var rest = c.label.hasPrefix(c.ref.name) ? String(c.label.dropFirst(c.ref.name.count)) : c.label
        if rest.hasPrefix("  ·  ") { rest.removeFirst(5) }
        let name = c.ref.name.isEmpty ? "Window" : c.ref.name
        return Face(name: name, detail: rest.trimmingCharacters(in: .whitespaces), app: c.ref.app)
    }
    private func assign(_ ref: WindowRef?, _ i: Int) {
        withAnimation(motion.morph) { s.assign(ref, i) }
    }
    private func select(_ i: Int) {
        withAnimation(motion.glide) { s.selected = i }
    }
    private func capture() {
        if !motion.reduce { captureTick += 1 }
        s.refresh()
        if s.trusted && s.display.online { s.capture = true }
    }
    private func refresh() {
        if !motion.reduce { refreshTick += 1 }
        s.refresh()
    }
    private func inspect(_ i: Int) {
        select(i)
        inspector = true
    }
    private func splitTile(_ i: Int, _ rows: Bool) {
        guard s.current.tiles.indices.contains(i) else { return }
        let box = s.current.tiles[i].box
        guard (rows ? box.height : box.width) >= 0.15 else { return }
        withAnimation(motion.morph) {
            s.selected = i
            s.split(rows)
        }
    }
    private func removeTile(_ i: Int) {
        guard s.current.tiles.count > 1 && s.current.tiles.indices.contains(i) else { return }
        var tiles = s.current.tiles
        tiles.remove(at: i)
        inspector = false
        withAnimation(motion.morph) { s.setTiles(tiles) }
    }
    private var tileActions: TileActions {
        TileActions(
            choose: { i in select(i) }, inspect: { i in inspect(i) }, split: { i, rows in splitTile(i, rows) },
            remove: { i in removeTile(i) })
    }

    // The name shows as text, which truncates, and turns into a field while renaming.
    private func rename() {
        nameHover = false
        editing = true
    }
    private var nameBinding: Binding<String> {
        Binding(
            get: { s.draft.name },
            set: {
                s.draft.name = String($0.prefix(52))
                s.error = ""
                s.changed = true
            })
    }
    private var nameText: some View {
        Text(s.draft.name.isEmpty ? "Layout name" : s.draft.name).font(.system(size: 13, weight: .semibold))
            .lineLimit(1).truncationMode(.tail).padding(.leading, 6).padding(.trailing, 8).frame(height: 24)
    }
    @ViewBuilder private var nameControl: some View {
        if editing {
            nameText.hidden().overlay(alignment: .leading) {
                TextField("Layout name", text: nameBinding).textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 6).focused($renaming)
                    .onSubmit { renaming = false }.onAppear { DispatchQueue.main.async { renaming = true } }
                    .accessibilityLabel("Layout name")
            }.background(wash(1), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            let tone: HierarchicalShapeStyle = s.draft.name.isEmpty ? .tertiary : .primary
            let fill: Double = nameHover ? 0.55 : 0
            Button(action: rename) {
                nameText.foregroundStyle(tone)
                    .background(wash(fill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { nameHover = $0 }.animation(.easeOut(duration: 0.12), value: nameHover)
            .help("Click to rename").accessibilityLabel("Layout name").accessibilityValue(s.draft.name)
        }
    }
    @ViewBuilder private var layoutItems: some View {
        Button("New Layout", action: newLayout).keyboardShortcut("n")
        if !s.layouts.isEmpty {
            Divider()
            ForEach(s.layouts) { l in
                Button {
                    withAnimation(motion.morph) { s.load(l) }
                } label: {
                    let caption: String = l.name + (l.shortcut.isEmpty ? "" : "    ⌃⌥⌘" + l.shortcut)
                    if l.id == s.draft.id {
                        Label(caption, systemImage: "checkmark")
                    } else {
                        Text(caption)
                    }
                }
            }
        }
        Divider()
        Button("Rename", action: rename)
        Button("Duplicate") { withAnimation(motion.morph) { s.load(s.draft, copy: true) } }
            .disabled(!s.existing)
        Button("Save Without Applying") { s.save(apply: false) }.keyboardShortcut("s").disabled(
            !s.validation.isEmpty)
        if s.draft.pages.count > 1 && s.current.configured {
            Button("Remove " + s.display.name + " from Layout") {
                withAnimation(motion.morph) { s.removeDisplay() }
            }
        }
        if s.existing {
            Divider()
            Button("Delete Layout…", role: .destructive) { s.deleting = true }
        }
    }
    private var layoutsMenu: some View {
        Menu {
            layoutItems
        } label: {
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).frame(width: 24, height: 24)
                .modifier(Quiet(padding: 0))
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Layouts").help("Switch, duplicate or delete layouts")
    }
    private func used(_ d: Display) -> Bool {
        s.draft.pages.contains { $0.id == d.id && $0.configured }
    }
    @ViewBuilder private var displayPicker: some View {
        if s.targets.count > 2 {
            Picker(
                "Display",
                selection: Binding(
                    get: { s.current.id },
                    set: { id in
                        guard let d = s.targets.first(where: { $0.id == id }) else { return }
                        withAnimation(motion.morph) { s.pick(d) }
                    })
            ) {
                ForEach(s.targets) { d in Text(d.name + (d.online ? "" : " · Offline")).tag(d.id) }
            }.labelsHidden().controlSize(.small).frame(width: 160)
        } else {
            HStack(spacing: 0) {
                ForEach(s.targets) { d in
                    DisplaySegment(display: d, selected: d.id == s.current.id, used: used(d), space: space) {
                        withAnimation(motion.morph) { s.pick(d) }
                    }
                }
            }.background(wash(0.7), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .animation(motion.glide, value: s.current.id)
        }
    }
    // The header shares the title bar with the window buttons: it starts after them and is centred on them.
    // Its empty space drags the window, and a double-click there zooms it.
    private func titleBar(_ height: CGFloat) -> some View {
        HStack(spacing: 2) {
            HStack(spacing: 0) {
                nameControl
                layoutsMenu
            }.onChange(of: renaming) { _, focused in
                if !focused { editing = false }
            }
            Spacer(minLength: 12)
            displayPicker.layoutPriority(1)
        }.padding(.leading, chrome.leading).padding(.trailing, 16).offset(y: lift(height))
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
        .background { TitleBarArea(report: { chrome = $0 }) }
    }
    private func lift(_ height: CGFloat) -> CGFloat {
        guard chrome.centre > 4 && chrome.centre < height else { return 0 }
        return min(max(chrome.centre - height / 2, -6), 6)
    }

    private var patterns: some View {
        let portrait = s.display.portrait
        return HStack(spacing: 0) {
            ForEach(Pattern.allCases) { p in
                PatternSegment(pattern: p, selected: s.current.pattern == p, portrait: portrait, space: space) {
                    withAnimation(motion.morph) { s.switchPattern(p) }
                }
            }
        }.background(wash(0.7), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .animation(motion.glide, value: s.current.pattern)
    }
    private var tools: some View {
        HStack(spacing: 2) {
            Spacer(minLength: 0)
            Button(action: capture) {
                HStack(spacing: 5) {
                    Image(systemName: "viewfinder").symbolEffect(.bounce, value: captureTick).accessibilityHidden(true)
                    Text("Capture")
                }
            }.buttonStyle(QuietStyle()).disabled(!s.trusted || !s.display.online)
            .help("Capture windows on " + s.display.name)
            Button(action: refresh) {
                Image(systemName: "arrow.clockwise").symbolEffect(.bounce, value: refreshTick)
            }.buttonStyle(QuietStyle(padding: 0)).keyboardShortcut("r").help("Refresh windows  ⌘R")
            .accessibilityLabel("Refresh")
        }.frame(height: 24)
    }
    // The display floats on the window background, top-aligned with the rows; a display switch replaces it.
    private var preview: some View {
        let f = s.display.frame
        let ratio: CGFloat = f.width / max(1, f.height)
        let tiles = s.current.tiles
        return TileMap(
            boxes: tiles.map(\.box), faces: tiles.map(face), selected: s.selected, motion: motion,
            actions: tileActions, menu: { i in tileMenu(i) }
        ).aspectRatio(ratio, contentMode: .fit).id(s.current.id).transition(motion.page)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain).accessibilityLabel("Layout preview")
    }
    @ViewBuilder private func windowMenu(_ i: Int) -> some View {
        let t = s.current.tiles[i]
        let found = t.window.flatMap { resolve($0, in: s.choices) }
        Button {
            assign(.blankDia, i)
        } label: {
            Label("Blank Dia Tab", systemImage: t.window?.isBlankDia == true ? "checkmark" : "plus.rectangle")
        }
        Button("Leave Empty") { assign(nil, i) }
        Divider()
        ForEach(s.localChoices) { c in
            Button {
                assign(c.ref, i)
            } label: {
                if found?.id == c.id {
                    Label(String(c.label.prefix(85)), systemImage: "checkmark")
                } else {
                    Text(String(c.label.prefix(85)))
                }
            }
        }
        if s.localChoices.isEmpty {
            Text(s.trusted ? "No windows on this display" : "Window access required")
        }
        Divider()
        Button("Refresh Windows", action: refresh)
    }
    // Right-clicking a tile: its window menu, then the inspector's tile actions.
    @ViewBuilder private func tileMenu(_ i: Int) -> some View {
        if s.current.tiles.indices.contains(i) {
            let box = s.current.tiles[i].box
            windowMenu(i)
            Divider()
            Button("Adjust…") { inspect(i) }
            Menu("Split") {
                Button("Side by Side") { splitTile(i, false) }.disabled(box.width < 0.15)
                Button("Top and Bottom") { splitTile(i, true) }.disabled(box.height < 0.15)
            }
            Button("Remove Tile") { removeTile(i) }.disabled(s.current.tiles.count < 2)
        }
    }
    private func row(_ i: Int) -> some View {
        let f = face(s.current.tiles[i])
        let selected = s.selected == i
        let number = String(i + 1)
        let spoken: String = "Tile " + number + ", " + f.label
        let tip: String = f.missing ? "Closed or on another display · " + f.label : f.label
        let badge: AnyShapeStyle =
            selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(HierarchicalShapeStyle.quaternary)
        let traits: AccessibilityTraits = selected ? .isSelected : []
        return HStack(spacing: 2) {
            Button {
                select(i)
            } label: {
                Text(number).font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(selected ? Color.white : Color.secondary).frame(width: 16, height: 16)
                    .background(badge, in: Circle()).frame(width: 24, height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Select tile " + number).accessibilityAddTraits(traits)
            .help("Select tile " + number)
            Menu {
                windowMenu(i)
            } label: {
                RowLabel(face: f, motion: motion)
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel(spoken)
            .accessibilityAddTraits(traits).help(tip)
        }.padding(.leading, 2).padding(.trailing, 8).frame(height: 28).background {
            if selected {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.quaternary)
                    .matchedGeometryEffect(id: "row " + s.current.id, in: space)
            }
        }.modifier(Hover())
    }
    // The panel hugs its rows and scrolls only when they no longer fit.
    private var rows: some View {
        let height: CGFloat = CGFloat(s.current.tiles.count * 30 + 6)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(s.current.tiles.indices, id: \.self) { i in
                        row(i).id(i).transition(motion.row)
                    }
                }.padding(4).id(s.current.id).transition(motion.page)
            }.scrollBounceBehavior(.basedOnSize).onChange(of: s.selected) { _, i in proxy.scrollTo(i) }
        }.frame(maxHeight: height)
        .background(wash(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .animation(motion.glide, value: s.selected)
    }
    private func board(_ width: CGFloat) -> some View {
        let left = max(228, floor((width - 48) * 0.46))
        return HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 12) {
                patterns
                preview
            }.frame(width: left)
            VStack(spacing: 12) {
                tools
                rows
            }
        }
    }

    private var inspectorBody: some View {
        let i = min(max(0, s.selected), s.current.tiles.count - 1)
        let box = s.current.tiles[i].box
        let values: [CGFloat] = [box.minX, box.minY, box.width, box.height]
        return VStack(alignment: .leading, spacing: 12) {
            Text("Tile " + String(i + 1)).font(.system(size: 13, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 8) {
                ForEach(0..<4, id: \.self) { f in
                    let value = Double(values[f] * 100)
                    GridRow {
                        Text(fieldNames[f]).font(.system(size: 11))
                            .foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
                        TextField(
                            "",
                            value: Binding<Double>(
                                get: { value },
                                set: { v in withAnimation(motion.morph) { s.adjust(f, v) } }),
                            format: .number.precision(.fractionLength(0...1))
                        ).font(.system(size: 13).monospacedDigit()).multilineTextAlignment(.trailing)
                        .frame(width: 52)
                        Text("%").foregroundStyle(.secondary)
                        Stepper(
                            "",
                            onIncrement: { withAnimation(motion.morph) { s.adjust(f, value + 1) } },
                            onDecrement: { withAnimation(motion.morph) { s.adjust(f, value - 1) } }
                        ).labelsHidden()
                    }
                }
            }
            Divider()
            HStack(spacing: 8) {
                Menu("Split") {
                    Button("Side by Side") { splitTile(i, false) }.disabled(box.width < 0.15)
                    Button("Top and Bottom") { splitTile(i, true) }.disabled(box.height < 0.15)
                }.fixedSize()
                Spacer(minLength: 0)
                Button("Remove") { removeTile(i) }.disabled(s.current.tiles.count < 2)
            }
        }.padding(12).frame(width: 200)
    }
    private var shortcutBinding: Binding<String> {
        Binding(
            get: { s.draft.shortcut },
            set: {
                s.draft.shortcut = $0
                s.error = ""
                s.changed = true
            })
    }
    // The layout that already uses a key, so the menu can name it.
    private func keyOwner(_ key: String) -> String? {
        s.layouts.first(where: { $0.id != s.draft.id && $0.shortcut == key })?.name
    }
    private func keyTitle(_ key: String) -> String {
        if let name = keyOwner(key) { return "⌃⌥⌘ " + key + " — " + name }
        return "⌃⌥⌘ " + key
    }
    private var shortcutMenu: some View {
        Menu {
            Picker("Shortcut", selection: shortcutBinding) {
                Text("No shortcut").tag("")
                ForEach(letterCodes.keys.sorted(), id: \.self) { key in
                    Text(keyTitle(key)).tag(key).disabled(keyOwner(key) != nil)
                }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "keyboard").accessibilityHidden(true)
                Text(s.draft.shortcut.isEmpty ? "Shortcut" : "⌃⌥⌘" + s.draft.shortcut)
                    .contentTransition(.opacity)
            }.modifier(Quiet())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Set layout shortcut").animation(motion.fade, value: s.draft.shortcut)
    }
    private var status: some View {
        let text = warning
        return ZStack(alignment: .trailing) {
            if !text.isEmpty {
                Text(text).font(.system(size: 11))
                    .foregroundStyle(s.error.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.orange))
                    .lineLimit(2).multilineTextAlignment(.trailing).help(text).id(text)
                    .transition(motion.status)
            } else if s.multi && s.trusted {
                Toggle("All displays", isOn: $s.allDisplays).toggleStyle(.checkbox).font(.system(size: 11))
                    .controlSize(.small).help("Off applies only to " + s.display.name).transition(motion.status)
            }
        }.animation(motion.fade, value: text).animation(motion.fade, value: s.multi && s.trusted)
    }
    @ViewBuilder private var primary: some View {
        if !s.trusted {
            Button("Allow window access…") { access() }.buttonStyle(.borderedProminent)
                .help("Open Device Control and Data Access")
        } else {
            Button {
                s.save(apply: true)
            } label: {
                Text("Apply").frame(minWidth: 44)
            }.buttonStyle(.borderedProminent).keyboardShortcut(returnKey).disabled(!ready).help(applyHelp)
            .animation(motion.fade, value: ready)
        }
    }
    private var footer: some View {
        HStack(spacing: 2) {
            Button {
                inspector.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3").accessibilityHidden(true)
                    Text("Tile " + String(s.selected + 1)).contentTransition(motion.roll)
                }
            }.buttonStyle(QuietStyle()).popover(isPresented: $inspector, arrowEdge: .top) { inspectorBody }
            .help("Resize, split or remove the selected tile")
            shortcutMenu
            Spacer(minLength: 8)
            status
            primary.padding(.leading, 6)
        }.frame(height: 28).animation(motion.fade, value: s.selected)
    }

    var body: some View {
        GeometryReader { g in
            let bar: CGFloat = g.safeAreaInsets.top > 1 ? g.safeAreaInsets.top : 38
            VStack(spacing: 0) {
                titleBar(bar)
                VStack(spacing: 12) {
                    board(g.size.width)
                    footer
                }.padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 12)
            }
        }.frame(minWidth: 540).ignoresSafeArea(.container, edges: .top)
        .sheet(isPresented: $s.capture) { CaptureView(s: s) }
        .alert("Delete “\(s.draft.name)”?", isPresented: $s.deleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { withAnimation(motion.morph) { s.remove() } }
        } message: {
            Text("Your windows will stay open.")
        }
    }
}

// Where the window buttons are, measured from the title bar's top-left corner.
private struct TitleChrome: Equatable {
    var leading: CGFloat = 78
    var centre: CGFloat = 0
}

// Sits behind the header. Its empty space moves the window and zooms it on a double-click, however the
// title bar hit-tests, and it reports where the window buttons are so the header can line up with them.
private struct TitleBarArea: NSViewRepresentable {
    let report: (TitleChrome) -> Void
    func makeNSView(context: Context) -> TitleBarView {
        let view = TitleBarView()
        view.report = report
        return view
    }
    func updateNSView(_ view: TitleBarView, context: Context) {
        view.report = report
    }
}

private final class TitleBarView: NSView {
    var report: (TitleChrome) -> Void = { _ in }
    private var reported = TitleChrome()
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard let window = window else { return }
        if event.clickCount == 2 {
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "" {
            case "Minimize": window.performMiniaturize(nil)
            case "None": break
            default: window.performZoom(nil)
            }
        } else {
            window.performDrag(with: event)
        }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        measure()
        perform(#selector(remeasure), with: nil, afterDelay: 0)
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        measure()
    }
    override func layout() {
        super.layout()
        measure()
    }
    @objc private func remeasure() { measure() }
    private func measure() {
        guard let window = window, let zoom = window.standardWindowButton(.zoomButton), zoom.window === window,
            !zoom.isHidden, bounds.height > 0
        else { return }
        let r = convert(zoom.bounds, from: zoom)
        let centre = isFlipped ? r.midY : bounds.height - r.midY
        let next = TitleChrome(leading: min(max((r.maxX + 12).rounded(), 64), 120), centre: centre.rounded())
        guard next != reported else { return }
        reported = next
        let report = self.report
        DispatchQueue.main.async { report(next) }
    }
}

// The empty toolbar gives the transparent title bar a compact height for the header beside the window buttons.
func makeEditorWindow(_ model: Studio) -> NSWindow {
    let win = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 580, height: 360),
        styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
        backing: .buffered, defer: false)
    win.title = "Study Tiles"
    win.titleVisibility = .hidden
    win.titlebarAppearsTransparent = true
    win.titlebarSeparatorStyle = .none
    win.toolbar = NSToolbar(identifier: "StudyTilesEditor")
    win.toolbarStyle = .unifiedCompact
    win.minSize = NSSize(width: 540, height: 330)
    win.contentView = NSHostingView(rootView: StudioView(s: model))
    win.setContentSize(NSSize(width: 580, height: 360))
    return win
}

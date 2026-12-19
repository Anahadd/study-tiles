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
enum FlowStep: Int, CaseIterable, Identifiable {
    case arrange, assign, save
    var id: Int { rawValue }
    var title: String { ["Arrange", "Assign", "Save"][rawValue] }
}
let editorSize = NSSize(width: 520, height: 360)
let editorBackground = NSColor(srgbRed: 0.114, green: 0.106, blue: 0.094, alpha: 1)
private typealias LocalState = SwiftUI.State<Bool>
private typealias StepState = SwiftUI.State<FlowStep>
private typealias LocalSpace = SwiftUI.Namespace
private typealias LocalEnvironment = SwiftUI.Environment<Bool>
private let desk = Color(nsColor: editorBackground)
private let well = Color(red: 0.149, green: 0.137, blue: 0.122)
private let raised = Color(red: 0.212, green: 0.196, blue: 0.173)
private let raisedHover = Color(red: 0.247, green: 0.227, blue: 0.2)
private let paper = Color(red: 0.953, green: 0.933, blue: 0.906)
private let muted = paper.opacity(0.62)
private let faint = paper.opacity(0.38)
private let hairline = Color(red: 1, green: 0.941, blue: 0.863).opacity(0.08)
private let lamp = Color(red: 0.929, green: 0.722, blue: 0.396)
private let ink = Color(red: 0.114, green: 0.106, blue: 0.094)
private let glide = Animation.spring(response: 0.32, dampingFraction: 0.86)
private let morph = Animation.spring(response: 0.36, dampingFraction: 0.78)
private let pop = Animation.spring(response: 0.3, dampingFraction: 0.6)
private let fade = Animation.easeOut(duration: 0.2)
private let fadeIn = Animation.easeOut(duration: 0.24)
private let fadeOut = Animation.easeOut(duration: 0.1)

private func fit(_ ratio: CGFloat, width: CGFloat, height: CGFloat) -> CGSize {
    let w = height * ratio
    return w > width ? CGSize(width: width, height: width / max(ratio, 0.01)) : CGSize(width: w, height: height)
}
private func ratio(_ d: Display) -> CGFloat { d.frame.width / max(1, d.frame.height) }
private func arrival(_ reduce: Bool, _ scale: CGFloat) -> AnyTransition {
    reduce ? AnyTransition.opacity : AnyTransition.scale(scale: scale).combined(with: .opacity)
}
private func card(_ radius: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

private struct Miniature: View {
    let boxes: [CGRect]
    var fill: Color = paper.opacity(0.26)
    var gap: CGFloat = 2
    var radius: CGFloat = 2
    var body: some View {
        GeometryReader { g in
            ForEach(Array(boxes.indices), id: \.self) { i in
                card(radius).fill(fill)
                    .frame(
                        width: max(1, g.size.width * boxes[i].width - gap),
                        height: max(1, g.size.height * boxes[i].height - gap)
                    )
                    .position(x: g.size.width * boxes[i].midX, y: g.size.height * boxes[i].midY)
            }
        }
    }
}
private struct NumberBadge: View {
    let number: Int
    let selected: Bool
    var size: CGFloat = 20
    var body: some View {
        Text(String(number)).font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(selected ? ink : muted).frame(width: size, height: size)
            .background(selected ? lamp : raised, in: Circle())
    }
}
private struct StepTab: View {
    let item: FlowStep
    let active: Bool
    let space: LocalSpace.ID
    let key: KeyboardShortcut?
    let tip: String
    let action: () -> Void
    @LocalState private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(String(item.rawValue + 1)).font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(active ? lamp : faint)
                Text(item.title).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(active || hover ? paper : muted)
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background {
                if active { card(7).fill(raised).matchedGeometryEffect(id: "step", in: space) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).keyboardShortcut(key).onHover { hover = $0 }.help(tip)
        .accessibilityLabel("Step " + String(item.rawValue + 1) + ", " + item.title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
private struct CornerLabel: View {
    let title: String
    @LocalState private var hover = false
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "square.stack.3d.up").font(.system(size: 11, weight: .medium)).accessibilityHidden(true)
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).accessibilityHidden(true)
        }
        .foregroundStyle(hover ? paper : muted).padding(.horizontal, 8).frame(height: 28)
        .contentShape(Rectangle()).onHover { hover = $0 }
    }
}
private struct ToolLabel: View {
    let symbol: String
    var caption: String = ""
    @LocalState private var hover = false
    @LocalEnvironment(\.isEnabled) private var enabled
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).accessibilityHidden(!caption.isEmpty)
            if !caption.isEmpty { Text(caption).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize() }
        }
        .foregroundStyle(hover && enabled ? paper : muted)
        .padding(.horizontal, caption.isEmpty ? 0 : 8).frame(minWidth: 28, minHeight: 28)
        .background(hover && enabled ? raised : Color.clear, in: card(7))
        .opacity(enabled ? 1 : 0.45).contentShape(Rectangle()).onHover { hover = $0 }
    }
}
private struct QuietButton: View {
    let title: String
    let tip: String
    var key: KeyboardShortcut? = nil
    let action: () -> Void
    @LocalState private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(hover ? paper : muted)
                .padding(.horizontal, 12).frame(height: 28)
                .background(hover ? raised : Color.clear, in: card(7)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).keyboardShortcut(key).onHover { hover = $0 }.help(tip)
    }
}
private struct PrimaryButton: View {
    let title: String
    let lit: Bool
    let key: KeyboardShortcut?
    let action: () -> Void
    @LocalState private var hover = false
    @LocalEnvironment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).contentTransition(.opacity)
                .foregroundStyle(lit ? ink : (enabled ? paper : faint))
                .padding(.horizontal, 10).frame(minWidth: 76, minHeight: 28)
                .background { card(7).fill(fill).shadow(color: lamp.opacity(lit ? 0.32 : 0), radius: 6, y: 1) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).keyboardShortcut(key).onHover { hover = $0 }.animation(fade, value: lit)
    }
    private var fill: Color {
        if lit { return hover ? lamp.opacity(0.9) : lamp }
        return hover && enabled ? raisedHover : raised
    }
}
private struct LampCheckbox: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 6) {
                ZStack {
                    card(4).fill(configuration.isOn ? lamp : well)
                    card(4).strokeBorder(configuration.isOn ? lamp : paper.opacity(0.3), lineWidth: 1)
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(ink)
                        .opacity(configuration.isOn ? 1 : 0)
                }
                .frame(width: 14, height: 14)
                configuration.label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}
private struct DisplayChip: View {
    let display: Display
    let boxes: [CGRect]
    let selected: Bool
    let space: LocalSpace.ID
    let action: () -> Void
    @LocalState private var hover = false
    var body: some View {
        let size = fit(ratio(display), width: 132, height: 48)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    card(5).fill(well)
                    Miniature(boxes: boxes, fill: paper.opacity(selected ? 0.5 : 0.24), gap: 3).padding(3)
                    if boxes.isEmpty {
                        Image(systemName: "plus").font(.system(size: 9, weight: .semibold)).foregroundStyle(faint)
                    }
                    outline
                }
                .frame(width: size.width, height: size.height)
                caption
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help(display.online ? "Edit " + display.name : "Display disconnected")
        .accessibilityLabel(display.name + (display.online ? "" : ", offline"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    @ViewBuilder private var outline: some View {
        if selected {
            card(5).strokeBorder(lamp, lineWidth: 1.5).matchedGeometryEffect(id: "display", in: space)
        } else {
            card(5).strokeBorder(
                paper.opacity(display.online ? 0.14 : 0.24),
                style: StrokeStyle(lineWidth: 1, dash: display.online ? [] : [3, 2]))
        }
    }
    private var caption: some View {
        HStack(spacing: 5) {
            Image(systemName: display.portrait ? "rectangle.portrait" : "display")
                .font(.system(size: 10, weight: .medium))
            Text(display.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
            if !display.online { Image(systemName: "bolt.slash").font(.system(size: 10, weight: .medium)) }
        }
        .foregroundStyle(selected || hover ? paper : muted)
    }
}
private struct PatternCard: View {
    let pattern: Pattern
    let ratio: CGFloat
    let selected: Bool
    let space: LocalSpace.ID
    let action: () -> Void
    @LocalState private var hover = false
    var body: some View {
        let size = fit(ratio, width: 96, height: 36)
        return Button(action: action) {
            VStack(spacing: 7) {
                Miniature(boxes: pattern.boxes, fill: tone, radius: 1.5)
                    .frame(width: size.width, height: size.height).frame(width: 96, height: 36)
                Text(pattern.rawValue).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selected || hover ? paper : muted)
            }
            .frame(maxWidth: .infinity).frame(height: 76)
            .background(hover && !selected ? raised : well, in: card(8))
            .overlay {
                if selected {
                    card(8).strokeBorder(lamp, lineWidth: 1.5).matchedGeometryEffect(id: "pattern", in: space)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(pattern.rawValue)
        .accessibilityLabel(pattern.rawValue).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var tone: Color { selected ? lamp.opacity(0.78) : paper.opacity(hover ? 0.55 : 0.26) }
}
private struct Board: View {
    let boxes: [CGRect]
    let icons: [NSImage?]
    let apps: [String]
    let selection: Int
    let space: LocalSpace.ID
    let choose: (Int) -> Void
    var body: some View {
        GeometryReader { g in
            ForEach(Array(boxes.indices), id: \.self) { i in tile(i, in: g.size) }
        }
    }
    private func tile(_ i: Int, in size: CGSize) -> some View {
        let b = boxes[i]
        let w = max(1, size.width * b.width - 4)
        let h = max(1, size.height * b.height - 4)
        return BoardTile(
            number: i + 1, icon: i < icons.count ? icons[i] : nil, app: i < apps.count ? apps[i] : "",
            selected: i == selection, roomy: w > 26 && h > 46, space: space
        )
        .frame(width: w, height: h).contentShape(Rectangle()).onTapGesture { choose(i) }
        .position(x: size.width * b.midX, y: size.height * b.midY)
        .accessibilityElement(children: .ignore).accessibilityLabel("Tile " + String(i + 1))
        .accessibilityAddTraits(.isButton).accessibilityAddTraits(i == selection ? .isSelected : [])
    }
}
private struct BoardTile: View {
    let number: Int
    let icon: NSImage?
    let app: String
    let selected: Bool
    let roomy: Bool
    let space: LocalSpace.ID
    @LocalEnvironment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            card(6).fill(selected ? lamp.opacity(0.16) : paper.opacity(0.05))
            card(6).strokeBorder(paper.opacity(0.14), lineWidth: 1)
            if selected {
                card(6).strokeBorder(lamp, lineWidth: 1.5).matchedGeometryEffect(id: "tile", in: space)
                    .transaction { t in if reduceMotion { t.animation = nil } }
            }
            VStack(spacing: 5) {
                NumberBadge(number: number, selected: selected, size: 18)
                if roomy, let icon {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16).id(app)
                        .transition(arrival(reduceMotion, 0.5))
                }
            }
        }
    }
}
private struct Keycap: View {
    enum Mode { case free, chosen, taken, reserved }
    let label: String
    var width: CGFloat = 26
    var ring = false
    let mode: Mode
    let tip: String
    let action: () -> Void
    @LocalState private var hover = false
    var body: some View {
        Button(action: action) {
            Text(label).font(legendFont).foregroundStyle(legend).frame(width: width, height: 26)
                .background {
                    card(5).fill(face).shadow(color: edge, radius: 0, y: 1)
                        .shadow(color: lamp.opacity(mode == .chosen && !ring ? 0.32 : 0), radius: 5)
                }
                .overlay { outline }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(mode == .taken || mode == .reserved).onHover { hover = $0 }.help(tip)
        .accessibilityAddTraits(mode == .chosen ? .isSelected : [])
    }
    private var legendFont: Font {
        ring ? Font.system(size: 11, weight: .medium) : Font.system(size: 12, weight: .medium, design: .rounded)
    }
    private var legend: Color {
        switch mode {
        case .chosen: return ring ? paper : ink
        case .free: return hover ? paper : (ring ? muted : paper.opacity(0.8))
        case .taken, .reserved: return faint
        }
    }
    private var face: Color {
        switch mode {
        case .chosen: return ring ? raised : lamp
        case .free: return hover ? raisedHover : raised
        case .taken: return well
        case .reserved: return Color.clear
        }
    }
    private var edge: Color { mode == .free || mode == .chosen ? Color.black.opacity(0.35) : Color.clear }
    @ViewBuilder private var outline: some View {
        if mode == .chosen && ring {
            card(5).strokeBorder(lamp, lineWidth: 1.5)
        } else if mode == .reserved {
            card(5).strokeBorder(paper.opacity(0.1), lineWidth: 1)
        }
    }
}
private struct ScopeRow: View {
    let display: Display
    let boxes: [CGRect]
    let filled: [Bool]
    let current: Bool
    let included: Bool
    let action: () -> Void
    @LocalState private var hover = false
    var body: some View {
        let count = filled.filter { $0 }.count
        let summary = count == 1 ? "1 window" : String(count) + " windows"
        return Button(action: action) {
            HStack(spacing: 8) {
                mini.frame(width: 30, height: 20)
                Text(display.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    .foregroundStyle(current ? paper : muted)
                Spacer(minLength: 4)
                Text(summary).font(.system(size: 11)).monospacedDigit().foregroundStyle(faint)
            }
            .padding(.horizontal, 6).frame(height: 28)
            .background(hover ? paper.opacity(0.04) : Color.clear, in: card(6)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.horizontal, -6).opacity(included ? 1 : 0.45).onHover { hover = $0 }
        .help(current ? display.name : "Choose " + display.name)
        .accessibilityLabel(display.name + ", " + summary).accessibilityAddTraits(current ? .isSelected : [])
    }
    private var mini: some View {
        let size = fit(ratio(display), width: 30, height: 20)
        return ZStack {
            card(3).fill(well)
            GeometryReader { g in
                ForEach(Array(boxes.indices), id: \.self) { i in cell(i, in: g.size) }
            }
            .padding(2)
            card(3).strokeBorder(current ? lamp : paper.opacity(0.16), lineWidth: current ? 1.5 : 1)
        }
        .frame(width: size.width, height: size.height)
    }
    private func cell(_ i: Int, in size: CGSize) -> some View {
        let b = boxes[i]
        let on = i < filled.count && filled[i]
        return card(1).fill(on ? paper.opacity(0.55) : Color.clear)
            .overlay { card(1).strokeBorder(on ? Color.clear : paper.opacity(0.2), lineWidth: 1) }
            .frame(width: max(1, size.width * b.width - 1), height: max(1, size.height * b.height - 1))
            .position(x: size.width * b.midX, y: size.height * b.midY)
    }
}
struct CaptureView: View {
    @ObservedObject var s: Studio
    var done: () -> Void = {}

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
                Text("Capture " + s.display.name).font(.system(size: 15, weight: .semibold))
                Text(
                    "Select the windows to remember at their current sizes and positions. This replaces the tiles on this display."
                ).font(.system(size: 12)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            }
            list
            HStack(spacing: 8) {
                QuietButton(title: "Refresh", tip: "Refresh windows") {
                    s.refresh()
                    s.checked.removeAll()
                }
                Spacer()
                QuietButton(title: "Cancel", tip: "Cancel  Esc", key: KeyboardShortcut.cancelAction) {
                    s.capture = false
                }
                PrimaryButton(
                    title: "Capture " + String(s.checked.count), lit: !s.checked.isEmpty,
                    key: KeyboardShortcut.defaultAction
                ) {
                    s.captureWindows(candidates.filter { s.checked.contains($0.id) })
                    if !s.capture { done() }
                }
                .disabled(s.checked.isEmpty)
            }
        }
        .padding(18).frame(width: 420).background(desk).foregroundStyle(paper).preferredColorScheme(.dark).tint(lamp)
    }
    @ViewBuilder private var list: some View {
        if candidates.isEmpty {
            Text("No resizable windows found. Open a window on this display and refresh.").font(.system(size: 12))
                .foregroundStyle(muted).multilineTextAlignment(.center).padding(.horizontal, 30)
                .frame(maxWidth: .infinity, minHeight: 120).background(well, in: card(10))
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(candidates) { c in
                        Toggle(
                            isOn: Binding(
                                get: { s.checked.contains(c.id) },
                                set: { if $0 { s.checked.insert(c.id) } else { s.checked.remove(c.id) } })
                        ) {
                            HStack {
                                Text(c.label).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text("\(Int(c.frame.width)) × \(Int(c.frame.height))").font(.system(size: 11))
                                    .monospacedDigit().foregroundStyle(muted)
                            }
                        }
                        .toggleStyle(LampCheckbox()).padding(.horizontal, 6).frame(height: 26).help(c.label)
                    }
                }
                .padding(6)
            }
            .frame(height: 150).background(well, in: card(10))
        }
    }
}
struct StudioView: View {
    @ObservedObject var s: Studio
    @StepState private var step: FlowStep
    @LocalState private var inspector = false
    @FocusState private var renaming: Bool
    @LocalSpace private var space
    @LocalEnvironment(\.accessibilityReduceMotion) private var reduceMotion

    init(s: Studio, step: FlowStep? = nil) {
        _s = ObservedObject(wrappedValue: s)
        _step = StepState(initialValue: step ?? (s.existing ? .assign : .arrange))
    }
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
    var body: some View {
        VStack(spacing: 0) {
            header
            pages
            footer
        }
        .frame(minWidth: editorSize.width, minHeight: editorSize.height)
        .background(desk).foregroundStyle(paper).preferredColorScheme(.dark).tint(lamp)
        .sheet(isPresented: $s.capture) { CaptureView(s: s) { go(.assign) } }
        .alert("Delete “\(s.draft.name)”?", isPresented: $s.deleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { s.remove() }
        } message: {
            Text("Your windows will stay open.")
        }
        .onChange(of: s.draft.id) { _, _ in land() }
    }

    private func go(_ target: FlowStep) {
        guard target != step else { return }
        inspector = false
        withAnimation(reduceMotion ? fade : glide) { step = target }
    }
    private func land() {
        let target: FlowStep = s.existing ? .assign : (s.changed ? .save : .arrange)
        go(target)
        if target == .save { focusName() }
    }
    private func focusName() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 100_000_000)
            renaming = true
        }
    }
    private func rename() {
        go(.save)
        focusName()
    }
    private func advance() {
        switch step {
        case .arrange: go(.assign)
        case .assign: go(.save)
        case .save: if ready { s.save(apply: true) }
        }
    }
    private func newLayout() {
        s.load(Studio.blank(s.display.online ? s.display : s.displays[0]))
    }
    private func perform(_ animation: Animation, _ change: () -> Void) {
        withAnimation(reduceMotion ? nil : animation, change)
    }
    private func pick(_ d: Display) {
        inspector = false
        perform(morph) { s.pick(d) }
    }
    private func assignWindow(_ window: WindowRef?, _ i: Int) {
        withAnimation(reduceMotion ? fade : pop) { s.assign(window, i) }
    }
    private func setShortcut(_ key: String) {
        withAnimation(fade) {
            s.draft.shortcut = s.draft.shortcut == key ? "" : key
            s.error = ""
            s.changed = true
        }
    }
    private func stepKey(_ item: FlowStep) -> KeyboardShortcut? {
        if item.rawValue == step.rawValue + 1 { return KeyboardShortcut("]", modifiers: .command) }
        if item.rawValue == step.rawValue - 1 { return KeyboardShortcut("[", modifiers: .command) }
        return nil
    }
    private func stepHelp(_ item: FlowStep) -> String {
        if item.rawValue == step.rawValue + 1 { return item.title + "  ⌘]" }
        if item.rawValue == step.rawValue - 1 { return item.title + "  ⌘[" }
        return item.title
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(FlowStep.allCases) { item in
                    StepTab(item: item, active: item == step, space: space, key: stepKey(item), tip: stepHelp(item)) {
                        go(item)
                    }
                }
            }
            .transaction { t in if reduceMotion { t.animation = nil } }
            Spacer(minLength: 8)
            layoutsMenu
        }
        .padding(.horizontal, 8).frame(height: 40)
    }
    private var layoutTitle: String {
        let name = s.draft.cleanName.isEmpty ? "Untitled" : s.draft.cleanName
        return name.count > 22 ? String(name.prefix(21)) + "…" : name
    }
    private var layoutsMenu: some View {
        Menu {
            Button("New Layout", action: newLayout).keyboardShortcut("n")
            if !s.layouts.isEmpty {
                Divider()
                ForEach(s.layouts) { l in
                    Button {
                        s.load(l)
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
            Button("Rename", action: rename)
            Button("Duplicate") { s.load(s.draft, copy: true) }.disabled(!s.existing)
            Button("Save Without Applying") { s.save(apply: false) }.keyboardShortcut("s").disabled(
                !s.validation.isEmpty)
            Button("Refresh Windows") { s.refresh() }.keyboardShortcut("r")
            if s.draft.pages.count > 1 && s.current.configured {
                Divider()
                Button("Remove " + s.display.name + " from Layout") {
                    inspector = false
                    perform(morph) { s.removeDisplay() }
                }
            }
            if s.existing {
                Divider()
                Button("Delete Layout…", role: .destructive) { s.deleting = true }
            }
        } label: {
            CornerLabel(title: layoutTitle)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Layouts").accessibilityValue(layoutTitle).help("Open or manage layouts")
    }
    private var pages: some View {
        ZStack(alignment: .topLeading) {
            page(.arrange) { arrangeStep }
            page(.assign) { assignStep }
            page(.save) { saveStep }
        }
        .padding(.horizontal, 16).padding(.top, 4).frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
    }
    private func page<Content: View>(_ item: FlowStep, @ViewBuilder content: () -> Content) -> some View {
        let here = item == step
        let side = CGFloat(max(-1, min(1, item.rawValue - step.rawValue)))
        return content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .opacity(here ? 1 : 0).animation(here ? fadeIn : fadeOut, value: step)
            .offset(x: reduceMotion ? 0 : side * 28)
            .allowsHitTesting(here).disabled(!here).accessibilityHidden(!here)
    }

    private var arrangeStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                displayPicker
                Spacer(minLength: 8)
                HStack(spacing: 2) {
                    Button {
                        s.refresh()
                        if s.trusted && s.display.online { s.capture = true }
                    } label: {
                        ToolLabel(symbol: "viewfinder", caption: "Capture")
                    }
                    .buttonStyle(.plain).disabled(!s.trusted || !s.display.online)
                    .help("Capture windows on " + s.display.name)
                    Button {
                        s.refresh()
                    } label: {
                        ToolLabel(symbol: "arrow.clockwise")
                    }
                    .buttonStyle(.plain).help("Refresh windows  ⌘R").accessibilityLabel("Refresh")
                }
                .padding(.top, 10)
            }
            VStack(spacing: 8) {
                patternRow(Array(Pattern.allCases.prefix(4)))
                patternRow(Array(Pattern.allCases.dropFirst(4)))
            }
        }
    }
    @ViewBuilder private var displayPicker: some View {
        if s.targets.count > 2 {
            HStack(spacing: 12) {
                chip(s.display)
                Picker(
                    "Display",
                    selection: Binding(
                        get: { s.current.id },
                        set: { id in if let d = s.targets.first(where: { $0.id == id }) { pick(d) } })
                ) {
                    ForEach(s.targets) { d in Text(d.name + (d.online ? "" : " · Offline")).tag(d.id) }
                }
                .labelsHidden().frame(width: 160)
            }
        } else {
            HStack(alignment: .bottom, spacing: 16) {
                ForEach(s.targets) { d in chip(d) }
            }
        }
    }
    private func chip(_ d: Display) -> some View {
        let boxes = s.draft.pages.first(where: { $0.id == d.id })?.tiles.map(\.box) ?? []
        return DisplayChip(display: d, boxes: boxes, selected: d.id == s.current.id, space: space) { pick(d) }
    }
    private func patternRow(_ row: [Pattern]) -> some View {
        HStack(spacing: 8) {
            ForEach(row) { p in
                PatternCard(pattern: p, ratio: ratio(s.display), selected: s.current.pattern == p, space: space) {
                    perform(morph) { s.switchPattern(p) }
                }
            }
        }
    }

    @ViewBuilder private var assignStep: some View {
        if s.display.portrait {
            HStack(alignment: .top, spacing: 12) {
                board.frame(width: 160)
                tileList
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                board.frame(height: 104)
                tileList
            }
        }
    }
    private func icon(_ t: Tile) -> NSImage? {
        guard let ref = t.window, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ref.app)
        else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
    private func located(_ t: Tile) -> Candidate? {
        t.window.flatMap { resolve($0, in: s.choices) }.flatMap {
            owner($0.frame, s.displays) == s.current.id ? $0 : nil
        }
    }
    private var board: some View {
        let tiles = s.current.tiles
        return Board(
            boxes: tiles.map(\.box), icons: tiles.map(icon), apps: tiles.map { $0.window?.app ?? "" },
            selection: s.selected, space: space
        ) { i in
            perform(glide) { s.selected = i }
        }
        .aspectRatio(ratio(s.display), contentMode: .fit).padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(well, in: card(10))
        .accessibilityElement(children: .contain).accessibilityLabel("Layout preview")
    }
    private var tileList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(Array(s.current.tiles.enumerated()), id: \.element.id) { i, t in
                        tileRow(i, t).id(i)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize).onChange(of: s.selected) { _, i in proxy.scrollTo(i) }
        }
    }
    private func tileRow(_ i: Int, _ t: Tile) -> some View {
        let found = located(t)
        let missing = t.window != nil && t.window?.isBlankDia != true && found == nil
        let title =
            found?.label
            ?? (t.window?.isBlankDia == true ? "Blank Dia Tab" : t.window?.label ?? "Choose a window")
        let selected = s.selected == i
        return HStack(spacing: 4) {
            Button {
                perform(glide) { s.selected = i }
            } label: {
                NumberBadge(number: i + 1, selected: selected).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Select tile " + String(i + 1))
            .help("Select tile " + String(i + 1))
            windowMenu(i, t, found: found, missing: missing, title: title)
            if selected { inspectorButton(i).transition(.opacity) }
        }
        .padding(.horizontal, 2).frame(height: 32)
        .background {
            ZStack {
                card(8).fill(well)
                if selected {
                    card(8).fill(lamp.opacity(0.1)).overlay { card(8).strokeBorder(lamp.opacity(0.35), lineWidth: 1) }
                        .matchedGeometryEffect(id: "row", in: space)
                        .transaction { tx in if reduceMotion { tx.animation = nil } }
                }
            }
        }
        .overlay(alignment: .trailing) {
            if t.window != nil && !missing {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(lamp)
                    .padding(.trailing, selected ? 56 : 26).allowsHitTesting(false).accessibilityHidden(true)
                    .transition(arrival(reduceMotion, 0.3))
            }
        }
    }
    private func windowMenu(_ i: Int, _ t: Tile, found: Candidate?, missing: Bool, title: String) -> some View {
        Menu {
            Button {
                assignWindow(.blankDia, i)
            } label: {
                Label("Blank Dia Tab", systemImage: t.window?.isBlankDia == true ? "checkmark" : "plus.rectangle")
            }
            Button("Leave Empty") { assignWindow(nil, i) }
            Divider()
            ForEach(s.localChoices) { c in
                Button {
                    assignWindow(c.ref, i)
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
            Button("Refresh Windows") { s.refresh() }
        } label: {
            HStack(spacing: 8) {
                rowIcon(t, missing: missing)
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(t.window == nil ? faint : paper)
                Spacer(minLength: t.window != nil && !missing ? 20 : 4)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(faint).frame(width: 10).accessibilityHidden(true)
            }
            .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityLabel("Tile " + String(i + 1) + ", " + title)
        .help(missing ? "Closed or on another display · " + title : title)
    }
    @ViewBuilder private func rowIcon(_ t: Tile, missing: Bool) -> some View {
        if missing {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Color.orange)
                .frame(width: 16, height: 16)
        } else if let image = icon(t) {
            Image(nsImage: image).resizable().frame(width: 16, height: 16).accessibilityHidden(true)
        } else if t.window != nil {
            Image(systemName: "macwindow").font(.system(size: 11)).foregroundStyle(muted).frame(width: 16, height: 16)
        } else {
            card(4).strokeBorder(faint, style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(width: 16, height: 16)
        }
    }
    private func inspectorButton(_ i: Int) -> some View {
        Button {
            inspector.toggle()
        } label: {
            Image(systemName: "slider.horizontal.3").font(.system(size: 11, weight: .medium))
                .foregroundStyle(inspector ? lamp : muted).frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).popover(isPresented: $inspector, arrowEdge: .bottom) { inspectorBody }
        .help("Resize, split or remove tile " + String(i + 1)).accessibilityLabel("Adjust tile " + String(i + 1))
    }
    private var inspectorBody: some View {
        let tiles = s.current.tiles
        let box = tiles.indices.contains(s.selected) ? tiles[s.selected].box : CGRect.zero
        return VStack(alignment: .leading, spacing: 12) {
            Text("Tile " + String(s.selected + 1)).font(.system(size: 13, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                ForEach(0..<4, id: \.self) { i in
                    let value = [box.minX, box.minY, box.width, box.height][i] * 100
                    GridRow {
                        Text(["Left", "Top", "Width", "Height"][i]).foregroundStyle(muted)
                        TextField(
                            "",
                            value: Binding<Double>(
                                get: { Double(value) }, set: { v in perform(morph) { s.adjust(i, v) } }),
                            format: .number.precision(.fractionLength(0...1))
                        ).frame(width: 56)
                        Text("%").foregroundStyle(muted)
                        Stepper(
                            "", onIncrement: { perform(morph) { s.adjust(i, value + 1) } },
                            onDecrement: { perform(morph) { s.adjust(i, value - 1) } }
                        ).labelsHidden()
                    }
                }
            }
            Divider()
            HStack {
                Menu("Split") {
                    Button("Side by Side") { perform(morph) { s.split(false) } }.disabled(box.width < 0.15)
                    Button("Top and Bottom") { perform(morph) { s.split(true) } }.disabled(box.height < 0.15)
                }
                .fixedSize()
                Spacer()
                Button("Remove") {
                    var next = s.current.tiles
                    next.remove(at: s.selected)
                    inspector = false
                    perform(morph) { s.setTiles(next) }
                }
                .disabled(s.current.tiles.count < 2)
            }
        }
        .font(.system(size: 12)).padding(14).frame(width: 224)
    }

    private var saveStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                fieldLabel("Name")
                TextField(
                    "Layout name",
                    text: Binding(
                        get: { s.draft.name },
                        set: {
                            s.draft.name = String($0.prefix(52))
                            s.error = ""
                            s.changed = true
                        })
                )
                .textFieldStyle(.plain).font(.system(size: 15, weight: .semibold)).focused($renaming)
                .onSubmit { renaming = false }.accessibilityLabel("Layout name").help("Name this layout")
                .padding(.horizontal, 10).frame(height: 32).background(well, in: card(8))
                .overlay { card(8).strokeBorder(renaming ? lamp.opacity(0.7) : hairline, lineWidth: 1) }
                .animation(fade, value: renaming)
            }
            HStack(alignment: .top, spacing: 24) {
                shortcutPicker
                scope
            }
        }
    }
    private func fieldLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(muted).frame(height: 16)
    }
    private var shortcutPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                fieldLabel("Shortcut")
                Spacer()
                Text(s.draft.shortcut.isEmpty ? "None" : "⌃⌥⌘" + s.draft.shortcut)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(s.draft.shortcut.isEmpty ? faint : lamp).contentTransition(.opacity)
            }
            VStack(alignment: .leading, spacing: 4) {
                keyRow("QWERTYUIOP", indent: 0)
                keyRow("ASDFGHJKL", indent: 10)
                keyRow("ZXCVBNM", indent: 25)
                Keycap(
                    label: "No shortcut", width: 206, ring: true, mode: s.draft.shortcut.isEmpty ? .chosen : .free,
                    tip: "No shortcut"
                ) { setShortcut("") }
                .padding(.leading, 25)
            }
        }
        .frame(width: 296, alignment: .leading)
    }
    private func keyRow(_ letters: String, indent: CGFloat) -> some View {
        HStack(spacing: 4) {
            ForEach(letters.map { String($0) }, id: \.self) { key in
                Keycap(label: key, mode: keyMode(key), tip: keyHelp(key)) { setShortcut(key) }
                    .accessibilityLabel("Shortcut Control Option Command " + key)
            }
        }
        .padding(.leading, indent)
    }
    private func shortcutOwner(_ key: String) -> Layout? {
        s.layouts.first { $0.id != s.draft.id && $0.shortcut == key }
    }
    private func keyMode(_ key: String) -> Keycap.Mode {
        if s.draft.shortcut == key { return .chosen }
        if letterCodes[key] == nil { return .reserved }
        return shortcutOwner(key) == nil ? .free : .taken
    }
    private func keyHelp(_ key: String) -> String {
        if letterCodes[key] == nil { return "⌃⌥⌘J, K and L assign windows to columns" }
        if s.draft.shortcut == key { return "Remove ⌃⌥⌘" + key }
        if let other = shortcutOwner(key) { return "⌃⌥⌘" + key + " is used by " + other.name }
        return "⌃⌥⌘" + key
    }
    private var scope: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("Displays")
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(s.draft.pages.enumerated()), id: \.element.id) { i, page in
                    if page.configured || i == s.pageIndex { scopeRow(page) }
                }
            }
            if warning.isEmpty && s.multi && s.trusted {
                Toggle("All displays", isOn: $s.allDisplays.animation(fade)).toggleStyle(LampCheckbox())
                    .font(.system(size: 12)).help("Off applies only to " + s.display.name)
                    .padding(.top, 4).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func scopeRow(_ page: Page) -> some View {
        let d =
            s.targets.first(where: { $0.id == page.id })
            ?? Display(id: page.id, frame: CGRect(x: 0, y: 0, width: 16, height: 9), online: false)
        return ScopeRow(
            display: d, boxes: page.tiles.map(\.box), filled: page.tiles.map { $0.window != nil },
            current: page.id == s.current.id, included: s.applyTarget.pages.contains(where: { $0.id == page.id })
        ) { pick(d) }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(noteText).font(.system(size: 12)).foregroundStyle(s.error.isEmpty ? muted : Color.orange)
                .lineLimit(2).contentTransition(.opacity).animation(fade, value: noteText).help(noteText)
            if step == .assign && !s.trusted {
                Button("Allow Access…") { access() }.buttonStyle(.link).font(.system(size: 12, weight: .medium))
                    .help("Open Device Control and Data Access")
            }
            Spacer(minLength: 8)
            if step != .arrange {
                let back = FlowStep(rawValue: step.rawValue - 1) ?? .arrange
                QuietButton(title: "Back", tip: "Back to " + back.title) { go(back) }.transition(.opacity)
            }
            if step == .save && !s.trusted {
                PrimaryButton(title: "Allow Window Access…", lit: true, key: nil) { access() }
                    .help("Open Device Control and Data Access")
            } else {
                PrimaryButton(
                    title: step == .save ? "Apply" : "Next", lit: step == .save && ready,
                    key: KeyboardShortcut.defaultAction, action: advance
                )
                .disabled(step == .save && !ready).help(primaryHelp)
            }
        }
        .padding(.horizontal, 16).frame(height: 52)
    }
    private var noteText: String {
        if !s.error.isEmpty { return s.error }
        switch step {
        case .arrange:
            if !s.display.online { return s.display.name + " is offline." }
            return "Pick a pattern, or capture the windows on " + s.display.name + "."
        case .assign:
            if !s.trusted { return "Window access is off." }
            let tiles = s.current.tiles
            if let i = tiles.firstIndex(where: { $0.window?.isBlankDia == false && located($0) == nil }) {
                return "Tile " + String(i + 1) + "’s window is closed or on another display."
            }
            if s.localChoices.isEmpty { return "No windows on " + s.display.name + ". Open one, then press ⌘R." }
            let filled = tiles.filter { $0.window != nil }.count
            if filled == 0 { return "Choose a window for at least one tile." }
            return String(filled) + " of " + String(tiles.count) + " tiles have a window."
        case .save:
            if !warning.isEmpty { return warning }
            if !s.trusted { return "Allow window access to apply layouts." }
            if s.draft.count == 0 { return "Choose a window on Assign to enable Apply." }
            if !s.applyAll && !s.current.configured {
                return "Choose a window on " + s.display.name + ", or tick All displays."
            }
            if !ready { return "Connect a display this layout uses to apply it." }
            if s.applyAll { return "Apply saves and arranges every display." }
            return "Apply saves and arranges " + s.display.name + "."
        }
    }
    private var primaryHelp: String {
        switch step {
        case .arrange: return "Continue to Assign"
        case .assign: return "Continue to Save"
        case .save:
            if s.draft.count == 0 { return "Choose a window to enable Apply" }
            return s.applyAll ? "Save and apply all displays" : "Save and apply to " + s.display.name + " only"
        }
    }
}

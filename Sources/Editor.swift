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
struct Diagram: View {
    let boxes: [CGRect]
    var selection: Int? = nil
    var miniature = false
    var glyph = Color.primary
    var names: [String] = []
    var choose: ((Int) -> Void)? = nil
    var body: some View {
        GeometryReader { g in
            ForEach(Array(boxes.indices), id: \.self) { i in
                let b = boxes[i]
                let gap: CGFloat = miniature ? 1.8 : 5
                let w = max(1, g.size.width * b.width - gap)
                let h = max(1, g.size.height * b.height - gap)
                let active = selection == i
                ZStack {
                    RoundedRectangle(cornerRadius: miniature ? 2 : 8).fill(
                        miniature ? glyph : (active ? accent.opacity(0.15) : Color.white.opacity(0.045)))
                    if !miniature {
                        RoundedRectangle(cornerRadius: 8).stroke(
                            active ? accent : Color.white.opacity(0.18), lineWidth: active ? 1.5 : 1)
                        if w > 18 && h > 18 {
                            VStack(spacing: 4) {
                                Text("\(i+1)").font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(active ? ink : muted).frame(width: 24, height: 24)
                                    .background(active ? accent : Color.white.opacity(0.09), in: Circle())
                                if h > 52 && w > 48 && i < names.count && !names[i].isEmpty {
                                    Text(names[i]).foregroundStyle(muted).font(.caption).lineLimit(1)
                                        .truncationMode(.tail).padding(.horizontal, 4)
                                }
                            }
                        }
                    }
                }.frame(width: w, height: h).contentShape(Rectangle()).onTapGesture { choose?(i) }
                    .position(x: b.midX * g.size.width, y: b.midY * g.size.height)
            }
        }
    }
}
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
        VStack(alignment: .leading, spacing: 14) {
            Text("Capture \(s.display.name)").font(.title2.bold())
            Text(
                "Select the windows to remember at their current sizes and positions. This replaces the tiles on this display."
            ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if candidates.isEmpty {
                Text("No resizable windows found. Open a window on this display and refresh.").frame(
                    maxWidth: .infinity, minHeight: 140)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(candidates) { c in
                            Toggle(
                                isOn: Binding(
                                    get: { s.checked.contains(c.id) },
                                    set: { if $0 { s.checked.insert(c.id) } else { s.checked.remove(c.id) } })
                            ) {
                                HStack {
                                    Text(c.label).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text("\(Int(c.frame.width)) × \(Int(c.frame.height))").monospacedDigit()
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }.help(c.label)
                        }
                    }.padding(12)
                }.frame(height: 235).background(
                    Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            }
            HStack {
                Button("Refresh") {
                    s.refresh()
                    s.checked.removeAll()
                }
                Spacer()
                Button("Cancel") { s.capture = false }.keyboardShortcut(.cancelAction)
                Button("Capture \(s.checked.count)") {
                    s.captureWindows(candidates.filter { s.checked.contains($0.id) })
                }.disabled(s.checked.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 530)
    }
}
private typealias LocalState = SwiftUI.State<Bool>
private let ink = Color(red: 0.094, green: 0.098, blue: 0.113)
private let accent = Color(red: 0.65, green: 0.64, blue: 1)
private let soft = Color.white.opacity(0.055)
private let muted = Color.white.opacity(0.62)

private struct ToolIcon: View {
    let symbol: String
    var caption: String = ""
    @LocalState private var hover = false
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).accessibilityHidden(
                !caption.isEmpty)
            if !caption.isEmpty {
                Text(caption).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
            }
        }
        .foregroundStyle(hover ? Color.white : muted)
        .padding(.horizontal, caption.isEmpty ? 6 : 9).frame(minWidth: 29, minHeight: 29)
        .background(hover ? soft : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        .fixedSize().contentShape(Rectangle()).onHover { hover = $0 }
    }
}
private struct Preset: View {
    let pattern: Pattern
    let selected: Bool
    @LocalState private var hover = false
    var body: some View {
        Diagram(
            boxes: pattern.boxes, miniature: true,
            glyph: selected ? accent : Color.white.opacity(hover ? 0.96 : 0.54)
        )
        .frame(width: 26, height: 17)
        .frame(maxWidth: .infinity, minHeight: 34)
        .background(
            selected ? accent.opacity(0.16) : (hover ? soft : Color.clear),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .accessibilityElement(children: .ignore).accessibilityLabel(pattern.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
struct StudioView: View {
    @ObservedObject var s: Studio
    @FocusState private var renaming: Bool
    @LocalState private var inspector = false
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
    private func newLayout() {
        s.load(Studio.blank(s.display.online ? s.display : s.displays[0]))
    }
    private var title: some View {
        HStack(spacing: 8) {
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
                Button("Rename") { renaming = true }
                Button("Duplicate") { s.load(s.draft, copy: true) }.disabled(!s.existing)
                Button("Save Without Applying") { s.save(apply: false) }.keyboardShortcut("s").disabled(
                    !s.validation.isEmpty)
                if s.existing {
                    Divider()
                    Button("Delete Layout…", role: .destructive) { s.deleting = true }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.stack.3d.up").font(.system(size: 16, weight: .medium))
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                        .accessibilityHidden(true)
                }.foregroundStyle(accent).frame(width: 42, height: 32).contentShape(Rectangle())
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel(
                "Layouts"
            ).help("Open or manage layouts")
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
            .textFieldStyle(.plain).font(.system(size: 20, weight: .semibold)).focused($renaming)
            .accessibilityLabel("Layout name").help("Click to rename").onSubmit { renaming = false }
            .frame(minWidth: 112, maxWidth: .infinity, alignment: .leading)
            Button(action: newLayout) { ToolIcon(symbol: "plus") }.buttonStyle(.plain).accessibilityLabel(
                "New Layout"
            ).help("New layout  ⌘N")
            Divider().frame(height: 19).padding(.horizontal, 4)
            displayPicker
        }
    }
    @ViewBuilder private var displayPicker: some View {
        if s.targets.count > 2 {
            Picker(
                "Display",
                selection: Binding(
                    get: { s.current.id },
                    set: { id in if let d = s.targets.first(where: { $0.id == id }) { s.pick(d) } })
            ) {
                ForEach(s.targets) { d in Text(d.name + (d.online ? "" : " · Offline")).tag(d.id) }
            }.labelsHidden().frame(width: 175)
        } else {
            HStack(spacing: 2) {
                ForEach(s.targets) { d in
                    let selected = d.id == s.current.id
                    Button {
                        s.pick(d)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: d.portrait ? "rectangle.portrait" : "display")
                            Text(d.name).lineLimit(1)
                            if !d.online { Image(systemName: "bolt.slash") }
                        }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 11).frame(height: 28)
                            .foregroundStyle(selected ? Color.white : muted)
                            .background(
                                selected ? Color.white.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(d.online ? "Edit " + d.name : "Display disconnected")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(3).background(Color.black.opacity(0.23), in: RoundedRectangle(cornerRadius: 10))
        }
    }
    private var toolbar: some View {
        HStack(spacing: 4) {
            ForEach(Pattern.allCases) { p in
                Button {
                    s.switchPattern(p)
                } label: {
                    Preset(pattern: p, selected: s.current.pattern == p)
                }
                .buttonStyle(.plain).help(p.rawValue).accessibilityLabel(p.rawValue)
            }
            Divider().frame(height: 18).padding(.horizontal, 9)
            Button {
                s.refresh()
                if s.trusted && s.display.online { s.capture = true }
            } label: {
                ToolIcon(symbol: "viewfinder", caption: "Capture")
            }
            .buttonStyle(.plain).help("Capture windows on " + s.display.name).disabled(
                !s.trusted || !s.display.online)
            Button {
                s.refresh()
            } label: {
                ToolIcon(symbol: "arrow.clockwise")
            }.buttonStyle(.plain).keyboardShortcut("r").help("Refresh windows  ⌘R").accessibilityLabel(
                "Refresh")
        }
    }
    private func name(_ tile: Tile) -> String {
        guard let ref = tile.window else { return "" }
        if ref.isBlankDia { return "New tab" }
        return (resolve(ref, in: s.choices)?.ref ?? ref).name
    }
    private var preview: some View {
        let ratio = s.display.frame.width / max(1, s.display.frame.height)
        return Diagram(
            boxes: s.current.tiles.map(\.box), selection: s.selected, names: s.current.tiles.map(name),
            choose: { s.selected = $0 }
        )
        .aspectRatio(ratio, contentMode: .fit).padding(14).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.21), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.055)))
        .accessibilityLabel("Layout preview")
    }
    private func tileRow(_ i: Int, _ t: Tile) -> some View {
        let found = t.window.flatMap { resolve($0, in: s.choices) }.flatMap {
            owner($0.frame, s.displays) == s.current.id ? $0 : nil
        }
        let missing = t.window != nil && t.window?.isBlankDia != true && found == nil
        let title =
            found?.label
            ?? (t.window?.isBlankDia == true ? "Blank Dia Tab" : t.window?.label ?? "Choose window")
        let selected = s.selected == i
        return HStack(spacing: 7) {
            Button {
                s.selected = i
            } label: {
                Text(String(i + 1)).font(.system(size: 12, weight: .semibold, design: .rounded))
                    .frame(width: 23, height: 23).foregroundStyle(selected ? ink : muted)
                    .background(selected ? accent : Color.white.opacity(0.09), in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("Select tile " + String(i + 1)).help(
                "Select tile " + String(i + 1))
            Menu {
                Button {
                    s.assign(.blankDia, i)
                } label: {
                    Label(
                        "Blank Dia Tab",
                        systemImage: t.window?.isBlankDia == true ? "checkmark" : "plus.rectangle")
                }
                Button("Leave Empty") { s.assign(nil, i) }
                Divider()
                ForEach(s.localChoices) { c in
                    Button {
                        s.assign(c.ref, i)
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
                HStack(spacing: 7) {
                    if missing {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else if let ref = t.window,
                        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ref.app)
                    {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(
                            width: 17, height: 17
                        ).accessibilityHidden(true)
                    }
                    Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(t.window == nil ? muted : Color.white)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(muted).accessibilityHidden(true)
                }.padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 37, alignment: .leading)
                    .contentShape(Rectangle())
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel(
                "Tile " + String(i + 1) + ", " + title
            ).help(missing ? "Closed or on another display · " + title : title)
        }.padding(.horizontal, 10).frame(height: 42)
            .background(selected ? accent.opacity(0.10) : soft, in: RoundedRectangle(cornerRadius: 10))
    }
    private var board: some View {
        GeometryReader { g in
            HStack(spacing: 18) {
                preview.frame(width: floor(g.size.width * 0.48))
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 7) {
                            ForEach(Array(s.current.tiles.enumerated()), id: \.element.id) { i, t in
                                tileRow(i, t).id(i)
                            }
                        }.frame(minHeight: g.size.height, alignment: .center)
                    }.scrollBounceBehavior(.basedOnSize).onChange(of: s.selected) { _, i in proxy.scrollTo(i)
                    }
                }
            }
        }.frame(minHeight: 191)
    }
    private var inspectorBody: some View {
        let box = s.current.tiles[s.selected].box
        return VStack(alignment: .leading, spacing: 14) {
            Text("Tile " + String(s.selected + 1)).font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                ForEach(0..<4, id: \.self) { i in
                    let value = [box.minX, box.minY, box.width, box.height][i] * 100
                    GridRow {
                        Text(["Left", "Top", "Width", "Height"][i]).foregroundStyle(.secondary)
                        TextField(
                            "", value: Binding<Double>(get: { Double(value) }, set: { s.adjust(i, $0) }),
                            format: .number.precision(.fractionLength(0...1))
                        ).frame(width: 70)
                        Text("%")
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
                    Button("Side by Side") { s.split(false) }.disabled(box.width < 0.15)
                    Button("Top and Bottom") { s.split(true) }.disabled(box.height < 0.15)
                }
                Button("Remove") {
                    var tiles = s.current.tiles
                    tiles.remove(at: s.selected)
                    s.setTiles(tiles)
                    inspector = false
                }.disabled(s.current.tiles.count < 2)
            }
        }.padding(18).frame(width: 238)
    }
    private var shortcuts: some View {
        Menu {
            Picker(
                "Shortcut",
                selection: Binding(
                    get: { s.draft.shortcut },
                    set: {
                        s.draft.shortcut = $0
                        s.error = ""
                        s.changed = true
                    })
            ) {
                Text("No shortcut").tag("")
                ForEach(letterCodes.keys.sorted(), id: \.self) { key in
                    Text("⌃⌥⌘ " + key).tag(key).disabled(
                        s.layouts.contains { $0.id != s.draft.id && $0.shortcut == key })
                }
            }.pickerStyle(.inline)
        } label: {
            ToolIcon(
                symbol: "keyboard", caption: s.draft.shortcut.isEmpty ? "Shortcut" : "⌃⌥⌘ " + s.draft.shortcut
            )
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Set layout shortcut")
    }
    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                inspector.toggle()
            } label: {
                ToolIcon(symbol: "slider.horizontal.3", caption: "Tile " + String(s.selected + 1))
            }
            .buttonStyle(.plain).popover(isPresented: $inspector, arrowEdge: .top) { inspectorBody }
            .help("Resize, split or remove the selected tile")
            shortcuts
            if s.draft.pages.count > 1 && s.current.configured {
                Menu {
                    Button("Remove " + s.display.name + " from Layout") { s.removeDisplay() }
                } label: {
                    ToolIcon(symbol: "ellipsis")
                }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
                    .accessibilityLabel("Display options")
            }
            Spacer(minLength: 4)
            if !warning.isEmpty {
                Text(warning).foregroundStyle(s.error.isEmpty ? muted : Color.orange).font(.callout)
                    .lineLimit(2).help(warning)
            } else if s.multi && s.trusted {
                Toggle("All displays", isOn: $s.allDisplays).toggleStyle(.checkbox).font(.callout).help(
                    "Off applies only to " + s.display.name)
            }
            if !s.trusted {
                Button("Allow window access…") { access() }.controlSize(.large).help(
                    "Open Device Control and Data Access")
            } else {
                Button {
                    s.save(apply: true)
                } label: {
                    Text("Apply").font(.system(size: 13, weight: .semibold)).frame(width: 86, height: 33)
                        .foregroundStyle(ready ? ink : Color.white.opacity(0.43))
                        .background(
                            ready ? accent : Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 9)
                        )
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).keyboardShortcut(.defaultAction).disabled(!ready)
                    .help(
                        s.draft.count == 0
                            ? "Choose a window to enable Apply"
                            : (s.applyAll
                                ? "Save and apply all displays"
                                : "Save and apply to " + s.display.name + " only"))
            }
        }.frame(height: 35)
    }
    var body: some View {
        VStack(spacing: 14) {
            title
            Divider()
            toolbar
            board
            footer
        }.padding(.horizontal, 20).padding(.vertical, 16)
            .frame(minWidth: 626, minHeight: 402)
            .background(ink).preferredColorScheme(.dark).tint(accent)
            .sheet(isPresented: $s.capture) { CaptureView(s: s) }
            .alert("Delete “\(s.draft.name)”?", isPresented: $s.deleting) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { s.remove() }
            } message: {
                Text("Your windows will stay open.")
            }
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

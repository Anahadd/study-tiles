import Cocoa
import SwiftUI

let wide = "Ultrawide"
let vertical = "Vertical"
let diaID = "company.thebrowser.dia"
#if STUDIO_TESTS || SCREENSHOTS
    let testing = true
#else
    let testing = CommandLine.arguments.contains("--demo")
#endif
let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Application Support/Study Tiles Community")
let saveURL =
    testing
    ? FileManager.default.temporaryDirectory.appendingPathComponent(
        "study-tiles-demo-" + UUID().uuidString + ".json") : directory.appendingPathComponent("Layouts.json")

struct Display: Identifiable {
    var id: String
    var frame: CGRect
    var online: Bool = true
    var portrait: Bool { frame.height > frame.width }
    var name: String {
        if id == wide { return "Ultrawide" }
        if id == vertical || (id.isEmpty && portrait) { return "Vertical" }
        if id.isEmpty { return "Display" }
        return id
    }
    static func available() -> [Display] {
        if testing {
            return [
                Display(id: wide, frame: CGRect(x: 0, y: 0, width: 3440, height: 1440)),
                Display(id: vertical, frame: CGRect(x: -1440, y: -500, width: 1440, height: 2560)),
            ]
        }
        let screens = NSScreen.screens
        let top = screens.first?.frame.maxY ?? 0
        var result = [(Int, Display)]()
        for (i, screen) in screens.enumerated().sorted(by: { a, b in
            (a.element.frame.minX, -a.element.frame.maxY) < (b.element.frame.minX, -b.element.frame.maxY)
        }) {
            let r = screen.visibleFrame
            let name =
                screen.localizedName.isEmpty
                ? (r.height > r.width ? vertical : "Display") : screen.localizedName
            var id = name
            var n = 1
            while result.contains(where: { $0.1.id == id }) {
                n += 1
                id = name + " (\(n))"
            }
            let frame = CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
            result.append((i, Display(id: id, frame: frame)))
        }
        if result.isEmpty {
            return [Display(id: "Display", frame: CGRect(x: 0, y: 0, width: 16, height: 9), online: false)]
        }
        return result.sorted { $0.0 < $1.0 }.map { $0.1 }
    }
}
struct WindowRef: Codable, Equatable {
    var app: String
    var name: String
    var key: String
    var title: String
    var hint: String = ""
    static let blankDia = WindowRef(
        app: diaID, name: "Dia", key: "", title: "Blank Dia Tab", hint: "create:dia")
    var isBlankDia: Bool { app == diaID && hint == "create:dia" }
    var label: String { title.isEmpty ? name : "\(name)  ·  \(title)" }
    func matches(_ other: WindowRef) -> Bool {
        app == other.app && (key.isEmpty || other.key.isEmpty ? self == other : key == other.key)
    }
}
struct Tile: Codable, Identifiable {
    var id = UUID()
    var box: CGRect
    var window: WindowRef?
    func absolute(in r: CGRect) -> CGRect {
        let x = (r.minX + box.minX * r.width).rounded()
        let y = (r.minY + box.minY * r.height).rounded()
        return CGRect(
            x: x, y: y, width: (r.minX + box.maxX * r.width).rounded() - x,
            height: (r.minY + box.maxY * r.height).rounded() - y)
    }
    static func capture(_ frame: CGRect, in r: CGRect, window: WindowRef) -> Tile? {
        let f = frame.intersection(r)
        guard f.width > 40 && f.height > 40 else { return nil }
        return Tile(
            box: CGRect(
                x: (f.minX - r.minX) / r.width, y: (f.minY - r.minY) / r.height, width: f.width / r.width,
                height: f.height / r.height), window: window)
    }
}
enum Pattern: String, CaseIterable, Identifiable {
    case full = "Fill"
    case halves = "Halves"
    case thirds = "Thirds"
    case study = "Study"
    case twoRows = "Stack"
    case threeRows = "Rows"
    case grid = "Grid"
    case reading = "Sidebar"
    var id: String { rawValue }
    var boxes: [CGRect] {
        func strips(_ cuts: [Double], rows: Bool = false) -> [CGRect] {
            zip(cuts, cuts.dropFirst()).map { a, b in
                rows
                    ? CGRect(x: 0, y: a, width: 1, height: b - a)
                    : CGRect(x: a, y: 0, width: b - a, height: 1)
            }
        }
        switch self {
        case .full: return strips([0, 1])
        case .halves: return strips([0, 0.5, 1])
        case .thirds: return strips([0, 1.0 / 3, 2.0 / 3, 1])
        case .study: return strips([0, 0.25, 0.75, 1])
        case .twoRows: return strips([0, 0.5, 1], rows: true)
        case .threeRows: return strips([0, 1.0 / 3, 2.0 / 3, 1], rows: true)
        case .grid:
            return [0, 0.5].flatMap { y in [0, 0.5].map { x in CGRect(x: x, y: y, width: 0.5, height: 0.5) } }
        case .reading:
            return [
                CGRect(x: 0, y: 0, width: 0.65, height: 1), CGRect(x: 0.65, y: 0, width: 0.35, height: 0.5),
                CGRect(x: 0.65, y: 0.5, width: 0.35, height: 0.5),
            ]
        }
    }
    func tiles(_ old: [Tile] = []) -> [Tile] {
        boxes.enumerated().map { i, b in Tile(box: b, window: old.indices.contains(i) ? old[i].window : nil) }
    }
}
struct Page: Codable, Identifiable {
    var id: String
    var tiles: [Tile]
    var configured: Bool { tiles.contains { $0.window != nil } }
    var pattern: Pattern? { Pattern.allCases.first { $0.boxes == tiles.map(\.box) } }
}
struct Layout: Codable, Identifiable {
    var id = UUID()
    var name: String
    var shortcut: String = ""
    var pages: [Page]
    var count: Int { pages.flatMap(\.tiles).compactMap(\.window).count }
    static func nextName(_ layouts: [Layout]) -> String {
        let names = Set(layouts.map { $0.cleanName.lowercased() })
        var n = 1
        while names.contains("layout " + String(n)) { n += 1 }
        return "Layout " + String(n)
    }
    func connected(_ displays: [Display]) -> Layout {
        var l = self
        let portrait = displays.filter { $0.online && $0.portrait }
        if portrait.count == 1, let id = portrait.first?.id, !pages.contains(where: { $0.id == id }),
            let i = pages.firstIndex(where: { $0.id == vertical || $0.id.isEmpty })
        {
            l.pages[i].id = id
        }
        return l
    }
    func scoped(to display: String? = nil) -> Layout {
        var result = self
        result.pages = pages.filter { p in p.configured && (display == nil || display == p.id) }
        return result
    }
    var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}
func persist(_ layouts: [Layout], to url: URL = saveURL) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let data = try JSONEncoder().encode(layouts)
    try data.write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}
func loadLayouts(from url: URL = saveURL) throws -> [Layout] {
    if !FileManager.default.fileExists(atPath: url.path) { return [] }
    let layouts = try JSONDecoder().decode([Layout].self, from: Data(contentsOf: url))
    for layout in layouts {
        guard !layout.pages.isEmpty,
            layout.pages.allSatisfy({ p in
                !p.tiles.isEmpty
                    && p.tiles.allSatisfy {
                        $0.box.width > 0 && $0.box.height > 0 && $0.box.minX >= 0 && $0.box.minY >= 0
                            && $0.box.maxX <= 1.0001 && $0.box.maxY <= 1.0001
                    }
            })
        else { throw CocoaError(.fileReadCorruptFile) }
    }
    return layouts
}
let letterCodes: [String: Int] = [
    "A": 0, "S": 1, "D": 2, "F": 3, "G": 5, "H": 4, "Q": 12, "W": 13, "E": 14, "R": 15, "T": 17, "Y": 16,
    "U": 32, "I": 34, "O": 31, "P": 35, "Z": 6, "X": 7, "C": 8, "V": 9, "B": 11, "N": 45, "M": 46,
]
func verifyModels() throws {
    let sample = WindowRef(app: diaID, name: "Dia", key: "unique", title: "New Tab")
    for area in [
        CGRect(x: -1440, y: -560, width: 1440, height: 2475), CGRect(x: 0, y: 30, width: 3440, height: 1355),
        CGRect(x: 3440, y: 130, width: 1440, height: 2475),
    ] {
        for p in Pattern.allCases {
            let boxes = p.tiles().map { $0.absolute(in: area) }
            var sum: CGFloat = 0
            for (i, r) in boxes.enumerated() {
                precondition(area.contains(r))
                let tile = Tile.capture(r, in: area, window: sample)!
                precondition(tile.absolute(in: area) == r)
                precondition(
                    !boxes.prefix(i).contains {
                        r.intersection($0).width > 0 && r.intersection($0).height > 0
                    })
                sum += r.width * r.height
            }
            precondition(sum == area.width * area.height)
        }
    }
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temp) }
    var example = Layout(
        name: "Test", shortcut: "S",
        pages: [
            Page(id: wide, tiles: Pattern.study.tiles()), Page(id: vertical, tiles: Pattern.twoRows.tiles()),
        ])
    example.pages[1].tiles[0].window = sample
    example.pages[0].tiles[0].window = .blankDia
    example.pages[0].tiles[1].window = .blankDia
    try persist([example], to: temp)
    let out = try loadLayouts(from: temp)
    precondition(out[0].pages[1].tiles[0].window == sample && out[0].count == 3 && out[0].shortcut == "S")
    let blanks = out[0].pages[0].tiles.compactMap(\.window)
    precondition(blanks == [.blankDia, .blankDia] && !same(blanks[0], blanks[1]))
    let existing = Candidate(id: UUID(), ref: sample, frame: .zero, element: nil, label: "New Tab")
    precondition(
        resolve(.blankDia, in: [existing]) == nil && resolve(sample, in: [existing])?.id == existing.id)
    let single = example.scoped(to: vertical)
    precondition(single.pages.count == 1 && single.count == 1 && single.pages[0].id == vertical)
    precondition(example.scoped(to: wide).count == 2 && example.scoped().count == 3)
    var numbered = example
    numbered.name = "layout 1"
    precondition(
        Layout.nextName([example]) == "Layout 1" && Layout.nextName([example, numbered]) == "Layout 2")
    numbered.pages[0].tiles = Pattern.study.tiles()
    precondition(numbered.scoped().pages.count == 1 && numbered.scoped(to: wide).pages.isEmpty)
    let screens = [
        Display(id: wide, frame: CGRect(x: 0, y: 0, width: 3440, height: 1385)),
        Display(id: "", frame: CGRect(x: -1440, y: -500, width: 1440, height: 2560)),
    ]
    precondition(example.connected(screens).scoped(to: "").count == 1)
    precondition(screens[1].name == "Vertical")
    precondition(owner(CGRect(x: -800, y: 0, width: 900, height: 800), screens) == "")
    precondition(owner(CGRect(x: -20, y: 0, width: 900, height: 800), screens) == wide)
    precondition(example.scoped(to: "").pages.isEmpty)
    print("Display isolation, blank monitor names, empty pages and automatic numbering passed")
    precondition(Set(letterCodes.values).count == letterCodes.count)
    print("8 patterns on 3 screen geometries, capture, coordinates, shortcuts and persistence passed")
}

import Carbon
import Cocoa
import SwiftUI

typealias Win = AXUIElement
func attr<T>(_ w: Win, _ key: String) -> T? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(w, key as CFString, &v) == .success else { return nil }
    return v as? T
}
func rect(_ w: Win) -> CGRect? {
    guard let p: AXValue = attr(w, "AXPosition"), let s: AXValue = attr(w, "AXSize") else { return nil }
    var pos = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(p, .cgPoint, &pos), AXValueGetValue(s, .cgSize, &size) else { return nil }
    return CGRect(origin: pos, size: size)
}
func move(_ w: Win, _ r: CGRect) {
    var p = r.origin
    var s = r.size
    let pos = AXValueCreate(.cgPoint, &p)!
    let size = AXValueCreate(.cgSize, &s)!
    AXUIElementSetAttributeValue(w, "AXSize" as CFString, size)
    AXUIElementSetAttributeValue(w, "AXPosition" as CFString, pos)
    AXUIElementSetAttributeValue(w, "AXSize" as CFString, size)
    AXUIElementPerformAction(w, "AXRaise" as CFString)
}
struct Item {
    let w: Win, id: String, title: String
}
func windows() -> [Item] {
    var items = [Item]()
    for a in NSWorkspace.shared.runningApplications
    where a.activationPolicy == .regular && !a.isHidden
        && a.processIdentifier != ProcessInfo.processInfo.processIdentifier
    {
        let app = AXUIElementCreateApplication(a.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.3)
        let ws: [Win] = attr(app, "AXWindows") ?? []
        for w in ws {
            var can = DarwinBoolean(false)
            guard (attr(w, "AXSubrole") as String?) == "AXStandardWindow", !(attr(w, "AXMinimized") ?? false),
                !(attr(w, "AXFullScreen") ?? false),
                AXUIElementIsAttributeSettable(w, "AXSize" as CFString, &can) == .success, can.boolValue,
                rect(w) != nil
            else { continue }
            items.append(
                Item(w: w, id: a.bundleIdentifier ?? "", title: (attr(w, "AXTitle") ?? "").lowercased()))
        }
    }
    return items
}
let labels = [
    "Undo last layout", "Study   ·   25 / 50 / 25", "Equal thirds", "Wide left   ·   50 / 25 / 25",
    "Wide right   ·   25 / 25 / 50", "Left + centre   ·   ⅓ / ⅔", "Centre + right   ·   ⅔ / ⅓",
    "Left + right   ·   halves", "Focus   ·   maximize active window", "Left + centre   ·   halves",
]
let cuts: [[CGFloat]] = [
    [], [0, 0.25, 0.75, 1], [0, 1 / 3, 2 / 3, 1], [0, 0.5, 0.75, 1], [0, 0.25, 0.5, 1], [0, 1 / 3, 1],
    [0, 2 / 3, 1], [0, 0.5, 1], [0, 1], [0, 0.5, 1],
]
let slots = [
    [Int](), [0, 1, 2], [0, 1, 2], [0, 1, 2], [0, 1, 2], [0, 1], [1, 2], [0, 2], [3], [0, 1],
]
func frames(_ a: CGRect, _ n: Int) -> [CGRect] {
    let xs = cuts[n].map { (a.minX + a.width * $0).rounded() }
    return zip(xs, xs.dropFirst()).map { CGRect(x: $0, y: a.minY, width: $1 - $0, height: a.height) }
}
if CommandLine.arguments.contains("--test") {
    try! verifyModels()
    for n in 1...9 {
        let f = frames(CGRect(x: 0, y: 30, width: 3440, height: 1355), n)
        precondition(
            f.count == slots[n].count && f.last!.maxX == 3440 && f.first!.minX == 0
                && f.allSatisfy { $0.width >= 860 })
    }
    print("9 layouts passed")
    exit(0)
}
let app = NSApplication.shared

let bar = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
if testing { bar.isVisible = false }
var pins = [Int: Win]()
var undo = [(Win, CGRect)]()
func alert(_ text: String) {
    let a = NSAlert()
    a.messageText = "Study Tiles"
    a.informativeText = text
    app.activate(ignoringOtherApps: true)
    a.runModal()
}
func access() {
    guard !testing, !AXIsProcessTrusted() else { return }
    NSWorkspace.shared.open(
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
}
let dia = diaID
func ident(_ w: Win) -> String { attr(w, "AXIdentifier") ?? "" }
let defaults = UserDefaults.standard
let initial = Array(repeating: "", count: 3)
var saved = defaults.stringArray(forKey: "DiaWindows").flatMap { $0.count == 3 ? $0 : nil } ?? initial
func remember(_ i: Int, _ w: Win) {
    let key = ident(w)
    if !key.isEmpty {
        for j in 0...2 where saved[j] == key { saved[j] = "" }
        saved[i] = key
        defaults.set(saved, forKey: "DiaWindows")
    }
    pins[i] = w
}
func run(_ n: Int) {

    if testing { return }
    if n == 14 {
        pins.removeAll()
        saved = ["", "", ""]
        defaults.set(saved, forKey: "DiaWindows")
        return
    }
    if n == 15 {
        access()
        return
    }
    guard AXIsProcessTrusted() else {
        showAccess()
        return
    }
    if n == 0 {
        position(undo)
        undo = []
        return
    }
    guard let screen = NSScreen.screens.max(by: { $0.visibleFrame.width < $1.visibleFrame.width }),
        let primary = NSScreen.screens.first
    else {
        alert("Connect a display first.")
        return
    }
    let v = screen.visibleFrame
    let area = CGRect(x: v.minX, y: primary.frame.maxY - v.maxY, width: v.width, height: v.height)
    let front = NSWorkspace.shared.frontmostApplication
    let all = windows()
    var active: Win?
    if let f = front { active = attr(AXUIElementCreateApplication(f.processIdentifier), "AXFocusedWindow") }
    if n >= 10 || n == 8 {
        guard let w = active, all.contains(where: { CFEqual(w, $0.w) }) else {
            alert("Select a regular, resizable window outside full screen first.")
            return
        }
        if n >= 10 {
            pins = pins.filter { !CFEqual($0.value, w) }
            remember(n - 10, w)
            return
        }
        undo = [(w, rect(w) ?? area)]
        position([(w, area)])
        return
    }
    var chosen = [Int: Win]()
    for (i, w) in pins where all.contains(where: { CFEqual($0.w, w) }) { chosen[i] = w }
    func pick(_ i: Int, _ matches: (Item) -> Bool) {
        if chosen[i] != nil { return }
        if let found = all.first(where: { item in
            matches(item) && !chosen.values.contains(where: { CFEqual($0, item.w) })
        }) {
            chosen[i] = found.w
        }
    }
    for i in 0...2 where !saved[i].isEmpty { pick(i) { $0.id == dia && ident($0.w) == saved[i] } }
    pick(0) { $0.id == dia && $0.title.contains("chatgpt") }
    pick(1) {
        $0.id == dia
            && ($0.title.contains("learn") || $0.title.contains("brightspace") || $0.title.contains("lecture")
                || $0.title.contains("google slides") || $0.title.contains(".pdf"))
    }
    pick(2) { $0.id == dia && ($0.title.hasSuffix("new tab") || $0.title.isEmpty) }
    pick(2) { $0.id == dia }
    for (i, w) in chosen { remember(i, w) }
    print("Matched columns", chosen.keys.sorted(), "Dia windows", all.filter { $0.id == dia }.count)
    fflush(stdout)
    let targets = slots[n].compactMap { chosen[$0] }
    guard targets.count == slots[n].count else {
        alert(
            "Assign a regular window to each column with ⌃⌥⌘J (left), ⌃⌥⌘K (centre) or ⌃⌥⌘L (right). Use a separate window for each tab."
        )
        return
    }
    let pairs = Array(zip(targets, frames(area, n)))
    undo = targets.compactMap { w in rect(w).map { (w, $0) } }
    position(pairs)
    if let browser = NSRunningApplication.runningApplications(withBundleIdentifier: dia).first,
        targets.allSatisfy({ w in all.contains { $0.id == dia && CFEqual($0.w, w) } })
    {
        browser.activate(options: [])
    }
    for (w, _) in pairs { AXUIElementPerformAction(w, "AXRaise" as CFString) }
    if let w = chosen[1], slots[n].contains(1) { AXUIElementPerformAction(w, "AXRaise" as CFString) }
}
var library = [Layout]()
var loadIssue = ""
do { library = try loadLayouts() } catch { loadIssue = error.localizedDescription }
var editorWindow: NSWindow?
var studio: Studio?
let menu = NSMenu()
var registrations = [Int: EventHotKeyRef]()
var customActions = [Int: UUID]()
let codes = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25, 38, 40, 37]
func register(_ code: Int, _ index: Int) -> EventHotKeyRef? {
    if testing { return nil }
    var ref: EventHotKeyRef?
    let result = RegisterEventHotKey(
        UInt32(code), UInt32(controlKey | optionKey | cmdKey),
        EventHotKeyID(signature: 0x5354_494c, id: UInt32(index)), GetApplicationEventTarget(), 0, &ref)
    return result == noErr ? ref : nil
}
func item(_ title: String, _ tag: Int, _ symbol: String? = nil, in m: NSMenu = menu) {
    let entry = m.addItem(withTitle: title, action: #selector(Handler.click(_:)), keyEquivalent: "")
    entry.target = handler
    entry.tag = tag
    if let symbol { entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
}
func builtin(_ n: Int, _ title: String, in m: NSMenu = menu) {
    let key = n < 10 ? String(n) : ["J", "K", "L"][n - 10]
    item(title + (registrations[n] == nil && !testing ? "   (menu only)" : "     ⌃⌥⌘" + key), n, in: m)
}
func rebuild() {
    menu.removeAllItems()
    item("New Layout…", 20, "plus.rectangle")
    item("Capture Current Layout…", 21, "viewfinder")
    item("Manage Layouts…", 22, "slider.horizontal.3")
    if !library.isEmpty {
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "My Layouts"))
        for (i, l) in library.enumerated() {
            let shortcut =
                l.shortcut.isEmpty
                ? ""
                : (registrations[100 + i] == nil && !testing ? "   (menu only)" : "     ⌃⌥⌘" + l.shortcut)
            item(l.name + shortcut, 100 + i, l.scoped().pages.count > 1 ? "display.2" : "rectangle.split.3x1")
        }
    }
    menu.addItem(.separator())
    let presets = NSMenu()
    for i in 1...9 { builtin(i, labels[i], in: presets) }
    let presetsItem = menu.addItem(withTitle: "Built-in Layouts", action: nil, keyEquivalent: "")
    presetsItem.submenu = presets
    builtin(0, labels[0])
    let m = NSMenu()
    for i in 10...12 { builtin(i, ["Assign to left", "Assign to centre", "Assign to right"][i - 10], in: m) }
    m.addItem(.separator())
    item("Reset Assignments", 14, in: m)
    let parent = menu.addItem(withTitle: "Assign Active Window", action: nil, keyEquivalent: "")
    parent.submenu = m
    menu.addItem(.separator())
    if !testing && !AXIsProcessTrusted() { item("Allow Window Access…", 15, "lock") }
    item("Shortcut Guide", 23, "questionmark.circle")
    menu.addItem(
        withTitle: "Quit Study Tiles", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
}
func customKeys(_ layouts: [Layout]) -> [String] {
    for (key, r) in registrations where key >= 100 {
        UnregisterEventHotKey(r)
        registrations[key] = nil
    }
    customActions.removeAll()
    var conflicts = [String]()
    for (i, l) in layouts.enumerated() {
        customActions[100 + i] = l.id
        if let code = letterCodes[l.shortcut], !testing {
            if let ref = register(code, 100 + i) {
                registrations[100 + i] = ref
            } else {
                conflicts.append(l.shortcut)
            }
        }
    }
    return conflicts
}
func updateLibrary(_ next: [Layout]) throws {
    if !loadIssue.isEmpty {
        throw NSError(
            domain: "Save", code: 1,
            userInfo: [
                NSLocalizedDescriptionKey: "Could not read Layouts.json. Saving is disabled to protect it."
            ])
    }
    let conflicts = customKeys(next)
    do {
        if let layout = next.first(where: { l in
            conflicts.contains(l.shortcut)
                && !library.contains(where: { $0.id == l.id && $0.shortcut == l.shortcut })
        }) {
            throw NSError(
                domain: "Shortcut", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "⌃⌥⌘\(layout.shortcut) is in use. Choose another key."])
        }
        try persist(next)
        library = next
        rebuild()
    } catch {
        _ = customKeys(library)
        rebuild()
        throw error
    }
}
func openEditor(_ start: Start) {
    if let existing = editorWindow {
        if existing.isMiniaturized { existing.deminiaturize(nil) }
        existing.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        if let model = studio {
            model.refresh()
            switch start {
            case .capture: model.capture = model.trusted && model.display.online
            case .existing(let id): if let l = library.first(where: { $0.id == id }) { model.load(l) }
            case .new: model.load(Studio.blank(model.display.online ? model.display : model.displays[0]))
            default: break
            }
        }
        return
    }
    let model = Studio(start)
    studio = model
    let win = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 684, height: 417),
        styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    editorWindow = win
    win.title = "Study Tiles"
    win.appearance = NSAppearance(named: .darkAqua)
    win.titlebarAppearsTransparent = true
    win.backgroundColor = NSColor(red: 0.094, green: 0.098, blue: 0.113, alpha: 1)
    win.toolbarStyle = .unifiedCompact
    win.isReleasedWhenClosed = false
    win.delegate = handler
    win.contentView = NSHostingView(rootView: StudioView(s: model))
    win.setContentSize(NSSize(width: 684, height: 417))
    win.center()
    win.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    if !loadIssue.isEmpty {
        alert("Could not read Layouts.json. Your existing file is unchanged. " + loadIssue)
    }
}
func action(_ n: Int) {
    if testing && (n < 20 || n >= 100) { return }
    switch n {
    case 20: openEditor(.new)
    case 21: openEditor(.capture)
    case 22: openEditor(.manage)
    case 23:
        if let url = Bundle.main.url(forResource: "Shortcuts", withExtension: "txt") {
            NSWorkspace.shared.open(url)
        }
    case 15: access()
    case 100...:
        if let id = customActions[n], let l = library.first(where: { $0.id == id }) { applyLayout(l) }
    default: if !testing { run(n) }
    }
}
class Handler: NSObject, NSWindowDelegate, NSApplicationDelegate, NSMenuDelegate {
    @objc func click(_ sender: NSMenuItem) { action(sender.tag) }
    func windowShouldClose(_ sender: NSWindow) -> Bool { studio?.canLeave() ?? true }
    func windowWillClose(_ notification: Notification) {
        editorWindow = nil
        studio = nil
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = studio, model.changed else { return .terminateNow }
        openEditor(.manage)
        return model.canLeave() ? .terminateNow : .terminateCancel
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openEditor(.manage)
        return true
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        if let model = studio, !testing, !model.capture { model.refresh() }
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        studio?.displays = Display.available()
    }
    func menuNeedsUpdate(_ menu: NSMenu) { rebuild() }
}
let handler = Handler()
app.delegate = handler
let editMenu = NSMenu(title: "Edit")
for (title, command, key) in [
    ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"),
] {
    editMenu.addItem(withTitle: title, action: Selector(command), keyEquivalent: key)
}
app.mainMenu = NSMenu()
app.mainMenu?.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = editMenu
bar.button?.image = NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: "Study Tiles")
if bar.button?.image == nil { bar.button?.title = "▥" }
bar.button?.toolTip = "Study Tiles"
bar.menu = menu
menu.delegate = handler
InstallEventHandler(
    GetApplicationEventTarget(),
    { _, event, _ in
        var h = EventHotKeyID()
        GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &h)
        action(Int(h.id))
        return noErr
    }, 1, [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))],
    nil, nil)
if !testing { for (i, code) in codes.enumerated() { registrations[i] = register(code, i) } }
let conflicts = customKeys(library)
rebuild()
print(
    "Keys registered: \(registrations.count), conflicts: \(conflicts), access: \(AXIsProcessTrusted()), layouts: \(library.count)"
)
fflush(stdout)
if !testing {
    _ = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { _ in
        guard let model = studio, editorWindow?.isVisible == true else { return }
        let allowed = AXIsProcessTrusted()
        if allowed != model.trusted {
            model.refresh()
            print("Window access:", allowed)
            fflush(stdout)
        }
    }
}
#if STUDIO_TESTS
    try checkStudio()
    try? FileManager.default.removeItem(at: saveURL)
#elseif SCREENSHOTS
    DispatchQueue.main.async { renderExamples() }
    app.run()
#else
    if testing { bar.isVisible = true }
    if testing || CommandLine.arguments.contains("--editor") {
        DispatchQueue.main.async { openEditor(.new) }
    }
    app.run()
#endif

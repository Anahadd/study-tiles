import Cocoa
import SwiftUI

struct Candidate: Identifiable {
    let id: UUID
    let ref: WindowRef
    let frame: CGRect
    let element: Win?
    var label: String
}
private var live: [UUID: Win] = [:]
func enumerateWindows() -> [Candidate] {
    if testing {
        let screens = Display.available()
        let samples = [
            ("com.apple.Safari", "Safari", "Reading list"),
            ("com.apple.Preview", "Preview", "Lecture slides.pdf"),
            ("com.apple.Notes", "Notes", "Study notes"),
            ("com.apple.iCal", "Calendar", "This week"),
            ("com.apple.reminders", "Reminders", "Assignments"),
        ]
        return samples.enumerated().map { i, sample in
            let ref = WindowRef(app: sample.0, name: sample.1, key: "sample-\(i)", title: sample.2)
            let box =
                i < 3
                ? Pattern.study.tiles()[i].absolute(in: screens[0].frame)
                : Pattern.twoRows.tiles()[i - 3].absolute(in: screens[1].frame)
            return Candidate(id: UUID(), ref: ref, frame: box, element: nil, label: ref.label)
        }
    }
    guard AXIsProcessTrusted() else { return [] }
    let all = windows()
    var next = [UUID: Win]()
    var result = [Candidate]()
    var counts = [String: Int]()
    for item in all {
        guard let frame = rect(item.w), frame.width >= 80, frame.height >= 70 else { continue }
        var pid: pid_t = 0
        AXUIElementGetPid(item.w, &pid)
        guard let process = NSRunningApplication(processIdentifier: pid),
            pid != ProcessInfo.processInfo.processIdentifier
        else { continue }
        let name = process.localizedName ?? item.id
        let title: String = attr(item.w, "AXTitle") ?? ""
        let key = ident(item.w)
        let id = live.first { CFEqual($0.value, item.w) }?.key ?? UUID()
        next[id] = item.w
        let hint = "session:" + id.uuidString
        let ref = WindowRef(
            app: item.id.isEmpty ? name : item.id, name: name, key: key, title: String(title.prefix(160)),
            hint: hint)
        counts[ref.label, default: 0] += 1
        let index = counts[ref.label]!
        let text = ref.label + (index == 1 ? "" : " (\(index))")
        result.append(Candidate(id: id, ref: ref, frame: frame, element: item.w, label: text))
    }
    live = next
    return result.sorted { a, b in
        a.ref.app == b.ref.app
            ? a.label.localizedStandardCompare(b.label) == .orderedAscending
            : (a.ref.app == diaID || (b.ref.app != diaID && a.ref.name < b.ref.name))
    }
}
func resolve(_ ref: WindowRef, in choices: [Candidate]) -> Candidate? {
    if ref.isBlankDia { return nil }
    let group = choices.filter { $0.ref.app == ref.app }
    if !ref.hint.isEmpty, let current = group.first(where: { $0.ref.hint == ref.hint }) { return current }
    if !ref.key.isEmpty {
        let exact = group.filter { $0.ref.key == ref.key }
        if exact.count == 1 { return exact[0] }
    }
    let named = group.filter { $0.ref.title == ref.title }
    if named.count == 1 { return named[0] }
    if ref.app != diaID && ref.key.isEmpty && group.count == 1 { return group[0] }
    return nil
}
func same(_ a: WindowRef, _ b: WindowRef) -> Bool {
    if a.isBlankDia || b.isBlankDia { return false }
    if !a.hint.isEmpty && !b.hint.isEmpty { return a.hint == b.hint }
    return a.matches(b)
}
var moveGeneration = 0
func position(_ pairs: [(Win, CGRect)]) {
    moveGeneration += 1
    let current = moveGeneration
    for (w, r) in pairs { move(w, r) }
    for t in [0.30, 0.85] {
        DispatchQueue.main.asyncAfter(deadline: .now() + t) {
            guard moveGeneration == current else { return }
            for (w, r) in pairs {
                guard let b = rect(w) else { continue }
                if abs(r.minX - b.minX) > 2 || abs(r.minY - b.minY) > 2 || abs(r.width - b.width) > 2
                    || abs(r.height - b.height) > 2
                {
                    move(w, r)
                }
            }
        }
    }
}
func owner(_ frame: CGRect, _ displays: [Display]) -> String? {
    var best: CGFloat = 0
    var id: String?
    for d in displays where d.online {
        let intersection = d.frame.intersection(frame)
        let area = intersection.width * intersection.height
        if area > best {
            best = area
            id = d.id
        }
    }
    return id
}
func applyLayout(_ requested: Layout) {
    let layout = requested.connected(Display.available()).scoped()
    guard !testing else { return }
    guard AXIsProcessTrusted() else {
        showAccess()
        return
    }
    let displays = Display.available()
    let candidates = enumerateWindows()
    var pairs = [(Win, CGRect)]()
    var blanks = [CGRect]()
    var missing = [String]()
    for page in layout.pages {
        guard let display = displays.first(where: { $0.id == page.id && $0.online }) else { continue }
        for tile in page.tiles {
            guard let ref = tile.window else { continue }
            if ref.isBlankDia {
                blanks.append(tile.absolute(in: display.frame))
                continue
            }
            guard let match = resolve(ref, in: candidates),
                layout.pages.filter({ p in displays.contains { $0.online && $0.id == p.id } }).count > 1
                    || owner(match.frame, displays) == page.id,
                let w = match.element, !pairs.contains(where: { CFEqual(w, $0.0) })
            else {
                missing.append(ref.label)
                continue
            }
            pairs.append((w, tile.absolute(in: display.frame)))
        }
    }
    if !missing.isEmpty {
        let message = NSAlert()
        message.messageText = "Choose replacement windows"
        message.informativeText =
            "Some windows are closed or on another display. Open or reassign them in “\(layout.name)”.\n\n"
            + missing.joined(separator: "\n")
        message.addButton(withTitle: "Edit Layout…")
        if !pairs.isEmpty || !blanks.isEmpty { message.addButton(withTitle: "Apply Available") }
        message.addButton(withTitle: "Cancel")
        app.activate(ignoringOtherApps: true)
        let choice = message.runModal()
        if choice == .alertFirstButtonReturn {
            openEditor(.existing(layout.id))
            return
        }
        if (pairs.isEmpty && blanks.isEmpty) || choice != .alertSecondButtonReturn { return }
    }
    guard !pairs.isEmpty || !blanks.isEmpty else {
        alert("Connect a display used by “\(layout.name)” or edit the layout to choose another display.")
        return
    }
    if !blanks.isEmpty {
        guard !openingDia else {
            NSSound.beep()
            return
        }
        openingDia = true
        Task { @MainActor in
            defer { openingDia = false }
            var targets = pairs
            let generation = moveGeneration
            for frame in blanks {
                guard let window = await newDiaWindow() else {
                    alert(
                        "Couldn’t open a blank Dia tab. Open Dia outside full screen and try again. Any new windows were left open."
                    )
                    return
                }
                guard moveGeneration == generation else { return }
                targets.append((window, frame))
            }
            arrange(targets)
        }
        return
    }
    arrange(pairs)
}
private func arrange(_ pairs: [(Win, CGRect)]) {
    undo = pairs.compactMap { w in rect(w.0).map { (w.0, $0) } }
    position(pairs)
}
func showAccess() {
    if studio == nil {
        openEditor(.manage)
    } else {
        studio?.refresh()
        editorWindow?.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
    }
}

private var openingDia = false

@MainActor
func newDiaWindow() async -> Win? {
    let dia: NSRunningApplication
    if let running = NSRunningApplication.runningApplications(withBundleIdentifier: diaID).first {
        dia = running
    } else {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: diaID),
            let launched = try? await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        else { return nil }
        dia = launched
    }
    dia.activate(options: [])
    let ax = AXUIElementCreateApplication(dia.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 0.4)
    // Invoke Dia's own New Window command, even when the layout shortcut is held.
    for _ in 0..<40 {
        try? await Task.sleep(nanoseconds: 100_000_000)
        guard dia.isActive, let bar: Win = attr(ax, "AXMenuBar"),
            let menus: [Win] = attr(bar, "AXChildren")
        else { continue }
        for menu in menus {
            guard let list: [Win] = attr(menu, "AXChildren"), let first = list.first,
                let items: [Win] = attr(first, "AXChildren")
            else { continue }
            guard
                let command = items.first(where: {
                    let key: String = attr($0, "AXMenuItemCmdChar") ?? ""
                    let flags: Int = attr($0, "AXMenuItemCmdModifiers") ?? -1
                    let title: String = attr($0, "AXTitle") ?? ""
                    return title == "New Window" || (key.uppercased() == "N" && flags == 0)
                })
            else { continue }
            guard let before: [Win] = attr(ax, "AXWindows"),
                AXUIElementPerformAction(command, "AXPress" as CFString) == .success
            else { return nil }
            for _ in 0..<50 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                let now: [Win] = attr(ax, "AXWindows") ?? []
                if let created = now.first(where: { w in
                    !before.contains(where: { CFEqual($0, w) }) && ident(w).hasPrefix("bigBrowserWindow_")
                        && rect(w) != nil
                }) {
                    return created
                }
            }
            return nil
        }
    }
    return nil
}

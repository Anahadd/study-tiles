import AppKit
import SwiftUI

// Snapshot the real SwiftUI editor with synthetic candidates. No desktop capture.
@MainActor func renderExamples() {
    let model = Studio(.new)
    let screens = model.displays
    model.draft.name = "Lecture notes"
    model.draft.shortcut = "R"
    for i in 0..<3 { model.assign(model.choices[i].ref, i) }
    model.selected = 1
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 684, height: 417),
        styleMask: [.titled, .closable, .resizable, .miniaturizable],
        backing: .buffered, defer: false)
    window.title = "Study Tiles"
    window.appearance = NSAppearance(named: .darkAqua)
    window.titlebarAppearsTransparent = true
    window.backgroundColor = NSColor(red: 0.094, green: 0.098, blue: 0.113, alpha: 1)
    window.toolbarStyle = .unifiedCompact
    let editor = NSHostingView(rootView: StudioView(s: model))
    window.contentView = editor
    window.setContentSize(NSSize(width: 684, height: 417))
    window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
    window.orderBack(nil)
    func save(_ name: String) {
        let view = window.contentView!.superview!
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let bounds = view.bounds
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2),
            pixelsHigh: Int(bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = bounds.size
        view.cacheDisplay(in: bounds, to: bitmap)
        let url = URL(fileURLWithPath: "docs/images/\(name).png")
        try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
        print("Captured", name)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        save("lecture-notes")
        model.pick(screens[1])
        model.assign(model.choices[3].ref, 0)
        model.assign(model.choices[4].ref, 1)
        model.allDisplays = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            save("vertical")
            exit(0)
        }
    }
}

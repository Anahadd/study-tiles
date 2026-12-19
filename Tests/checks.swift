import Cocoa

func checkStudio() throws {
    let displaySet = Display.available()
    precondition(displaySet.contains { $0.id == vertical } && displaySet.contains { $0.id == wide })
    let sample = enumerateWindows()
    var first = Pattern.study.tiles()
    var second = Pattern.twoRows.tiles()
    for i in first.indices { first[i].window = sample[i].ref }
    for i in second.indices { second[i].window = sample[i + 3].ref }
    let starter = [
        Layout(name: "Coursework", pages: [Page(id: wide, tiles: first), Page(id: vertical, tiles: second)])
    ]
    precondition(
        starter.count == 1 && starter[0].count == 5
            && Set(starter[0].pages.flatMap(\.tiles).compactMap { $0.window?.key }).count == 5)
    library = starter
    let fresh = Studio(.new)
    precondition(fresh.draft.name == "Layout 1")
    let portrait = Display(id: "", frame: CGRect(x: -1440, y: -500, width: 1440, height: 2560))
    fresh.displays = [displaySet[0], portrait]
    fresh.pick(portrait)
    fresh.assign(.blankDia, 0)
    precondition(
        fresh.draft.scoped().pages.map(\.id) == [""] && fresh.localChoices.count == 2
            && fresh.localChoices.allSatisfy { $0.frame.maxX <= 0 })
    fresh.pick(displaySet[0])
    precondition(!fresh.current.configured && fresh.draft.count == 1)
    fresh.assign(fresh.choices[0].ref, 0)
    precondition(fresh.multi && !fresh.applyAll)
    precondition(fresh.applyTarget.pages.count == 1 && fresh.applyTarget.pages[0].id == displaySet[0].id)
    fresh.allDisplays = true
    precondition(fresh.applyTarget.count == 2)
    fresh.pick(portrait)
    precondition(!fresh.applyAll && fresh.current.tiles[0].window == .blankDia)
    precondition(fresh.applyTarget.count == 1 && fresh.applyTarget.pages[0].id == "")
    let m = Studio(.manage)
    precondition(m.current.pattern == .study)
    m.selectPage(1)
    precondition(m.current.pattern == .twoRows)
    m.assign(m.choices[3].ref, 0)
    m.assign(m.choices[4].ref, 1)
    m.assign(m.choices[3].ref, 1)
    precondition(
        m.current.tiles[0].window == m.choices[4].ref && m.current.tiles[1].window == m.choices[3].ref)
    m.split(false)
    precondition(m.current.tiles.count == 3 && m.current.tiles[1].box.width == 0.5)
    m.adjust(2, 48)
    precondition(m.current.tiles[1].box.width == 0.48)
    m.changed = false
    m.load(m.draft, copy: true)
    precondition(m.draft.id != library[0].id && m.draft.name.hasSuffix("copy"))
    m.draft.shortcut = "A"
    m.save(apply: false)
    let stored = try loadLayouts()
    precondition(stored.count == 2 && stored[1].shortcut == "A")
    m.remove()
    let after = try loadLayouts()
    precondition(after.count == 1 && after[0].count == 5)
    var ref = m.choices[2].ref
    ref.key = "missing"
    // A reopened window can be recovered by its unique title.
    precondition(resolve(ref, in: m.choices)?.id == m.choices[2].id)
    ref.title = "Closed document"
    precondition(resolve(ref, in: m.choices) == nil)
    // Two windows with the same title should never be chosen arbitrarily.
    let ambiguous = [m.choices[2], m.choices[2]]
    ref.title = m.choices[2].ref.title
    precondition(resolve(ref, in: ambiguous) == nil)
    ref = m.choices[0].ref
    ref.title = "Completely new tab"
    precondition(resolve(ref, in: m.choices)?.id == m.choices[0].id)
    print(
        "Starter, assignment swapping, splitting, adjusting, duplicating, saving, deleting, and safe window matching passed"
    )
}

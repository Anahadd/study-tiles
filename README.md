# Study Tiles

A macOS menu bar app that puts your study windows back where you like them. Save a layout, give it a shortcut, and bring it back after a call or a break. You can rearrange one monitor while leaving the other alone.

<img src="docs/images/lecture-notes.png" alt="Study Tiles showing Safari on the left, lecture slides in Preview in the middle, and Notes on the right" width="580">

## Set up a study session

1. Open the windows you want to use. Put browser tabs in separate windows if you want to see them side by side.
2. Click the three-column menu bar icon and choose **New Layout**. Pick a display at the top right of the window and one of the eight patterns above the preview, or use **Capture** to remember your current arrangement.
3. Choose a window for each numbered row. Click **Tile** at the bottom left to split the selected tile or set its position and size by percentage, or right-click a tile in the preview.
4. Keep the suggested name, or click it next to the window buttons to rename the layout. The chevron beside the name switches, duplicates or deletes layouts and can remove a display from the layout. Select **Shortcut** to assign a letter, then click **Apply** (or press Return) to save and arrange the windows. Use **⌘S** to save without moving anything.

For the layout above, give your slides the middle half of the screen and leave a quarter on each side for reading and notes. Assign **⌃⌥⌘R** to restore it, and press **⌃⌥⌘0** to undo the last arrangement.

The editor follows your Mac's light or dark appearance and accent colour, and respects Reduce Motion.

## One display or both

Switch to the second display to give it its own layout. Here, Calendar and Reminders stack vertically while the lecture layout stays on the wide screen.

<img src="docs/images/vertical.png" alt="Portrait monitor with Calendar above Reminders and All displays selected" width="580">

**Apply** affects the selected display by default. Check **All displays** to arrange both at once. Running a saved layout from the menu bar or its shortcut applies every configured display. To create a shortcut that only ever changes one monitor, assign windows on that monitor alone.

## Try it on your Mac

Use macOS 14 or later with a recent Swift toolchain and the macOS SDK. Install the Xcode Command Line Tools with `xcode-select --install` if needed.

```sh
git clone https://github.com/Anahadd/study-tiles.git
cd study-tiles
make demo
```

Demo mode uses the same sample windows shown in the screenshots. It leaves your windows and shortcuts alone. Quit the demo from the menu bar before installing.

### Install from source

```sh
make identity
make install
```

Run `make identity` once. It creates a local code-signing certificate and a dedicated keychain on your Mac, with the unlock password saved in your login keychain. The installer checks that updates use a compatible signing identity. If you already have a code-signing identity, skip that step and use `make install SIGNING_IDENTITY="Your signing identity"` instead.

The keychain lives in the `Signing` folder next to `Layouts.json`, in `~/Library/Application Support/Study Tiles Community`. Keep that folder: `make build`, `make demo` and `make install` need it. To reset your layouts, delete only `Layouts.json`. If the signing setup is lost, run `make identity` and follow the steps it prints.

The app installs to `~/Applications/Study Tiles.app`. Use **Allow window access** to open **System Settings → Privacy & Security**. Enable **Study Tiles** under **Accessibility** or **Device Control and Data Access**, depending on your macOS version. If Study Tiles is not in the list, click **+** and choose `~/Applications/Study Tiles.app`. This permission lets the app read window titles and move and resize windows.

To update, quit Study Tiles, run `git pull --ff-only`, then repeat `make install` with the same identity. Keeping the signing identity stable helps macOS recognize the update and retain your permission.

## Shortcuts

Hold **Control + Option + Command** with any of these keys.

- **J**, **K**, **L** assign the active window to the left, centre, or right column.
- **1** gives the centre window half the screen. **2** gives all three equal space.
- **8** fills the widest display with the active window.
- **0** restores the last window sizes and positions.

The [full shortcut guide](Resources/Shortcuts.txt) lists all nine built-in arrangements. The numbered presets target your widest display. Saved layouts use the displays you choose.

## Window matching and privacy

Study Tiles works with visible, resizable windows outside full screen. If a window disappears, unminimize it and press **⌘R** in the editor. Most tiles reuse existing windows. The optional **Blank Dia Tab** action opens a new Dia browser window each time you apply the layout.

Layouts stay on your Mac in `~/Library/Application Support/Study Tiles Community/Layouts.json`. They can include window titles, app identifiers, and display names. **Capture** records window positions and sizes, not screen images. The app does not upload your layouts.

## Development

The editor uses SwiftUI and AppKit. Window placement uses macOS Accessibility APIs. There are no external package dependencies.

- `make build` creates a local app in `.build/`.
- `make test` checks display isolation, geometry, window matching, assignment swaps, and saved layouts.
- `make screenshots` renders the real editor with sample data into `docs/images/`.

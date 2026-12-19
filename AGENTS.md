# Study Tiles: setup guide for coding agents

## What this is

Study Tiles is a macOS 14+ menu bar app (no Dock icon) that saves window layouts per display and restores them with ⌃⌥⌘ shortcuts. The source is Swift in `Sources/`. `make` builds it with `xcrun swiftc` from the Xcode Command Line Tools; there is no Xcode project and there are no dependencies. Get the source with `git clone https://github.com/Anahadd/study-tiles.git && cd study-tiles`, and run every command below in zsh from the repository root. Paths containing "Study Tiles" have a space: keep them quoted.

## Preflight checks

```zsh
sw_vers -productVersion
xcode-select -p
xcrun swiftc --version
xcrun --show-sdk-version
/bin/zsh --version
[[ -d "$HOME/Applications/Study Tiles.app" ]] && echo installed || echo "not installed"
pgrep -lf "Study Tiles.app/Contents/MacOS/StudyTiles" || echo "not running"
```

They pass when macOS is 14 or later (14.x, 15.x, 26.x), `xcode-select -p` prints a developer folder such as `/Library/Developer/CommandLineTools`, `xcrun swiftc --version` prints "Apple Swift version …", the SDK is 14.0 or later, and `/bin/zsh` prints a version (the Makefile and `Scripts/*.sh` use it). The last two lines say whether the app is installed and running. The blocks in this guide have no `#` comments, so they paste cleanly into an interactive zsh.

- If `xcode-select -p` or `xcrun` fails, run `xcode-select --install`. It opens a system dialog: ask the human to click Install, wait until it finishes, then rerun the checks. If `xcrun` asks to accept a license or to use `sudo`, hand that to the human.
- A running path under `~/Applications` is the installed app; one under `.build/` with `--demo` is a demo. Ask the human to quit running copies from the menu bar icon before you install or update. If the app is already installed, follow Update, not Install.

## Try it without installing

```zsh
make demo
```

This builds `.build/Study Tiles.app` and opens it with `--demo`: the editor with sample displays (Ultrawide, Vertical) and five sample windows. Demo mode moves no windows, registers no shortcuts, needs no window access and saves to a temporary `study-tiles-demo-<UUID>.json`, never to `Layouts.json`. With no signing setup the build is ad-hoc and prints `Ad-hoc development build. Run make identity for a persistent local signature.`, which is fine here. Each `make demo` opens another copy (`open -n`). Quit it from the menu bar icon: **Quit Study Tiles**.

## Install

1. Check for an existing signing setup:

   ```zsh
   [[ -e "$HOME/Library/Application Support/Study Tiles Community/Signing" ]] && echo "folder: yes" || echo "folder: no"
   security find-generic-password -s io.github.anahadd.StudyTiles.signing -a "$USER" >/dev/null 2>&1 \
     && echo "keychain item: yes" || echo "keychain item: no"
   ```

2. Both "no": run `make identity` once. It creates a local code-signing identity and a dedicated keychain in that `Signing` folder and saves the keychain password in the login keychain. Never run it twice; never delete that folder. Both "yes": skip it. Only one "yes": the setup is damaged; stop and tell the human.
3. Run `make install`. To use a signing identity the human already has instead (list them with `security find-identity -v -p codesigning`), skip step 2, run `make install SIGNING_IDENTITY="<identity name>"` and reuse that exact value for every later install.
4. Success: exit status 0, `~/Applications/Study Tiles.app` exists, and the script opens it with `--editor`, so the menu bar icon appears and the editor window opens.

Messages that stop a build or install (never work around them):

| Message | What to do |
| --- | --- |
| `Run make identity once or specify SIGNING_IDENTITY before installing.` | The build is ad-hoc signed. On a first install, do steps 1–2 or pass `SIGNING_IDENTITY`. During an update, stop and tell the human: never run `make identity` then. |
| `The installed copy has a different identity. Leaving it in place.` | See Update, step 3. |
| `Quit Study Tiles from its menu bar icon, then run make install again.` | Ask the human to quit it, then rerun. |
| `Restore your local signing keychain before rebuilding.` | The keychain item exists but the `Signing` folder is gone. Stop; ask the human (see the five steps below). |
| `Missing Study Tiles signing identity. Restore the original signing keychain.` | The `Signing` folder is incomplete. Stop; ask the human (see the five steps below). |
| Any other build or signing error | Stop and show it to the human; don't edit the source or scripts to get past it. |

`make identity` refuses when the folder or the keychain item exists: it prints the text below (with `$HOME` and `$USER` expanded) and exits 1. Run its steps only after the human confirms that the original signing setup can't be restored (for example from a backup) and accepts granting window access again.

```text
Signing setup already exists. Use make build.
If its keychain or password is lost, start over with these steps:
  1. Delete "$HOME/Library/Application Support/Study Tiles Community/Signing"
  2. Run: security delete-generic-password -s io.github.anahadd.StudyTiles.signing -a "$USER"
  3. Run: make identity
  4. Quit Study Tiles, move "$HOME/Applications/Study Tiles.app" to the Trash, then run: make install
  5. Allow window access for Study Tiles again, because the new signature counts as a new app.
```

For step 4, remove the app as in Update, step 3: `rm -rf` with the human's OK, or Finder.

## The human step: window access

You can't grant this. Ask the human to open System Settings → Privacy & Security → Accessibility ("Device Control and Data Access" on some macOS versions) and turn on Study Tiles. If it isn't listed, they click +, choose `~/Applications/Study Tiles.app` (⌘⇧G accepts a path) and turn it on. The editor's **Allow window access…** button and the menu's **Allow Window Access…** item open that pane, and so does `open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"`. After a signing identity change, Study Tiles can stay listed and switched on from the old signature while the editor still shows **Allow window access…**: ask the human to select that entry, remove it with −, then add the app again with + and turn it on.

## Verify

```zsh
pgrep -fx "$HOME/Applications/Study Tiles.app/Contents/MacOS/StudyTiles( .*)?"
codesign --verify --strict "$HOME/Applications/Study Tiles.app" && echo "signature ok"
```

`pgrep` prints a PID while the installed app runs. If it isn't running, start it with `open "$HOME/Applications/Study Tiles.app" --args --editor`. Ask the human to confirm the three-column icon in the menu bar and the Study Tiles editor (icon → **Manage Layouts…** reopens it). With access granted, the editor shows **Apply** where **Allow window access…** was (it rechecks every 1.2 s while open), and the menu no longer lists **Allow Window Access…**.

## Update

1. Ask the human to quit Study Tiles from its menu bar icon (**Quit Study Tiles**). Don't `kill` it: quitting from the menu asks about unsaved editor changes.
2. Find the identity that signed the installed copy:

   ```zsh
   codesign -dvv "$HOME/Applications/Study Tiles.app" 2>&1 | grep '^Authority='
   ```

   - First line `Authority=Study Tiles Community Local Signing`: the `make identity` setup. Run `git pull --ff-only`, then `make install`.
   - Any other first `Authority=` line: run `git pull --ff-only`, then `make install SIGNING_IDENTITY="<that name>"`.
   - No `Authority=` line: the installed copy is ad-hoc signed or damaged. Stop and tell the human; don't run `make identity`.
   - If `git pull --ff-only` fails, stop and show the error to the human. Don't stash, reset or force anything in their clone.

3. On `The installed copy has a different identity. Leaving it in place.`, stop. Don't move or delete the installed app, rerun `make identity` or edit the scripts. The signing identity must stay stable so macOS keeps the window-access permission: a build signed by another identity counts as a new app. Tell the human and offer two options:
   - Reinstall with the identity that signed the installed copy: pass the original `SIGNING_IDENTITY`, or restore the original signing setup (for example from a backup).
   - With their explicit OK, switch identity: they quit Study Tiles, then you remove the installed copy with `rm -rf "$HOME/Applications/Study Tiles.app"` (or they drag it to the Trash in Finder), run `make install`, and repeat the human step.
4. Verify again. If the editor shows **Allow window access…**, repeat the human step.

## Uninstall

1. Ask the human to quit Study Tiles from its menu bar icon. With their OK, remove the app: `rm -rf "$HOME/Applications/Study Tiles.app"` (or they drag it to the Trash in Finder; Terminal often can't write to `~/.Trash`). The human can also remove Study Tiles from the Accessibility list with the − button.
2. Only if the human wants their layouts gone: `rm "$HOME/Library/Application Support/Study Tiles Community/Layouts.json"`
3. Don't delete the whole `Study Tiles Community` folder: the `Signing` folder sits beside `Layouts.json`. If the human also wants the signing identity gone, delete that folder and the keychain item together (steps 1–2 of the refusal above). A later reinstall then needs `make identity` and window access again. Deleting only one of the two makes builds and `make identity` refuse.

## Rules for agents

- Never commit, print or upload signing material (the `Signing` folder, keychains, keys, certificates), keychain passwords (never run `security find-generic-password -w` yourself) or `Layouts.json`. `.gitignore` excludes them; don't force-add them.
- Don't edit `Layouts.json` while the app runs. It reads the file only at launch and rewrites it on every save; a file it can't parse disables saving.
- Don't change the bundle identifier `io.github.anahadd.StudyTiles` in `Resources/Info.plist`. `Scripts/sign.sh` checks it, and macOS ties window access to it.
- Don't run `make identity` when a signing setup exists, and never delete or recreate the `Signing` folder or its keychain item on your own.
- Don't use `sudo`. Stop and ask the human for any system dialog, password, keychain prompt or permission.

## Where things live

| Item | Path |
| --- | --- |
| Installed app | `~/Applications/Study Tiles.app` (bundle id `io.github.anahadd.StudyTiles`) |
| Layouts | `~/Library/Application Support/Study Tiles Community/Layouts.json` |
| Signing folder | `~/Library/Application Support/Study Tiles Community/Signing/` (`identity`, `local.keychain-db`); its password is in the login keychain item `io.github.anahadd.StudyTiles.signing` |
| Shortcut guide | `~/Applications/Study Tiles.app/Contents/Resources/Shortcuts.txt` (menu: **Shortcut Guide**; source `Resources/Shortcuts.txt`) |
| Local build | `.build/Study Tiles.app` (`make build`, `make demo`) |

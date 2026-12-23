# Changelog

## 0.4.5 — 2026-12-23

- **Windows → Window Size** now has shorter labels and icons for resizing with shortcuts, scaling between displays and restoring a window’s size when you drag it away.
- Each switch explains what its current setting does. Your settings and shortcut behavior stay the same.

## 0.4.4 — 2026-12-23

- Press a half-screen shortcut again to move the window to the next display. At the last display, the window wraps to the opposite end of the row or column.
- On one display, repeated presses keep the window at half size. The dedicated shortcuts for thirds and two-thirds still work.
- Open **Help** in Keyski or from its menu bar icon for **About Keyski**, **Check for Updates…** and **Request Support…**.

## 0.4.3 — 2026-12-22

- Windows now keep the same share of the screen when you move them between displays with a shortcut or drag them by the title bar. Dropping on a snap zone still uses that zone’s layout.
- **Scale windows when moving between displays** is on by default in Windows → Window Size. You can turn it off independently of resizing on the same display.
- Fixed a problem that could leave a full-height window at the smaller display’s height after moving it to a larger display.

## 0.4.2 — 2026-12-22

- In Windows → Window Size, turn off “Resize windows when moving with shortcuts” to keep a window’s size when moving it to an edge, corner or another display.
- Turn off “Restore original size when dragging a snapped window away” to keep its snapped size as you drag. Both switches start on and are saved separately on each Mac.

## 0.4.1 — 2026-12-22

- Repeat a half-window shortcut toward another display to move the window onto that display’s nearest half. At outside edges, repeated presses still cycle through ½, ⅔ and ⅓.
- Transfer shortcuts between Macs from Settings → Import / Export or the link in iCloud Sync. Import always offers Add and Replace All, even on a Mac with no shortcuts.

## 0.4.0 — 2026-12-22

- Report an issue from the menu bar or Settings → About. Review optional diagnostics before drafting an email, copying the report or saving it locally.
- Add custom text and smart date and time replacements in Settings → Text Replacements.
- Recover Control–Option–Left and Right when Jump Desktop for Mac drops Option. Turn this on in Settings › Remote Desktop › Jump Desktop.
- Fix the first-open layout so the iCloud link and sidebar hint fit in the window.

## 0.3.1 — 2026-12-14

- Follow iCloud sync progress in the main window and Settings.
- Setup now waits for shortcuts to download and continues automatically. You can cancel while waiting.

## 0.3.0 — 2026-12-14

- Check for signed updates daily or use Check for Updates… in the menu bar.
- Choose whether to download and install updates automatically in Settings → General. Automatic installation is off by default.
- Install this version manually if you have 0.2.0 or earlier.

## 0.2.0 — 2026-12-14

- Assign keyboard shortcuts to app menu commands. Search by title or submenu, then record the keys. Update all Macs before syncing menu shortcuts.

## 0.1.0 — 2026-12-12
First version: remap keys and key combos per app or system-wide, move windows by shortcut or by dragging, and keep it all working over remote desktop.

### Remapping
- Remap a key or combo to another combo, or turn a shortcut off, in all apps (with exceptions) or only in chosen apps; app shortcuts win over All Apps ones.
- Modifier toggles (⌃ ⌥ ⇧ ⌘) beside every key field; rows read as plain "keys → keys", with the chips on hover or while recording, and one ⋯ button per row.
- App pages: "Change in <App>…" copies an All Apps shortcut into the app; unfinished All Apps shortcuts are hidden there and tagged "Unfinished"; remove an app from the page's ⋯ menu or with ⌫ in the sidebar.
- Remapped keys are posted at the HID level, so Chrome and its web apps (Google Chat…) accept them, and rules for Chromium web apps apply even when macOS reports the browser as frontmost.
- One Active / Paused switch, a menu bar item that shows the last shortcut used, and a warning naming the app when Secure Input stops every shortcut.

### Windows
- Shortcuts that move the front window: halves (½ → ⅔ → ⅓ cycling), quarters, thirds, fill, center, restore, next/previous display; one-click recommended set. They live on the Windows page only.
- Drag-to-snap with a preview and per-zone settings, and a "Turn Off macOS Tiling" button when macOS's own edge tiling would act too.

### Remote desktop
- Remote Desktop Support per service (Jump Desktop, Screen Sharing, Chrome Remote Desktop), each with its changes described and switchable; while "Don't remap keys from this service" is on, the other changes fade out.
- Jump Desktop: ⇧⌥ + number shortcuts work from an iPad/iPhone (Jump sends them as F1–F10).

### iCloud sync and your shortcuts file
- Optional sync through a plain file in iCloud Drive: edits from two Macs are merged, a copy Keyski can't read is never overwritten without asking, and a backup is kept before iCloud replaces your shortcuts.
- Rules files with duplicate IDs or modifier-only keys are cleaned up on load. A file from a newer Keyski (a higher format, or an action, snap zone or modifier this version doesn't know) is left untouched and never saved over, and iCloud sync pauses until the newer Keyski is back. An unreadable file is set aside as a dated backup, and with sync on the iCloud shortcuts are restored rather than wiped.
- Import and export.

### App
- First-run setup for Accessibility (and Input Monitoring when macOS needs it), with help when a stale System Settings entry blocks it, Open at Login offered when setup finishes, and a note when macOS's own edge tiling would act alongside drag-to-snap.
- Settings window with a sidebar: General, Permissions, Remote Desktop, iCloud Sync, Shortcuts File, About (version, build number and the commit it was built from).
- `make release`: universal (Apple silicon + Intel) Developer ID build from a clean tree, every zip archived in dist/archive; `make notarize` on request.

### Development builds only
- `--selftest` (end-to-end check of the event tap), `--demo`, `--capture DIR`, `--rules-file` and the opt-in debug log of shortcut decisions (never plain typing). `make verify` runs the tests and the self-test. None of these are in `make release` builds.

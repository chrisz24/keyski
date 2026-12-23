# Keyski

A small Mac menu bar app that remaps keys and key combinations, everywhere or per app, and moves windows with shortcuts or by dragging them to a screen edge. A clean UI: no gestures, no scripting.

[**Download Keyski 0.4.5 for Mac (.dmg)**](https://github.com/chrisz24/keyski/releases/download/v0.4.5/Keyski-0.4.5.dmg) · macOS 26 or later · Apple silicon and Intel

## What it does
- **Rules**: a shortcut (say ⌃⌥K) becomes another shortcut (⇧⌘L), or does nothing (turn off ⌘Q).
- **Where**: *All Apps* (system-wide, optionally except some apps) or *only in* one or more apps, matched by bundle ID.
- **Priority**: an app's own rule beats an All Apps rule with the same keys. Within one list the rule higher up wins (Keyski marks the loser "Never used").
- Per-rule on/off switch, a global Active/Paused switch (toolbar or menu bar), Open at Login.
- **Settings → Import / Export** transfers shortcuts without iCloud. Export a JSON file on one Mac and import it on the other. **Add** skips duplicates and keeps local drag-to-snap settings. **Replace All** restores shortcuts and drag-to-snap settings from the file.
- Recording: click a field and press the keys. Esc cancels. With permission granted, system shortcuts (⌘Space, ⌘Tab…) can be recorded too. The ⌃ ⌥ ⇧ ⌘ toggles beside each field add or remove a modifier without re-recording.
- **Windows**: a shortcut can move the front window instead of sending keys: halves, quarters, thirds, two thirds, fill, almost fill, full height, center, restore, next/previous display. Repeat a half shortcut to move to the near half of the next display in that direction. At the last display, the window wraps to the opposite end of the row or column. With only one display in that direction, it stays at half size. *Add Recommended Shortcuts* sets up the usual ⌃⌥ set (arrows for halves, U I J K quarters, D F G thirds, E T two thirds, ↩ fill, C center, ⌫ restore, ⌃⌥⌘ arrows for displays), skipping keys already in use.
- **Remote Desktop Support** (Settings › Remote Desktop) recognizes Jump Desktop, Screen Sharing (including Screens and VNC) and Chrome Remote Desktop. Settings apply to this Mac only. *Don't remap keys from this service* overrides the other options.
  - Jump Desktop on iPhone and iPad sends ⇧⌥1…0 as F1…F10. Keyski recovers the number shortcuts by default.
  - Jump Desktop on Mac can send ⌃⌥← and ⌃⌥→ as ⌃← and ⌃→. Enable *Read ⌃← and ⌃→ as ⌃⌥← and ⌃⌥→* on the receiving Mac to match and record the original shortcuts. An explicit ⌃← or ⌃→ rule wins. Otherwise, those keys can trigger the same shortcuts instead of switching Spaces. Unmatched keys pass through.
- **iCloud sync** (Settings): keeps shortcuts in `iCloud Drive/Keyski/rules.json` for every Mac; optionally the drag-to-snap settings too; asks which copy wins when both have shortcuts (backing up this Mac's first). The pause stays per Mac. A progress bar in the main window and Settings shows when Keyski is waiting for iCloud, downloading or uploading. Setup continues automatically once the file arrives.
- **Windows → Window Size** has three switches on each Mac. Each description shows what the current setting does.
  - **Resize with shortcuts** fits windows to a layout on the same display. Turn it off to move windows to edges or corners at their current size. Fill, Almost Fill, Full Height and Restore still resize.
  - **Scale between displays** keeps the same share of the new screen when you use a shortcut or drag a window by its title bar. It works even with Drag to Snap off. Dropping on an active snap zone uses that zone’s layout.
  - **Restore size when dragging** returns a snapped window to its original size when you drag it away. Turn it off to keep its snapped size.
- **Drag to snap**: drag a window's title bar to a screen edge or corner; a preview shows where it goes, and letting go puts it there. Each of the 8 zones is set on the Windows page (defaults: sides → halves, top → fill, corners → quarters, bottom → nothing). By default, dragging a snapped window away gives it back its old size. If macOS's own *Drag windows to screen edges to tile* is on, the page says so.

## Replace text as you type

Open **Settings → Text Replacements** and enable the built-in `date` example. In another app, type `date` and press Space to insert today’s local date in MM/DD/YYYY format followed by a space. The example starts off so you can still type the word normally.

Choose **Add Replacement** to pair a shortcut such as `;omw` with “On my way!” or choose a smart value such as tomorrow, yesterday, the current 24-hour time, date and time, or an ISO date. Shortcuts are case-sensitive and use up to 32 printable ASCII characters without spaces. Type the whole shortcut without a pause longer than five seconds. Keyski sends Delete keystrokes and Unicode text, so results depend on the app handling those events normally. The clipboard stays untouched.

Replacements are local to this Mac and excluded from shortcut exports and iCloud sync. Pause Keyski to suspend all replacements.

## Assign a shortcut to a menu item

Open the target app, select it in Keyski’s sidebar and click **Menu Item…**. Search for a command, select the result with the right submenu path, click **Choose**, then press the shortcut. The command runs once per press while that app is in front, even if it has no keyboard shortcut of its own. Click the path in a row to change it.

Keyski reads menus through Accessibility. If a command is missing, open the relevant document or window in the app and click **Refresh**. Some apps build menus only when opened or expose no accessible commands. Disabled or ambiguous commands won’t run. If a title changes, including after a language change, choose the item again.

Menu shortcuts use rules format 2. Update Keyski on all synced Macs before adding one. Files without menu shortcuts still use format 1.

## Install on a Mac

[**Download Keyski 0.4.5 for Mac (.dmg)**](https://github.com/chrisz24/keyski/releases/download/v0.4.5/Keyski-0.4.5.dmg) and open the disk image. Drag **Keyski** onto the **Applications** folder, eject the disk image, then open Keyski from Applications. Allow Accessibility when prompted.

[Permission help and uninstall instructions](CONNECTIONS.md) · [Privacy](PRIVACY.md) · [Security](SECURITY.md) · [Changelog](CHANGELOG.md)

Try a first shortcut in TextEdit. Add TextEdit in the sidebar, click **Add Shortcut**, record ⌃⌥K on the left and ⌘A on the right. Type a few words in TextEdit and press ⌃⌥K. The text should be selected. Pause Keyski from the menu bar to try the original keys again.

**Upgrading from 0.2.0 or earlier?** Quit Keyski, replace the app in Applications and reopen it once. Your rules stay in Application Support.

From 0.3.0, Keyski checks daily while running. Choose **Help → Check for Updates…** from the app or the Keyski menu bar icon to check now. Under **Settings → General → Software Updates**, you can turn checks off or opt into automatic downloads and installation. Keyski uses [Sparkle](https://sparkle-project.org/) to verify signed updates from updates.chrisziko.net.

## Request support

Choose **Help → Request Support…** from the app or its menu bar icon. You can also open **Settings → About → Request Support…**. Ask a question or describe the problem, and review the optional diagnostics. Choose **Refresh** to include recent events after reproducing the issue. To send only your description, turn off **Include diagnostics**.

**Create Email Draft…** opens a message to keyski@chrisziko.net for you to review and send. You can also copy the report or save it as a text file. Keep reports private.

## Source availability

The source is published for inspection. All rights reserved. You can use the official app for free at home and at work, including for paid work. See [LICENSE](LICENSE) for terms.

## Permission
Keyski needs **Accessibility** (System Settings › Privacy & Security › Accessibility). The first-run sheet has a button that opens that pane and updates by itself once Keyski is on. Input Monitoring is only asked for if macOS refuses the event tap after Accessibility is granted. Keyski keeps no record of what you type (the opt-in debug log below is the one exception, and it never holds plain typing).

## How it works
- A `CGEventTap` (session level, head insert) on its own thread sees key-down, key-up and flags-changed events. A matching trigger is swallowed and the mapped key is posted at the HID level (Chrome and its web apps ignore shortcuts posted at the session level), tagged in the event's source user data (`KEYSKI`), so when it comes back through the tap Keyski lets it pass: remaps never chain.
- Rules for Chrome/Edge/Brave installed web apps (Google Chat…) work: when the browser is reported frontmost, the owner of the front window decides.
- The decision for a key is made at its key-down and remembered until its key-up, so key repeat keeps sending the mapped key and the key-up always matches, even if ⌘ was released first, the app changed, or remapping was paused mid-press (no stuck keys).
- The frontmost app comes from `NSWorkspace` activation notifications.
- Windows are moved with the Accessibility API (`kAXPositionAttribute` / `kAXSizeAttribute`, size → position → size). Drag-to-snap watches mouse events with a passive global monitor and finds the dragged window with `AXUIElementCopyElementAtPosition`; the preview is a click-through panel. Layout math lives in `KeyskiKit/Windows.swift` and is unit-tested; `make selftest` also moves a helper window of its own for real.
- Posted events get their typed text from the current keyboard layout (`UCKeyTranslate`), because the window server leaves a synthesized key-down's text empty.

### Not in v1
- **Modifier-only remaps** (Caps Lock → Control, right ⌘ → something): modifier keys can't be a trigger or a target. macOS's own *Keyboard › Modifier Keys* covers Caps Lock.
- Fn as part of a trigger (macOS sets Fn on arrows/F-keys by itself, so it's ignored when matching).
- Secure Input (password fields, Terminal's Secure Keyboard Entry) blocks every event tap, Keyski included. Keyski notices: the menu bar menu and the main window name the app holding it.
- Esc can't be recorded as a trigger (it cancels recording); edit the JSON if you need it.

## Security and privacy
- iCloud sync is a file in iCloud Drive › Keyski, read and written with file coordination; Apple's iCloud Drive moves it. The copy last seen is kept as `rules.json.icloud-base` (0600, next to rules.json) so edits made on two Macs merge correctly after a relaunch; turning sync off deletes it.
- Nothing you type is stored. Keyski logs only its own health to the unified log (subsystem `com.zikopoulos.keyski`: engine start/stop, tap timeouts, sync and save problems), never keys: `log show --predicate 'subsystem == "com.zikopoulos.keyski"' --last 1h`.
- Debug log (development builds only, off by default): `defaults write com.zikopoulos.keyski debugLog -bool YES`, then relaunch. Writes `~/Library/Logs/Keyski/engine.log` (mode 0600) with one line per key-down Keyski acted on or that was held with ⌘/⌃, never plain typing or ⌥ characters. Started afresh after 7 days or 1 MB; Settings › General shows it with a Delete button while it's on. `make release` builds without it.
- Backups: before iCloud replaces your shortcuts, and before an import that replaces them, the old file is copied to `rules.json.<reason>-<date>` (e.g. `rules.json.before-import-…`) (newest 5 kept).
- Not sandboxed (a sandboxed app can't install an event tap that changes keys); hardened runtime with no exceptions.
- Test and demo flags (`--selftest`, `--rules-file`, `--demo`, `--capture`) exist only in development builds; `make release` fails if they're still in the binary.

## Files
- Rules: `~/Library/Application Support/Keyski/rules.json` (human-readable; an unreadable file is moved aside as `rules.json.unreadable-<date>` instead of being overwritten).
  ```json
  {"trigger": {"keyCode": 12, "modifiers": ["command"]}, "action": "disable",
   "scope": {"allApps": true, "except": ["com.apple.finder"]}, "isEnabled": true, "note": "No accidental quitting"}
  {"trigger": {"keyCode": 40, "modifiers": ["control", "option"]}, "action": {"keyCode": 37, "modifiers": ["shift", "command"]},
   "scope": {"apps": ["com.apple.Safari"]}}
  {"trigger": {"keyCode": 123, "modifiers": ["control", "option"]}, "action": {"window": "leftHalf"}, "scope": {"allApps": true, "except": []}}
  ```
  Drag-to-snap lives in the same file: `"snapping": {"enabled": true, "zones": {"left": "leftHalf", "top": "maximize", ...}}`.
  `keyCode` is the macOS virtual key code (a key position, so rules survive layout changes); `display` is written for humans and ignored on read.

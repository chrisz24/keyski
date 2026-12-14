# Keyski privacy policy

Effective December 14, 2026 · Mac version 0.2.0

Keyski processes keyboard and window events on your Mac. It sends no data to the developer, uses no analytics or advertising SDKs, and requires no Keyski account.

## While Keyski runs

Keyski checks key codes and modifiers against your shortcuts. It uses the active app and, for remote desktop support, the process that sent the event. It checks pointer locations and window positions for snapping. It can identify the app using Secure Input to explain why shortcuts stopped working.

When you browse commands, Keyski reads menu titles from the selected app. Titles may include recent file names or window names. Keyski saves the selected menu path with your rule and includes it in exports and optional iCloud sync. Other menu titles stay in memory while you browse.

The menu bar can show the most recent shortcut, its result, app or remote service and time. This information stays in memory until replaced or Keyski quits. The distributed app keeps no typing history. macOS diagnostic logs can contain operational messages about permissions, startup, sync and file errors.

## What you save

Recorded shortcuts, app identifiers, exceptions, notes and window settings are stored under `~/Library/Application Support/Keyski/`. This folder can also contain backup copies, unreadable files set aside for recovery and a copy used to merge iCloud changes. Mac-specific preferences stay in macOS settings. Exported files go where you choose. Anyone with access to these files may be able to see your shortcuts and notes. Keep sensitive text out of notes.

## Optional iCloud Drive

If you turn on sync, Keyski writes shortcuts and notes to `iCloud Drive/Keyski/rules.json`. You can include snapping settings. Apple's iCloud Drive transfers the file under your Apple Account. Keyski does not receive your Apple password. Other Macs using that account can read the file.

## Your controls

[Manage access and sync](CONNECTIONS.md) at any time. To remove saved data, turn off sync on each Mac, quit Keyski, then remove its Application Support folder, any exports and any Keyski files in iCloud Drive you no longer need. Turning sync off alone leaves the cloud file in place. Deleting a synced file can affect your other devices. macOS manages log retention and backup copies separately.

For privacy questions, contact the publisher through the page where you obtained Keyski. Do not post your rules file or logs publicly.

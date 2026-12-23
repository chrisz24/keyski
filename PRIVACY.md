# Keyski privacy policy

Effective December 23, 2026 · Mac version 0.4.4

Keyski processes keyboard and window events on your Mac. It uses no analytics or advertising SDKs and requires no Keyski account.

## While Keyski runs

Keyski checks key codes and modifiers against your shortcuts. It uses the active app and, for remote desktop support, the process that sent the event. It checks pointer locations and window positions for snapping and scaling windows between displays. It can identify the app using Secure Input to explain why shortcuts stopped working.

When you enable text replacements, Keyski tracks progress through matching shortcuts in memory as you type. It sends deletion keystrokes and the replacement text to the active app without using the clipboard. Replacement shortcuts and their text are saved in local macOS preferences, outside shortcut exports and iCloud sync. Avoid storing passwords or other secrets in replacements.

When you browse commands, Keyski reads menu titles from the selected app. Titles may include recent file names or window names. Keyski saves the selected menu path with your rule and includes it in exports and optional iCloud sync. Other menu titles stay in memory while you browse.

The menu bar can show the most recent shortcut, its result, app or remote service and time. This information stays in memory until replaced or Keyski quits. The distributed app keeps no typing history. macOS diagnostic logs can contain operational messages about permissions, startup, sync and file errors.

## Optional issue reports

Keyski keeps up to 50 recent health events in memory until you quit. These cover the keyboard service, pause and resume, and file or sync failures. Each entry contains a time, a predefined event name and, for some failures, a numeric error code. The report also shows the app and macOS versions, permission status, Secure Input status and iCloud sync state. Diagnostics exclude keystrokes, shortcut definitions, text replacements, app names, file paths and the development shortcut log.

Choose **Help → Request Support** to review the diagnostics or leave them out. You can copy the report, save a text file or create a draft addressed to keyski@chrisziko.net. Keyski does not upload reports automatically. Your mail app handles the draft and delivery. If you send the email, support receives your email address and the contents you choose to share. Leave private details out of your description.

## What you save

Recorded shortcuts, app identifiers, exceptions, notes and window settings are stored under `~/Library/Application Support/Keyski/`. This folder can also contain backup copies, unreadable files set aside for recovery and a copy used to merge iCloud changes. Mac-specific preferences stay in macOS settings. Exported files go where you choose. Anyone with access to these files may be able to see your shortcuts and notes. Keep sensitive text out of notes.

## Optional iCloud Drive

If you turn on sync, Keyski writes shortcuts and notes to `iCloud Drive/Keyski/rules.json`. You can include snapping settings. Apple's iCloud Drive transfers the file under your Apple Account. Keyski does not receive your Apple password. Other Macs using that account can read the file.

## Software updates

Sparkle checks updates.chrisziko.net over HTTPS once a day while Keyski is running and when you choose Check for Updates. The server receives your IP address, the requested file and standard request information such as the app and updater versions. Downloads also request the selected release archive. System profiling is off. Keyski sends no keystrokes, menu titles, shortcuts or documents with these requests.

Turn off daily checks in Settings → General → Software Updates to check only on request. Automatic downloads and installation are optional and off by default.

## Your controls

[Manage access and sync](CONNECTIONS.md) at any time. To remove saved data, turn off sync on each Mac, quit Keyski, then remove its Application Support folder, any exports and any Keyski files in iCloud Drive you no longer need. Turning sync off alone leaves the cloud file in place. Deleting a synced file can affect your other devices. macOS manages log retention and backup copies separately.

For privacy questions, contact the publisher through the page where you obtained Keyski. Do not post your rules file or logs publicly.

# Permissions and connections

Move Keyski to Applications before opening it. Look for its menu bar icon. No Keyski account, API key or remote desktop login is required.

## Accessibility

Choose **Open System Settings** during setup. Under **Privacy & Security → Accessibility**, turn on Keyski. This lets it replace key presses, read and select menu commands, and move windows. Without access, you can edit rules but they cannot run. Keyski checks access automatically.

If the switch is already on and shortcuts still fail after replacing the app, quit Keyski, remove its stale entry with the minus button, then add the current app with the plus button and reopen it. Check for a Secure Input notice before changing permissions. Secure Input can temporarily block shortcuts even with permission.

## Input Monitoring

Only enable this if Keyski requests it after Accessibility is on. Under **Privacy & Security → Input Monitoring**, allow Keyski to observe keyboard events. Reopen it if macOS asks. If denied when required, remapping stays unavailable. You can revoke either permission in the same pane.

## Optional settings

- **Software Updates** in Settings → General checks updates.chrisziko.net daily while Keyski is running. Automatic installation is opt-in. If the server is unreachable, your shortcuts keep working. Use **Check for Updates…** to retry.

- **Open at Login** starts Keyski when you sign in. Turn it off in Keyski or under **System Settings → General → Login Items & Extensions**.
- **iCloud Sync** needs iCloud Drive on Macs signed in to the same Apple Account. In **Keyski Settings → iCloud**, enable sync and review which copy to keep if prompted. Disable sync on each Mac to stop sharing. Local shortcuts still work. See [Privacy](PRIVACY.md) for file removal.
- **Window snapping** can overlap with macOS tiling. Choose one during setup. If you turn off macOS tiling, you can restore it in **System Settings → Desktop & Dock → Windows**. Quitting Keyski alone does not restore that setting.
- **Remote Desktop** options adjust keys sent by other apps. Keyski does not connect to remote computers or sign in to those services.

Before uninstalling, turn off Open at Login and any sync you no longer want. Quit from the menu bar, revoke permissions and move the app to Trash. Your rules remain available for a later install.

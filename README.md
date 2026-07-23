<div align="center">

<img src="docs/icon.png" alt="Closent" width="128" height="128" />

# Closent for Mac

**Keep your Mac apps alive.**
A tiny menu bar utility that watches the apps you pin and re-opens them the moment they quit or crash.

</div>

---

The macOS port of [Closent](https://github.com/b03tz/closent). Same idea, rebuilt on native macOS APIs.

## Why

Some apps you just want running, always. Your timer, your messenger, the PWA you live inside all day. If they crash or you accidentally quit them, you want them back without thinking about it.

Closent sits in the menu bar and brings them straight back.

## Features

- **Menu bar app**, no Dock icon and no window in your way
- **Pin running apps**, picked from a list of what is open right now
- **Pin anything installed**, whether it is running or not
- **First-class PWA support**. Chrome, Edge, Brave and Safari web apps are pinned exactly like any other app, with no shortcut hunting and no window-title guesswork
- **Event driven**, using `NSWorkspace` termination notifications rather than polling, so an app comes back within a second. A periodic sweep runs as a safety net for anything missed during startup or after waking from sleep
- **Crash-loop protection**. Each failed relaunch doubles the delay and Closent eventually gives up with a notification, instead of spawning processes forever
- **Background relaunch**, optionally bringing an app back without stealing focus
- **Per-app pause** for 15 minutes, 1 hour or indefinitely, plus a global pause toggle
- **Launch at login**, using `SMAppService`, with no admin rights needed
- **Signed and notarised**, so it opens with a normal double-click

## Install

1. Download `Closent-1.0.0.zip` from [Releases](../../releases).
2. Unzip it and drag **Closent.app** to your Applications folder.
3. Open it. A pin icon appears in the menu bar.

Requires macOS 14 (Sonoma) or later. Universal binary, native on both Apple Silicon and Intel.

The build is signed with a Developer ID certificate and notarised by Apple, so there is no Gatekeeper warning and no right-click workaround.

## Usage

### Pin a running app

1. Click the pin icon in the menu bar and choose **Manage Pins**.
2. Click **+**.
3. Pick the app from the **Running** tab and click **Pin**.

That is the whole setup. Closent starts watching immediately.

### Pin a web app (PWA)

Web apps live in the **Web Apps** tab. Chrome, Edge and Brave install each PWA into `~/Applications/<Browser> Apps.localized/`, and Safari puts its "Add to Dock" web apps in `~/Applications/`. Closent finds all of them.

No special handling is needed on macOS. Every PWA is a real app bundle with its own stable bundle identifier, so Closent matches it the same way it matches Safari or Xcode.

### Per-app settings

Select a pin in the Manage Pins window to change:

| Setting | What it does |
|---|---|
| **Watch this app** | Turns monitoring on or off for this pin without unpinning it. |
| **Relaunch in the background** | Brings the app back without pulling focus away from what you are doing. |
| **Relaunch after** | How long to wait before bringing the app back. Defaults to 2 seconds. |
| **Give up after** | How many rapid quits in a row before Closent stops trying. Set to 0 to never give up. |

Each failed relaunch doubles the wait, up to 5 minutes. An app that stays up for a minute is considered healthy and its failure count resets.

### Quick actions

The menu bar dropdown has a submenu per pinned app with **Launch Now**, the pause options, **Show in Finder** and **Unpin**, plus a master **Watch pinned apps** switch and the **Launch at Login** toggle.

### Config location

`~/Library/Application Support/Closent/config.json`, plain JSON and hand-editable. Closent reads it at startup, so quit and reopen after editing by hand.

Unknown and missing fields are tolerated, so hand-edits and version upgrades will not wipe your pins. If the file ever becomes unreadable it is moved aside to `config.json.corrupt` rather than overwritten.

## Build from source

Requires Xcode 15 or later.

```sh
git clone https://github.com/b03tz/ClosentMac.git
cd ClosentMac
./Scripts/build-app.sh
open dist/Closent.app
```

Add `--universal` for a build that runs natively on both Apple Silicon and Intel.

There is no Xcode project to maintain. The script builds with Swift Package Manager and assembles the app bundle itself, then ad-hoc signs it, which is fine for local use.

### Releasing

`./Scripts/release.sh` builds universal, signs with a Developer ID certificate and the hardened runtime, submits to Apple's notary service, staples the ticket and writes a shippable zip.

It needs two one-time setup steps:

1. A **Developer ID Application** certificate in your keychain, created from Xcode under Settings, Accounts, Manage Certificates. Only the Account Holder can create this type.
2. Notarisation credentials stored in your keychain:

   ```sh
   xcrun notarytool store-credentials "closent" \
       --apple-id you@example.com --team-id YOURTEAMID
   ```

   The password prompt wants an app-specific password from [appleid.apple.com](https://appleid.apple.com), not your Apple ID password.

The script finds the identity in the keychain and derives the Team ID from it. Override with `CODESIGN_IDENTITY` and `NOTARY_PROFILE` if you have more than one.

### Regenerating the icon

`Resources/AppIcon.icns` is generated from the Windows icon:

```sh
sips -s format png Closent.ico --out base.png
mkdir Closent.iconset
for size in 16 32 128 256 512; do
    sips -z $size $size base.png --out "Closent.iconset/icon_${size}x${size}.png"
done
iconutil -c icns Closent.iconset -o Resources/AppIcon.icns
```

## How it differs from the Windows version

The Windows build needs three match strategies because Windows gives no stable identity to a browser-hosted app. macOS does, so most of that machinery disappears.

| Windows Closent | Closent for Mac |
|---|---|
| WinForms `NotifyIcon` tray | SwiftUI `MenuBarExtra` |
| Polls every 5 seconds | `NSWorkspace.didTerminateApplicationNotification` plus a safety-net sweep |
| WMI `Win32_Process` command-line matching | not needed |
| `EnumWindows` window-title matching | not needed |
| `.lnk` shortcuts via `WScript.Shell` COM | `.app` bundles via `NSWorkspace.openApplication` |
| Registry `HKCU\...\Run` | `SMAppService` |
| `%AppData%\Closent\config.json` | `~/Library/Application Support/Closent/config.json` |

### Why PWAs need no workaround here

On Windows a Chrome PWA is just `chrome.exe --app-id=...`, indistinguishable from any other Chrome process without reading the command line or the window title. On macOS the browser installs a real app bundle:

```
~/Applications/Chrome Apps.localized/Personal Assistant.app
  CFBundleIdentifier = com.google.Chrome.app.lggbpjeedkhkoacakingaieajnpmhcde
  CFBundleExecutable = app_mode_loader
```

That shim registers with LaunchServices under its own stable bundle identifier, so it appears in `NSWorkspace.runningApplications` and fires termination notifications exactly like a normal app.

Closent matches on bundle identifier and re-resolves the path through LaunchServices on every launch, so a browser update that regenerates the bundle will not break the pin.

### Things macOS does differently

- **Closing a window is not quitting.** Many Mac apps keep running with no windows open. Closent triggers on process termination only. It deliberately does not force a window open on a running app, because that would require Accessibility permission.
- **A deliberate quit looks the same as a crash.** The system does not say which, so quitting a pinned app brings it straight back. Use the per-app pause when you actually want it gone for a while.
- **No permission prompts.** Listing and launching apps needs nothing from the privacy system. Reading other apps' window titles would require Screen Recording or Accessibility access, which is a large part of why the window-title strategy was not ported.

## Tech

- Swift 6 and SwiftUI, targeting macOS 14
- `MenuBarExtra` for the menu bar, `LSUIElement` to stay out of the Dock
- `NSWorkspace` notifications for termination and launch events
- `NSRunningApplication` and LaunchServices for identity and resolution
- `SMAppService` for the login item, falling back to a LaunchAgent on unsigned builds
- Swift Package Manager, no third-party dependencies

## Project layout

```
Sources/Closent/
  Models.swift        PinnedApp and Config, lenient Codable
  ConfigStore.swift   debounced atomic JSON persistence
  AppCatalog.swift    running, installed and web app discovery
  AppMonitor.swift    termination watching, backoff, relaunch
  LoginItem.swift     SMAppService with LaunchAgent fallback
  AppState.swift      shared observable root
  ClosentApp.swift    entry point and menu bar UI
  PinsWindow.swift    management window and app picker
Resources/            Info.plist, AppIcon.icns
Scripts/              build-app.sh, release.sh
```

## License

MIT.

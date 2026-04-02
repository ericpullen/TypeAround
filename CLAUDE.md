# CLAUDE.md

This file provides guidance to Claude Code when working with code in this repository.

## What This Is

TypeAround is a macOS menu bar utility that bypasses paste restrictions by simulating keyboard input. It reads text from the clipboard (with history) or directly from the macOS Keychain and fires CGEvent keystrokes character by character into whatever field has focus -- the target app sees it as human typing.

Originally developed as the Swift rewrite of [Force Paste](https://github.com/EvanHahn/Force-Paste).

## Architecture

The entire app is a single Swift file (`TypeAround.swift`) with no dependencies beyond AppKit, Security, and ServiceManagement. There is no Xcode project -- it compiles directly with `swiftc`.

Key pieces:

| Component | Purpose |
|-----------|---------|
| `AppDelegate` | App lifecycle, menu bar setup, settings window, about window, action handlers. Conforms to `NSMenuDelegate` for dynamic menu rebuilding |
| `typeString(_:withDelay:)` | Core keystroke simulation via `CGEvent` -- iterates UTF-16 code units and posts keyDown/keyUp events. Supports configurable delay and jitter between keystrokes |
| `pasteText(_:)` | Shared paste logic with large-paste warning, focus restoration, and delay support |
| `fetchPasswordFromKeychain(service:account:)` | Queries both `kSecClassInternetPassword` and `kSecClassGenericPassword` to cover all Keychain entry types |
| `listKeychainEntries()` | Lists all accessible keychain entries for the browser UI |
| `checkClipboard()` | Polls `NSPasteboard.changeCount` every 0.5s to maintain clipboard history (up to 5 entries) |
| `menuNeedsUpdate(_:)` | Dynamically rebuilds the menu bar menu with clipboard history, saved passwords, and settings |
| `openSettings()` | Settings window built with `NSStackView` and Auto Layout |
| `openKeychainBrowser()` | Searchable table of keychain entries with `NSTableView` |
| `openCreatePassword()` | Dialog to create new generic keychain passwords |
| `openAbout()` | About window with icon, version, copyright, and GitHub link |

## Scripts

| Script | Purpose |
|--------|---------|
| `build.sh [version]` | Compiles, assembles `.app` bundle, stamps version, code signs with Developer ID |
| `local_deploy.sh [version]` | Runs `build.sh` then installs to `/Applications` |
| `release.sh <version>` | Builds, zips, tags, pushes tag, creates GitHub release with `gh` |
| `make_icon.sh <png>` | Converts a PNG to `AppIcon.icns` with all required sizes |

## Building

```sh
./build.sh           # default version from source
./build.sh 1.0.0     # explicit version
./local_deploy.sh    # build + install to /Applications
```

The build script stamps the version into a temp copy of the Swift source and into the bundle's `Info.plist`, then code signs with the Developer ID identity specified in `build.sh`.

## Data Storage

- **Saved passwords**: `UserDefaults` key `savedPasswords` -- array of `[["service": "...", "account": "..."]]`. Actual passwords stay in Keychain.
- **Settings**: `UserDefaults` keys `characterWarningThreshold`, `keystrokeDelayMs`, `keystrokeJitterMs`
- **Clipboard history**: in-memory only, never persisted. Passwords are excluded via `recentlyTypedPasswords` set.
- **Launch at login**: managed via `SMAppService.mainApp` (macOS 13+)

## Keychain Integration

Saved passwords are identified by service + account and looked up at paste time. The app tries `kSecClassInternetPassword` first (website credentials), then falls back to `kSecClassGenericPassword`. Passwords are never written to the clipboard and never stored by TypeAround.

The Keychain browser and create-password features access the **login keychain** only. iCloud Keychain / Passwords app entries are not accessible due to Apple's access control restrictions.

## Important Constraints

- The app has no Dock icon (`LSUIElement = true`) and no main window -- it is purely menu bar driven.
- No third-party dependencies. Keep it that way.
- No Xcode project -- the single-file `swiftc` build is intentional for simplicity.
- If adding features, prefer extending the existing `AppDelegate` rather than introducing new files or classes unless the complexity clearly warrants it.
- The menu is rebuilt dynamically on every open via `NSMenuDelegate.menuNeedsUpdate` -- do not cache menu items.
- Code signing uses a Developer ID certificate. Ad-hoc signing causes accessibility permission to reset on every rebuild.

## GitHub Pages

The project site lives in `docs/index.html` and is deployed via GitHub Pages from the `/docs` folder on `main`.

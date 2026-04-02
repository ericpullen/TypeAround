# TypeAround

TypeAround is a macOS menu bar utility that bypasses paste restrictions by simulating keyboard input. It reads text from your clipboard or directly from the macOS Keychain and types it character by character into whatever field has focus -- the target app sees it as human typing.

Some fields block standard paste: password dialogs, remote desktop sessions, VDI environments, legacy web forms. TypeAround works around all of them using the macOS accessibility APIs, so the target app never knows the difference.

Originally developed as a Swift rewrite of [Force Paste](https://github.com/EvanHahn/Force-Paste).

## Features

- **Clipboard history** -- keeps your last 5 clipboard entries accessible from the menu bar (passwords are automatically excluded from history)
- **Multiple saved Keychain passwords** -- configure any number of Keychain credentials; type them into restricted fields without ever exposing them on the clipboard
- **Keystroke delay and jitter** -- configurable per-character delay (default 20ms) and random jitter (default 10ms) to satisfy VDI and remote desktop systems that drop fast synthetic keystrokes
- **Large paste warning** -- prompts for confirmation when typing more than a configurable character threshold (default 100)
- **Launch at login** -- optional toggle in Settings (macOS 13+)
- **Code signed** -- builds are signed with a Developer ID certificate and include a hardened runtime entitlement
- **No Dock icon** -- lives entirely in the menu bar

## Requirements

- macOS 12 or later
- Accessibility permission (TypeAround prompts for this on first launch)

Grant or verify access at: **System Settings > Privacy & Security > Accessibility > TypeAround**

Without this permission, TypeAround cannot send keystrokes and all paste actions will be blocked.

## Installation

### Download a release

Download the latest `TypeAround-<version>.zip` from the [Releases](https://github.com/ericpullen/TypeAround/releases) page, unzip it, and move `TypeAround.app` to `/Applications`.

### Build from source

```sh
./build.sh
```

This compiles `TypeAround.swift`, assembles a `.app` bundle, code signs it, and produces `TypeAround.app` in the current directory. Move it to `/Applications` and launch it.

You can pass an optional version number:

```sh
./build.sh 1.2.0
```

If omitted, the version defaults to the value of `appVersion` in `TypeAround.swift`.

To compile just the binary without a bundle (useful for quick iteration):

```sh
swiftc TypeAround.swift -o TypeAround -framework AppKit -framework Security
```

## Local development

`local_deploy.sh` builds the app and installs it directly to `/Applications`:

```sh
./local_deploy.sh          # uses the default version
./local_deploy.sh 1.2.0    # with an explicit version
```

This replaces any existing `TypeAround.app` in `/Applications`.

## Creating an app icon

`make_icon.sh` generates an `AppIcon.icns` file from a source PNG (should be at least 1024x1024):

```sh
./make_icon.sh icon_source.png
```

The resulting `AppIcon.icns` is automatically picked up by `build.sh` and included in the app bundle.

## Releasing a new version

```sh
./release.sh 1.0.0
```

This will:

1. Build the app with the version baked in
2. Code sign the bundle
3. Zip the `.app` bundle
4. Tag the commit as `v1.0.0` and push the tag
5. Create a GitHub release with the zip attached and auto-generated release notes
6. Clean up local build artifacts

Prerequisites: the [GitHub CLI](https://cli.github.com/) (`gh`) must be installed, and the working tree must be clean (no uncommitted changes).

## Usage

Click the clipboard icon in your menu bar. The menu shows:

- **Clipboard history** -- your most recent clipboard entries (up to 5), each showing a preview and character count. Click any entry to type it into the focused field.
- **Saved passwords** -- each configured Keychain credential, labeled as `account @ service`. Click to type the password.
- **Settings** -- configure keystroke delay, jitter, character warning threshold, launch at login, and manage saved passwords.
- **About TypeAround** -- version info and a link to the GitHub repo.
- **Quit**

After you click a menu item, TypeAround waits briefly for you to switch focus to the target field, then begins typing.

## How Keychain passwords work

TypeAround reads passwords from your **login keychain** -- the local keychain managed by Keychain Access. It does **not** read from iCloud Keychain or the macOS Passwords app.

Each saved password is identified by a service name (e.g., `example.com`) and an account (username). You can configure multiple entries in Settings, or use the built-in Keychain browser to search and select entries.

When you click a password menu item, TypeAround:

1. Queries the login keychain for `kSecClassInternetPassword` (website credentials) first
2. Falls back to `kSecClassGenericPassword` (application/generic credentials) if not found
3. Types the password directly into the focused field via simulated keystrokes

The password is never written to the clipboard and never stored by TypeAround -- it is fetched from the Keychain each time.

## Architecture

The entire app is a single Swift file (`TypeAround.swift`) with no dependencies beyond AppKit, Security, and ServiceManagement. There is no Xcode project -- it compiles directly with `swiftc`.

## License

MIT -- Eric Pullen

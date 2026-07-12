# FnSwitch

[English](README.md) | [日本語](README.ja.md)

FnSwitch is a macOS menu bar app that switches the function keys between two modes with `fn + esc` (customizable):

- Standard function keys: F1, F2, and so on
- Special features: display brightness, volume, media controls, and so on

## Build and run

```sh
./scripts/build.sh
open dist/FnSwitch.app
```

`build-app.sh` remains available as a compatibility entry point. Run `./scripts/build.sh --help` to see options for changing the build configuration, output path, or signing identity.

On first launch, allow FnSwitch under **System Settings > Privacy & Security > Input Monitoring**. The menu displays the current permission state and starts monitoring automatically after approval without requiring an app restart.

The menu bar shows `F1` in standard function key mode and `☀︎` in special feature mode. When the mode changes, FnSwitch briefly displays the current mode in the center of the screen. The menu also displays the installed FnSwitch version.

The toggle shortcut defaults to `fn + esc`. Use the **Shortcut** submenu to pick a preset (`fn + esc`, `⇧ + fn`) or choose **Set another key…** to record any combination: press a modifier-plus-key combination, or press and release two or more modifier keys together. Press `esc` alone to cancel recording.

## Build an installer package

Before notarizing for the first time, store your Apple notarization credentials in the login keychain. The app-specific password is not saved in this repository.

```sh
./scripts/store-notary-credentials.sh
```

Then build the app, sign it with Developer ID, create `dist/FnSwitch-0.2.0.pkg`, submit it for notarization, staple the notarization ticket, and validate the result. The Installer window and package metadata both display version `0.2.0`.

```sh
./scripts/build-installer.sh
```

The package installs `FnSwitch.app` in `/Applications`. By default, the script uses these identities for Team ID `Q6GG27UYG5`:

- `Developer ID Application: Noriaki Fukuyori (Q6GG27UYG5)`
- `Developer ID Installer: Noriaki Fukuyori (Q6GG27UYG5)`

Use `--no-notarize` to sign without notarizing, or `--no-sign` for an unsigned local build. Run `./scripts/build-installer.sh --help` for all available options.

## Launch at login

Choose **Launch at Login** from the FnSwitch menu bar menu. A checkmark indicates that automatic launch is enabled. If macOS requires approval, FnSwitch opens **System Settings > General > Login Items** so you can allow it.

## Requirements

- macOS 13 or later
- Swift 5.9 or later when building from source

FnSwitch applies the keyboard preference through the `activateSettings` executable included with macOS. This is a private system executable and may change in a future macOS release.

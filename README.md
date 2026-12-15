# NotchFlow

<p align="center"><img src="Assets/AppIcon.png" alt="NotchFlow app icon" width="180"></p>

A lightweight macOS notch companion for live music controls and focus sessions.

## Features

- Shows playback information and controls for Spotify, Apple Music, and supported browser media.
- Expands from the MacBook notch, with support for external displays.
- Includes a focus timer with selectable 5, 25, 50, and 90 minute sessions.
- Opens from the menu bar or the `⌥⌘N` keyboard shortcut.

## Requirements

- macOS 14 or later
- Swift 5.10 or a compatible Xcode toolchain

## Build and run

```sh
swift run
```

To package a standalone app:

```sh
./scripts/build_app.sh
```

The app bundle is written to `build/NotchFlow.app`. To copy it to `/Applications` and launch it:

```sh
./scripts/install.sh
```

macOS may request Automation permission for controlling supported media apps and browser tabs.

# MicMute

Minimal native macOS menu bar app that adds a one-click microphone mute toggle.

## Features
- **Left-click** the menu bar mic icon to instantly mute/unmute your default input device.
  - Monochrome mic icon = live
  - Red slashed mic icon = muted
- **Right-click** (or Control-click) the icon to see the active microphone name, toggle mute, or quit.
- Automatically follows input device changes (e.g., plugging in a USB mic or switching to AirPods) and stays in sync with macOS Sound settings.
- Runs purely in the menu bar (`LSUIElement = true`) with no Dock icon and zero third-party dependencies.
- Builds as a **Universal Binary (`arm64` + `x86_64`)** compatible with both Apple Silicon and Intel Macs running macOS 13 (Ventura) or newer.

## Requirements
- **To run `MicMute.app`:** macOS 13 (Ventura) or newer (Apple Silicon or Intel).
- **To build from source:** Xcode Command Line Tools (`xcode-select --install`).

## Build & Run

```bash
chmod +x build.sh
./build.sh --run
```

To also copy `MicMute.app` into `/Applications`:

```bash
./build.sh --install --run
```

## Copying to Another Mac
Because `MicMute.app` is ad-hoc signed rather than notarized with an Apple Developer ID, macOS Gatekeeper may block it the first time you transfer it to another Mac (e.g., via AirDrop or download). To allow it:

```bash
xattr -dr com.apple.quarantine /Applications/MicMute.app
```

Alternatively, try opening the app once, then click **Open Anyway** under **System Settings → Privacy & Security**.

## Launch at Login (Optional)
Open **System Settings → General → Login Items & Extensions**, click **+**, and add `MicMute.app`.

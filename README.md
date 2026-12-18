# MicMute

Minimal native macOS menu bar app that adds a one-click microphone mute toggle.

## Features
- **Left-click** the menu bar mic icon to instantly mute/unmute your default input device.
  - Monochrome mic icon = live
  - Red slashed mic icon = muted
- **Right-click** (or Control-click) the icon to see the active microphone name, toggle mute, or quit.
- Automatically follows input device changes (e.g., plugging in a USB mic or switching to AirPods) and stays in sync with macOS Sound settings.
- Runs purely in the menu bar (`LSUIElement = true`) with no Dock icon and zero third-party dependencies.

## Build & Run

```bash
chmod +x build.sh
./build.sh --run
```

To also copy `MicMute.app` into `/Applications`:

```bash
./build.sh --install --run
```

## Launch at Login (Optional)
Open **System Settings → General → Login Items & Extensions**, click **+**, and add `MicMute.app`.

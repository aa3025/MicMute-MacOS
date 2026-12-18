import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let audio = AudioController()
    private var latestState: AudioController.State

    override init() {
        self.latestState = audio.currentState()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusBarButtonClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        audio.onStateChange = { [weak self] state in
            Task { @MainActor in
                self?.apply(state: state)
            }
        }

        apply(state: audio.currentState())
    }

    @objc private func statusBarButtonClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            audio.toggleMute()
            return
        }

        let isContextClick =
            event.type == .rightMouseUp ||
            (event.type == .leftMouseUp && event.modifierFlags.contains(.control))

        if isContextClick {
            showContextMenu()
        } else {
            audio.toggleMute()
        }
    }

    private func showContextMenu() {
        let state = audio.currentState()
        apply(state: state)

        let menu = NSMenu()
        menu.delegate = self

        let statusLabel: String
        if !state.hasInputDevice {
            statusLabel = "No Microphone Detected"
        } else if !state.canControl {
            statusLabel = "\(state.deviceName) (No OS Mute Control)"
        } else {
            statusLabel = "\(state.deviceName) — \(state.isMuted ? "Muted" : "Live")"
        }

        let headerItem = NSMenuItem(title: statusLabel, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        menu.addItem(.separator())

        let toggleTitle = state.isMuted ? "Unmute Microphone" : "Mute Microphone"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleFromMenu), keyEquivalent: "")
        toggleItem.target = self
        toggleItem.isEnabled = state.hasInputDevice && state.canControl
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit MicMute", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
    }

    @objc private func toggleFromMenu() {
        audio.toggleMute()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func apply(state: AudioController.State) {
        latestState = state
        guard let button = statusItem.button else { return }

        if !state.hasInputDevice {
            let image = NSImage(
                systemSymbolName: "mic.slash",
                accessibilityDescription: "No Microphone"
            )
            image?.isTemplate = true
            button.image = image
            button.appearsDisabled = true
            button.toolTip = "No Microphone Detected (Right-click for menu)"
            return
        }

        button.appearsDisabled = false

        if state.isMuted {
            let config = NSImage.SymbolConfiguration(paletteColors: [.systemRed])
            let image = NSImage(
                systemSymbolName: "mic.slash.fill",
                accessibilityDescription: "Microphone Muted"
            )?.withSymbolConfiguration(config)
            image?.isTemplate = false
            button.image = image
            button.toolTip = "\(state.deviceName): Muted (Click to unmute, Right-click for menu)"
        } else {
            let image = NSImage(
                systemSymbolName: "mic.fill",
                accessibilityDescription: "Microphone Live"
            )
            image?.isTemplate = true
            button.image = image
            button.toolTip = "\(state.deviceName): Live (Click to mute, Right-click for menu)"
        }
    }
}

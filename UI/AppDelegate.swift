import Cocoa
import SwiftUI

@MainActor
final class PaperRailAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private let model = PaperRailModel.shared

    private var statusTitleItem: NSMenuItem!
    private var toggleTilingItem: NSMenuItem!
    private var focusModeItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        setupStatusItem()
        wireEngineCallbacks()

        model.refreshSystemInfo()
        if !model.isAccessibilityTrusted {
            model.startTrustPollingIfNeeded()
            openSettingsWindow()
        } else if model.tilingEnabled {
            _ = model.tryStartEngineWithConflictCheck(interactive: true)
        }
        updateMenuState()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        PDInputManager.shared().stop()
        let engine = PDTilingEngine.shared()
        engine.stop()
        PDFocusIndicator.shared().hide()
        engine.afterWindowFrameRestore {
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettingsWindow()
        return true
    }

    private func wireEngineCallbacks() {
        PDTilingEngine.shared().onFocusIndicatorUpdate = { visible, cgFrame, wid in
            PDFocusIndicator.shared().updateVisible(visible, cgFrame: cgFrame, targetWindowID: wid)
        }
        PDTilingEngine.shared().onStateChanged = { [weak self] running in
            Task { @MainActor in
                self?.model.isEngineRunning = running
                self?.updateMenuState()
            }
        }
        PDTilingEngine.shared().onBehaviorModeChanged = { [weak self] _, placementMode in
            Task { @MainActor in
                if let self, self.model.placementMode != placementMode {
                    self.model.placementMode = placementMode
                }
                self?.updateMenuState()
            }
        }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = statusItem.button {
            btn.image = makeMenuBarIcon(active: true)
            btn.image?.isTemplate = true
            btn.toolTip = "PaperRail — Scrolling Window Manager"
        }

        let menu = NSMenu()

        statusTitleItem = NSMenuItem(title: "PaperRail: Initializing…", action: nil, keyEquivalent: "")
        statusTitleItem.isEnabled = false
        menu.addItem(statusTitleItem)
        menu.addItem(.separator())

        toggleTilingItem = NSMenuItem(title: "Enable Tiling", action: #selector(toggleTilingAction), keyEquivalent: "")
        toggleTilingItem.target = self
        menu.addItem(toggleTilingItem)

        let retileItem = NSMenuItem(title: "Retile Current Space", action: #selector(retileAction), keyEquivalent: "")
        retileItem.target = self
        menu.addItem(retileItem)

        let restartItem = NSMenuItem(title: "Restart Tiling Engine", action: #selector(restartEngineAction), keyEquivalent: "")
        restartItem.target = self
        menu.addItem(restartItem)

        menu.addItem(.separator())

        let centerItem = NSMenuItem(title: "Center Focused Window", action: #selector(centerWindowAction), keyEquivalent: "")
        centerItem.target = self
        menu.addItem(centerItem)

        focusModeItem = NSMenuItem(title: "Focus Mode: Default", action: #selector(switchFocusModeAction), keyEquivalent: "")
        focusModeItem.target = self
        menu.addItem(focusModeItem)

        let fullWidthItem = NSMenuItem(title: "Toggle Full Width", action: #selector(fullWidthAction), keyEquivalent: "")
        fullWidthItem.target = self
        menu.addItem(fullWidthItem)

        let floatItem = NSMenuItem(title: "Attach / Detach Scratch Window", action: #selector(toggleFloatingAction), keyEquivalent: "")
        floatItem.target = self
        menu.addItem(floatItem)

        let scratchLayerItem = NSMenuItem(title: "Show / Hide Scratch Layer", action: #selector(toggleScratchLayerAction), keyEquivalent: "")
        scratchLayerItem.target = self
        menu.addItem(scratchLayerItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit PaperRail", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func updateMenuState() {
        model.refreshSystemInfo()
        let running = PDTilingEngine.shared().isRunning
        let hz = Int(round(model.detectedRefreshRate))

        if !model.isAccessibilityTrusted {
            statusTitleItem.title = "PaperRail: Accessibility Permission Needed"
        } else if running {
            statusTitleItem.title = "PaperRail: Active (\(hz) Hz)"
        } else {
            statusTitleItem.title = "PaperRail: Paused"
        }

        toggleTilingItem.title = running ? "Disable Tiling" : "Enable Tiling"
        if let fmItem = focusModeItem {
            let modeTitle: String
            switch PDTilingEngine.shared().activeSpaceFocusMode() {
            case .center: modeTitle = "Center"
            case .edge:   modeTitle = "Edge"
            default:      modeTitle = "Default"
            }
            fmItem.title = "Focus Mode: \(modeTitle)"
        }
        if let btn = statusItem.button {
            btn.image = makeMenuBarIcon(active: running)
            btn.image?.isTemplate = true
        }
    }

    private func makeMenuBarIcon(active: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { rect in
            let color = active ? NSColor.labelColor : NSColor.labelColor.withAlphaComponent(0.45)
            color.setFill()
            color.setStroke()

            let leftPane = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 3.5, width: 3.2, height: 11.0), xRadius: 1.0, yRadius: 1.0)
            leftPane.lineWidth = 1.1
            leftPane.stroke()

            let midPane = NSBezierPath(roundedRect: NSRect(x: 6.2, y: 2.5, width: 5.6, height: 13.0), xRadius: 1.3, yRadius: 1.3)
            midPane.fill()

            let rightPane = NSBezierPath(roundedRect: NSRect(x: 13.3, y: 3.5, width: 3.2, height: 11.0), xRadius: 1.0, yRadius: 1.0)
            rightPane.lineWidth = 1.1
            rightPane.stroke()
            return true
        }
        return img
    }

    @objc private func toggleTilingAction() {
        model.setTilingEnabled(!PDTilingEngine.shared().isRunning, interactive: true)
        updateMenuState()
    }

    @objc private func retileAction() {
        PDTilingEngine.shared().retileActiveSpace()
    }

    @objc private func restartEngineAction() {
        model.restartEngine()
        updateMenuState()
    }

    @objc private func centerWindowAction() {
        PDTilingEngine.shared().perform(.centerWindow)
    }

    @objc private func switchFocusModeAction() {
        PDTilingEngine.shared().perform(.switchFocusMode)
    }

    @objc private func fullWidthAction() {
        PDTilingEngine.shared().perform(.toggleFullWidth)
    }

    @objc private func toggleFloatingAction() {
        PDTilingEngine.shared().perform(.toggleFloating)
    }

    @objc private func toggleScratchLayerAction() {
        PDTilingEngine.shared().perform(.toggleScratchLayer)
    }

    @objc func openSettingsWindow() {
        if settingsWindow == nil {
            let view = SettingsView(model: model)
            let hosting = NSHostingController(rootView: view)
            let win = NSWindow(contentViewController: hosting)
            win.title = "PaperRail Settings"
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            win.level = .floating
            win.setContentSize(NSSize(width: 780, height: 590))
            win.minSize = NSSize(width: 720, height: 520)
            win.center()
            win.isReleasedWhenClosed = false
            win.delegate = self
            settingsWindow = win
        }

        NSApp.setActivationPolicy(.regular)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if let closing = notification.object as? NSWindow, closing == settingsWindow {
            PDInputManager.shared().recordingShortcut = false
            NSApp.setActivationPolicy(.accessory)

            DispatchQueue.main.async { [weak self] in
                guard let self, self.settingsWindow === closing else { return }
                self.settingsWindow?.delegate = nil
                self.settingsWindow?.contentViewController = nil
                self.settingsWindow = nil
            }
        }
    }
}

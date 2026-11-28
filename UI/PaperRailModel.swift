import Foundation
import SwiftUI
import AppKit
import ApplicationServices

@MainActor
final class PaperRailModel: ObservableObject {
    static let shared = PaperRailModel()

    @Published var isEngineRunning: Bool = false
    @Published var isAccessibilityTrusted: Bool = AXIsProcessTrusted()
    @Published var activeConflicts: [PDConflictInfo] = []
    @Published var detectedRefreshRate: Double = 60.0
    @Published var statusBannerMessage: String?

    @Published var tilingEnabled: Bool = true
    @Published var launchAtLogin: Bool = false
    @Published var defaultWindowWidth: Double = 0.0
    @Published var maximizeWidthPercent: Double = 1.0
    @Published var widthPresets: [Double] = [0.382, 0.5, 0.618, 0.8, 1.0]
    @Published var heightPresets: [Double] = [0.382, 0.5, 0.618]
    @Published var placementMode: PDPlacementMode = .rightOfFocused
    @Published var defaultFocusMode: PDFocusMode = .default
    @Published var autoCenterNarrowStrip: Bool = true
    @Published var focusFollowsMouse: Bool = false
    @Published var mouseFollowsFocus: Bool = false
    @Published var infiniteLoop: Bool = false
    @Published var excludedApps: [String] = []

    @Published var innerGap: Double = 10
    @Published var outerGapTop: Double = 10
    @Published var outerGapBottom: Double = 10
    @Published var outerGapLeft: Double = 10
    @Published var outerGapRight: Double = 10
    @Published var edgeSpacing: Double = 4
    @Published var indicatorStyle: PDIndicatorStyle = .pill
    @Published var indicatorColor: Color = Color(red: 0.24, green: 0.58, blue: 1.0)
    @Published var indicatorOpacity: Double = 0.9
    @Published var indicatorWidth: Double = 44
    @Published var indicatorThickness: Double = 4
    @Published var indicatorOffset: Double = 4
    @Published var indicatorCornerRadius: Double = 10
    @Published var indicatorAutoCornerRadius = true

    @Published var animationsEnabled: Bool = true
    @Published var animationDuration: Double = 0.25
    @Published var animationSpeed: Double = 1.0
    @Published var autoRefreshRate: Bool = true
    @Published var manualRefreshRate: Int = 100
    @Published var animationStyle: PDAnimationStyle = .easeOutCubic
    @Published var springStiffness: Double = 440
    @Published var springDamping: Double = 42
    @Published var reducedMotion: Bool = false
    @Published var deferFocusActivation: Bool = true

    @Published var titleBarDragEnabled: Bool = true
    @Published var dragModifier: PDDragModifier = .optionCommand
    @Published var rearrangeModifier: PDDragModifier = .optionShift
    @Published var gestureFingers: Int = 3
    @Published var gestureSensitivity: Double = 1.25
    @Published var gestureMomentum: Bool = true
    @Published var naturalScrolling: Bool = true

    @Published var shortcuts: [String: [String: Any]] = [:]
    @Published var f18Action: PDAction = .focusLeft
    @Published var f19Action: PDAction = .focusRight
    @Published var mouseButton4Action: PDAction = .none
    @Published var mouseButton5Action: PDAction = .none

    private var suppressApply = false
    private var trustPollTimer: Timer?

    private init() {
        loadFromStore()
        refreshSystemInfo()
    }

    func loadFromStore() {
        let cfg = PDConfigStore.shared().loadConfig()

        let luaPath = PDConfigStore.shared().luaInitFilePath
        if FileManager.default.fileExists(atPath: luaPath) {
            try? PDLuaBridge.shared().loadUserLuaScript(atPath: luaPath, into: cfg)
        }
        applyConfigToPublished(cfg)
    }

    private func applyConfigToPublished(_ cfg: PDConfig) {
        suppressApply = true
        defer { suppressApply = false }

        tilingEnabled = cfg.tilingEnabled
        launchAtLogin = cfg.launchAtLogin
        defaultWindowWidth = cfg.defaultWindowWidth
        maximizeWidthPercent = cfg.maximizeWidthPercent
        widthPresets = cfg.widthPresets.map { $0.doubleValue }
        heightPresets = cfg.heightPresets.map { $0.doubleValue }
        placementMode = cfg.placementMode
        defaultFocusMode = cfg.defaultFocusMode
        autoCenterNarrowStrip = cfg.autoCenterNarrowStrip
        focusFollowsMouse = cfg.focusFollowsMouse
        mouseFollowsFocus = cfg.mouseFollowsFocus
        infiniteLoop = cfg.infiniteLoop
        excludedApps = cfg.excludedApps

        innerGap = cfg.innerGap
        outerGapTop = cfg.outerGapTop
        outerGapBottom = cfg.outerGapBottom
        outerGapLeft = cfg.outerGapLeft
        outerGapRight = cfg.outerGapRight
        edgeSpacing = cfg.edgeSpacing
        indicatorStyle = cfg.indicatorStyle
        indicatorColor = Color(red: cfg.indicatorColorR, green: cfg.indicatorColorG, blue: cfg.indicatorColorB)
        indicatorOpacity = cfg.indicatorOpacity
        indicatorWidth = cfg.indicatorWidth
        indicatorThickness = cfg.indicatorThickness
        indicatorOffset = cfg.indicatorOffset
        indicatorCornerRadius = cfg.indicatorCornerRadius
        indicatorAutoCornerRadius = cfg.indicatorAutoCornerRadius

        animationsEnabled = cfg.animationsEnabled
        animationDuration = cfg.animationDuration
        animationSpeed = cfg.animationSpeed
        autoRefreshRate = cfg.autoRefreshRate
        manualRefreshRate = Int(cfg.manualRefreshRate)
        animationStyle = cfg.animationStyle
        springStiffness = cfg.springStiffness
        springDamping = cfg.springDamping
        reducedMotion = cfg.reducedMotion
        deferFocusActivation = cfg.deferFocusActivation

        titleBarDragEnabled = cfg.titleBarDragEnabled
        dragModifier = cfg.dragModifier
        rearrangeModifier = cfg.rearrangeModifier
        gestureFingers = Int(cfg.gestureFingers)
        gestureSensitivity = cfg.gestureSensitivity
        gestureMomentum = cfg.gestureMomentum
        naturalScrolling = cfg.naturalScrolling

        shortcuts = (cfg.shortcuts as? [String: [String: Any]]) ?? [:]
        f18Action = cfg.f18Action
        f19Action = cfg.f19Action
        mouseButton4Action = cfg.mouseButton4Action
        mouseButton5Action = cfg.mouseButton5Action
    }

    func buildPDConfig() -> PDConfig {
        let cfg = PDConfig.default()
        cfg.tilingEnabled = tilingEnabled
        cfg.launchAtLogin = launchAtLogin
        cfg.defaultWindowWidth = defaultWindowWidth
        cfg.maximizeWidthPercent = maximizeWidthPercent
        cfg.widthPresets = widthPresets.map { NSNumber(value: $0) }
        cfg.heightPresets = heightPresets.map { NSNumber(value: $0) }
        cfg.placementMode = placementMode
        cfg.defaultFocusMode = defaultFocusMode
        cfg.autoCenterNarrowStrip = autoCenterNarrowStrip
        cfg.focusFollowsMouse = focusFollowsMouse
        cfg.mouseFollowsFocus = mouseFollowsFocus
        cfg.infiniteLoop = infiniteLoop
        cfg.excludedApps = excludedApps

        cfg.innerGap = innerGap
        cfg.outerGapTop = outerGapTop
        cfg.outerGapBottom = outerGapBottom
        cfg.outerGapLeft = outerGapLeft
        cfg.outerGapRight = outerGapRight
        cfg.edgeSpacing = edgeSpacing
        cfg.indicatorStyle = indicatorStyle

        let nsColor = NSColor(indicatorColor).usingColorSpace(.sRGB) ?? NSColor.systemBlue
        cfg.indicatorColorR = Double(nsColor.redComponent)
        cfg.indicatorColorG = Double(nsColor.greenComponent)
        cfg.indicatorColorB = Double(nsColor.blueComponent)
        cfg.indicatorOpacity = indicatorOpacity
        cfg.indicatorWidth = indicatorWidth
        cfg.indicatorThickness = indicatorThickness
        cfg.indicatorOffset = indicatorOffset
        cfg.indicatorCornerRadius = indicatorCornerRadius
        cfg.indicatorAutoCornerRadius = indicatorAutoCornerRadius

        cfg.animationsEnabled = animationsEnabled
        cfg.animationDuration = animationDuration
        cfg.animationSpeed = animationSpeed
        cfg.autoRefreshRate = autoRefreshRate
        cfg.manualRefreshRate = manualRefreshRate
        cfg.animationStyle = animationStyle
        cfg.springStiffness = springStiffness
        cfg.springDamping = springDamping

        cfg.reducedMotion = reducedMotion
        cfg.deferFocusActivation = deferFocusActivation

        cfg.titleBarDragEnabled = titleBarDragEnabled
        cfg.dragModifier = dragModifier
        cfg.rearrangeModifier = rearrangeModifier
        cfg.gestureFingers = gestureFingers
        cfg.gestureSensitivity = gestureSensitivity
        cfg.gestureMomentum = gestureMomentum
        cfg.naturalScrolling = naturalScrolling

        cfg.shortcuts = shortcuts
        cfg.f18Action = f18Action
        cfg.f19Action = f19Action
        cfg.mouseButton4Action = mouseButton4Action
        cfg.mouseButton5Action = mouseButton5Action
        return cfg
    }

    func applyLiveChanges() {
        guard !suppressApply else { return }
        let cfg = buildPDConfig()
        PDConfigStore.shared().save(cfg)
        PDFocusIndicator.shared().apply(cfg)
        PDTilingEngine.shared().applyConfig(cfg)
        PDInputManager.shared().update(cfg)
        isEngineRunning = PDTilingEngine.shared().isRunning
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLogin = enabled
        do {
            try PDConfigStore.shared().setLaunchAtLoginEnabled(enabled)
        } catch {
            statusBannerMessage = "Launch at Login requires running PaperRail from /Applications: \(error.localizedDescription)"
            launchAtLogin = PDConfigStore.shared().isLaunchAtLoginEnabled()
        }
        applyLiveChanges()
    }

    func refreshSystemInfo() {
        isAccessibilityTrusted = AXIsProcessTrusted()
        activeConflicts = PDConflictDetector.detectActiveConflicts()
        if let primary = PDSkyLight.shared().primaryDisplay() {
            detectedRefreshRate = primary.refreshRate
        }
        isEngineRunning = PDTilingEngine.shared().isRunning
    }

    func requestAccessibilityPermission() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startTrustPollingIfNeeded()
    }

    func startTrustPollingIfNeeded() {
        guard !AXIsProcessTrusted(), trustPollTimer == nil else { return }
        trustPollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                if AXIsProcessTrusted() {
                    self.isAccessibilityTrusted = true
                    timer.invalidate()
                    self.trustPollTimer = nil
                    self.tryStartEngineWithConflictCheck(interactive: false)
                }
            }
        }
    }

    @discardableResult
    func tryStartEngineWithConflictCheck(interactive: Bool) -> Bool {
        refreshSystemInfo()
        if !isAccessibilityTrusted {
            tilingEnabled = false
            isEngineRunning = false
            if interactive {
                requestAccessibilityPermission()
            }
            return false
        }

        let conflicts = PDConflictDetector.detectActiveConflicts()
        activeConflicts = conflicts
        if !conflicts.isEmpty {
            let names = conflicts.map { $0.name }.joined(separator: ", ")
            let details = conflicts.map { "• \($0.name): \($0.detail)" }.joined(separator: "\n")
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Conflicting Window Manager Detected (\(names))"
            alert.informativeText = """
            \(details)

            Running two tiling window managers simultaneously causes windows to fight over positions. PaperRail will NOT modify or quit your existing setup.

            Quit \(names) first for best results, or enable PaperRail anyway.
            """
            alert.addButton(withTitle: "Keep Tiling Paused")
            alert.addButton(withTitle: "Enable Anyway")
            NSApp.activate(ignoringOtherApps: true)
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                suppressApply = true
                tilingEnabled = false
                suppressApply = false
                isEngineRunning = false
                return false
            }
        }

        suppressApply = true
        tilingEnabled = true
        suppressApply = false
        let cfg = buildPDConfig()
        PDConfigStore.shared().save(cfg)
        PDFocusIndicator.shared().apply(cfg)
        PDTilingEngine.shared().start(with: cfg)
        PDInputManager.shared().start(with: cfg)
        isEngineRunning = PDTilingEngine.shared().isRunning
        return isEngineRunning
    }

    func setTilingEnabled(_ enabled: Bool, interactive: Bool = true) {
        if enabled {
            _ = tryStartEngineWithConflictCheck(interactive: interactive)
        } else {
            suppressApply = true
            tilingEnabled = false
            suppressApply = false
            let cfg = buildPDConfig()
            PDConfigStore.shared().save(cfg)
            PDTilingEngine.shared().stop()
            PDFocusIndicator.shared().hide()
            isEngineRunning = false
        }
    }

    func restartEngine() {
        PDTilingEngine.shared().stop()
        PDInputManager.shared().stop()
        _ = tryStartEngineWithConflictCheck(interactive: true)
    }

    func updateShortcut(actionName: String, keyCode: Int, modifiers: UInt64, label: String) {
        if keyCode < 0 {
            shortcuts.removeValue(forKey: actionName)
        } else {
            shortcuts[actionName] = [
                "keyCode": keyCode,
                "modifiers": modifiers,
                "label": label
            ]
        }
        applyLiveChanges()
    }

    func exportConfig() {
        let panel = NSSavePanel()
        panel.title = "Export PaperRail Configuration"
        panel.nameFieldStringValue = "paperrail-config.json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try PDConfigStore.shared().export(buildPDConfig(), to: url)
                statusBannerMessage = "Exported configuration to \(url.lastPathComponent)."
            } catch {
                statusBannerMessage = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    func importConfig() {
        let panel = NSOpenPanel()
        panel.title = "Import PaperRail Configuration"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let imported = try PDConfigStore.shared().importConfig(from: url)
                applyConfigToPublished(imported)
                applyLiveChanges()
                statusBannerMessage = "Imported configuration from \(url.lastPathComponent)."
            } catch {
                statusBannerMessage = "Import failed: \(error.localizedDescription)"
            }
        }
    }

    func reloadUserLuaScript() {
        let path = PDConfigStore.shared().luaInitFilePath
        let cfg = buildPDConfig()
        do {
            try PDLuaBridge.shared().loadUserLuaScript(atPath: path, into: cfg)
            applyConfigToPublished(cfg)
            applyLiveChanges()
            statusBannerMessage = FileManager.default.fileExists(atPath: path)
                ? "Reloaded \(path)."
                : "No init.lua found yet (optional). Create one in Application Support/PaperRail if desired."
        } catch {
            statusBannerMessage = "Lua error: \(error.localizedDescription)"
        }
    }

    func resetToDefaults() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Reset All Settings to Defaults?"
        alert.informativeText = "Your PaperRail configuration will be restored to default values. Existing Hammerspoon/Rift files are untouched."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let def = PDConfigStore.shared().resetToDefaults()
            applyConfigToPublished(def)
            applyLiveChanges()
            statusBannerMessage = "Restored default settings."
        }
    }
}

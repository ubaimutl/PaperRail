import SwiftUI
import AppKit

enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case appearance = "Appearance"
    case animations = "Animations"
    case performance = "Performance"
    case mouseGestures = "Mouse & Gestures"
    case shortcuts = "Keyboard Shortcuts"
    case advanced = "Advanced"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general:       return "gearshape"
        case .appearance:    return "paintbrush"
        case .animations:    return "wand.and.stars"
        case .performance:   return "gauge.with.dots.needle.67percent"
        case .mouseGestures: return "computermouse"
        case .shortcuts:     return "keyboard"
        case .advanced:      return "slider.horizontal.3"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: PaperRailModel
    @State private var selection: SettingsSection = .general

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.icon)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 175, ideal: 190, max: 220)
        } detail: {
            VStack(spacing: 0) {
                if !model.isAccessibilityTrusted {
                    HStack(spacing: 10) {
                        Image(systemName: "hand.raised.fill")
                            .foregroundColor(.orange)
                        Text("Accessibility permission is required to tile and scroll windows.")
                            .font(.callout)
                        Spacer()
                        Button("Grant Access…") {
                            model.requestAccessibilityPermission()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.orange.opacity(0.14))
                    Divider()
                }

                if let banner = model.statusBannerMessage {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(.accentColor)
                        Text(banner)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Dismiss") { model.statusBannerMessage = nil }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.10))
                    Divider()
                }

                switch selection {
                case .general:       GeneralSettingsPane(model: model)
                case .appearance:    AppearanceSettingsPane(model: model)
                case .animations:    AnimationsSettingsPane(model: model)
                case .performance:   PerformanceSettingsPane(model: model)
                case .mouseGestures: MouseGesturesSettingsPane(model: model)
                case .shortcuts:     ShortcutsSettingsPane(model: model)
                case .advanced:      AdvancedSettingsPane(model: model)
                }
            }
            .frame(minWidth: 540, minHeight: 500)
        }
        .frame(minWidth: 740, minHeight: 560)
        .onAppear { model.refreshSystemInfo() }
    }
}

private struct GeneralSettingsPane: View {
    @ObservedObject var model: PaperRailModel
    @State private var newExclusion: String = ""
    @State private var newPresetPercent: String = ""

    var body: some View {
        Form {
            Section("Engine") {
                Toggle("Enable Window Tiling", isOn: Binding(
                    get: { model.tilingEnabled },
                    set: { model.setTilingEnabled($0, interactive: true) }
                ))
                Toggle("Launch PaperRail at Login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
            }

            Section("Window Sizing & Placement") {
                Picker("New Window Width", selection: Binding(
                    get: { model.defaultWindowWidth > 0.05 },
                    set: { fixed in
                        model.defaultWindowWidth = fixed ? 0.5 : 0
                        model.applyLiveChanges()
                    }
                )) {
                    Text("Automatic").tag(false)
                    Text("Fixed").tag(true)
                }

                if model.defaultWindowWidth > 0.05 {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Fixed Width")
                            Spacer()
                            Text("\(Int(round(model.defaultWindowWidth * 100)))%")
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                        }
                        Slider(value: $model.defaultWindowWidth, in: 0.15...1.0, step: 0.05) { _ in
                            model.applyLiveChanges()
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Window Width Presets")
                    HStack(spacing: 6) {
                        ForEach(Array(model.widthPresets.enumerated()), id: \.offset) { idx, ratio in
                            HStack(spacing: 3) {
                                Text("\(Int(round(ratio * 100)))%")
                                    .font(.caption.monospacedDigit())
                                if model.widthPresets.count > 1 {
                                    Button(action: {
                                        model.widthPresets.remove(at: idx)
                                        model.applyLiveChanges()
                                    }) {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        }
                    }
                    HStack {
                        TextField("Add % (e.g. 75)", text: $newPresetPercent)
                            .frame(width: 120)
                        Button("Add Preset") {
                            if let pct = Double(newPresetPercent), pct >= 15, pct <= 100 {
                                model.widthPresets.append(pct / 100.0)
                                model.widthPresets.sort()
                                newPresetPercent = ""
                                model.applyLiveChanges()
                            }
                        }
                        Spacer()
                    }
                }

                Picker("New Window Placement", selection: Binding(
                    get: { model.placementMode },
                    set: { model.placementMode = $0; model.applyLiveChanges() }
                )) {
                    Text("Right of Focused Window").tag(PDPlacementMode.rightOfFocused)
                    Text("Left of Focused Window").tag(PDPlacementMode.leftOfFocused)
                    Text("Stack Below Focused Window").tag(PDPlacementMode.belowFocused)
                    Text("Stack Above Focused Window").tag(PDPlacementMode.aboveFocused)
                    Text("End of Strip").tag(PDPlacementMode.endOfStrip)
                    Text("Start of Strip").tag(PDPlacementMode.startOfStrip)
                }

                VStack(alignment: .leading) {
                    HStack {
                        Text("Full-Width Maximize Target")
                        Spacer()
                        Text("\(Int(round(model.maximizeWidthPercent * 100)))%")
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                    }
                    Slider(value: $model.maximizeWidthPercent, in: 0.5...1.0, step: 0.05) { _ in
                        model.applyLiveChanges()
                    }
                }

                Toggle("Auto-Center Single Window & Narrow Strip", isOn: Binding(
                    get: { model.autoCenterNarrowStrip },
                    set: { model.autoCenterNarrowStrip = $0; model.applyLiveChanges() }
                ))
            }

            Section("Focus Behavior") {
                Picker("Focus Mode", selection: Binding(
                    get: { model.defaultFocusMode },
                    set: { model.defaultFocusMode = $0; model.applyLiveChanges() }
                )) {
                    Text("Default (Minimal Scroll)").tag(PDFocusMode.default)
                    Text("Center Focused Window").tag(PDFocusMode.center)
                    Text("Align to Nearest Edge").tag(PDFocusMode.edge)
                }
                Toggle("Focus Follows Mouse", isOn: Binding(
                    get: { model.focusFollowsMouse },
                    set: { model.focusFollowsMouse = $0; model.applyLiveChanges() }
                ))
                Toggle("Mouse Follows Focus", isOn: Binding(
                    get: { model.mouseFollowsFocus },
                    set: { model.mouseFollowsFocus = $0; model.applyLiveChanges() }
                ))
                Toggle("Wrap Navigation at Strip Edges", isOn: Binding(
                    get: { model.infiniteLoop },
                    set: { model.infiniteLoop = $0; model.applyLiveChanges() }
                ))
            }

            Section("Application Exclusions") {
                HStack {
                    TextField("Bundle ID or App Name (e.g. com.apple.finder)", text: $newExclusion)
                    Button("Add") {
                        let trimmed = newExclusion.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty && !model.excludedApps.contains(trimmed) {
                            model.excludedApps.append(trimmed)
                            newExclusion = ""
                            model.applyLiveChanges()
                        }
                    }
                    Menu("Running Apps") {
                        ForEach(runningAppChoices(), id: \.0) { (bid, name) in
                            Button("\(name) (\(bid))") {
                                if !model.excludedApps.contains(bid) {
                                    model.excludedApps.append(bid)
                                    model.applyLiveChanges()
                                }
                            }
                        }
                    }
                    .frame(width: 120)
                }

                ForEach(model.excludedApps, id: \.self) { app in
                    HStack {
                        Text(app)
                            .font(.system(.body, design: .monospaced))
                        Spacer()
                        Button(role: .destructive) {
                            model.excludedApps.removeAll { $0 == app }
                            model.applyLiveChanges()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func runningAppChoices() -> [(String, String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
            .compactMap { app in
                guard let bid = app.bundleIdentifier, let name = app.localizedName else { return nil }
                return (bid, name)
            }
            .sorted { $0.1 < $1.1 }
    }
}

private struct AppearanceSettingsPane: View {
    @ObservedObject var model: PaperRailModel

    var body: some View {
        Form {
            Section {
                AppearancePreviewView(model: model)
            }

            Section("Window Spacing & Gaps") {
                gapSlider("Inner Window Gap", value: $model.innerGap, range: 0...40)
                gapSlider("Outer Gap — Top", value: $model.outerGapTop, range: 0...60)
                gapSlider("Outer Gap — Bottom", value: $model.outerGapBottom, range: 0...60)
                gapSlider("Outer Gap — Left", value: $model.outerGapLeft, range: 0...60)
                gapSlider("Outer Gap — Right", value: $model.outerGapRight, range: 0...60)
                gapSlider("Window Edge Spacing (Off-Screen Peek)", value: $model.edgeSpacing, range: 1...32)
            }

            Section("Focused Window Indicator") {
                Picker("Indicator Style", selection: Binding(
                    get: { model.indicatorStyle },
                    set: { model.indicatorStyle = $0; model.applyLiveChanges() }
                )) {
                    Text("None").tag(PDIndicatorStyle.none)
                    Text("Centered Dot Above Window").tag(PDIndicatorStyle.dot)
                    Text("Short Horizontal Pill").tag(PDIndicatorStyle.pill)
                    Text("Subtle Highlighted Top Edge").tag(PDIndicatorStyle.topEdge)
                    Text("Thin Rounded Window Outline").tag(PDIndicatorStyle.roundedOutline)
                }

                if model.indicatorStyle != .none {
                    ColorPicker("Indicator Color", selection: Binding(
                        get: { model.indicatorColor },
                        set: { model.indicatorColor = $0; model.applyLiveChanges() }
                    ), supportsOpacity: false)

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Opacity")
                            Spacer()
                            Text("\(Int(round(model.indicatorOpacity * 100)))%")
                                .monospacedDigit().foregroundColor(.secondary)
                        }
                        Slider(value: $model.indicatorOpacity, in: 0.1...1.0, step: 0.05) { _ in model.applyLiveChanges() }
                    }

                    if model.indicatorStyle == .pill {
                        gapSlider("Pill Length", value: $model.indicatorWidth, range: 16...180)
                    }
                    gapSlider("Size / Thickness", value: $model.indicatorThickness, range: 1...10)
                    if model.indicatorStyle != .roundedOutline {
                        gapSlider("Vertical Offset", value: $model.indicatorOffset, range: 0...20)
                    }
                    if model.indicatorStyle == .roundedOutline {
                        Toggle("Match Window Corners", isOn: Binding(
                            get: { model.indicatorAutoCornerRadius },
                            set: { model.indicatorAutoCornerRadius = $0; model.applyLiveChanges() }
                        ))
                        gapSlider(model.indicatorAutoCornerRadius ? "Fallback Corner Radius" : "Corner Radius",
                                  value: $model.indicatorCornerRadius, range: 0...32)
                    } else if model.indicatorStyle == .topEdge {
                        gapSlider("Corner Radius", value: $model.indicatorCornerRadius, range: 0...32)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func gapSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int(round(value.wrappedValue))) px")
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }
            Slider(value: value, in: range, step: 1) { _ in
                model.applyLiveChanges()
            }
        }
    }
}

private struct AnimationsSettingsPane: View {
    @ObservedObject var model: PaperRailModel

    var body: some View {
        Form {
            Section("Motion") {
                Toggle("Enable Smooth Animations", isOn: Binding(
                    get: { model.animationsEnabled },
                    set: { model.animationsEnabled = $0; model.applyLiveChanges() }
                ))

                Toggle("Reduced-Motion Mode", isOn: Binding(
                    get: { model.reducedMotion },
                    set: { model.reducedMotion = $0; model.applyLiveChanges() }
                ))

                Picker("Transition Curve", selection: Binding(
                    get: { model.animationStyle },
                    set: { model.animationStyle = $0; model.applyLiveChanges() }
                )) {
                    Text("Spring Physics").tag(PDAnimationStyle.spring)
                    Text("Ease Out Cubic (GNOME Style)").tag(PDAnimationStyle.easeOutCubic)
                    Text("Ease Out Exponential (Snappy Glide)").tag(PDAnimationStyle.easeOutExpo)
                    Text("Ease In-Out Sine (Smooth Cinematic)").tag(PDAnimationStyle.easeInOut)
                    Text("Ease Out Back (Playful Overshoot)").tag(PDAnimationStyle.easeOutBack)
                    Text("Linear (Constant Speed)").tag(PDAnimationStyle.linear)
                }
                .disabled(!model.animationsEnabled || model.reducedMotion)

                VStack(alignment: .leading) {
                    HStack {
                        Text("Animation Speed")
                        Spacer()
                        Text(String(format: "%.2fx", model.animationSpeed))
                            .monospacedDigit().foregroundColor(.secondary)
                    }
                    Slider(value: Binding(
                        get: { model.animationSpeed },
                        set: { model.animationSpeed = $0; model.applyLiveChanges() }
                    ), in: 0.4...2.5, step: 0.05)
                }
                .disabled(!model.animationsEnabled || model.reducedMotion)

                if model.animationStyle == .spring {
                    let zeta = model.springDamping / (2.0 * sqrt(max(1.0, model.springStiffness)))
                    let feelLabel = zeta < 0.85 ? "Bouncy" : (zeta < 1.15 ? "Critically Damped (Crisp)" : "Heavily Damped (Soft)")

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Spring Stiffness")
                            Spacer()
                            Text("\(Int(model.springStiffness))").monospacedDigit().foregroundColor(.secondary)
                        }
                        Slider(value: Binding(
                            get: { model.springStiffness },
                            set: { model.springStiffness = $0; model.applyLiveChanges() }
                        ), in: 100...800, step: 10)
                    }
                    .disabled(!model.animationsEnabled || model.reducedMotion)

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Spring Damping")
                            Spacer()
                            Text("\(Int(model.springDamping)) • \(feelLabel)").monospacedDigit().foregroundColor(.secondary)
                        }
                        Slider(value: Binding(
                            get: { model.springDamping },
                            set: { model.springDamping = $0; model.applyLiveChanges() }
                        ), in: 10...70, step: 1)
                    }
                    .disabled(!model.animationsEnabled || model.reducedMotion)
                } else {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Animation Duration")
                            Spacer()
                            Text(String(format: "%.2f s", model.animationDuration))
                                .monospacedDigit().foregroundColor(.secondary)
                        }
                        Slider(value: Binding(
                            get: { model.animationDuration },
                            set: { model.animationDuration = $0; model.applyLiveChanges() }
                        ), in: 0.08...0.80, step: 0.02)
                    }
                    .disabled(!model.animationsEnabled || model.reducedMotion)
                }
            }

            Section("Visual Consistency") {
                Toggle("Coalesce Window Activation During Rapid Transitions", isOn: Binding(
                    get: { model.deferFocusActivation },
                    set: { model.deferFocusActivation = $0; model.applyLiveChanges() }
                ))
                Text("Reduces abrupt macOS active/inactive titlebar flashing during rapid navigation and swipes while immediately activating on any typed keystroke.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct PerformanceSettingsPane: View {
    @ObservedObject var model: PaperRailModel

    var body: some View {
        Form {
            Section("Display Synchronization") {
                Toggle("Automatic Refresh Rate (Detected: \(Int(round(model.detectedRefreshRate))) Hz)", isOn: Binding(
                    get: { model.autoRefreshRate },
                    set: { model.autoRefreshRate = $0; model.applyLiveChanges() }
                ))

                if !model.autoRefreshRate {
                    Picker("Manual Refresh Rate", selection: Binding(
                        get: { model.manualRefreshRate },
                        set: { model.manualRefreshRate = $0; model.applyLiveChanges() }
                    )) {
                        Text("30 Hz").tag(30)
                        Text("60 Hz").tag(60)
                        Text("100 Hz").tag(100)
                        Text("120 Hz").tag(120)
                        Text("144 Hz").tag(144)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshSystemInfo() }
    }
}

private let auxiliaryShortcutActions: [PDAction] = [
    .none, .focusLeft, .focusRight, .focusUp, .focusDown, .focusPreviousMRU,
    .swapLeft, .swapRight, .centerWindow, .switchFocusMode, .toggleFullWidth,
    .cycleWidth, .toggleFloating, .toggleScratchWindow, .toggleScratchLayer,
    .switchSpaceLeft, .switchSpaceRight
]

private struct MouseGesturesSettingsPane: View {
    @ObservedObject var model: PaperRailModel

    var body: some View {
        Form {
            Section("Mouse Button Shortcuts") {
                Picker("Mouse Button 4", selection: Binding(
                    get: { model.mouseButton4Action },
                    set: { model.mouseButton4Action = $0; model.applyLiveChanges() }
                )) {
                    ForEach(auxiliaryShortcutActions, id: \.self) { action in
                        Text(PDConfig.displayTitle(for: action)).tag(action)
                    }
                }
                Picker("Mouse Button 5", selection: Binding(
                    get: { model.mouseButton5Action },
                    set: { model.mouseButton5Action = $0; model.applyLiveChanges() }
                )) {
                    ForEach(auxiliaryShortcutActions, id: \.self) { action in
                        Text(PDConfig.displayTitle(for: action)).tag(action)
                    }
                }
                Text("Assigned buttons work in every app while tiling is active. Choose Disabled to keep the button’s usual action.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("Trackpad Gestures") {
                Picker("Horizontal Swipe Finger Count", selection: Binding(
                    get: { model.gestureFingers },
                    set: { model.gestureFingers = $0; model.applyLiveChanges() }
                )) {
                    Text("Disabled").tag(0)
                    Text("3 Fingers").tag(3)
                    Text("4 Fingers").tag(4)
                }

                VStack(alignment: .leading) {
                    HStack {
                        Text("Gesture Sensitivity")
                        Spacer()
                        Text(String(format: "%.2fx", model.gestureSensitivity))
                            .monospacedDigit().foregroundColor(.secondary)
                    }
                    Slider(value: $model.gestureSensitivity, in: 0.4...3.0, step: 0.05) { _ in model.applyLiveChanges() }
                }
                .disabled(model.gestureFingers == 0)

                Toggle("Momentum & Magnetic Snapping on Release", isOn: Binding(
                    get: { model.gestureMomentum },
                    set: { model.gestureMomentum = $0; model.applyLiveChanges() }
                ))

                Toggle("Natural Scrolling Direction", isOn: Binding(
                    get: { model.naturalScrolling },
                    set: { model.naturalScrolling = $0; model.applyLiveChanges() }
                ))
            }

            Section("Mouse & Title-Bar Strip Dragging") {
                Toggle("Drag Window Title Bar to Scroll Entire Strip", isOn: Binding(
                    get: { model.titleBarDragEnabled },
                    set: { model.titleBarDragEnabled = $0; model.applyLiveChanges() }
                ))
                Text("Horizontally dragging an empty title-bar area smoothly scrolls the strip while leaving buttons, browser tabs, and text selection untouched.")
                    .font(.caption)
                    .foregroundColor(.secondary)

                modifierPicker("Strip Drag Modifier (Anywhere on Window)", selection: Binding(
                    get: { model.dragModifier },
                    set: { model.dragModifier = $0; model.applyLiveChanges() }
                ))

                modifierPicker("Window Rearrangement Modifier", selection: Binding(
                    get: { model.rearrangeModifier },
                    set: { model.rearrangeModifier = $0; model.applyLiveChanges() }
                ))
                if model.rearrangeModifier != .none {
                    let key = [.control, .controlOption].contains(model.rearrangeModifier) ? "Shift" : "Control"
                    Text("During a rearrangement drag, press \(key) to enter tiling mode. Drop inside another window to tile above or below it, or near a column edge to create a separate column. Press Esc to cancel tiling. Drag a tiled window’s native edge to adjust its height.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func modifierPicker(_ title: String, selection: Binding<PDDragModifier>) -> some View {
        Picker(title, selection: selection) {
            Text("None").tag(PDDragModifier.none)
            Text("Option (⌥)").tag(PDDragModifier.option)
            Text("Command (⌘)").tag(PDDragModifier.command)
            Text("Control (⌃)").tag(PDDragModifier.control)
            Text("Option + Command (⌥⌘)").tag(PDDragModifier.optionCommand)
            Text("Option + Shift (⌥⇧)").tag(PDDragModifier.optionShift)
            Text("Command + Shift (⌘⇧)").tag(PDDragModifier.commandShift)
            Text("Control + Option (⌃⌥)").tag(PDDragModifier.controlOption)
        }
    }
}

private struct ShortcutsSettingsPane: View {
    @ObservedObject var model: PaperRailModel

    private let groups: [(String, [String])] = [
        ("Navigation", ["focus_left", "focus_right", "focus_up", "focus_down", "focus_first", "focus_last", "focus_previous_mru", "focus_linear_next", "focus_linear_prev", "center_window", "switch_focus_mode", "switch_open_position", "anchor_left", "anchor_right"]),
        ("Move & Stack Windows", ["swap_left", "swap_right", "swap_up", "swap_down", "slurp_in", "barf_out", "barf_out_active", "toggle_stack"]),
        ("Resize & Layout", ["cycle_width", "reverse_cycle_width", "increase_width", "decrease_width", "full_width", "cycle_height", "reverse_cycle_height", "increase_height", "decrease_height"]),
        ("Scratch Layer (Floating)", ["toggle_floating", "toggle_scratch_window", "toggle_scratch_layer"]),
        ("Workspaces & Engine", ["switch_space_l", "switch_space_r", "switch_space_1", "switch_space_2", "switch_space_3", "switch_space_4", "move_window_1", "move_window_2", "retile_space", "toggle_tiling"]),
    ]

    var body: some View {
        Form {
            Section("Function Keys") {
                Picker("F18", selection: Binding(
                    get: { model.f18Action },
                    set: { model.f18Action = $0; model.applyLiveChanges() }
                )) {
                    ForEach(auxiliaryShortcutActions, id: \.self) { act in
                        Text(PDConfig.displayTitle(for: act)).tag(act)
                    }
                }
                Picker("F19", selection: Binding(
                    get: { model.f19Action },
                    set: { model.f19Action = $0; model.applyLiveChanges() }
                )) {
                    ForEach(auxiliaryShortcutActions, id: \.self) { act in
                        Text(PDConfig.displayTitle(for: act)).tag(act)
                    }
                }
                Text("Focus Left and Focus Right on F18 or F19 also navigate adjacent full-screen Spaces. Enable Control–Left Arrow and Control–Right Arrow in macOS Mission Control keyboard shortcuts.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            ForEach(groups, id: \.0) { groupTitle, actionNames in
                Section(groupTitle) {
                    ForEach(actionNames, id: \.self) { name in
                        let action = PDConfig.action(forName: name)
                        let currentLabel = (model.shortcuts[name]?["label"] as? String) ?? ""
                        HStack {
                            Text(PDConfig.displayTitle(for: action))
                            Spacer()
                            ShortcutRecorderView(actionName: name, label: currentLabel) { kc, mods, lbl in
                                model.updateShortcut(actionName: name, keyCode: kc, modifiers: mods, label: lbl)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct AdvancedSettingsPane: View {
    @ObservedObject var model: PaperRailModel
    var body: some View {
        Form {
            Section("Configuration Folder") {
                Button("Open Config Folder") {
                    NSWorkspace.shared.selectFile(PDConfigStore.shared().configFilePath, inFileViewerRootedAtPath: PDConfigStore.shared().appSupportDirectory)
                }
            }

            Section("Configuration") {
                HStack {
                    Button("Import JSON…") { model.importConfig() }
                    Button("Export JSON…") { model.exportConfig() }
                }
                Button("Reload PaperRail init.lua") {
                    model.reloadUserLuaScript()
                }
            }

            Section("Reset") {
                Button("Reset PaperRail Settings to Defaults", role: .destructive) {
                    model.resetToDefaults()
                }
            }
        }
        .formStyle(.grouped)
    }
}

import SwiftUI
import AppKit
import Carbon

struct ShortcutRecorderView: View {
    let actionName: String
    let label: String
    let onRecord: (Int, UInt64, String) -> Void

    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(action: toggleRecording) {
                Text(isRecording ? "Press Shortcut…" : (label.isEmpty ? "Record" : label))
                    .font(.system(.body, design: .monospaced))
                    .frame(minWidth: 96)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isRecording ? Color.accentColor.opacity(0.22) : Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(isRecording ? Color.accentColor : Color.primary.opacity(0.18), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)

            if !label.isEmpty {
                Button(action: {
                    stopRecording()
                    onRecord(-1, 0, "")
                }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear shortcut")
            }
        }
        .onDisappear { stopRecording() }
    }

    private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        isRecording = true
        PDInputManager.shared().recordingShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                stopRecording()
                return nil
            }
            let cgMods = cgFlags(from: event.modifierFlags)
            let formatted = formatShortcut(keyCode: event.keyCode, mods: event.modifierFlags, chars: event.charactersIgnoringModifiers)
            onRecord(Int(event.keyCode), cgMods, formatted)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
        isRecording = false
        PDInputManager.shared().recordingShortcut = false
    }

    private func cgFlags(from flags: NSEvent.ModifierFlags) -> UInt64 {
        var out: UInt64 = 0
        if flags.contains(.control) { out |= CGEventFlags.maskControl.rawValue }
        if flags.contains(.option)  { out |= CGEventFlags.maskAlternate.rawValue }
        if flags.contains(.shift)   { out |= CGEventFlags.maskShift.rawValue }
        if flags.contains(.command) { out |= CGEventFlags.maskCommand.rawValue }
        return out
    }

    private func formatShortcut(keyCode: UInt16, mods: NSEvent.ModifierFlags, chars: String?) -> String {
        var s = ""
        if mods.contains(.control) { s += "⌃" }
        if mods.contains(.option)  { s += "⌥" }
        if mods.contains(.shift)   { s += "⇧" }
        if mods.contains(.command) { s += "⌘" }

        let keyName: String
        switch Int(keyCode) {
        case kVK_LeftArrow:  keyName = "←"
        case kVK_RightArrow: keyName = "→"
        case kVK_UpArrow:    keyName = "↑"
        case kVK_DownArrow:  keyName = "↓"
        case kVK_Escape:     keyName = "⎋"
        case kVK_Return:     keyName = "↩"
        case kVK_Tab:        keyName = "⇥"
        case kVK_Space:      keyName = "Space"
        case kVK_Delete:     keyName = "⌫"
        case kVK_F13:        keyName = "F13"
        case kVK_F14:        keyName = "F14"
        case kVK_F15:        keyName = "F15"
        case kVK_F16:        keyName = "F16"
        case kVK_F17:        keyName = "F17"
        case kVK_F18:        keyName = "F18"
        case kVK_F19:        keyName = "F19"
        case kVK_F20:        keyName = "F20"
        default:
            let c = (chars ?? "").uppercased()
            keyName = c.isEmpty ? "#\(keyCode)" : c
        }
        return s + keyName
    }
}

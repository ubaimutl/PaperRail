# PaperRail

PaperRail is a scrollable tiling window manager for macOS. It arranges windows in a horizontal strip with one or more windows per column. Navigate the strip with shortcuts, a trackpad, or a mouse.

## Install

1. Download the universal DMG from [GitHub Releases](https://github.com/ubaimutl/PaperRail/releases/latest). It requires macOS 14 or later and supports Intel and Apple silicon.
2. Open the DMG and drag PaperRail to Applications. Open PaperRail from Applications. It runs in the menu bar.
3. Enable PaperRail in **System Settings → Privacy & Security → Accessibility** so it can move and focus windows.

The GitHub build is ad hoc signed and has not been notarized by Apple. If macOS blocks first launch, follow [Apple’s instructions for opening an app from an unidentified developer](https://support.apple.com/en-us/102445).

## Default controls

| Action | Control |
| --- | --- |
| Focus the column to the left or right | `⌥⌘←` / `⌥⌘→` |
| Rearrange columns | `⌥⇧`-drag a tiled window |
| Tile above or below a window | `⌃⌥⇧`-drag and drop on the horizontal marker |
| Move a window into its own column | `⌃⌥⇧`-drag and drop on the vertical marker at a column edge or gap |
| Resize a row | Drag its native top or bottom edge and release |

Open **Settings** from the menu bar to customize shortcuts, gestures, and animation, or to import and export settings as JSON.

## Development

[Build and release from source](BUILDING.md) · [Architecture and tests](BENCHMARK_AND_ARCHITECTURE.md)

## Credits

PaperRail was inspired by [PaperWM for GNOME](https://github.com/paperwm/PaperWM) and Michael Mogenson’s [PaperWM.spoon](https://github.com/mogenson/PaperWM.spoon) for Hammerspoon. See [Third-party notices](Resources/THIRD_PARTY_LICENSES.txt).

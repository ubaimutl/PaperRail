# Architecture and testing

PaperRail is a macOS menu bar app. SwiftUI handles settings and AppKit handles the menu bar and overlays. The Objective-C engine tracks windows through Accessibility and maintains a strip layout for each Space.

- `PDStripSpace` owns column order, row sizes, and the viewport.
- `PDTilingEngine` handles layout changes and advances motion from the display link.
- `PDAXWorker` groups window updates by application. Scroll batches skip unchanged rounded positions and wait for the preceding batch to finish.
- `PDSkyLight` looks up display and Space information. PaperRail falls back to a single Space if the private SkyLight API is unavailable.

## Verification

`Tests/engine_benchmark.m` uses a mock Accessibility backend to check layout, animation, and write batching. Its write counts are useful for comparing code paths under the same test conditions.

`Tests/live_visual_test.m` exercises the display link, layout, and frame restoration with AppKit test windows. The live test uses in-process windows. A system-wide profile with third-party windows is needed to attribute CPU time across PaperRail, WindowServer, WindowManager, and the window owners.

## App identity

PaperRail uses the bundle identifier `dev.ubai.PaperRail`. It stores its configuration and optional `init.lua` in `~/Library/Application Support/PaperRail/`.

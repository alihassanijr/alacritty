# macOS 27 fixes

Changes made on top of upstream Alacritty 0.17.0 for macOS 27 ("Golden Gate").
Shipped in `0.17.0-ali3`.

## Invisible title bar with `window.opacity < 1`

### Symptom

With `decorations = "full"` and any opacity below 1.0, the title bar has no
background at all. The desktop shows straight through it, only the title text
and traffic lights are visible. `opacity = 1.0` makes it come back.

### Cause

Alacritty always requests a transparent window from winit and later calls
`set_transparent(opacity < 1)`. On macOS, winit implements that by setting the
`NSWindow` background color to clear and `isOpaque` to false.

Before macOS 27 the title bar painted its own material on top of that, so the
clear window background never showed. On macOS 27 the title bar is a glass
effect that samples whatever is behind it. Behind it is the clear window
background, so it samples the desktop.

Alacritty has no title bar code of its own, and macOS has no public API for a
title bar background separate from the window background. Setting the window
background color fixes the title bar but also paints under the terminal, which
removes the terminal transparency. That is the same result as `opacity = 1.0`.

### Fix

Insert an opaque view behind the title bar only, and leave the window
background clear.

`alacritty/src/display/window.rs`, new function `add_titlebar_background`:

1. Take winit's content view and walk up to its parent, the window frame view.
2. Find the child whose class is `NSTitlebarContainerView`.
3. Create an `NSBox` with `boxType = Custom`, no border, no title, filled with
   `NSColor::windowBackgroundColor()`. The dynamic system color keeps it in sync
   with light and dark mode.
4. Size it to the container's bounds with width and height autoresizing.
5. Add it as the bottom-most subview of the container so the title bar glass
   draws over it.

It is called once from `Window::new`, right after the sRGB color space setup,
and only for `Decorations::Full`. The Transparent and Buttonless modes are
see-through on purpose and are untouched. `set_transparent` is unchanged.

The AppKit calls are wrapped in a single `unsafe` block. `superview`,
`subviews` and `addSubview_positioned_relativeTo` are marked unsafe by
objc2-app-kit 0.3.

### Files changed

- `alacritty/src/display/window.rs`
  - imports: `NSAutoresizingMaskOptions`, `NSBox`, `NSBoxType`, `NSColor`,
    `NSTitlePosition`, `NSWindowOrderingMode`
  - `Window::new`: call to `add_titlebar_background` for full decorations
  - new fn `add_titlebar_background` at the bottom of the file
- `alacritty/Cargo.toml`
  - `objc2-app-kit` features: `NSBox`, `NSColor`, `NSGraphics`
  - `objc2-foundation` features: `NSEnumerator` (needed for `NSArray::iter`)

### Version bump

`0.17.0-ali2` to `0.17.0-ali3` in:

- `alacritty/Cargo.toml`
- `Cargo.lock`
- `extra/osx/Alacritty.app/Contents/Info.plist`

### Caveats

- `NSTitlebarContainerView` is a private AppKit class name. If a future macOS
  renames it, the function returns early and the title bar goes invisible
  again. No crash, no log line.
- The backing box is added once at window creation. Changing `decorations` via
  live config reload does not add or remove it.
- Not sent upstream. Upstream would most likely want this in winit instead.

### Verify

Set `opacity = 0.975` and `decorations = "full"` in `alacritty.toml`. The
title bar should show the normal system background while the terminal area
stays slightly see-through.

# Vi Mode Border-Skip — Change Log (ali0 build)

Custom modification to Alacritty 0.17.0. Two behaviors:

1. Vi-mode cursor **motions** skip shell/tmux border chars (and whitespace) when
   landing on line edges, driven by the same `semantic_escape_chars` config the
   mouse already uses.
2. **Line selection** (vi `V` or mouse triple-click) strips double-line box
   borders (`U+2550..=U+256C`) from the start/end of each line — both from the
   copied text and from the visible highlight.

## What it does

In vi mode, motions that land on a line edge now skip leading/trailing
"separator" cells instead of stopping on borders:

| Motion | Key | Behavior after change |
|--------|-----|-----------------------|
| First | `0` | jumps past leading separators to first real char |
| Last | `$` | jumps back past trailing separators to last real char |
| FirstOccupied | `^` | first non-separator (was: first non-whitespace) |
| High/Middle/Low | `H`/`M`/`L` | land on first non-separator of the line |
| ScrollToTop | `gg` | first line, first non-separator column |
| ScrollToBottom | `G` (Shift+g) | last line, first non-separator column |
| Page scroll | `Ctrl+d`/`u`/`b`/`f` | land on first non-separator |

Example — line `║║some text`, press `0` → cursor lands on `s`, not the first `║`.

**Unchanged on purpose:**
- `w`/`b`/`e` (semantic words) already respected `semantic_escape_chars` — no edit needed.
- `W`/`B`/`E` (whitespace WORD motions) left as-is; they stay whitespace-only (vim-consistent).
- Mouse selection and `f`/`t` inline search: untouched. The edited helpers are vi-only.

## Config required to activate (user's side)

The double-line box chars are **not** separators by default. Add them to
`semantic_escape_chars` in `alacritty.toml`. This one config drives vi motions,
mouse double-click, and `w`/`b`/`e` consistently.

```toml
[selection]
# default set + all double-line box chars U+2550..U+256C
semantic_escape_chars = ",│`|:\"' ()[]{}<>\t═║╒╓╔╕╖╗╘╙╚╛╜╝╞╟╠╡╢╣╤╥╦╧╨╩╪╫╬"
```

Alacritty live-reloads config — no rebuild needed to change the char set.

## Code changes

### 1. `alacritty_terminal/src/vi_mode.rs`

New helper `is_separator()` — true for whitespace **or** any char in
`semantic_escape_chars` (excluding wide-char spacers):

```rust
/// Check if cell at point is blank (whitespace) or a semantic separator.
fn is_separator<T>(term: &Term<T>, point: Point) -> bool {
    if is_space(term, point) {
        return true;
    }
    let cell = &term.grid()[point.line][point.column];
    !cell.flags().intersects(Flags::WIDE_CHAR_SPACER | Flags::LEADING_WIDE_CHAR_SPACER)
        && term.semantic_escape_chars().contains(cell.c)
}
```

`ViMotion::First` (`0`) — after moving to column 0, skip leading separators:

```rust
self.point.column = Column(0);

// Skip leading separators (shell/tmux borders, whitespace).
let last_column = term.last_column();
while self.point.column < last_column && is_separator(term, self.point) {
    self.point.column += 1;
}
```

`first_occupied_in_line` / `last_occupied_in_line` — swapped `is_space` →
`is_separator`. This is what propagates the behavior to `^`, `$`, `H`/`M`/`L`,
`gg`, `G`, and page-scroll, since those all route through these two helpers
(`gg`/`G` call `ViMotion::FirstOccupied` internally in the frontend).

`last()` (`$`) else-branch — previously jumped to the physical `last_column()`
when the cursor was already at/past the last content cell, which re-selected the
trailing border. Now clamps to `last_occupied_in_line` (border-aware), falling
back to `last_column()` only on an empty line.

### 2. Line selection — copy + highlight (double-line box chars only)

Uses a dedicated set, **not** `semantic_escape_chars`: only the double-line box
range `U+2550..=U+256C`. New helper in `alacritty_terminal/src/term/mod.rs`:

```rust
pub fn is_border_char(c: char) -> bool {
    ('\u{2550}'..='\u{256C}').contains(&c)
}
```

**Copy** — `selection_to_string`, `SelectionType::Lines` branch: trims border
chars + whitespace from both ends of each line (middle untouched):

```rust
for line in self.bounds_to_string(start, end).split('\n') {
    res += line.trim_matches(|c| is_border_char(c) || c == ' ' || c == '\t');
    res += "\n";
}
```

**Highlight** — `alacritty/src/display/content.rs`: when a `SelectionType::Lines`
selection is active (`strip_line_borders`), border cells are not marked selected,
so they render un-highlighted to match the copied text:

```rust
let is_selected = /* contains_cell(...) */
    && !(content.strip_line_borders && is_border_char(cell.c));
```

Caveat: the highlight skips *all* border chars in the line (incl. mid-line),
while copy strips only leading/trailing. Identical for edge borders (pane sides);
differs only for a rare mid-line box char surrounded by text.

### 3. `alacritty/Cargo.toml` (version tag)

Marks the binary as a modified build. `build.rs` feeds `CARGO_PKG_VERSION` into
the `VERSION` env, so `alacritty --version` shows `0.17.0-ali0 (<git-hash>)`.

```toml
[package]
name = "alacritty"
version = "0.17.0-ali0"   # was "0.17.0"
```

`-ali0` is a valid semver pre-release tag; `Cargo.lock` regenerates on build.

### 4. `extra/osx/Alacritty.app/Contents/Info.plist` (macOS About view)

The macOS "About Alacritty" menu reads the app bundle plist, **not**
`CARGO_PKG_VERSION`. Without this, About still shows `0.17.0 (1)`.

```xml
<key>CFBundleShortVersionString</key>
<string>0.17.0-ali0</string>   <!-- was 0.17.0 -->
```

`CFBundleVersion` (the `(1)` suffix) left unchanged. Requires rebuilding the
`.app` bundle (`make app`) and relaunching for the OS to re-read the plist.

## Why it's low-risk

- Motion helpers (`is_separator`, `*_occupied_in_line`, `First`, `last`) are
  private to `vi_mode.rs` and only reachable from vi motions (guarded by
  `TermMode::VI`).
- `is_separator` falls back to old whitespace behavior when
  `semantic_escape_chars` is empty/unchanged, so default builds behave as before.
- Line-selection strip/highlight is gated on `SelectionType::Lines`; Simple,
  Block, and Semantic selections (incl. normal mouse drag) are untouched.
- No change to the terminal grid, clipboard plumbing, or non-vi input paths.

## Notes / related

- Architecture map of vi mode: see `VI_MODE_NOTES.md` at repo root.
- Files touched:
  - `alacritty_terminal/src/vi_mode.rs` — motion border-skip, `$` clamp
  - `alacritty_terminal/src/term/mod.rs` — `is_border_char`, line-copy strip
  - `alacritty/src/display/content.rs` — line-selection highlight skip
  - `alacritty/Cargo.toml`, `extra/osx/Alacritty.app/Contents/Info.plist` — version tag

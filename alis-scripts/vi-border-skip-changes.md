# Vi Mode Border-Skip — Change Log (ali2 build)

Custom modification to Alacritty 0.17.0. Two behaviors:

1. Vi-mode cursor **motions** skip shell/tmux border chars when landing on line
   edges. `0` skips *only* borders and lands on the indentation after them;
   `^`/`$`/`H`/`M`/`L`/`gg`/`G` skip whitespace (as stock did) plus borders plus
   `semantic_escape_chars`.
2. **Line selection** (vi `V` or mouse triple-click) and **multiline normal
   selection** (vi `v` across lines, mouse drag across lines) strip border
   chars — the double-line box range `U+2550..=U+256C` plus the arrows
   `←↑→↓` (`U+2190..=U+2193`) tmux embeds in borders — from the start/end of
   each line, both from the copied text and from the visible highlight. The
   copied text is then dedented: leading whitespace common to all non-empty
   selected lines is dropped (like Python's `textwrap.dedent`), so only relative
   indentation survives.

## What it does

In vi mode, motions that land on a line edge now skip leading/trailing
"separator" cells instead of stopping on borders:

| Motion | Key | Behavior after change |
|--------|-----|-----------------------|
| First | `0` | jumps past leading border(s) onto the indentation after them; column 0 if no border |
| Last | `$` | jumps back past trailing separators to last real char; in a block selection (`Ctrl+v`), to the end of the *longest* selected line |
| FirstOccupied | `^` | first non-separator (was: first non-whitespace) |
| High/Middle/Low | `H`/`M`/`L` | land on first non-separator of the line |
| ScrollToTop | `gg` | first line, first non-separator column |
| ScrollToBottom | `G` (Shift+g) | last line, first non-separator column |
| Page scroll | `Ctrl+d`/`u`/`b`/`f` | land on first non-separator |
| Semantic word | `w`/`b`/`e`/`ge` | border cells skipped like whitespace: from a line's last word `e`/`w` hop the right `║`, next line's left `║` and indentation to the next word (vim-like) instead of landing on the border |

Example — line `║║some text`, press `0` → cursor lands on `s`, not the first `║`.
Line `║    def foo():`, press `0` → cursor lands on the first space after `║`
(indentation kept); `^` → lands on `d`.

**Unchanged on purpose:**
- `w`/`b`/`e` word *boundaries* still come from `semantic_escape_chars` (built-in border set is not added there); only the whitespace-skip step treats borders as blank.
- `W`/`B`/`E` (whitespace WORD motions) left as-is; they still stop on a border cell.
- Mouse selection and `f`/`t` inline search: untouched. The edited helpers are vi-only.

## Config (optional)

The border set (box chars + arrows) is now **baked into the build** — vi edge
motions, selection stripping, and highlight skipping all work with no config.

Adding the chars to `semantic_escape_chars` in `alacritty.toml` is only needed
so `w`/`b`/`e` word motions and mouse double-click treat them as word
boundaries (those paths read only the config set):

```toml
[selection]
# default set + all double-line box chars U+2550..U+256C
semantic_escape_chars = ",│`|:\"' ()[]{}<>\t═║╒╓╔╕╖╗╘╙╚╛╜╝╞╟╠╡╢╣╤╥╦╧╨╩╪╫╬"
```

Alacritty live-reloads config — no rebuild needed to change the char set.

## Code changes

### 1. `alacritty_terminal/src/vi_mode.rs`

New helper `is_separator()` — true for whitespace, a border char (built-in
set), **or** any char in `semantic_escape_chars` (excluding wide-char spacers):

```rust
/// Check if cell at point is blank (whitespace) or a semantic separator.
fn is_separator<T>(term: &Term<T>, point: Point) -> bool {
    if is_space(term, point) {
        return true;
    }
    let cell = &term.grid()[point.line][point.column];
    !cell.flags().intersects(Flags::WIDE_CHAR_SPACER | Flags::LEADING_WIDE_CHAR_SPACER)
        && (is_border_char(cell.c) || term.semantic_escape_chars().contains(cell.c))
}
```

`ViMotion::First` (`0`) — after moving to column 0, scan the leading run of
whitespace/border cells and land right after the *last* border in it. No border
in the run → stay at column 0 (stock/vim behavior, indentation not skipped):

```rust
self.point.column = Column(0);

// Skip past the last leading border (shell/tmux), keeping the
// indentation that follows it.
let line = self.point.line;
let border = (0..term.last_column().0)
    .map(|col| Point::new(line, Column(col)))
    .take_while(|&point| is_space(term, point) || is_border(term, point))
    .filter(|&point| is_border(term, point))
    .last();
if let Some(border) = border {
    self.point.column = border.column + 1;
}
```

Note: whitespace skipping here is **not** driven by `semantic_escape_chars`.
`is_space()` is hardcoded to `' '`/`'\t'`; removing the space from the config
only breaks `w`/`b`/`e` and double-click (words would span spaces).

`first_occupied_in_line` / `last_occupied_in_line` — swapped `is_space` →
`is_separator`. This is what propagates the behavior to `^`, `$`, `H`/`M`/`L`,
`gg`, `G`, and page-scroll, since those all route through these two helpers
(`gg`/`G` call `ViMotion::FirstOccupied` internally in the frontend).

`last()` (`$`) else-branch — previously jumped to the physical `last_column()`
when the cursor was already at/past the last content cell, which re-selected the
trailing border. Now clamps to `last_occupied_in_line` (border-aware), falling
back to `last_column()` only on an empty line.

`last()` with an active **block selection** (`Ctrl+v`) — column = max
`last_occupied_in_line` over anchor..cursor lines, like vim's block `$`. Without
it the clamp above shrank the block to the current (shorter) line. Not sticky:
`h`/`l` move the block edge as usual; `j` onto a longer line needs `$` again.
Block copy already `trim_end()`s each line, so copied text matches vim's ragged
yank.

### 2. Selection copy + highlight (dedicated border set)

Uses a dedicated hardcoded set, **not** `semantic_escape_chars`: the double-line
box range plus tmux's border arrows. In `alacritty_terminal/src/term/mod.rs`:

```rust
pub fn is_border_char(c: char) -> bool {
    ('\u{2550}'..='\u{256C}').contains(&c) || ('\u{2190}'..='\u{2193}').contains(&c)
}
```

Both copy paths go through `strip_borders_and_dedent`, two steps per selection:

**Step 1 — `strip_edge_borders`**, a *conditional* per-line trim:

- Trailing: whitespace always dropped. The whole end run of border/whitespace is
  dropped if it contains at least one border char (`foo   ║` → `foo`,
  `foo   ` → `foo`).
- Leading: only the run up to and including the *last* border is stripped, so
  indentation after the border survives for step 2 (`║    foo` → `    foo`).
- No border in the leading run → left side untouched. Middle borders are kept.

```rust
fn strip_edge_borders(line: &str) -> &str {
    let strippable = |c: char| c == ' ' || c == '\t' || is_border_char(c);

    let trimmed = line.trim_end_matches(strippable);
    let line = if line[trimmed.len()..].contains(is_border_char) {
        trimmed
    } else {
        line.trim_end_matches([' ', '\t'])
    };

    let leading = &line[..line.len() - line.trim_start_matches(strippable).len()];
    match leading.char_indices().rev().find(|&(_, c)| is_border_char(c)) {
        Some((i, c)) => &line[i + c.len_utf8()..],
        None => line,
    }
}
```

**Step 2 — dedent**: the longest leading run of `' '`/`'\t'` shared by every
non-empty line is dropped from each line. Relative indentation stays; a
single-line selection loses all of its indentation. Applies whether or not any
border was present.

```
║  x = 1              x = 1
║  if x == y:    →    if x == y:
║    return 1           return 1
```

```rust
fn strip_borders_and_dedent(text: &str) -> Vec<&str> {
    let lines: Vec<&str> = text.split('\n').map(strip_edge_borders).collect();

    let is_blank = |c: char| c == ' ' || c == '\t';
    let indent = lines
        .iter()
        .copied()
        .filter(|line| !line.is_empty())
        .map(|line| &line[..line.len() - line.trim_start_matches(is_blank).len()])
        .reduce(|a, b| {
            let len = a.bytes().zip(b.bytes()).take_while(|(x, y)| x == y).count();
            &a[..len]
        })
        .unwrap_or("");

    lines.into_iter().map(|line| line.strip_prefix(indent).unwrap_or(line)).collect()
}
```

**Copy, line selection** — `selection_to_string`, `SelectionType::Lines` branch:

```rust
let text = self.bounds_to_string(start, end);
for line in strip_borders_and_dedent(&text) {
    res += line;
    res += "\n";
}
```

**Copy, normal/semantic selection** — `_` branch of the same match: unless the
selection is a single cell (so a manually selected `║` still copies):

```rust
res = self.bounds_to_string(start, end);
if start != end {
    res = strip_borders_and_dedent(&res).join("\n");
}
```

**Highlight** — `alacritty/src/display/content.rs`: `strip_line_borders` is true
for a `Lines` selection, or a `Simple`/`Semantic` selection larger than a single
cell. While true, border cells are not marked selected, so they render
un-highlighted to match the copied text:

```rust
let is_selected = /* contains_cell(...) */
    && !(content.strip_line_borders && is_border_char(cell.c));
```

Caveat: the highlight skips *all* border chars in selected lines (incl.
mid-line), while copy strips only leading/trailing runs. Identical for edge
borders (pane sides); differs only for a rare mid-line box char inside text.

### 3. `alacritty/Cargo.toml` (version tag)

Marks the binary as a modified build. `build.rs` feeds `CARGO_PKG_VERSION` into
the `VERSION` env, so `alacritty --version` shows `0.17.0-ali2 (<git-hash>)`.

```toml
[package]
name = "alacritty"
version = "0.17.0-ali2"   # was "0.17.0"
```

`-ali2` is a valid semver pre-release tag; `Cargo.lock` regenerates on build.

### 4. `extra/osx/Alacritty.app/Contents/Info.plist` (macOS About view)

The macOS "About Alacritty" menu reads the app bundle plist, **not**
`CARGO_PKG_VERSION`. Without this, About still shows `0.17.0 (1)`.

```xml
<key>CFBundleShortVersionString</key>
<string>0.17.0-ali2</string>   <!-- was 0.17.0 -->
```

`CFBundleVersion` (the `(1)` suffix) left unchanged. Requires rebuilding the
`.app` bundle (`make app`) and relaunching for the OS to re-read the plist.

## Why it's low-risk

- Motion helpers (`is_separator`, `*_occupied_in_line`, `First`, `last`) are
  private to `vi_mode.rs` and only reachable from vi motions (guarded by
  `TermMode::VI`).
- Border stripping is gated: only edge runs containing a border char are
  touched, and `Simple`/`Semantic` skip everything for a single-cell selection,
  so single-char selections are byte-identical to stock. Dedent does apply to
  plain (non-tmux) copies too — common indentation is dropped. Block selections
  untouched.
- No change to the terminal grid, clipboard plumbing, or non-vi input paths.

## Notes / related

- Architecture map of vi mode: see `VI_MODE_NOTES.md` at repo root.
- Files touched:
  - `alacritty_terminal/src/vi_mode.rs` — motion border-skip, `$` clamp
  - `alacritty_terminal/src/term/mod.rs` — `is_border_char`, line-copy strip
  - `alacritty/src/display/content.rs` — line-selection highlight skip
  - `alacritty/Cargo.toml`, `extra/osx/Alacritty.app/Contents/Info.plist` — version tag

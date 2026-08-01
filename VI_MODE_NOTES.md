# Vi Mode — Hacking Notes

Map of code touched when modifying Alacritty's Vi mode (release 0.17.0).

## Two crates

Vi mode splits across two crates. Know which side you edit.

- **`alacritty_terminal`** — pure terminal logic, no GUI. Owns vi cursor state, motions, selection math. Operates on grid coordinates only.
- **`alacritty`** (frontend) — keybindings, input dispatch, event handling, rendering. Maps keys → actions → terminal calls.

Connection: frontend imports `alacritty_terminal::vi_mode::ViMotion`, calls `Term::vi_motion()` / `Term::toggle_vi_mode()`.

## Files by role

### Core logic — `alacritty_terminal`

| File | What lives here |
|------|-----------------|
| `alacritty_terminal/src/vi_mode.rs` | `ViMotion` enum (19 motions), `ViModeCursor` struct, `motion()` impl (all movement math + wide-char/wrap/scroll handling), helpers `semantic()` / `word()` / `first_occupied_in_line()` etc. |
| `alacritty_terminal/src/term/mod.rs` | Vi state + glue: `TermMode::VI` flag (line 76, `1 << 16`), `vi_mode_cursor` field (~273), `vi_mode_cursor_style` (~342), `toggle_vi_mode()` (~815), `vi_motion()` (~839), `vi_goto_point()` (~855), `vi_mode_recompute_selection()` (~870), `selection_to_string()` (~529). |
| `alacritty_terminal/src/selection.rs` | `SelectionType` enum (Simple/Block/Semantic/Lines ~93), `Selection` struct + `new()`/`update()`/`include_all()`. |

### Frontend — `alacritty`

| File | What lives here |
|------|-----------------|
| `alacritty/src/config/bindings.rs` | `Action` enum (incl. `ViMotion(ViMotion)`, `Vi(ViAction)`, `ToggleViMode`), `ViAction` enum (~298, selection/search/inline-search), `BindingMode::VI` flag (~765), **default vi keybindings** (~462-524). |
| `alacritty/src/input/mod.rs` | `Action::execute()` (~170) dispatches: ViMotion → `terminal_mut().vi_motion()`, ViAction selection → `toggle_selection()` (~150), Copy → `copy_selection()`. |
| `alacritty/src/input/keyboard.rs` | `process_key_bindings()` (~178) — match key event vs bindings by mode/mods/key. |
| `alacritty/src/event.rs` | frontend `toggle_vi_mode()` (~1415) — cleanup (search/selection/IME) then call terminal toggle. |
| `alacritty/src/display/mod.rs` | renders vi cursor at `vi_mode_cursor.point` when VI active. |

## Flow (key press → screen)

1. key event → `keyboard.rs::process_key_bindings()` matches binding for current `BindingMode`.
2. `input/mod.rs::Action::execute()` dispatches action.
3. Motion → `Term::vi_motion(motion)` → `ViModeCursor::motion()` does math.
4. `vi_mode_recompute_selection()` syncs active selection to new cursor.
5. `display/mod.rs` draws cursor at `vi_mode_cursor.point`.

Copy path: `y` binding → `Action::Copy` → `copy_selection()` → `Term::selection_to_string()` → clipboard.

## Watch out for

- **State lives in `Term`, not frontend.** `vi_mode_cursor` is on `Term`. Frontend only dispatches. Put behavior changes near `vi_motion()`/`motion()`.
- **Two toggle fns, same name.** `Term::toggle_vi_mode()` (state) vs `event.rs::toggle_vi_mode()` (cleanup wrapper). Frontend one calls terminal one.
- **Guard on `TermMode::VI`.** `vi_motion()` / `vi_mode_recompute_selection()` early-return if flag not set. New terminal-side vi fns should do same.
- **Selection auto-updates every motion.** If selection non-empty, each move calls `selection.update(...) + include_all()`. Adding motions = free selection support; changing selection semantics = touch `vi_mode_recompute_selection()`.
- **`motion()` is `#[must_use]`** and returns new cursor (takes `self` by value). Reassign result: `self.vi_mode_cursor = self.vi_mode_cursor.motion(...)`.
- **New motion = 3 edits:** add `ViMotion` variant (vi_mode.rs) → handle in `match` in `motion()` → add default binding (bindings.rs). `ViAction` for non-motion behavior instead.
- **Coordinates are grid Points** (Line/Column), display-offset aware. Wide chars (`Flags::WIDE_CHAR*`) and line-wrap (`is_wrap`) need handling in motion math.
- **Config parsing:** `ViMotion`/`ViAction` derive serde (`rename_all = "lowercase"`) — enum names map to config strings. Renaming a variant breaks user configs.

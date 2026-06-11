# Menu, Key Configuration, and Retro SFX — Design

**Date:** 2026-06-11
**Project:** Choplifter clone (Odin + raylib, single file `main.odin`)

## Goal

Add a title-screen menu with a key-configuration screen (press-to-rebind, persisted to disk) and procedurally generated retro sound effects. No external asset files.

## 1. Input Bindings (foundation)

- `Action` enum: `Left, Right, Up, Down, FaceFront, Fire, Bomb`.
- `Bindings :: [Action]rl.KeyboardKey` — **single key per action**. Defaults: LEFT, RIGHT, UP, DOWN, LEFT_SHIFT, SPACE, B. The current dual arrows/WASD scheme is replaced by whatever is bound.
- Helpers `key_down(a: Action)` / `key_pressed(a: Action)` read the bindings table; all inline `rl.IsKeyDown(.X) || rl.IsKeyDown(.Y)` checks in `update_chopper` are replaced with these.
- Menu navigation keys (UP/DOWN/ENTER/ESC) stay hardcoded — only gameplay actions are rebindable.

### Persistence

- File `choplifter.keys` next to the binary. Plain text, one `action=keycode` (integer) per line.
- Loaded at startup. Missing file, unparsable line, or unknown action → fall back to defaults (whole-file fallback on any error is acceptable).
- Saved when leaving the Configure Keys screen.

## 2. Title Menu

- New game state `Menu` replaces the "PRESS ENTER" title behavior. Items: **PLAY / CONFIGURE KEYS / QUIT**.
- UP/DOWN moves selection, ENTER activates. Blinking/highlighted selector in the existing retro text style.
- QUIT closes the window.

### Configure Keys screen

- New state `KeyConfig`, reachable only from the menu.
- Lists the 7 actions with the current key's display name (small keycode→name table covering the raylib keys we accept).
- UP/DOWN selects a row; ENTER enters "PRESS A KEY…" mode for that row; next keypress rebinds (ESC cancels the rebind). Duplicate assignment: the key is taken from the action that previously had it (that action shows `---` until rebound).
- Bottom entries: **RESET DEFAULTS** and **BACK**. BACK (or ESC) saves to `choplifter.keys` and returns to the menu.

## 3. Sound Effects (generated)

- `rl.InitAudioDevice()` at startup; if it fails, game runs silently (all play calls guarded).
- Each SFX is synthesized once at startup into an `rl.Wave` (mono, 22050 Hz, 16-bit) using simple 8-bit recipes — square waves, noise bursts, pitch sweeps, exponential decay envelopes — then `LoadSoundFromWave`.
- `play_sfx(id)` helper; hooked into existing event sites.

| SFX | Recipe | Trigger site |
|---|---|---|
| shoot | short square zap, falling pitch | shot append |
| bomb drop | descending whistle | bomb append |
| explosion | noise burst, long decay | `boom()` |
| hostage pickup | rising blip | hostage boards chopper |
| rescue chime | 3-note rising arpeggio | hostages delivered to base |
| hostage death | low thud | hostage killed |
| menu move | tiny blip | menu selection change |
| menu select | brighter blip | menu item activated |
| game over | descending sad notes | enter game-over state |
| victory | ascending jingle | enter win state |

(No rotor loop — deliberately excluded.)

## Error handling

- Config: any read/parse failure → defaults, no crash.
- Audio: device init failure → silent operation.

## Testing / verification

No test harness exists (single-file game). Verification = `odin build`, run, and manually exercise: menu navigation, rebinding (including duplicate keys and ESC cancel), persistence across restart, each SFX trigger.

## Structure

All changes stay in `main.odin`, consistent with the existing single-file layout (~400–500 lines added).

# Menu, Key Config, and Retro SFX Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a title-screen menu with PLAY / CONFIGURE KEYS / QUIT, a press-to-rebind key-config screen persisted to `choplifter.keys`, and procedurally generated 8-bit sound effects.

**Architecture:** Everything stays in the single `main.odin` (existing project style). A global `bindings` table maps an `Action` enum to raylib keys; all gameplay input goes through `key_down`/`key_pressed` helpers. Two new `GamePhase` values (`Menu` replaces the Title input handling; `KeyConfig` is the rebind screen). SFX are synthesized at startup into `rl.Sound`s via `LoadSoundFromWave` — no asset files.

**Tech Stack:** Odin, raylib (`vendor:raylib`), raylib audio. Build: `odin build . -out:choplifter`. No test harness exists — each task is verified by building and (where noted) running the game manually.

**Spec:** `docs/superpowers/specs/2026-06-11-menu-keyconfig-sfx-design.md`

**Note on defaults:** The user already remapped keys in code: Fire = `RIGHT_SHIFT` (main.odin:340), Bomb = `ENTER` (main.odin:356), FaceFront = `LEFT_SHIFT` or `C`. Default bindings below preserve that scheme (primary keys only — per spec, single key per action).

---

### Task 0: Initialize git

The project is not a git repo yet. Plans commit per task, so create the repo first.

**Files:**
- Create: `.gitignore`

- [ ] **Step 1: git init and ignore the binary**

`.gitignore`:
```
choplifter
*.png
choplifter.keys
```

```bash
cd /home/frosty/Dev/odin/choplifter
git init
git add .gitignore main.odin docs/
git commit -m "chore: initial commit — choplifter clone + design docs"
```

Expected: clean commit, `git status` shows nothing staged.

---

### Task 1: Action enum, bindings table, input helpers

**Files:**
- Modify: `main.odin` (top declarations ~line 28; `update_chopper` lines 282–292, 340, 356)

- [ ] **Step 1: Add the bindings infrastructure** (below the `GRAVITY` constant, ~line 28)

```odin
Action :: enum {
	Left,
	Right,
	Up,
	Down,
	FaceFront,
	Fire,
	Bomb,
}

action_names := [Action]cstring {
	.Left      = "MOVE LEFT",
	.Right     = "MOVE RIGHT",
	.Up        = "CLIMB",
	.Down      = "DESCEND",
	.FaceFront = "FACE FRONT",
	.Fire      = "FIRE",
	.Bomb      = "DROP BOMB",
}

DEFAULT_BINDINGS :: [Action]rl.KeyboardKey {
	.Left      = .LEFT,
	.Right     = .RIGHT,
	.Up        = .UP,
	.Down      = .DOWN,
	.FaceFront = .LEFT_SHIFT,
	.Fire      = .RIGHT_SHIFT,
	.Bomb      = .ENTER,
}

bindings := DEFAULT_BINDINGS

key_down :: proc(a: Action) -> bool {
	return bindings[a] != .KEY_NULL && rl.IsKeyDown(bindings[a])
}

key_pressed :: proc(a: Action) -> bool {
	return bindings[a] != .KEY_NULL && rl.IsKeyPressed(bindings[a])
}

key_name :: proc(k: rl.KeyboardKey) -> cstring {
	if k == .KEY_NULL do return "---"
	return fmt.ctprintf("%v", k) // Odin enum name, e.g. "RIGHT_SHIFT"
}
```

- [ ] **Step 2: Replace the hardcoded input checks in `update_chopper`**

Lines 282–292 become:
```odin
	if key_down(.Right) {
		ax += thrust
		ch.face = .Right
	}
	if key_down(.Left) {
		ax -= thrust
		ch.face = .Left
	}
	if key_down(.Up) do ay -= lift
	if key_down(.Down) do ay += lift * 0.6
	if key_down(.FaceFront) do ch.face = .Front
```

Line 340: `if rl.IsKeyDown(.RIGHT_SHIFT) && ch.fire_cd <= 0 && turned {` becomes
```odin
	if key_down(.Fire) && ch.fire_cd <= 0 && turned {
```

Line 356: `if rl.IsKeyPressed(.ENTER) && !ch.landed {` becomes
```odin
	if key_pressed(.Bomb) && !ch.landed {
```

- [ ] **Step 3: Make the title help text reflect bindings** (line 1018)

Replace the hardcoded `center_text("ARROWS / WASD fly ...")` line with:
```odin
			center_text(
				fmt.ctprintf(
					"%v/%v/%v/%v fly    %v fire    %v face forward (bombs)    %v drop bomb",
					key_name(bindings[.Left]), key_name(bindings[.Right]),
					key_name(bindings[.Up]), key_name(bindings[.Down]),
					key_name(bindings[.Fire]), key_name(bindings[.FaceFront]),
					key_name(bindings[.Bomb]),
				),
				370, 20, {170, 200, 255, 255},
			)
```

- [ ] **Step 4: Build and verify**

Run: `odin build . -out:choplifter`
Expected: exit 0, no errors.

Run the game briefly; verify flying with arrows, RIGHT_SHIFT fires, ENTER drops bombs mid-air, LEFT_SHIFT faces front. (WASD secondary keys are intentionally gone per spec.)

- [ ] **Step 5: Commit**

```bash
git add main.odin
git commit -m "feat: route gameplay input through rebindable Action bindings"
```

---

### Task 2: Persist bindings to choplifter.keys

**Files:**
- Modify: `main.odin` (new procs near bindings code; call `load_bindings()` in `main` before the loop)

- [ ] **Step 1: Add imports**

Add to the import block:
```odin
import "core:os"
import "core:strconv"
import "core:strings"
```

- [ ] **Step 2: Add save/load procs** (below `key_name`)

```odin
KEYS_FILE :: "choplifter.keys"

save_bindings :: proc() {
	sb := strings.builder_make()
	defer strings.builder_destroy(&sb)
	for k, a in bindings {
		fmt.sbprintf(&sb, "%v=%d\n", a, int(k))
	}
	os.write_entire_file(KEYS_FILE, sb.buf[:])
}

load_bindings :: proc() {
	data, ok := os.read_entire_file(KEYS_FILE)
	if !ok do return // no file: keep defaults
	defer delete(data)
	loaded := DEFAULT_BINDINGS
	lines := strings.split_lines(string(data))
	defer delete(lines)
	count := 0
	for line in lines {
		l := strings.trim_space(line)
		if l == "" do continue
		eq := strings.index_byte(l, '=')
		if eq < 0 do return // corrupt: keep defaults
		name := l[:eq]
		code, code_ok := strconv.parse_int(l[eq + 1:])
		if !code_ok do return
		matched := false
		for a in Action {
			if fmt.tprintf("%v", a) == name {
				loaded[a] = rl.KeyboardKey(code)
				matched = true
				break
			}
		}
		if !matched do return // unknown action: keep defaults
		count += 1
	}
	if count == len(Action) do bindings = loaded
}
```

- [ ] **Step 3: Call `load_bindings()` in `main`** right after `rl.SetTargetFPS(60)`:

```odin
	load_bindings()
```

- [ ] **Step 4: Build and verify persistence manually**

Run: `odin build . -out:choplifter`
Expected: exit 0.

Manual check (until the UI exists, simulate): run the game once — no `choplifter.keys` should appear yet (save is only called from the key-config screen, Task 4). Then verify load robustness: create a garbage file `echo "junk" > choplifter.keys`, run the game — it must start normally with default keys. Delete the file afterward.

- [ ] **Step 5: Commit**

```bash
git add main.odin
git commit -m "feat: load/save key bindings to choplifter.keys"
```

---

### Task 3: Title menu (PLAY / CONFIGURE KEYS / QUIT)

**Files:**
- Modify: `main.odin` (`GamePhase`, `Game` struct, main loop update + draw of the Title phase)

- [ ] **Step 1: Add the `KeyConfig` phase and menu state**

`GamePhase` (line 117) becomes:
```odin
GamePhase :: enum {
	Title,
	KeyConfig,
	Playing,
	GameOver,
	Victory,
}
```

Add to `Game` struct (after `msg_t`):
```odin
	menu_sel:    int, // title menu selection
	cfg_sel:     int, // key-config row selection
	cfg_waiting: bool, // true while waiting for a key press to rebind
	quit:        bool,
```

- [ ] **Step 2: Replace the Title-phase update logic**

In `main`, the switch (line 957) currently lumps `.Title, .GameOver, .Victory`. Split Title out:

```odin
		switch g.phase {
		case .Title:
			if rl.IsKeyPressed(.UP)   do g.menu_sel = (g.menu_sel + 2) % 3
			if rl.IsKeyPressed(.DOWN) do g.menu_sel = (g.menu_sel + 1) % 3
			if rl.IsKeyPressed(.ENTER) {
				switch g.menu_sel {
				case 0:
					reset_game()
					g.phase = .Playing
				case 1:
					g.cfg_sel = 0
					g.cfg_waiting = false
					g.phase = .KeyConfig
				case 2:
					g.quit = true
				}
			}
		case .KeyConfig:
			update_keyconfig() // implemented in Task 4; add a stub now: update_keyconfig :: proc() {}
		case .GameOver, .Victory:
			if rl.IsKeyPressed(.ENTER) || rl.IsKeyPressed(.SPACE) {
				reset_game()
				g.phase = .Playing
			}
		case .Playing:
			// ... unchanged ...
		}
```

Change the loop condition (line 953) to honor quit:
```odin
	for !rl.WindowShouldClose() && !g.quit {
```

Also disable raylib's default ESC-to-close (ESC is used by the key-config screen; QUIT in the menu is now the way out). After `rl.SetTargetFPS(60)`:
```odin
	rl.SetExitKey(.KEY_NULL)
```

- [ ] **Step 3: Replace the Title draw block** (lines 1013–1021)

Replace the `PRESS ENTER` line (keep title art and help lines above it) with a menu:
```odin
			items := [3]cstring{"PLAY", "CONFIGURE KEYS", "QUIT"}
			for item, i in items {
				col := rl.Color{170, 170, 190, 255}
				if i == g.menu_sel {
					blink := u8(150 + 105 * math.sin(g.time * 4))
					col = {255, 255, 255, blink}
					center_text(fmt.ctprintf("> %s <", item), 470 + f32(i) * 44, 30, col)
				} else {
					center_text(item, 470 + f32(i) * 44, 30, col)
				}
			}
```

Also add a `case .KeyConfig:` arm to the draw `#partial switch` calling `draw_keyconfig()` — stub it for now: `draw_keyconfig :: proc() {}`.

- [ ] **Step 4: Build and verify**

Run: `odin build . -out:choplifter`
Expected: exit 0. Run: arrows move the highlight, ENTER on PLAY starts game, QUIT exits, CONFIGURE KEYS shows a blank-ish screen (stub) — ESC isn't wired yet, so just verify it doesn't crash and restart.

- [ ] **Step 5: Commit**

```bash
git add main.odin
git commit -m "feat: title menu with play / configure keys / quit"
```

---

### Task 4: Configure Keys screen

**Files:**
- Modify: `main.odin` (fill in `update_keyconfig` and `draw_keyconfig` stubs)

Row layout: rows 0–6 are the 7 actions, row 7 = RESET DEFAULTS, row 8 = BACK.

- [ ] **Step 1: Implement `update_keyconfig`**

```odin
NUM_CFG_ROWS :: len(Action) + 2 // actions + reset + back

update_keyconfig :: proc() {
	if g.cfg_waiting {
		k := rl.GetKeyPressed()
		if k == .KEY_NULL do return
		if k == .ESCAPE { // cancel rebind
			g.cfg_waiting = false
			return
		}
		a := Action(g.cfg_sel)
		// steal the key from any action that already uses it
		for &b in bindings {
			if b == k do b = .KEY_NULL
		}
		bindings[a] = k
		g.cfg_waiting = false
		return
	}

	if rl.IsKeyPressed(.UP)   do g.cfg_sel = (g.cfg_sel + NUM_CFG_ROWS - 1) % NUM_CFG_ROWS
	if rl.IsKeyPressed(.DOWN) do g.cfg_sel = (g.cfg_sel + 1) % NUM_CFG_ROWS
	if rl.IsKeyPressed(.ESCAPE) {
		save_bindings()
		g.phase = .Title
		return
	}
	if rl.IsKeyPressed(.ENTER) {
		switch g.cfg_sel {
		case len(Action): // RESET DEFAULTS
			bindings = DEFAULT_BINDINGS
		case len(Action) + 1: // BACK
			save_bindings()
			g.phase = .Title
		case: // an action row
			g.cfg_waiting = true
		}
	}
}
```

Note: `rl.GetKeyPressed()` returns the first queued keypress or `.KEY_NULL`; it is also consumed by nothing else since gameplay isn't running in this phase.

- [ ] **Step 2: Implement `draw_keyconfig`**

```odin
draw_keyconfig :: proc() {
	rl.DrawRectangle(0, 0, SCREEN_W, SCREEN_H, {0, 0, 20, 200})
	center_text("CONFIGURE KEYS", 90, 48, {255, 220, 100, 255})
	center_text("UP/DOWN select   ENTER rebind   ESC back", 150, 20, {170, 200, 255, 255})

	y: f32 = 220
	for a in Action {
		i := int(a)
		sel := i == g.cfg_sel
		col := sel ? rl.Color{255, 255, 255, 255} : rl.Color{170, 170, 190, 255}
		label := action_names[a]
		val := key_name(bindings[a])
		if sel && g.cfg_waiting {
			blink := u8(150 + 105 * math.sin(g.time * 6))
			val = "PRESS A KEY..."
			col = {255, 220, 100, blink}
		}
		rl.DrawTextEx(rl.GetFontDefault(), label, {SCREEN_W / 2 - 280, y}, 26, 2.6, col)
		rl.DrawTextEx(rl.GetFontDefault(), val, {SCREEN_W / 2 + 60, y}, 26, 2.6, col)
		if sel do rl.DrawTextEx(rl.GetFontDefault(), ">", {SCREEN_W / 2 - 320, y}, 26, 2.6, col)
		y += 40
	}
	y += 20
	reset_col := g.cfg_sel == len(Action) ? rl.RAYWHITE : rl.Color{170, 170, 190, 255}
	back_col := g.cfg_sel == len(Action) + 1 ? rl.RAYWHITE : rl.Color{170, 170, 190, 255}
	center_text("RESET DEFAULTS", y, 26, reset_col)
	center_text("BACK", y + 44, 26, back_col)
}
```

- [ ] **Step 3: Build and verify the full rebind flow**

Run: `odin build . -out:choplifter`
Expected: exit 0.

Run and verify: rebind FIRE to another key, check duplicate handling (bind DROP BOMB to the same key — FIRE should show `---`), ESC cancels a pending rebind, RESET DEFAULTS restores, BACK returns to menu, `choplifter.keys` exists afterward, restart the game and confirm the remap persisted, and play to confirm the new key fires.

- [ ] **Step 4: Commit**

```bash
git add main.odin
git commit -m "feat: press-to-rebind key configuration screen with persistence"
```

---

### Task 5: Generated retro SFX

**Files:**
- Modify: `main.odin` (new synth + sfx section; hooks at trigger sites; `main` init/teardown)

- [ ] **Step 1: Add the SFX enum, storage, synth helpers**

New section before `// ---- main`:

```odin
// ---------------------------------------------------------------- audio

Sfx :: enum {
	Shoot,
	BombDrop,
	Explosion,
	Pickup,
	Rescue,
	HostageDeath,
	MenuMove,
	MenuSelect,
	GameOver,
	Victory,
}

sfx: [Sfx]rl.Sound
audio_ok: bool

SAMPLE_RATE :: 22050

// Append `dur` seconds of a square tone sweeping f0->f1 Hz with exponential
// decay. noise=true replaces the oscillator with white noise (for explosions).
synth_seg :: proc(buf: ^[dynamic]i16, f0, f1, dur, vol: f32, noise := false) {
	n := int(dur * SAMPLE_RATE)
	phase: f32
	for i in 0 ..< n {
		t := f32(i) / f32(n)
		env := math.exp(-4 * t)
		s: f32
		if noise {
			s = rand.float32_range(-1, 1)
		} else {
			freq := f0 + (f1 - f0) * t
			phase += freq / SAMPLE_RATE
			s = math.mod(phase, 1) < 0.5 ? 1 : -1 // square
		}
		append(buf, i16(s * env * vol * 32000))
	}
}

silence :: proc(buf: ^[dynamic]i16, dur: f32) {
	for _ in 0 ..< int(dur * SAMPLE_RATE) do append(buf, 0)
}

make_sound :: proc(buf: []i16) -> rl.Sound {
	w := rl.Wave {
		frameCount = u32(len(buf)),
		sampleRate = SAMPLE_RATE,
		sampleSize = 16,
		channels   = 1,
		data       = raw_data(buf),
	}
	return rl.LoadSoundFromWave(w) // copies the data
}

init_sfx :: proc() {
	rl.InitAudioDevice()
	audio_ok = rl.IsAudioDeviceReady()
	if !audio_ok do return

	buf: [dynamic]i16
	defer delete(buf)

	build :: proc(buf: ^[dynamic]i16, id: Sfx) {
		sfx[id] = make_sound(buf[:])
		clear(buf)
	}

	synth_seg(&buf, 1200, 300, 0.09, 0.35)               // zap
	build(&buf, .Shoot)

	synth_seg(&buf, 900, 150, 0.5, 0.25)                 // falling whistle
	build(&buf, .BombDrop)

	synth_seg(&buf, 0, 0, 0.6, 0.6, noise = true)        // boom
	build(&buf, .Explosion)

	synth_seg(&buf, 400, 900, 0.12, 0.3)                 // rising blip
	build(&buf, .Pickup)

	for f in ([3]f32{523, 659, 784}) {                   // C5 E5 G5
		synth_seg(&buf, f, f, 0.09, 0.3)
	}
	build(&buf, .Rescue)

	synth_seg(&buf, 200, 60, 0.25, 0.4)                  // low thud
	build(&buf, .HostageDeath)

	synth_seg(&buf, 700, 700, 0.04, 0.2)                 // tiny blip
	build(&buf, .MenuMove)

	synth_seg(&buf, 700, 1100, 0.08, 0.25)               // brighter blip
	build(&buf, .MenuSelect)

	for f in ([4]f32{392, 330, 262, 196}) {              // descending sad
		synth_seg(&buf, f, f, 0.18, 0.35)
		silence(&buf, 0.03)
	}
	build(&buf, .GameOver)

	for f in ([5]f32{392, 523, 659, 784, 1047}) {        // ascending jingle
		synth_seg(&buf, f, f, 0.12, 0.35)
		silence(&buf, 0.02)
	}
	build(&buf, .Victory)
}

play_sfx :: proc(id: Sfx) {
	if audio_ok do rl.PlaySound(sfx[id])
}
```

- [ ] **Step 2: Init/teardown in `main`**

After `rl.SetTargetFPS(60)`:
```odin
	init_sfx()
	defer rl.CloseAudioDevice()
```

- [ ] **Step 3: Hook the triggers**

| Site | Where (pre-task line refs) | Call |
|---|---|---|
| player shot appended | inside the `else` branch of the fire block (after `ch.fire_cd = 0.12`) | `play_sfx(.Shoot)` |
| bomb appended (both sites) | after each `append(&g.bombs, ...)` in `update_chopper` | `play_sfx(.BombDrop)` |
| explosion | top of `boom :: proc` (line 216) | `play_sfx(.Explosion)` |
| hostage boards | in `update_hostages` where `h.state = .Aboard; g.aboard += 1` (line 446) | `play_sfx(.Pickup)` |
| hostage safe | where `h.state = .Safe; g.saved += 1` (line 453) | `play_sfx(.Rescue)` |
| hostage dies | each of the 3 `h.state = .Dead` sites: tank crush (line 502), bombed (line 614), shell splash (line 638) | `play_sfx(.HostageDeath)` |
| menu move | in Title update where `g.menu_sel` changes, and in `update_keyconfig` where `g.cfg_sel` changes | `play_sfx(.MenuMove)` |
| menu select | on ENTER activation in Title menu and key-config ENTER | `play_sfx(.MenuSelect)` |
| game over | in `check_end` when setting `.GameOver`, and in `update_chopper` line 271 (`else do g.phase = .GameOver`) | `play_sfx(.GameOver)` |
| victory | in `check_end` when setting `.Victory` | `play_sfx(.Victory)` |

For `check_end`, restructure so the phase chosen is explicit:
```odin
check_end :: proc() {
	if g.saved + g.dead >= TOTAL_HOSTAGES {
		if g.saved >= 40 {
			g.phase = .Victory
			play_sfx(.Victory)
		} else {
			g.phase = .GameOver
			play_sfx(.GameOver)
		}
	}
}
```
(Behavior identical to the old ternary: `saved == 64` already satisfies `>= 40`.)

- [ ] **Step 4: Build and verify**

Run: `odin build . -out:choplifter`
Expected: exit 0.

Run and verify each sound: menu blips, shoot, bomb whistle, explosions, pickup blips when loading hostages, rescue chime at the base, thud when a tank crushes a runner, jingle on game over (easiest: crash 3 times). Explosion sound shouldn't clip painfully — if too loud, lower its `vol` to taste.

- [ ] **Step 5: Commit**

```bash
git add main.odin
git commit -m "feat: procedurally generated retro sound effects"
```

---

### Task 6: Final verification pass

- [ ] **Step 1: Full manual playthrough checklist**

Run `./choplifter` and verify in one session: menu nav + sounds → configure keys → rebind two keys incl. a duplicate → back → play with new keys → quit → relaunch → bindings persisted → delete `choplifter.keys` → relaunch → defaults restored.

- [ ] **Step 2: Commit any tweaks, then done**

```bash
git add -A && git commit -m "fix: post-playthrough tweaks" # only if anything changed
```

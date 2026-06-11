// CHOPLIFTER — an homage to Dan Gorlin's 1982 classic
// Odin + raylib, no assets, all procedural.
//
// Fly across the border, blast open the barracks, land and load up to 16
// hostages, then ferry them home to the post. Tanks and drone-jets object.

package choplifter

import "core:fmt"
import "core:math"
import "core:math/rand"
import "core:os"
import "core:strconv"
import "core:strings"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

SCREEN_W :: 1280
SCREEN_H :: 720
GROUND_Y: f32 : 620

WORLD_MIN: f32 : -1500
WORLD_MAX: f32 : 6800

BASE_X: f32 : -700 // post pad center
FENCE_X: f32 : 0 // the border

TOTAL_HOSTAGES :: 64
MAX_ABOARD :: 16

GRAVITY: f32 : 600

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

KEYS_FILE :: "choplifter.keys"

save_bindings :: proc() {
	sb := strings.builder_make()
	defer strings.builder_destroy(&sb)
	for key, action in bindings {
		fmt.sbprintf(&sb, "%v=%d\n", action, int(key))
	}
	_ = os.write_entire_file(KEYS_FILE, sb.buf[:])
}

load_bindings :: proc() {
	data, read_err := os.read_entire_file_from_path(KEYS_FILE, context.allocator)
	if read_err != nil do return // no file: keep defaults
	defer delete(data)
	loaded := DEFAULT_BINDINGS
	lines := strings.split_lines(string(data))
	defer delete(lines)
	seen: bit_set[Action]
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
				seen += {a}
				matched = true
				break
			}
		}
		if !matched do return // unknown action: keep defaults
	}
	if card(seen) == len(Action) do bindings = loaded
}

Facing :: enum {
	Left,
	Front,
	Right,
}

Chopper :: struct {
	pos:        rl.Vector2,
	vel:        rl.Vector2,
	face:       Facing,
	face_t:     f32, // -1 left .. 0 front .. +1 right (visual lerp)
	rotor:      f32,
	landed:     bool,
	alive:      bool,
	fire_cd:    f32,
	bomb_cd:    f32,
	dead_timer: f32,
}

HState :: enum {
	Captive,
	Emerging,
	Running,
	Waving,
	Boarding,
	Aboard,
	Disembark,
	Safe,
	Dead,
}

Hostage :: struct {
	pos:    rl.Vector2,
	state:  HState,
	bldg:   int,
	anim:   f32,
	dir:    f32,
	timer:  f32,
}

Building :: struct {
	x:        f32,
	hp:       int,
	alive:    bool,
	release:  f32, // hostage release pacing
	captives: int,
	smoke_t:  f32,
}

Tank :: struct {
	x:       f32,
	dir:     f32,
	alive:   bool,
	fire_cd: f32,
	wheel:   f32,
}

Jet :: struct {
	pos:     rl.Vector2,
	dir:     f32,
	alive:   bool,
	fire_cd: f32,
}

Shot :: struct { // player bullets
	pos, vel: rl.Vector2,
	life:     f32,
}

Bomb :: struct {
	pos, vel: rl.Vector2,
}

Shell :: struct { // enemy fire
	pos, vel: rl.Vector2,
	life:     f32,
}

Particle :: struct {
	pos, vel: rl.Vector2,
	life:     f32,
	max_life: f32,
	size:     f32,
	col:      rl.Color,
	grav:     f32,
}

GamePhase :: enum {
	Title,
	KeyConfig,
	Playing,
	GameOver,
	Victory,
}

Game :: struct {
	phase:       GamePhase,
	ch:          Chopper,
	hostages:    [TOTAL_HOSTAGES]Hostage,
	buildings:   [4]Building,
	tanks:       [dynamic]Tank,
	jets:        [dynamic]Jet,
	shots:       [dynamic]Shot,
	bombs:       [dynamic]Bomb,
	shells:      [dynamic]Shell,
	parts:       [dynamic]Particle,
	saved:       int,
	dead:        int,
	aboard:      int,
	lives:       int,
	tank_timer:  f32,
	jet_timer:   f32,
	shake:       f32,
	time:        f32,
	stars:       [140]rl.Vector2,
	star_tw:     [140]f32,
	msg:         cstring,
	msg_t:       f32,
	menu_sel:    int, // title menu selection
	cfg_sel:     int, // key-config row selection
	cfg_waiting: bool, // true while waiting for a key press to rebind
	quit:        bool,
}

g: Game

// ---------------------------------------------------------------- setup

reset_game :: proc() {
	clear(&g.tanks)
	clear(&g.jets)
	clear(&g.shots)
	clear(&g.bombs)
	clear(&g.shells)
	clear(&g.parts)

	g.saved = 0
	g.dead = 0
	g.aboard = 0
	g.lives = 3
	g.tank_timer = 6
	g.jet_timer = 25
	g.shake = 0
	g.msg_t = 0

	bx := [4]f32{1500, 2900, 4300, 5700}
	for i in 0 ..< 4 {
		g.buildings[i] = Building {
			x        = bx[i],
			hp       = 3,
			alive    = true,
			captives = 16,
		}
	}
	for i in 0 ..< TOTAL_HOSTAGES {
		b := i / 16
		g.hostages[i] = Hostage {
			pos   = {bx[b], GROUND_Y},
			state = .Captive,
			bldg  = b,
			anim  = rand.float32_range(0, 10),
			dir   = 1,
		}
	}
	spawn_chopper()
}

spawn_chopper :: proc() {
	g.ch = Chopper {
		pos    = {BASE_X, GROUND_Y - 14},
		face   = .Right,
		face_t = 1,
		landed = true,
		alive  = true,
	}
}

init_stars :: proc() {
	for i in 0 ..< len(g.stars) {
		g.stars[i] = {rand.float32_range(0, SCREEN_W), rand.float32_range(0, GROUND_Y - 150)}
		g.star_tw[i] = rand.float32_range(0, 6.28)
	}
}

flash_msg :: proc(m: cstring) {
	g.msg = m
	g.msg_t = 2.5
}

// ---------------------------------------------------------------- particles

boom :: proc(p: rl.Vector2, big: bool) {
	play_sfx(.Explosion)
	n := big ? 70 : 30
	for _ in 0 ..< n {
		a := rand.float32_range(0, 6.2832)
		s := rand.float32_range(40, big ? 380 : 220)
		hot := rand.float32_range(0, 1)
		col: rl.Color
		if hot > 0.66 do col = {255, 240, 160, 255}
		else if hot > 0.33 do col = {255, 140, 40, 255}
		else do col = {200, 60, 20, 255}
		append(&g.parts, Particle {
			pos = p,
			vel = {math.cos(a) * s, math.sin(a) * s - 60},
			life = rand.float32_range(0.4, big ? 1.3 : 0.8),
			max_life = 1,
			size = rand.float32_range(2, big ? 7 : 5),
			col = col,
			grav = 250,
		})
	}
	// smoke
	for _ in 0 ..< (big ? 25 : 10) {
		append(&g.parts, Particle {
			pos = p,
			vel = {rand.float32_range(-50, 50), rand.float32_range(-120, -30)},
			life = rand.float32_range(0.8, 2.0),
			max_life = 2,
			size = rand.float32_range(5, 12),
			col = {90, 90, 95, 180},
			grav = -40,
		})
	}
	g.shake = max(g.shake, big ? 14 : 7)
}

puff :: proc(p: rl.Vector2, col: rl.Color, n: int) {
	for _ in 0 ..< n {
		a := rand.float32_range(0, 6.2832)
		s := rand.float32_range(20, 90)
		append(&g.parts, Particle {
			pos = p, vel = {math.cos(a) * s, math.sin(a) * s},
			life = rand.float32_range(0.2, 0.6), max_life = 0.6,
			size = rand.float32_range(1, 3), col = col, grav = 0,
		})
	}
}

// ---------------------------------------------------------------- update

update_chopper :: proc(dt: f32) {
	ch := &g.ch
	if !ch.alive {
		ch.dead_timer -= dt
		if ch.dead_timer <= 0 {
			if g.lives > 0 do spawn_chopper()
			else {
				g.phase = .GameOver
				play_sfx(.GameOver)
			}
		}
		return
	}

	ch.rotor += dt * 25

	thrust: f32 = 900
	lift: f32 = 1400

	ax, ay: f32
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

	// face_t eases toward facing; you can't shoot mid-turn (true to the original feel)
	target: f32
	#partial switch ch.face {
	case .Left:  target = -1
	case .Right: target = 1
	}
	ch.face_t += clamp(target - ch.face_t, -dt * 4, dt * 4)

	ch.vel.x += ax * dt
	ch.vel.y += (ay + GRAVITY) * dt
	ch.vel.x -= ch.vel.x * 1.4 * dt // drag
	ch.vel.y -= ch.vel.y * 2.2 * dt

	ch.pos += ch.vel * dt
	ch.pos.x = clamp(ch.pos.x, WORLD_MIN + 60, WORLD_MAX - 60)
	if ch.pos.y < 60 do ch.pos.y = 60

	// ground interaction
	floor_y := GROUND_Y - 14
	if ch.pos.y >= floor_y {
		if ch.vel.y > 320 {
			kill_chopper("CRASHED!")
			return
		}
		ch.pos.y = floor_y
		ch.vel.y = 0
		ch.vel.x -= ch.vel.x * 6 * dt
		ch.landed = abs(ch.vel.x) < 15
	} else {
		ch.landed = false
	}

	// rotor wash dust when low
	if ch.pos.y > GROUND_Y - 70 && rand.float32_range(0, 1) < 0.4 {
		append(&g.parts, Particle {
			pos = {ch.pos.x + rand.float32_range(-40, 40), GROUND_Y - 2},
			vel = {rand.float32_range(-80, 80), rand.float32_range(-40, -10)},
			life = 0.5, max_life = 0.5, size = 2,
			col = {180, 160, 120, 120}, grav = 0,
		})
	}

	// fire
	ch.fire_cd -= dt
	ch.bomb_cd -= dt
	turned := abs(ch.face_t) > 0.85 || ch.face == .Front
	if key_down(.Fire) && ch.fire_cd <= 0 && turned {
		if ch.face == .Front {
			if ch.bomb_cd <= 0 && !ch.landed {
				append(&g.bombs, Bomb{pos = {ch.pos.x, ch.pos.y + 14}, vel = {ch.vel.x * 0.5, ch.vel.y + 40}})
				ch.bomb_cd = 0.35
				play_sfx(.BombDrop)
			}
		} else {
			d: f32 = ch.face == .Right ? 1 : -1
			append(&g.shots, Shot {
				pos = {ch.pos.x + d * 34, ch.pos.y + 4},
				vel = {d * 800 + ch.vel.x, 90},
				life = 1.2,
			})
			ch.fire_cd = 0.12
			play_sfx(.Shoot)
		}
	}
	if key_pressed(.Bomb) && !ch.landed {
		append(&g.bombs, Bomb{pos = {ch.pos.x, ch.pos.y + 14}, vel = {ch.vel.x * 0.5, ch.vel.y + 40}})
		play_sfx(.BombDrop)
	}
}

kill_chopper :: proc(why: cstring) {
	boom(g.ch.pos, true)
	g.ch.alive = false
	g.ch.dead_timer = 2
	g.lives -= 1
	lost := 0
	for &h in g.hostages {
		if h.state == .Aboard {
			h.state = .Dead
			g.dead += 1
			lost += 1
		}
	}
	g.aboard = 0
	flash_msg(why)
	check_end()
}

update_buildings :: proc(dt: f32) {
	for &b, bi in g.buildings {
		if b.alive do continue
		b.smoke_t -= dt
		if b.smoke_t <= 0 {
			b.smoke_t = 0.15
			append(&g.parts, Particle {
				pos = {b.x + rand.float32_range(-50, 50), GROUND_Y - 20},
				vel = {rand.float32_range(-15, 15), rand.float32_range(-70, -30)},
				life = 1.5, max_life = 1.5, size = rand.float32_range(4, 9),
				col = {70, 70, 75, 150}, grav = -30,
			})
		}
		if b.captives > 0 {
			b.release -= dt
			if b.release <= 0 {
				b.release = 0.45
				for &h in g.hostages {
					if h.state == .Captive && h.bldg == bi {
						h.state = .Emerging
						h.pos = {b.x + rand.float32_range(-30, 30), GROUND_Y}
						h.timer = rand.float32_range(0, 0.3)
						b.captives -= 1
						break
					}
				}
			}
		}
	}
}

update_hostages :: proc(dt: f32) {
	ch := &g.ch
	for &h in g.hostages {
		h.anim += dt * 10
		switch h.state {
		case .Captive, .Aboard, .Safe, .Dead:
		case .Emerging:
			h.timer -= dt
			if h.timer <= 0 do h.state = .Running
		case .Running, .Waving:
			if ch.alive && ch.landed && g.aboard < MAX_ABOARD {
				dx := ch.pos.x - h.pos.x
				if abs(dx) < 700 {
					h.state = .Running
					h.dir = dx > 0 ? 1 : -1
					h.pos.x += h.dir * 110 * dt
					if abs(dx) < 18 {
						h.state = .Boarding
						h.timer = 0.4
					}
					continue
				}
			}
			// no ride available: huddle and wave at the chopper
			if ch.alive && abs(ch.pos.x - h.pos.x) < 400 && !ch.landed {
				h.state = .Waving
			} else if h.state == .Waving {
				h.state = .Running
			}
		case .Boarding:
			if !ch.landed || !ch.alive {
				h.state = .Running
				continue
			}
			h.timer -= dt
			if h.timer <= 0 && g.aboard < MAX_ABOARD {
				h.state = .Aboard
				g.aboard += 1
				play_sfx(.Pickup)
			}
		case .Disembark:
			h.dir = h.pos.x > BASE_X - 250 ? -1 : 1
			h.pos.x += h.dir * 130 * dt
			if abs(h.pos.x - (BASE_X - 250)) < 12 {
				h.state = .Safe
				g.saved += 1
				play_sfx(.Rescue)
				check_end()
			}
		}
	}

	// drop-off at base
	if ch.alive && ch.landed && g.aboard > 0 && abs(ch.pos.x - BASE_X) < 160 {
		ch.fire_cd = max(ch.fire_cd, 0) // noop guard
		@(static) unload_t: f32
		unload_t -= dt
		if unload_t <= 0 {
			unload_t = 0.25
			for &h in g.hostages {
				if h.state == .Aboard {
					h.state = .Disembark
					h.pos = {ch.pos.x, GROUND_Y}
					g.aboard -= 1
					break
				}
			}
		}
	}
}

update_enemies :: proc(dt: f32) {
	ch := &g.ch

	// spawn tanks: they roll in from deep enemy territory
	g.tank_timer -= dt
	if g.tank_timer <= 0 && len(g.tanks) < 4 {
		g.tank_timer = rand.float32_range(7, 14)
		append(&g.tanks, Tank{x = WORLD_MAX - 100, dir = -1, alive = true, fire_cd = 2})
	}

	for &t in g.tanks {
		if !t.alive do continue
		t.wheel += dt * 6
		// hunt the chopper if it's across the border, else patrol toward fence
		target_x := ch.alive && ch.pos.x > FENCE_X ? ch.pos.x : FENCE_X + 400
		if abs(target_x - t.x) > 120 {
			t.dir = target_x > t.x ? 1 : -1
			t.x += t.dir * 70 * dt
		}
		t.x = max(t.x, FENCE_X + 60) // tanks never cross the border
		// crush hostages
		for &h in g.hostages {
			if (h.state == .Running || h.state == .Waving) && abs(h.pos.x - t.x) < 22 {
				h.state = .Dead
				g.dead += 1
				play_sfx(.HostageDeath)
				puff({h.pos.x, h.pos.y - 8}, {200, 40, 40, 255}, 12)
				flash_msg("HOSTAGE LOST!")
				check_end()
			}
		}
		// shoot at chopper
		t.fire_cd -= dt
		if ch.alive && t.fire_cd <= 0 && abs(ch.pos.x - t.x) < 600 && ch.pos.x > FENCE_X - 100 {
			t.fire_cd = rand.float32_range(1.6, 2.8)
			origin := rl.Vector2{t.x, GROUND_Y - 26}
			d := rl.Vector2Normalize(ch.pos - origin)
			append(&g.shells, Shell{pos = origin, vel = d * 330, life = 3})
			puff(origin, {255, 200, 100, 255}, 6)
		}
	}

	// jets: late-game pressure, streak across at your altitude
	g.jet_timer -= dt
	if g.jet_timer <= 0 && ch.alive && ch.pos.x > FENCE_X {
		g.jet_timer = rand.float32_range(14, 24)
		dir: f32 = rand.float32_range(0, 1) < 0.5 ? 1 : -1
		append(&g.jets, Jet {
			pos = {ch.pos.x - dir * 1400, clamp(ch.pos.y + rand.float32_range(-40, 40), 80, GROUND_Y - 60)},
			dir = dir, alive = true, fire_cd = 0.5,
		})
	}
	for &j in g.jets {
		if !j.alive do continue
		j.pos.x += j.dir * 520 * dt
		j.fire_cd -= dt
		if ch.alive && j.fire_cd <= 0 && abs(j.pos.y - ch.pos.y) < 90 &&
		   ((j.dir > 0 && ch.pos.x > j.pos.x) || (j.dir < 0 && ch.pos.x < j.pos.x)) &&
		   abs(ch.pos.x - j.pos.x) < 900 {
			j.fire_cd = 1.1
			append(&g.shells, Shell{pos = j.pos, vel = {j.dir * 700, 0}, life = 2})
		}
		// contrail
		append(&g.parts, Particle {
			pos = {j.pos.x - j.dir * 30, j.pos.y}, vel = {0, 0},
			life = 0.4, max_life = 0.4, size = 2.5, col = {200, 210, 230, 100}, grav = 0,
		})
		if j.pos.x < WORLD_MIN || j.pos.x > WORLD_MAX do j.alive = false
		if ch.alive && rl.Vector2Distance(j.pos, ch.pos) < 36 {
			j.alive = false
			boom(j.pos, false)
			kill_chopper("MID-AIR COLLISION!")
		}
	}
}

update_projectiles :: proc(dt: f32) {
	ch := &g.ch

	// player shots
	#reverse for &s, i in g.shots {
		s.pos += s.vel * dt
		s.vel.y += 150 * dt
		s.life -= dt
		hit := false
		for &t in g.tanks {
			if t.alive && abs(s.pos.x - t.x) < 26 && s.pos.y > GROUND_Y - 36 {
				t.alive = false
				boom({t.x, GROUND_Y - 18}, false)
				flash_msg("TANK DESTROYED")
				hit = true
			}
		}
		for &j in g.jets {
			if j.alive && rl.Vector2Distance(s.pos, j.pos) < 24 {
				j.alive = false
				boom(j.pos, false)
				flash_msg("JET DOWN!")
				hit = true
			}
		}
		for &b in g.buildings {
			if b.alive && abs(s.pos.x - b.x) < 70 && s.pos.y > GROUND_Y - 75 {
				damage_building(&b)
				puff(s.pos, {255, 220, 120, 255}, 8)
				hit = true
			}
		}
		if s.pos.y >= GROUND_Y {
			puff({s.pos.x, GROUND_Y}, {200, 180, 130, 255}, 4)
			hit = true
		}
		if hit || s.life <= 0 do unordered_remove(&g.shots, i)
	}

	// bombs
	#reverse for &b, i in g.bombs {
		b.vel.y += GRAVITY * dt
		b.pos += b.vel * dt
		if b.pos.y >= GROUND_Y - 4 {
			boom({b.pos.x, GROUND_Y - 8}, true)
			for &t in g.tanks {
				if t.alive && abs(b.pos.x - t.x) < 70 {
					t.alive = false
					boom({t.x, GROUND_Y - 18}, false)
				}
			}
			for &bl in g.buildings {
				if bl.alive && abs(b.pos.x - bl.x) < 110 {
					damage_building(&bl)
					damage_building(&bl) // bombs hit hard
				}
			}
			for &h in g.hostages {
				if (h.state == .Running || h.state == .Waving || h.state == .Emerging) &&
				   abs(h.pos.x - b.pos.x) < 50 {
					h.state = .Dead
					g.dead += 1
					play_sfx(.HostageDeath)
					flash_msg("YOU BOMBED A HOSTAGE!")
					check_end()
				}
			}
			unordered_remove(&g.bombs, i)
		}
	}

	// enemy shells
	#reverse for &s, i in g.shells {
		s.pos += s.vel * dt
		s.life -= dt
		if ch.alive && rl.Vector2Distance(s.pos, ch.pos) < 26 {
			unordered_remove(&g.shells, i)
			kill_chopper("SHOT DOWN!")
			continue
		}
		if s.pos.y >= GROUND_Y {
			puff({s.pos.x, GROUND_Y}, {255, 160, 60, 255}, 8)
			// ground splash can kill runners
			for &h in g.hostages {
				if (h.state == .Running || h.state == .Waving) && abs(h.pos.x - s.pos.x) < 25 {
					h.state = .Dead
					g.dead += 1
					play_sfx(.HostageDeath)
					flash_msg("HOSTAGE LOST!")
					check_end()
				}
			}
			unordered_remove(&g.shells, i)
			continue
		}
		if s.life <= 0 do unordered_remove(&g.shells, i)
	}

	// particles
	#reverse for &p, i in g.parts {
		p.vel.y += p.grav * dt
		p.pos += p.vel * dt
		p.life -= dt
		if p.life <= 0 do unordered_remove(&g.parts, i)
	}
}

damage_building :: proc(b: ^Building) {
	if !b.alive do return
	b.hp -= 1
	if b.hp <= 0 {
		b.alive = false
		boom({b.x, GROUND_Y - 40}, true)
		flash_msg("BARRACKS BREACHED — HOSTAGES FREED!")
	}
}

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
	Rotor,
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

build_sfx :: proc(buf: ^[dynamic]i16, id: Sfx) {
	sfx[id] = make_sound(buf[:])
	clear(buf)
}

init_sfx :: proc() {
	rl.InitAudioDevice()
	audio_ok = rl.IsAudioDeviceReady()
	if !audio_ok do return

	buf: [dynamic]i16
	defer delete(buf)

	synth_seg(&buf, 1200, 300, 0.09, 0.35)               // zap
	build_sfx(&buf, .Shoot)

	synth_seg(&buf, 900, 150, 0.5, 0.25)                 // falling whistle
	build_sfx(&buf, .BombDrop)

	synth_seg(&buf, 0, 0, 0.6, 0.6, noise = true)        // boom
	build_sfx(&buf, .Explosion)

	synth_seg(&buf, 400, 900, 0.12, 0.3)                 // rising blip
	build_sfx(&buf, .Pickup)

	for f in ([3]f32{523, 659, 784}) {                   // C5 E5 G5
		synth_seg(&buf, f, f, 0.09, 0.3)
	}
	build_sfx(&buf, .Rescue)

	synth_seg(&buf, 200, 60, 0.25, 0.4)                  // low thud
	build_sfx(&buf, .HostageDeath)

	synth_seg(&buf, 700, 700, 0.04, 0.2)                 // tiny blip
	build_sfx(&buf, .MenuMove)

	synth_seg(&buf, 700, 1100, 0.08, 0.25)               // brighter blip
	build_sfx(&buf, .MenuSelect)

	for f in ([4]f32{392, 330, 262, 196}) {              // descending sad
		synth_seg(&buf, f, f, 0.18, 0.35)
		silence(&buf, 0.03)
	}
	build_sfx(&buf, .GameOver)

	for f in ([5]f32{392, 523, 659, 784, 1047}) {        // ascending jingle
		synth_seg(&buf, f, f, 0.12, 0.35)
		silence(&buf, 0.02)
	}
	build_sfx(&buf, .Victory)

	// rotor: seamless 1 s loop — 48 Hz square chopped by a 12 Hz thump.
	// both frequencies are whole cycles per second, so the loop point is silent-click-free.
	for i in 0 ..< SAMPLE_RATE {
		t := f32(i) / SAMPLE_RATE
		carrier: f32 = math.mod(t * 48, 1) < 0.5 ? 1 : -1
		thump := 0.55 + 0.45 * math.sin(t * 12 * 2 * math.PI)
		append(&buf, i16(carrier * thump * 0.5 * 32000))
	}
	build_sfx(&buf, .Rotor)
}

play_sfx :: proc(id: Sfx) {
	if audio_ok do rl.PlaySound(sfx[id])
}

// keeps the rotor loop running while flying; quiet thump when parked,
// pitch and volume rise with throttle. Stops on death or leaving Playing.
update_rotor_sfx :: proc() {
	if !audio_ok do return
	ch := &g.ch
	if g.phase == .Playing && ch.alive {
		if !rl.IsSoundPlaying(sfx[.Rotor]) do rl.PlaySound(sfx[.Rotor])
		power := clamp((abs(ch.vel.x) + abs(ch.vel.y)) / 400, 0, 1)
		rl.SetSoundVolume(sfx[.Rotor], ch.landed ? 0.16 : 0.26 + 0.14 * power)
		rl.SetSoundPitch(sfx[.Rotor], 0.9 + 0.25 * power)
	} else if rl.IsSoundPlaying(sfx[.Rotor]) {
		rl.StopSound(sfx[.Rotor])
	}
}

// ---------------------------------------------------------------- drawing

cam_x: f32

wx :: proc(x: f32) -> f32 {return x - cam_x + SCREEN_W / 2}

draw_sky :: proc() {
	rl.DrawRectangleGradientV(0, 0, SCREEN_W, i32(GROUND_Y), {8, 8, 28, 255}, {70, 35, 60, 255})
	// stars
	for s, i in g.stars {
		a := u8(120 + 100 * math.sin(g.time * 2 + g.star_tw[i]))
		rl.DrawPixelV(s, {255, 255, 255, a})
	}
	// moon
	mx := f32(SCREEN_W - 180) - cam_x * 0.02
	rl.DrawCircleV({mx, 110}, 34, {250, 245, 220, 255})
	rl.DrawCircleV({mx, 110}, 44, {250, 245, 220, 30})
	rl.DrawCircleV({mx - 10, 102}, 6, {220, 215, 190, 255})
	rl.DrawCircleV({mx + 12, 118}, 4, {220, 215, 190, 255})
	// far mountains (parallax)
	for layer in 0 ..< 2 {
		par := layer == 0 ? f32(0.15) : f32(0.3)
		col := layer == 0 ? rl.Color{30, 22, 48, 255} : rl.Color{48, 32, 58, 255}
		base := GROUND_Y - (layer == 0 ? f32(60) : f32(20))
		x: f32 = -200
		seed := layer * 77
		for x < SCREEN_W + 200 {
			wxp := (x + cam_x * par)
			h := 60 + 70 * math.abs(math.sin(wxp * 0.004 + f32(seed))) + 40 * math.sin(wxp * 0.011)
			rl.DrawTriangle({x - 120, base}, {x + 120, base}, {x, base - h}, col)
			x += 90
		}
	}
}

draw_ground :: proc() {
	rl.DrawRectangleGradientV(0, i32(GROUND_Y), SCREEN_W, SCREEN_H - i32(GROUND_Y), {86, 64, 44, 255}, {40, 28, 20, 255})
	rl.DrawLineEx({0, GROUND_Y}, {SCREEN_W, GROUND_Y}, 2, {120, 95, 65, 255})
	// dunes/scrub
	x := math.floor((cam_x - SCREEN_W) / 90) * 90
	for x < cam_x + SCREEN_W {
		sx := wx(x)
		seed := math.sin(x * 12.9898) * 43758.5453
		f := seed - math.floor(seed)
		if f > 0.55 {
			rl.DrawCircleV({sx, GROUND_Y + 8 + f * 20}, 3 + f * 4, {60, 45, 32, 255})
		}
		if f > 0.8 && x > FENCE_X {
			// scrub bush
			rl.DrawCircleV({sx, GROUND_Y - 4}, 6, {40, 60, 30, 255})
		}
		x += 90
	}
}

draw_base :: proc() {
	bx := wx(BASE_X)
	// landing pad
	rl.DrawRectangleV({bx - 110, GROUND_Y - 6}, {220, 8}, {70, 70, 80, 255})
	rl.DrawRectangleV({bx - 100, GROUND_Y - 4}, {200, 3}, {220, 200, 60, 255})
	// the post building
	px := wx(BASE_X - 280)
	rl.DrawRectangleV({px - 70, GROUND_Y - 90}, {140, 90}, {110, 110, 125, 255})
	rl.DrawRectangleV({px - 70, GROUND_Y - 90}, {140, 10}, {140, 140, 155, 255})
	rl.DrawRectangleV({px - 18, GROUND_Y - 50}, {36, 50}, {40, 40, 55, 255})
	for i in 0 ..< 3 {
		wy := GROUND_Y - 78
		rl.DrawRectangleV({px - 58 + f32(i) * 42, wy}, {18, 14}, {255, 230, 140, 255})
	}
	rl.DrawTextEx(rl.GetFontDefault(), "POST", {px - 24, GROUND_Y - 108}, 12, 2, {200, 200, 220, 255})
	// flagpole + flag
	fx := wx(BASE_X + 170)
	rl.DrawLineEx({fx, GROUND_Y}, {fx, GROUND_Y - 80}, 3, {180, 180, 190, 255})
	wave := math.sin(g.time * 6) * 4
	rl.DrawTriangle({fx, GROUND_Y - 80}, {fx, GROUND_Y - 58}, {fx + 38 + wave, GROUND_Y - 69}, {220, 60, 60, 255})
	// border fence
	fnx := wx(FENCE_X)
	rl.DrawLineEx({fnx, GROUND_Y}, {fnx, GROUND_Y - 64}, 4, {150, 150, 160, 255})
	rl.DrawLineEx({fnx - 26, GROUND_Y}, {fnx, GROUND_Y - 64}, 2, {120, 120, 130, 255})
	rl.DrawLineEx({fnx + 26, GROUND_Y}, {fnx, GROUND_Y - 64}, 2, {120, 120, 130, 255})
	rl.DrawCircleV({fnx, GROUND_Y - 70}, 5, {255, 80, 80, u8(150 + 100 * math.sin(g.time * 4))})
}

draw_buildings :: proc() {
	for b in g.buildings {
		x := wx(b.x)
		if x < -200 || x > SCREEN_W + 200 do continue
		if b.alive {
			rl.DrawRectangleV({x - 90, GROUND_Y - 70}, {180, 70}, {120, 100, 80, 255})
			rl.DrawTriangle({x - 100, GROUND_Y - 70}, {x + 100, GROUND_Y - 70}, {x, GROUND_Y - 105}, {90, 70, 55, 255})
			rl.DrawRectangleV({x - 16, GROUND_Y - 46}, {32, 46}, {50, 40, 35, 255})
			// barred windows
			for i in 0 ..< 2 {
				ox := f32(i == 0 ? -62 : 38)
				rl.DrawRectangleV({x + ox, GROUND_Y - 56}, {24, 18}, {30, 30, 40, 255})
				rl.DrawLineEx({x + ox + 8, GROUND_Y - 56}, {x + ox + 8, GROUND_Y - 38}, 2, {120, 100, 80, 255})
				rl.DrawLineEx({x + ox + 16, GROUND_Y - 56}, {x + ox + 16, GROUND_Y - 38}, 2, {120, 100, 80, 255})
			}
			// damage cracks
			if b.hp <= 2 do rl.DrawLineEx({x - 40, GROUND_Y - 65}, {x - 20, GROUND_Y - 30}, 2, {40, 30, 25, 255})
			if b.hp <= 1 {
				rl.DrawLineEx({x + 50, GROUND_Y - 68}, {x + 25, GROUND_Y - 20}, 2, {40, 30, 25, 255})
				rl.DrawLineEx({x + 25, GROUND_Y - 20}, {x + 45, GROUND_Y - 10}, 2, {40, 30, 25, 255})
			}
			// searchlight on roof
			ang := math.sin(g.time * 0.7 + b.x) * 0.9
			tip := rl.Vector2{x + math.sin(ang) * 300, GROUND_Y - 105 - math.cos(ang) * 0}
			rl.DrawTriangle({x, GROUND_Y - 105}, {tip.x - 40, 80}, {tip.x + 40, 80}, {255, 255, 200, 18})
		} else {
			// rubble
			rl.DrawRectangleV({x - 90, GROUND_Y - 26}, {180, 26}, {70, 60, 50, 255})
			rl.DrawTriangle({x - 60, GROUND_Y}, {x - 10, GROUND_Y}, {x - 35, GROUND_Y - 44}, {85, 72, 58, 255})
			rl.DrawTriangle({x + 10, GROUND_Y}, {x + 70, GROUND_Y}, {x + 40, GROUND_Y - 38}, {80, 68, 55, 255})
		}
	}
}

draw_hostage :: proc(h: Hostage) {
	x := wx(h.pos.x)
	if x < -50 || x > SCREEN_W + 50 do return
	y := h.pos.y
	col := rl.Color{240, 220, 180, 255}
	body := rl.Color{200, 200, 210, 255}
	run := h.state == .Running || h.state == .Disembark
	leg := run ? math.sin(h.anim * 2) * 5 : f32(0)
	// legs
	rl.DrawLineEx({x, y - 10}, {x - 3 + leg, y}, 2, body)
	rl.DrawLineEx({x, y - 10}, {x + 3 - leg, y}, 2, body)
	// torso
	rl.DrawLineEx({x, y - 10}, {x, y - 19}, 3, body)
	// head
	rl.DrawCircleV({x, y - 22}, 3.5, col)
	// arms
	if h.state == .Waving {
		a := math.sin(h.anim * 1.5) * 4
		rl.DrawLineEx({x, y - 17}, {x - 5, y - 26 + a}, 2, body)
		rl.DrawLineEx({x, y - 17}, {x + 5, y - 26 - a}, 2, body)
	} else {
		rl.DrawLineEx({x, y - 17}, {x - 4 - leg * 0.5, y - 12}, 2, body)
		rl.DrawLineEx({x, y - 17}, {x + 4 + leg * 0.5, y - 12}, 2, body)
	}
}

draw_tank :: proc(t: Tank) {
	x := wx(t.x)
	if x < -100 || x > SCREEN_W + 100 do return
	y := GROUND_Y
	hull := rl.Color{70, 80, 60, 255}
	dark := rl.Color{50, 58, 44, 255}
	rl.DrawRectangleRounded({x - 28, y - 26, 56, 14}, 0.4, 6, hull)
	rl.DrawRectangleRounded({x - 30, y - 14, 60, 14}, 0.8, 6, dark)
	for i in 0 ..< 4 {
		rl.DrawCircleV({x - 21 + f32(i) * 14, y - 7}, 5, {30, 34, 28, 255})
	}
	// turret + barrel aimed up-ish toward chopper side
	rl.DrawCircleV({x, y - 28}, 8, hull)
	dirx: f32 = g.ch.pos.x > t.x ? 1 : -1
	rl.DrawLineEx({x, y - 30}, {x + dirx * 24, y - 40}, 4, dark)
}

draw_jet :: proc(j: Jet) {
	x := wx(j.pos.x)
	if x < -120 || x > SCREEN_W + 120 do return
	y := j.pos.y
	d := j.dir
	body := rl.Color{160, 60, 60, 255}
	rl.DrawTriangle(
		{x + d * 26, y},
		{x - d * 18, y - 8},
		{x - d * 18, y + 8},
		body,
	)
	rl.DrawTriangle({x - d * 4, y}, {x - d * 20, y - 14}, {x - d * 14, y}, {120, 45, 45, 255})
	rl.DrawCircleV({x - d * 20, y}, 4, {255, 180, 80, u8(150 + 100 * math.sin(g.time * 40))})
}

draw_chopper :: proc() {
	ch := g.ch
	if !ch.alive do return
	x := wx(ch.pos.x)
	y := ch.pos.y
	f := ch.face_t // -1..1
	tilt := clamp(ch.vel.x * 0.0009, -0.25, 0.25)

	body := rl.Color{70, 110, 160, 255}
	dark := rl.Color{45, 75, 115, 255}
	glass := rl.Color{160, 220, 255, 230}

	width := 24 + 22 * abs(f) // foreshortened when facing front
	// shadow
	sh := clamp(1 - (GROUND_Y - y) / 400, 0.15, 0.9)
	rl.DrawEllipse(i32(x), i32(GROUND_Y + 4), width * 1.1 * sh + 8, 5 * sh + 2, {0, 0, 0, u8(90 * sh)})

	rlgl.PushMatrix()
	rlgl.Translatef(x, y, 0)
	rlgl.Rotatef(tilt * 57.3, 0, 0, 1)

	// tail boom (only when side-facing)
	if abs(f) > 0.15 {
		tb := -f * 1
		rl.DrawLineEx({tb * width * 0.6, 0}, {tb * (width + 26), -6}, 5 * abs(f), dark)
		// tail rotor
		ta := ch.rotor * 3
		rl.DrawLineEx(
			{tb * (width + 26), -6 - math.sin(ta) * 9},
			{tb * (width + 26), -6 + math.sin(ta) * 9},
			2, {200, 200, 210, 200},
		)
		rl.DrawTriangle({tb * (width + 18), -4}, {tb * (width + 30), -14}, {tb * (width + 26), 2}, body)
	}

	// fuselage
	rl.DrawEllipse(0, 0, width, 14, body)
	rl.DrawEllipse(0, -3, width * 0.9, 9, {90, 135, 185, 255})
	// cockpit glass at the nose
	nose := f * width * 0.55
	if abs(f) > 0.15 {
		rl.DrawCircleV({nose, -3}, 8, glass)
	} else {
		rl.DrawEllipse(0, -3, 10, 8, glass) // front canopy
	}
	// skids
	rl.DrawLineEx({-width * 0.7, 10}, {-width * 0.7, 15}, 2, dark)
	rl.DrawLineEx({width * 0.7, 10}, {width * 0.7, 15}, 2, dark)
	rl.DrawLineEx({-width * 0.85, 15}, {width * 0.85, 15}, 3, {200, 200, 210, 255})
	// main rotor: motion-blurred sweep
	rl.DrawLineEx({0, -14}, {0, -19}, 3, dark)
	rspan := width + 26
	rw := math.cos(ch.rotor) * rspan
	rl.DrawLineEx({-rw, -19}, {rw, -19}, 3, {220, 225, 235, 170})
	rl.DrawEllipse(0, -19, rspan, 3, {220, 225, 235, 35})

	rlgl.PopMatrix()
}

draw_hud :: proc() {
	// top bar like the original score strip
	rl.DrawRectangle(0, 0, SCREEN_W, 46, {0, 0, 0, 140})
	sorted_str := fmt.ctprintf("RESCUED %02d   ABOARD %02d/16   LOST %02d   LIVES %d", g.saved, g.aboard, g.dead, max(g.lives, 0))
	rl.DrawTextEx(rl.GetFontDefault(), sorted_str, {24, 12}, 24, 2, rl.RAYWHITE)

	// mini-map strip
	mw: f32 = 380
	mx0 := f32(SCREEN_W) - mw - 24
	rl.DrawRectangleV({mx0, 14}, {mw, 18}, {255, 255, 255, 30})
	mapx :: proc(x, mx0, mw: f32) -> f32 {return mx0 + (x - WORLD_MIN) / (WORLD_MAX - WORLD_MIN) * mw}
	rl.DrawLineEx({mapx(FENCE_X, mx0, mw), 14}, {mapx(FENCE_X, mx0, mw), 32}, 1, rl.GRAY)
	for b in g.buildings {
		c := b.alive ? rl.Color{230, 180, 60, 255} : rl.Color{120, 100, 80, 255}
		rl.DrawRectangleV({mapx(b.x, mx0, mw) - 2, 19}, {5, 8}, c)
	}
	for t in g.tanks do if t.alive do rl.DrawRectangleV({mapx(t.x, mx0, mw) - 2, 21}, {4, 4}, {220, 70, 70, 255})
	if g.ch.alive do rl.DrawCircleV({mapx(g.ch.pos.x, mx0, mw), 23}, 4, {120, 200, 255, 255})

	if g.msg_t > 0 {
		a := u8(clamp(g.msg_t, 0, 1) * 255)
		w := rl.MeasureTextEx(rl.GetFontDefault(), g.msg, 30, 3).x
		rl.DrawTextEx(rl.GetFontDefault(), g.msg, {(SCREEN_W - w) / 2, 80}, 30, 3, {255, 230, 120, a})
	}
}

center_text :: proc(t: cstring, y: f32, size: f32, col: rl.Color) {
	w := rl.MeasureTextEx(rl.GetFontDefault(), t, size, size / 10).x
	rl.DrawTextEx(rl.GetFontDefault(), t, {(SCREEN_W - w) / 2, y}, size, size / 10, col)
}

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

	if rl.IsKeyPressed(.UP) {
		g.cfg_sel = (g.cfg_sel + NUM_CFG_ROWS - 1) % NUM_CFG_ROWS
		play_sfx(.MenuMove)
	}
	if rl.IsKeyPressed(.DOWN) {
		g.cfg_sel = (g.cfg_sel + 1) % NUM_CFG_ROWS
		play_sfx(.MenuMove)
	}
	if rl.IsKeyPressed(.ESCAPE) {
		save_bindings()
		g.phase = .Title
		return
	}
	if rl.IsKeyPressed(.ENTER) {
		play_sfx(.MenuSelect)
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
		rl.DrawTextEx(rl.GetFontDefault(), label, {f32(SCREEN_W) / 2 - 280, y}, 26, 2.6, col)
		rl.DrawTextEx(rl.GetFontDefault(), val, {f32(SCREEN_W) / 2 + 60, y}, 26, 2.6, col)
		if sel do rl.DrawTextEx(rl.GetFontDefault(), ">", {f32(SCREEN_W) / 2 - 320, y}, 26, 2.6, col)
		y += 40
	}
	y += 20
	reset_col := g.cfg_sel == len(Action) ? rl.RAYWHITE : rl.Color{170, 170, 190, 255}
	back_col := g.cfg_sel == len(Action) + 1 ? rl.RAYWHITE : rl.Color{170, 170, 190, 255}
	center_text("RESET DEFAULTS", y, 26, reset_col)
	center_text("BACK", y + 44, 26, back_col)
}

// ---------------------------------------------------------------- main

main :: proc() {
	rl.SetConfigFlags({.VSYNC_HINT, .MSAA_4X_HINT})
	rl.InitWindow(SCREEN_W, SCREEN_H, "CHOPLIFTER — Odin + raylib")
	rl.SetTargetFPS(60)
	rl.SetExitKey(.KEY_NULL)
	load_bindings()
	init_sfx()
	defer rl.CloseAudioDevice()
	defer rl.CloseWindow()

	init_stars()
	reset_game()
	g.phase = .Title

	for !rl.WindowShouldClose() && !g.quit {
		dt := min(rl.GetFrameTime(), 1.0 / 30.0)
		g.time += dt

		switch g.phase {
		case .Title:
			if rl.IsKeyPressed(.UP) {
				g.menu_sel = (g.menu_sel + 2) % 3
				play_sfx(.MenuMove)
			}
			if rl.IsKeyPressed(.DOWN) {
				g.menu_sel = (g.menu_sel + 1) % 3
				play_sfx(.MenuMove)
			}
			if rl.IsKeyPressed(.ENTER) {
				play_sfx(.MenuSelect)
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
			update_keyconfig()
		case .GameOver, .Victory:
			if rl.IsKeyPressed(.ENTER) || rl.IsKeyPressed(.SPACE) {
				reset_game()
				g.phase = .Playing
			}
		case .Playing:
			update_chopper(dt)
			update_buildings(dt)
			update_hostages(dt)
			update_enemies(dt)
			update_projectiles(dt)
			g.msg_t -= dt
			g.shake = max(g.shake - dt * 30, 0)
		}

		update_rotor_sfx()

		// camera leads ahead of the chopper's facing
		lead: f32 = g.ch.face == .Right ? 200 : (g.ch.face == .Left ? -200 : 0)
		target_cam := clamp(g.ch.pos.x + lead, WORLD_MIN + SCREEN_W / 2, WORLD_MAX - SCREEN_W / 2)
		cam_x += (target_cam - cam_x) * min(dt * 3, 1)
		if g.shake > 0 {
			cam_x += rand.float32_range(-g.shake, g.shake) * 0.5
		}

		rl.BeginDrawing()
		draw_sky()
		draw_ground()
		draw_base()
		draw_buildings()
		for &h in g.hostages {
			if h.state == .Running || h.state == .Waving || h.state == .Emerging || h.state == .Disembark {
				draw_hostage(h)
			}
		}
		for t in g.tanks do if t.alive do draw_tank(t)
		for j in g.jets do if j.alive do draw_jet(j)
		draw_chopper()
		for s in g.shots {
			rl.DrawCircleV({wx(s.pos.x), s.pos.y}, 3, {255, 240, 150, 255})
			rl.DrawCircleV({wx(s.pos.x), s.pos.y}, 5, {255, 200, 80, 80})
		}
		for b in g.bombs {
			rl.DrawCircleV({wx(b.pos.x), b.pos.y}, 5, {60, 60, 70, 255})
			rl.DrawCircleV({wx(b.pos.x), b.pos.y - 4}, 2, {255, 100, 60, 255})
		}
		for s in g.shells {
			rl.DrawCircleV({wx(s.pos.x), s.pos.y}, 4, {255, 120, 60, 255})
			rl.DrawCircleV({wx(s.pos.x) - s.vel.x * 0.02, s.pos.y - s.vel.y * 0.02}, 3, {255, 180, 100, 120})
		}
		for p in g.parts {
			a := u8(clamp(p.life / p.max_life, 0, 1) * f32(p.col.a))
			rl.DrawCircleV({wx(p.pos.x), p.pos.y}, p.size, {p.col.r, p.col.g, p.col.b, a})
		}
		draw_hud()

		#partial switch g.phase {
		case .Title:
			rl.DrawRectangle(0, 0, SCREEN_W, SCREEN_H, {0, 0, 20, 160})
			center_text("C H O P L I F T E R", 160, 72, {255, 220, 100, 255})
			center_text("64 hostages are held in 4 barracks across the border.", 270, 24, rl.RAYWHITE)
			center_text("Blast the barracks open, land, load 16 at a time, fly them home.", 302, 24, rl.RAYWHITE)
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
			center_text("Watch the tanks. Don't shoot the people you came to save.", 410, 20, {255, 160, 140, 255})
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
		case .KeyConfig:
			draw_keyconfig()
		case .GameOver:
			rl.DrawRectangle(0, 0, SCREEN_W, SCREEN_H, {30, 0, 0, 170})
			center_text("MISSION FAILED", 220, 60, {255, 90, 70, 255})
			center_text(fmt.ctprintf("Rescued: %d    Lost: %d", g.saved, g.dead), 320, 30, rl.RAYWHITE)
			center_text("PRESS ENTER TO RETRY", 420, 26, rl.RAYWHITE)
		case .Victory:
			rl.DrawRectangle(0, 0, SCREEN_W, SCREEN_H, {0, 20, 0, 170})
			center_text("MISSION COMPLETE", 200, 60, {120, 255, 140, 255})
			rank: cstring = g.saved == 64 ? "PERFECT — ALL 64 SAVED. LEGENDARY." : (g.saved >= 56 ? "OUTSTANDING PILOT" : "MISSION ACCOMPLISHED")
			center_text(fmt.ctprintf("Rescued: %d / 64    Lost: %d", g.saved, g.dead), 300, 32, rl.RAYWHITE)
			center_text(rank, 350, 26, {255, 220, 100, 255})
			center_text("PRESS ENTER TO FLY AGAIN", 440, 26, rl.RAYWHITE)
		}

		rl.EndDrawing()
	}
}

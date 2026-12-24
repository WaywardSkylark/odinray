// SPDX-License-Identifier: GPL-2.0-or-later
// The noise filter for a picture that is still being traced: each pixel's light is averaged with its
// neighbours' on the same surface, over a wider and wider square (the "a trous" filter: Dammertz and
// others, "Edge-Avoiding A-Trous Wavelet Transform for fast Global Illumination Filtering", 2010).
// Workers run it at the end of a pass, into pictures of its own: the traced picture never changes, and
// a finished one is shown as traced.
package trace

import "core:math"
import "core:sync"
import "src:maths"
import "src:scene"

CLEAN_MAX_PIXELS :: 1_400_000   // 72 bytes a pixel; a bigger picture is shown as traced
@(private) CLEAN_ROUNDS :: 4    // neighbours 1, 2, 4 and 8 pixels away; an even number leaves the light in work[0]
@(private) CLEAN_WIDTH :: f32(5)   // how far apart two brightnesses may be, in times the pixel's noise
@(private, rodata) CLEAN_SHARE := [3]f32{4, 2, 1}   // of the pixel itself, one beside it, one across
@(private) CLEAN_DARK :: f32(0.001)   // colours below this are divided out as this: about 3 of 255 as shown, for a dark picture has detail far below 0.02

// What a camera ray saw: the first surface that isn't a clear mirror or clear glass.
@(private)
Seen :: struct {
	color:  Vec3,   // the share of that surface's light that reaches the camera
	mirror: Vec3,   // the share of what glass and haze on the way add
	normal: Vec3,
	depth:  f32,
	node:   u32,    // the thing, mixed with those it was seen through; 0 when the pixel is best left alone
	flags:  bit_set[Guide_Flag; u8],
	found:  bool,
}

@(private)
Guide_Flag :: enum u8 {
	Mixed,     // its passes saw different surfaces: an edge
	Through,   // seen in a mirror or through glass
	Shiny,     // some of the light is mirrored, so dividing by the colour doesn't make dark and light places alike
}

// What a pixel saw, over all its passes.
@(private)
Guide :: struct {
	color:   Vec3,    // sum
	squares: f32,     // sum of the light's squared brightness
	depth:   f32,     // from here on the first pass's
	node:    u32,
	normal:  [3]i8,   // times 127
	flags:   bit_set[Guide_Flag; u8],
	inv:     f32,     // 1 / passes
}

// The share of the light over a distance that is haze.
@(private)
haze_share :: proc(fs: ^Flat_Scene, distance: f32) -> f32 {
	return 1 - math.exp(-fs.sky.haze * distance) if fs.sky.haze > 0 else 0
}

// The ray goes on from a mirror or glass of this colour. What haze and glass add on the way counts as
// white surfaces in the same light.
@(private)
seen_through :: proc(fs: ^Flat_Scene, s: ^Seen, h: Hit, color: Vec3) {
	f := haze_share(fs, h.t)
	s.mirror += s.color * f
	s.color *= color * (1 - f)
	s.node = s.node * 31 + h.node
	s.flags += {.Through, .Shiny}
}

@(private)
seen_surface :: proc(fs: ^Flat_Scene, s: ^Seen, h: Hit, n, color: Vec3, shiny := false) {
	if shiny do s.flags += {.Shiny}
	f := haze_share(fs, h.t) if .Through in s.flags else 0   // seen directly it is taken off exactly: light_of
	s.color = s.color * color * (1 - f) + s.color * f + s.mirror
	s.node = max(s.node * 31 + h.node, 1)
	s.normal, s.depth, s.found = n, h.t, true
}

// A mirror shows another surface: the filter goes by that one, noted by the ray to come. One so
// rough that nothing is clear in it is a surface itself.
@(private)
seen_metal :: proc(fs: ^Flat_Scene, s: ^Seen, h: Hit, n: Vec3) -> (further: ^Seen) {
	if s == nil do return nil
	if h.roughness <= 0.3 {
		seen_through(fs, s, h, h.color)
		return s
	}
	seen_surface(fs, s, h, n, h.color)
	return nil
}

@(private)
brightness :: #force_inline proc "contextless" (c: Vec3) -> f32 { return c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722 }

@(private)
divide_out :: #force_inline proc "contextless" (c, by: Vec3) -> Vec3 {
	return {c.x / max(by.x, CLEAN_DARK), c.y / max(by.y, CLEAN_DARK), c.z / max(by.z, CLEAN_DARK)}
}

@(private)
haze_light :: proc(fs: ^Flat_Scene, depth: f32, through: bool) -> Vec3 {
	return {} if through || fs.sky.haze <= 0 else apply_haze(fs, {}, depth)
}

// Adds one pass's ray to its pixel's guide, the first starts it anew.
@(private)
guide_add :: proc(fs: ^Flat_Scene, g: ^Guide, s: Seen, c: Vec3, passes: int) {
	s := s
	if !s.found do s = {}
	n := [3]i8{i8(s.normal.x * 127), i8(s.normal.y * 127), i8(s.normal.z * 127)}
	if passes == 1 {
		g^ = {depth = s.depth, node = s.node, normal = n, flags = s.flags}
	} else if s.node != g.node || s.flags != g.flags - {.Mixed} || normals_agree(n, g.normal) < 0.8 || abs(s.depth - g.depth) > 0.1 * g.depth {
		g.flags += {.Mixed}
	}
	g.inv = 1 / f32(passes)
	g.color += s.color
	light := brightness(divide_out(c - haze_light(fs, s.depth, .Through in s.flags), s.color))
	g.squares += light * light
}

@(private)
normals_agree :: #force_inline proc "contextless" (a, b: [3]i8) -> f32 {
	return f32(int(a.x) * int(b.x) + int(a.y) * int(b.y) + int(a.z) * int(b.z)) * (1.0 / (127 * 127))
}

@(private)
clean_wanted :: proc(r: ^Renderer, passes: int) -> (show, filter: bool) {
	if !r.clean || (passes > 1 && len(r.snap.guides) == 0) || r.w * r.h > CLEAN_MAX_PIXELS || scene.cel_bands(r.snap.scene.sky) > 0 do return
	// At most a tenth of the time the passes take, but always after the first four: they need it most, and the fourth is the first to tell noise from detail.
	return true, passes <= 4 || r.traced_ns + r.pass_ns >= 10 * r.clean_ns
}

// One tile of one round. Round 0 takes the surface's colour out of the light, the last one puts it back.
// A pass that isn't filtered has only the last: its own colours and edges, in the light filtered before.
// The pass just finished, snap.partial, is only read.
@(private)
clean_tile :: proc(job: ^PassJob, snap: ^Snapshot, index, round: int) {
	tx := (snap.w + TILE - 1) / TILE
	x0, y0 := (index % tx) * TILE, (index / tx) * TILE
	x1, y1 := min(x0 + TILE, snap.w), min(y0 + TILE, snap.h)
	fs := &snap.scene
	w, h := snap.w, snap.h
	passes := snap.tiles[index].passes + snap.tiles[index].add
	inv := 1 / f32(passes)
	light_of :: #force_inline proc(fs: ^Flat_Scene, snap: ^Snapshot, i: int, inv: f32) -> Vec3 {
		g := &snap.guides[i]
		if g.node == 0 do return snap.partial[i] * inv
		return divide_out(snap.partial[i] * inv - haze_light(fs, g.depth, .Through in g.flags), g.color * inv)
	}
	#no_bounds_check if round == 0 {
		for y in y0 ..< y1 do for i in y * w + x0 ..< y * w + x1 do snap.work[0][i] = light_of(fs, snap, i, inv)
		return
	}
	#no_bounds_check if round > CLEAN_ROUNDS {
		for y in y0 ..< y1 do for i in y * w + x0 ..< y * w + x1 {
			g := &snap.guides[i]
			c := snap.partial[i] * inv
			// An edge stays as traced: its colour is of two surfaces and its neighbours' light of one,
			// which on a dark thing beside a light one makes a bright dot.
			if snap.noise[i] > 0 && g.node != 0 && .Mixed not_in g.flags {
				by := g.color * inv
				c = snap.work[0][i] * Vec3{max(by.x, CLEAN_DARK), max(by.y, CLEAN_DARK), max(by.z, CLEAN_DARK)} + haze_light(fs, g.depth, .Through in g.flags)
			}
			snap.work[1][i] = c
		}
		return
	}
	from, to := snap.work[(round - 1) % 2], snap.work[round % 2]
	step := 1 << uint(round - 1)
	done := min(f32(passes) / f32(job.max_passes), 0.99)
	inv_width := f32(step) / (CLEAN_WIDTH * (1 - done * done))   // each round leaves about half the noise; less and less, so the finished picture is no jump
	#no_bounds_check for y in y0 ..< y1 do for x in x0 ..< x1 {
		i := y * w + x
		g := &snap.guides[i]
		c := from[i]
		if g.node == 0 {
			to[i] = c
			continue
		}
		b := brightness(c)
		// The neighbours on the same surface.
		near: [8]struct { light: Vec3, bright, share, squares: f32 } = ---
		count := 0
		if round == 1 || snap.noise[i] > 0 {
			deeper := min(0.05 * f32(step), 0.2) * g.depth
			for dy in -1 ..= 1 {
				yy := y + dy * step
				if yy < 0 || yy >= h do continue
				for dx in -1 ..= 1 {
					xx := x + dx * step
					if (dx == 0 && dy == 0) || xx < 0 || xx >= w do continue
					j := yy * w + xx
					q := &snap.guides[j]
					if q.node != g.node || .Mixed in q.flags || abs(q.depth - g.depth) > deeper || normals_agree(g.normal, q.normal) <= 0.95 do continue
					if .Shiny in g.flags && abs(brightness(q.color) * q.inv - brightness(g.color) * inv) > 0.2 * brightness(g.color) * inv do continue
					near[count] = {from[j], brightness(from[j]), CLEAN_SHARE[dx & 1 + dy & 1], q.squares * q.inv}
					count += 1
				}
			}
		}
		if round == 1 {
			// How noisy the pixel is: how far apart its passes are and its neighbours', or, for the
			// first passes, how far apart the neighbours are themselves.
			sum, squares, var := b, b * b, max(0, g.squares * inv - b * b)
			for q in near[:count] {
				sum += q.bright
				squares += q.bright * q.bright
				var += max(0, q.squares - q.bright * q.bright)
			}
			n := f32(count + 1)
			if passes >= 4 do var *= 4 / (n * f32(passes * passes))   // evenly spread numbers settle about as fast as their count, not its root
			else do var = max(0, squares - sum * sum / n) / max(n - 1, 1)
			noise := math.sqrt(var)
			// Too little to see is left as it is, which also saves the time.
			color := brightness(g.color) * inv
			snap.noise[i] = noise if noise * color > 0.0004 + 0.002 * b * color else 0
		}
		if count > 0 && snap.noise[i] > 0 {
			sum, total := c * 4, f32(4)
			inv_noise := inv_width / snap.noise[i]
			for q in near[:count] {
				off := (q.bright - b) * inv_noise
				k := max(0, 1 - off * off)
				k *= k * q.share
				sum += q.light * k
				total += k
			}
			c = sum / total
		}
		to[i] = c
	}
}

// Waits until the first `count` tiles of the job are done: a round reads what the one before wrote.
// They are all in some worker's hands already, for tiles are handed out in order.
@(private)
clean_wait :: proc(job: ^PassJob, count: int) {
	for {
		now := sync.atomic_load(&job.wake)
		if sync.atomic_load(&job.tiles_done) >= count do return
		sync.futex_wait(&job.wake, u32(now))
	}
}

@(private)
clean_make :: proc(snap: ^Snapshot) {
	if len(snap.guides) > 0 do return
	n := snap.w * snap.h
	snap.guides, snap.noise, snap.shown = make([]Guide, n), make([]f32, n), make([]Vec3, n)
	for &p in snap.work do p = make([]Vec3, n)
}

@(private)
clean_free :: proc(snap: ^Snapshot) {
	delete(snap.guides)
	delete(snap.noise)
	delete(snap.shown)
	for p in snap.work do delete(p)
}

// SPDX-License-Identifier: GPL-2.0-or-later
// Which tile gets how many of a pass's rays: the noisy ones more, the quiet ones fewer. A pass costs
// about one ray a pixel all in all, and a render that isn't stopped gives every tile the same in the end.
package trace

import "core:math"
import "src:scene"

@(private) TILE_FIRST :: 4          // passes that all tiles take; noise is first measured after them
@(private) TILE_QUIET_FROM :: 16    // passes before a tile may be called finished
@(private) TILE_QUIET :: f32(0.25)  // finished: its noise in steps of 255, and that of its worst pixel
@(private) TILE_QUIET_WORST :: f32(1.5)

Tile :: struct {
	passes: int,   // in snap.accum; written by the main thread, between passes
	add:    int,   // what the pass under way adds
	// Measured each time the passes have doubled, by the worker that has the tile then: how far the
	// picture moved since half of them. For random numbers that is how far it is still off.
	looked:       int,
	noise, worst: f32,
}

// Hands out the next pass. more: there is one to do; last: it ends the picture.
@(private)
plan_pass :: proc(r: ^Renderer) -> (more, last: bool) {
	tiles := r.snap.tiles
	tx := (r.w + TILE - 1) / TILE
	want := make([]f32, len(tiles), context.temp_allocator)   // 0: finished
	sum, taken, open := f32(0), 0, 0
	for &tile, i in tiles {
		tile.add = 0
		if tile.passes >= r.max_passes || tile_quiet(r, i, tx) do continue
		// Noise falls about as fast as the passes grow, so passes in proportion to (noise x passes)^2/3 leave the
		// least in the whole picture. A tile next to a noisy one gets some of its share: it may only look quiet.
		level := tile_level(tile)
		for n in tile_neighbours(r, i, tx) do if n >= 0 do level = max(level, 0.5 * tile_level(tiles[n]))
		want[i] = math.pow(level + 0.02, 2.0 / 3)
		sum += want[i]
		taken += tile.passes
		open += 1
	}
	if open == 0 do return false, false
	// Bring each open tile nearer to its share of the passes there will be.
	missing := f32(0)
	for &w, i in want do if w > 0 {
		w = max(f32(taken + len(tiles)) * w / sum - f32(tiles[i].passes), 0)
		missing += w
	}
	last = true
	for &tile, i in tiles {
		if tile.passes < TILE_FIRST && tile.passes < r.max_passes {
			tile.add = 1
		} else if want[i] > 0 {
			// The part after the point is a chance, the same for the same seed.
			chance := f32(hash3(r.seed, u64(r.full_samples), u64(i)) >> 40) / (1 << 24)
			tile.add = int(want[i] * f32(len(tiles)) / missing + chance)
			tile.add = min(tile.add, r.max_passes - tile.passes, math.next_power_of_two(tile.passes + 1) - tile.passes)
		}
		if tile.passes + tile.add < r.max_passes do last = false
	}
	return true, last
}

@(private = "file")
tile_level :: proc(t: Tile) -> f32 { return t.noise * f32(t.looked) }

@(private = "file")
tile_neighbours :: proc(r: ^Renderer, i, tx: int) -> [4]int {
	return {
		i - 1 if i % tx > 0 else -1, i + 1 if i % tx < tx - 1 else -1,
		i - tx, i + tx if i + tx < len(r.snap.tiles) else -1,
	}
}

// Nothing more to see in it, nor in those beside it.
@(private = "file")
tile_quiet :: proc(r: ^Renderer, i, tx: int) -> bool {
	quiet :: proc(t: Tile) -> bool {
		return t.looked >= TILE_QUIET_FROM && t.noise < TILE_QUIET && t.worst < TILE_QUIET_WORST
	}
	if !r.settle || r.scale != 1 || !quiet(r.snap.tiles[i]) do return false
	for n in tile_neighbours(r, i, tx) do if n >= 0 && !quiet(r.snap.tiles[n]) do return false
	return true
}

// How far the tile's picture moved since it had half as many passes.
@(private)
tile_look :: proc(snap: ^Snapshot, tile: ^Tile, x0, y0, x1, y1: int) {
	passes := tile.passes + tile.add
	stops := snap.scene.sky.exposure
	squares, worst := f32(0), f32(0)
	for y in y0 ..< y1 do for x in x0 ..< x1 {
		i := y * snap.w + x
		c := scene.exposure_color(snap.partial[i] / f32(passes), stops)
		now: [3]u16
		off := f32(0)
		for v, k in c {
			v := clamp(v, 0, 1)
			v = v * 12.92 if v <= 0.0031308 else 1.055 * math.pow(v, 1.0 / 2.4) - 0.055
			now[k] = u16(v * 65535)
			d := (f32(now[k]) - f32(snap.seen[i][k])) / 257
			off += d * d
		}
		snap.seen[i] = now
		squares += off
		worst = max(worst, off)
	}
	tile.noise = math.sqrt(squares / f32(3 * (x1 - x0) * (y1 - y0)))
	tile.worst = math.sqrt(worst / 3)
	tile.looked = passes
}

// A pixel's light so far.
mean_light :: #force_inline proc(r: ^Renderer, x, y: int) -> Vec3 {
	tile := &r.snap.tiles[(y / TILE) * ((r.w + TILE - 1) / TILE) + x / TILE]
	return r.snap.accum[y * r.w + x] / f32(max(tile.passes, 1))
}

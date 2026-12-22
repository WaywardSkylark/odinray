// SPDX-License-Identifier: GPL-2.0-or-later
// How long the viewport takes: a box over the picture (F3, or Settings), and --profile SCENE, which
// draws along a fixed camera path without a window. Both read the raster.Profile each draw leaves.
package main

import "core:fmt"
import "core:math"
import "core:strings"
import "src:raster"
import "src:scene"
import "src:sound"
import "src:ui"

show_speed: bool            // the box is on
window_ms: f64              // the last frame's panels and showing it in the window
SPEED_BOX_W :: 240
PROFILE_TURN :: 60          // pictures in one turn round the scene
PROFILE_DRAG :: 10          // pictures while a thing is moved

set_show_speed :: proc(on: bool) {
	show_speed = on
	if folds_settings_path == "" do return   // set only for the real window, never in tests
	settings, ok := sound.read_settings(folds_settings_path)
	if !ok do return
	settings.show_speed = on
	sound.save_settings(folds_settings_path, settings)
}

// The figures as lines of text: the same for the box and for --profile.
profile_lines :: proc(p: raster.Profile) -> [6]string {   // short enough for the box
	return {
		fmt.tprintf("Picture %.1f ms (%.0f a second)", p.total, 1000 / max(p.total, 0.001)),
		fmt.tprintf("sky %.1f  prepare %.1f  marks %.1f", p.sky, p.prepare, p.marks),
		fmt.tprintf("fill %.1f  cuts %.1f  haze %.1f", p.fill, p.cuts, p.haze),
		fmt.tprintf("textures %.1f, memory %.1f MB", p.textures, f64(p.texture_bytes) / (1 << 20)),
		fmt.tprintf("triangles %d of %d", p.triangles_drawn, p.triangles),
		fmt.tprintf("points %d", p.points_drawn),
	}
}

// The box, at the bottom left of the picture.
speed_box :: proc(c: ^ui.Context, p: raster.Profile) {
	v := view_area(c.w, c.h)
	lines := profile_lines(p)
	h := (len(lines) + 1) * 12 + 8
	r := ui.Rect{v.x + 6, v.y + v.h - h - 6, min(SPEED_BOX_W, v.w - 12), h}
	clip := ui.viewport(c)
	ui.draw_bevel(c, clip, r, ui.COLORS.background, true)
	for line, i in lines do ui.text_at(c, r, r.x + 6, r.y + 5 + i * 12, line, ui.COLORS.text)
	ui.text_at(c, r, r.x + 6, r.y + 5 + len(lines) * 12, fmt.tprintf("window and panels %.1f ms", window_ms), ui.COLORS.text)
}

// The mean of several draws, and the slowest one's total.
@(private = "file")
profile_mean :: proc(all: []raster.Profile) -> (mean: raster.Profile, worst: f64) {
	n := f64(max(len(all), 1))
	for p in all {
		mean.sky += p.sky / n
		mean.prepare += p.prepare / n
		mean.textures += p.textures / n
		mean.fill += p.fill / n
		mean.cuts += p.cuts / n
		mean.haze += p.haze / n
		mean.marks += p.marks / n
		mean.total += p.total / n
		mean.triangles += p.triangles
		mean.triangles_drawn += p.triangles_drawn
		mean.points_drawn += p.points_drawn
		mean.texture_bytes = max(mean.texture_bytes, p.texture_bytes)
		worst = max(worst, p.total)
	}
	mean.triangles /= max(len(all), 1)
	mean.triangles_drawn /= max(len(all), 1)
	mean.points_drawn /= max(len(all), 1)
	return
}

// Draw the first picture, one turn of the camera round the scene, and a thing being moved.
profile_scene :: proc(s: ^scene.Scene, view: ^raster.Target) -> string {
	b := strings.builder_make(context.temp_allocator)
	part :: proc(b: ^strings.Builder, name: string, all: []raster.Profile) {
		mean, worst := profile_mean(all)
		fmt.sbprintf(b, "%s (%d, slowest %.1f ms)\n", name, len(all), worst)
		for line in profile_lines(mean) do fmt.sbprintf(b, "  %s\n", line)
	}
	if s.render_mode == .Game do view.game_glass = game_glass_opacity(s.level.game)
	fmt.sbprintf(&b, "%d x %d, %d things\n", view.w, view.h, len(s.nodes))
	raster.draw(view, s)
	part(&b, "first picture", {view.profile})
	turn: [PROFILE_TURN]raster.Profile
	for &p in turn {
		scene.orbit(s, math.TAU / PROFILE_TURN, 0, 1)
		raster.draw(view, s)
		p = view.profile
	}
	part(&b, "turning the camera", turn[:])
	for &n in s.nodes {
		if _, is_shape := n.kind.(scene.Shape); !is_shape || n.hidden do continue
		drag: [PROFILE_DRAG]raster.Profile
		for &p in drag {
			n.xform.position.x += 0.01
			raster.draw(view, s, n.id)
			p = view.profile
		}
		n.xform.position.x -= 0.01 * PROFILE_DRAG
		part(&b, fmt.tprintf("moving %s", n.name), drag[:])
		break
	}
	return strings.to_string(b)
}

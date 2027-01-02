// SPDX-License-Identifier: GPL-2.0-or-later
// --sheet: front, right side, top and slanted in one picture, for whoever can't walk round the scene. The flat three have
// one scale. Drawn as the view draws, with a line along every edge, as dark looks swallow them.
package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import "src:focus"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:ui"

SHEET_W :: 1280   // when --size says nothing
SHEET_H :: 720
SHEET_MIN_W :: 320
SHEET_MIN_H :: 200

Sheet_View :: enum { Front, Right, Top, Slanted }

// How far away the eye of a flat view is, in sizes of what it shows. What is nearer or further by half that size moves
// 0.1 % of it. Further still, and things that lie close together would flicker into each other.
@(private = "file")
SHEET_FAR :: f32(250)

// What a picture of everything fits in, or of one thing. ground: with the patch an endless ground counts as.
@(private)
picture_bounds :: proc(s: ^scene.Scene, only: scene.Node_ID, ground := true) -> (lo, hi: maths.Vec3, ok: bool) {
	lo, hi = maths.Vec3(max(f32)), maths.Vec3(min(f32))
	for &n in s.nodes {
		if only != 0 && n.id != only || only == 0 && (n.parent != 0 || !ground && is_ground_plane(&n)) do continue
		if a, b, has := node_bounds(s, n.id); has do lo, hi, ok = linalg.min(lo, a), linalg.max(hi, b), true
	}
	return
}

@(private = "file")
is_ground_plane :: proc(n: ^scene.Node) -> bool {
	shape, _ := n.kind.(scene.Shape)
	_, is_plane := shape.(scene.Plane)
	return is_plane
}

// Where each view goes in a w x h picture.
sheet_cell :: proc(view: Sheet_View, w, h: int) -> ui.Rect {
	x, y := int(view) % 2, int(view) / 2
	return {x * (w - w / 2), y * (h - h / 2), w / 2 - 1, h / 2 - 1}   // what is left is the line between them
}

// Fill `out` with the four views. `only`: fit this thing, 0 for everything. False when there is nothing to see.
draw_sheet :: proc(s: ^scene.Scene, out: []u32, w, h: int, only: scene.Node_ID) -> bool {
	lo, hi, ok := picture_bounds(s, only, ground = false)
	if !ok do return false
	size := linalg.max(hi - lo, maths.Vec3(1e-5))
	camera, haze := s.camera, s.sky.haze
	defer s.camera, s.sky.haze = camera, haze

	// Pixels for a unit of length, the same in the flat three, with room for the measures.
	cell := sheet_cell(.Front, w, h)
	text := max(1, cell.h / 260)
	room := [2]f32{f32(cell.w - 2 * (8 * ui.GLYPH_W + 10) * text), f32(cell.h - 2 * 26 * text)}
	room = linalg.max(room, [2]f32{f32(cell.w), f32(cell.h)} * 0.4)
	scale := min(room.x / max(size.x, size.z), room.y / max(size.y, size.z))

	for &p in out do p = SHEET_LINE
	target := raster.target_make(cell.w, cell.h)
	defer raster.target_destroy(&target)
	target.facing = make([]maths.Vec3, cell.w * cell.h)
	defer delete(target.facing)
	for view in Sheet_View {
		s.camera = {target = (lo + hi) / 2, fov_y = camera.fov_y}
		across, up, name: string
		width, height: f32
		switch view {
		case .Front:   name, across, up, width, height = "Front", "X", "Y", size.x, size.y
		case .Right:   name, across, up, width, height = "Right", "Z", "Y", size.z, size.y
			s.camera.yaw = math.PI / 2
		case .Top:     name, across, up, width, height = "Top", "X", "Z", size.x, size.z
			s.camera.pitch = math.to_radians(f32(89.95))   // straight down has no side that is up
		case .Slanted: name = "Slanted"
			s.camera.yaw, s.camera.pitch, s.camera.fov_y = math.to_radians(f32(35)), math.to_radians(f32(25)), math.to_radians(f32(30))
			s.camera.target, s.camera.distance = focus.frame_camera(s.camera, lo, hi, cell.w, cell.h, 0.85)
		}
		hidden := make([dynamic]scene.Node_ID, context.temp_allocator)
		if view != .Slanted {
			whole := linalg.length(size)
			s.camera.distance = SHEET_FAR * whole
			s.camera.shrink = 1 / whole   // or a level would lie beyond what the view draws
			s.camera.fov_y = 2 * math.atan(f32(cell.h) / 2 / scale / s.camera.distance)
			s.sky.haze = 0
			for &n in s.nodes do if !n.hidden && is_ground_plane(&n) {   // seen from its edge it would be a wall
				n.hidden = true
				append(&hidden, n.id)
			}
		} else do s.sky.haze = haze
		for &f in target.facing do f = 0
		raster.draw(&target, s)
		for id in hidden do scene.find_node(s, id).hidden = false
		sheet_edges(&target, s.camera)
		if view != .Slanted do sheet_measures(&target, width * scale, height * scale, across, up, width, height, text)
		sheet_label(&target, 4 * text, 4 * text, name, text)
		at := sheet_cell(view, w, h)
		for y in 0 ..< at.h do copy(out[(at.y + y) * w + at.x:][:at.w], target.color[y * cell.w:][:at.w])
	}
	return true
}

@(private = "file")
SHEET_LINE :: u32(0x00303030)
@(private = "file")
SHEET_INK :: u32(0x00F4F4F4)

@(private = "file")
sheet_label :: proc(t: ^raster.Target, x, y: int, text: string, scale: int) {
	ui.fill_rect(t.color, t.w, t.h, x, y, (len(text) * ui.GLYPH_W + 3) * scale, 11 * scale, SHEET_LINE)
	ui.draw_text(t.color, t.w, t.h, x + 2 * scale, y + 2 * scale, text, SHEET_INK, scale)
}

// A length with no more digits than it needs. Temp memory.
@(private)
sheet_length :: proc(v: f32) -> string {
	text := fmt.tprintf("%.3f", v) if v < 100 else fmt.tprintf("%.1f", v)
	return strings.trim_right(strings.trim_right(text, "0"), ".")
}

// A line under the thing and one left of it, as long as it is wide and high, with the lengths.
@(private = "file")
sheet_measures :: proc(t: ^raster.Target, w, h: f32, across, up: string, width, height: f32, text: int) {
	line :: proc(t: ^raster.Target, x, y, w, h: int) {   // dark with a light rim: it shows on every sky
		ui.fill_rect(t.color, t.w, t.h, x - 1, y - 1, w + 2, h + 2, SHEET_INK)
		ui.fill_rect(t.color, t.w, t.h, x, y, w, h, SHEET_LINE)
	}
	x0, x1 := int(f32(t.w) / 2 - w / 2), int(f32(t.w) / 2 + w / 2)
	y0, y1 := int(f32(t.h) / 2 - h / 2), int(f32(t.h) / 2 + h / 2)
	tick, gap := 3 * text, 7 * text
	line(t, x0, y1 + gap - tick, 1, 2 * tick + 1)
	line(t, x1, y1 + gap - tick, 1, 2 * tick + 1)
	line(t, x0, y1 + gap, x1 - x0 + 1, 1)
	line(t, x0 - gap - tick, y0, 2 * tick + 1, 1)
	line(t, x0 - gap - tick, y1, 2 * tick + 1, 1)
	line(t, x0 - gap, y0, 1, y1 - y0 + 1)
	under := fmt.tprintf("%s %s", across, sheet_length(width))
	beside := fmt.tprintf("%s %s", up, sheet_length(height))
	wide :: proc(text: string, scale: int) -> int { return (len(text) * ui.GLYPH_W + 3) * scale }
	sheet_label(t, (t.w - wide(under, text)) / 2, min(y1 + gap + tick + 2 * text, t.h - 11 * text), under, text)
	sheet_label(t, max(x0 - gap - tick - 2 * text - wide(beside, text), 0), (t.h - 11 * text) / 2, beside, text)
}

// A line where the surface bends, or ends in front of another: dark on light, light on dark.
@(private = "file")
sheet_edges :: proc(t: ^raster.Target, c: scene.Camera) {
	BEND := math.cos(math.to_radians(f32(26)))   // a tube of 12 sides has lines, one of 16 is round
	_, ahead, right, up, half := scene.camera_basis(c, f32(t.w) / f32(t.h))
	back := -ahead
	pixel := 2 * half / f32(t.h)   // how wide one is at distance 1
	nothing := 1 / f32(scene.FAR) * 1.001
	// What 1 / distance changes by for a pixel to the right or down, if the surface at i goes on. In steps of a 45 degree one.
	slope :: proc(t: ^raster.Target, i: int, right, up, back: maths.Vec3, pixel: f32) -> [2]f32 {
		n := maths.Vec3{linalg.dot(t.facing[i], right), linalg.dot(t.facing[i], up), linalg.dot(t.facing[i], back)}
		x, y := (f32(i % t.w) + 0.5 - f32(t.w) / 2) * pixel, (f32(t.h) / 2 - f32(i / t.w) - 0.5) * pixel
		head_on := n.x * x + n.y * y - n.z
		if abs(head_on) < 1e-4 do head_on = 1e-4 if head_on >= 0 else -1e-4
		return {n.x, -n.y} / head_on
	}
	edge := make([]bool, t.w * t.h)
	defer delete(edge)
	for y in 0 ..< t.h - 1 do for x in 0 ..< t.w - 1 {
		i := y * t.w + x
		for step, axis in ([2]int{1, t.w}) {
			j := i + step
			d, e := t.depth[i], t.depth[j]
			near := i if d >= e else j
			if max(d, e) <= nothing do continue
			if min(d, e) <= nothing {
				edge[near] = true
				continue
			}
			if t.facing[i] == 0 || t.facing[j] == 0 do continue   // an endless ground: nobody noted its way
			rise, here, there := (e - d) / (d * pixel), slope(t, i, right, up, back, pixel)[axis], slope(t, j, right, up, back, pixel)[axis]
			if min(abs(rise - here), abs(rise - there)) > 1 + max(abs(here), abs(there)) do edge[near] = true
			else if abs(linalg.dot(t.facing[i], t.facing[j])) < BEND do edge[i] = true
		}
	}
	for on, i in edge do if on {
		p := t.color[i]
		bright := (p >> 16 & 255) * 3 + (p >> 8 & 255) * 6 + (p & 255)
		t.color[i] = 0x00202020 if bright > 1100 else 0x00C8C8C8
	}
}

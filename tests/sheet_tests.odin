// SPDX-License-Identifier: GPL-2.0-or-later
// --sheet: four views in one picture, and the flat ones seen from far outside.
package tests

import "core:math/linalg"
import "core:testing"
import app "src:."
import "src:scene"

@(private = "file")
W :: 800
@(private = "file")
H :: 480

@(private = "file")
sheet :: proc(t: ^testing.T, s: ^scene.Scene, only := scene.Node_ID(0)) -> []u32 {
	out := make([]u32, W * H, context.temp_allocator)
	testing.expect(t, app.draw_sheet(s, out, W, H, only), "there is something to see")
	return out
}

// How far the red in a view reaches, in pixels.
@(private = "file")
red_box :: proc(out: []u32, view: app.Sheet_View) -> (w, h: int) {
	c := app.sheet_cell(view, W, H)
	lo, hi := [2]int{W, H}, [2]int{-1, -1}
	for y in c.y ..< c.y + c.h do for x in c.x ..< c.x + c.w {
		p := out[y * W + x]
		r, g, b := p >> 16 & 255, p >> 8 & 255, p & 255
		if r > 60 && r > 3 * g && r > 3 * b do lo, hi = linalg.min(lo, [2]int{x, y}), linalg.max(hi, [2]int{x, y})
	}
	return hi.x - lo.x + 1, hi.y - lo.y + 1
}

@(test)
a_sheet_shows_three_sides_at_one_scale :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.nodes[1].hidden = true
	s.materials[1].color = {0.9, 0, 0}
	scene.add_node(&s, "Brick", scene.Shape(scene.Box{size = {4, 1, 2}}), {300, 0.5, -200}, 1)
	before := s.camera
	out := sheet(t, &s)
	testing.expect(t, s.camera == before && !s.nodes[0].hidden, "the scene is as it was")
	fw, fh := red_box(out, .Front)
	rw, rh := red_box(out, .Right)
	tw, th := red_box(out, .Top)
	// The edges take a pixel of the red on each side.
	near :: proc(a: int, b: f32) -> bool { return abs(f32(a) - b) <= 2 }
	unit := f32(fw + 2) / 4
	testing.expectf(t, unit > 30 && near(fh + 2, unit) && near(rw + 2, 2 * unit) && near(rh + 2, unit) && near(tw + 2, 4 * unit) && near(th + 2, 2 * unit),
		"front %dx%d, right %dx%d, top %dx%d", fw, fh, rw, rh, tw, th)
	// A small thing by itself is as large as the picture takes.
	scene.add_node(&s, "Pin", scene.Shape(scene.Box{size = {0.04, 0.01, 0.02}}), {0, 1, 0}, 1)
	pw, ph := red_box(sheet(t, &s, s.nodes[3].id), .Front)
	testing.expectf(t, abs(pw - fw) <= 1 && abs(ph - fh) <= 1, "the pin fits as the brick did: %dx%d", pw, ph)
	for &n in s.nodes do n.hidden = true
	testing.expect(t, !app.draw_sheet(&s, out, W, H, 0), "an empty scene has no sheet")
}

@(test)
the_front_is_toward_plus_z_and_right_toward_plus_x :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	for &n in s.nodes do n.hidden = true
	s.materials[0].color, s.materials[1].color = {0.05, 0.05, 0.05}, {0.9, 0, 0}
	scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, 0)
	plate := scene.add_node(&s, "Plate", scene.Shape(scene.Box{size = {1, 1, 0.1}}), {0, 0, 0.55}, 1)
	shown :: proc(t: ^testing.T, s: ^scene.Scene) -> (v: [app.Sheet_View]int) {
		out := sheet(t, s)
		for &x, view in v do x, _ = red_box(out, view)
		return
	}
	v := shown(t, &s)
	testing.expectf(t, v[.Front] > 100 && v[.Right] < 20 && v[.Slanted] > 50, "on the front: %v", v)
	n := scene.find_node(&s, plate)
	n.xform.position, n.kind = {0.55, 0, 0}, scene.Shape(scene.Box{size = {0.1, 1, 1}})
	v = shown(t, &s)
	testing.expectf(t, v[.Front] < 20 && v[.Right] > 100 && v[.Slanted] > 30, "on the right: %v", v)
	n.xform.position = {-0.55, 0, 0}
	v = shown(t, &s)
	testing.expectf(t, v[.Right] <= 0, "on the left, nobody sees it from the right: %v", v)
}

// A plate a ten-thousandth of the whole thick, on a small part and on a level: seen from far outside it must not
// flicker into what it lies on.
@(test)
thin_plates_do_not_flicker_in_a_flat_view :: proc(t: ^testing.T) {
	for size in ([4]f32{0.05, 1, 20, 2000}) do for middle in ([2]scene.Vec3{{}, {1500, 20, -700}}) {
		if size < 20 && middle != {} do continue   // so far out, a place is no finer than the plate of a small thing
		s := scene.default_scene()
		defer scene.destroy(&s)
		for &n in s.nodes do n.hidden = true
		thick := size / 10_000
		scene.add_node(&s, "Box", scene.Shape(scene.Box{size = scene.Vec3(size)}), middle, 0)
		for axis in 0 ..< 3 {
			at, plate := middle, scene.Vec3(size * 0.6)
			at[axis] += (size + thick) / 2
			plate[axis] = thick
			scene.add_node(&s, "Plate", scene.Shape(scene.Box{size = plate}), at, 1)
		}
		out := sheet(t, &s)
		for view in ([3]app.Sheet_View{.Front, .Right, .Top}) {
			c := app.sheet_cell(view, W, H)
			side := int(0.25 * f32(min(c.w, c.h)) * 0.6)
			first := out[(c.y + c.h / 2) * W + c.x + c.w / 2]
			other := 0
			for y in -side / 2 ..< side / 2 do for x in -side / 2 ..< side / 2 {
				p := out[(c.y + c.h / 2 + y) * W + c.x + c.w / 2 + x]
				for k in ([3]uint{0, 8, 16}) do if abs(int(p >> k & 255) - int(first >> k & 255)) > 6 { other += 1; break }
			}
			r, g := first >> 16 & 255, first >> 8 & 255
			testing.expectf(t, other == 0 && r > g + 30, "%v of %v at %v: %d pixels show what is under the plate", view, size, middle, other)
		}
	}
}

// What can't be told by its shade has its line: one all along a black box's corner, and nothing on its flat sides.
@(test)
a_black_box_shows_its_edges_and_nothing_else :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	for &n in s.nodes do n.hidden = true
	s.materials[0].color = {}
	box := scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {0.8, 1, 0.8}}), {1, 0.5, 0}, 0)
	scene.add_node(&s, "Other", scene.Shape(scene.Box{size = {0.8, 1, 0.8}}), {-1, 0.5, 0}, 0)   // then the box is off the middle, where rounding shows
	W, H :: 1280, 720
	out := make([]u32, W * H, context.temp_allocator)
	c := app.sheet_cell(.Right, W, H)
	for turn := 10; turn <= 80; turn += 5 {   // what rounding does is another thing at each
		scene.find_node(&s, box).xform.rotation = linalg.quaternion_angle_axis_f32(linalg.to_radians(f32(turn)), {0, 1, 0})
		testing.expect(t, app.draw_sheet(&s, out, W, H, 0), "there is something to see")
		lines, stray := 0, 0
		for x in c.x + c.w / 2 - 80 ..< c.x + c.w / 2 + 80 {
			light := 0
			for y in c.y + c.h / 2 - 80 ..< c.y + c.h / 2 + 80 do if out[y * W + x] & 255 == 0xC8 do light += 1
			if light == 160 do lines += 1
			else do stray += light
		}
		testing.expectf(t, lines == 1 && stray == 0, "turned by %d: %d lines, and %d pixels of none", turn, lines, stray)
	}
}

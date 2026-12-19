// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:math/linalg"
import "core:testing"
import app "src:."
import "src:maths"
import "src:scene"
import "src:ui"

@(private = "file")
near :: proc(a, b: maths.Vec3) -> bool { return linalg.length(a - b) < 1e-3 }

@(private = "file")
down_at :: proc(x, z: f32) -> maths.Ray {   // a ray straight down onto floor point x, z
	return {origin = {x, 10, z}, dir = {0, -1, 0}}
}

@(test)
hand_slide_keeps_the_grabbed_height :: proc(t: ^testing.T) {
	d := app.Hand_Drag{way = .Slide, start = {1, 0, 1}, grab = {1, 0.5, 1}}
	p, ok := app.hand_position(&d, down_at(3, -1), 0)
	testing.expect(t, ok && near(p, {3, 0, -1}), "the grabbed point follows the pointer across the floor")
	p, ok = app.hand_position(&d, {origin = {0, 10, 0}, dir = {1, 0, 0}}, 0)
	testing.expect(t, !ok, "a ray that never reaches the grabbed height places nothing")
}

@(test)
hand_right_button_moves_up_and_down_only :: proc(t: ^testing.T) {
	d := app.Hand_Drag{way = .Up_Down, start = {2, 1, 0}, grab = {2, 1, 0}}
	// Looking along -Z from the side, at the height 3 and a little to the right.
	p, ok := app.hand_position(&d, {origin = {2.5, 3, 10}, dir = {0, 0, -1}}, 0)
	testing.expect(t, ok && near(p, {2, 3, 0}), "it rises to the pointer's height, not sideways")
	_, ok = app.hand_position(&d, down_at(2, 0), 0)
	testing.expect(t, !ok, "looking straight down there is no height to read")
}

@(test)
hand_middle_button_keeps_to_the_first_line :: proc(t: ^testing.T) {
	d := app.Hand_Drag{way = .Line, start = {0, 0, 0}, grab = {0, 0, 0}}
	p, _ := app.hand_position(&d, down_at(0.01, 0.02), 0)
	testing.expect(t, d.line == 0 && near(p, {}), "a tiny wobble picks no line yet")
	p, _ = app.hand_position(&d, down_at(1, 0.2), 0)
	testing.expect(t, d.line == 1 && near(p, {1, 0, 0}), "moving mostly along X picks X")
	p, _ = app.hand_position(&d, down_at(0.5, 4), 0)
	testing.expect(t, d.line == 1 && near(p, {0.5, 0, 0}), "the line stays X for the rest of the drag")
}

@(test)
hand_ctrl_snaps_the_move :: proc(t: ^testing.T) {
	d := app.Hand_Drag{way = .Slide, start = {0.3, 0, 0}, grab = {0, 0, 0}}
	p, _ := app.hand_position(&d, down_at(1.13, -0.38), 0.25)
	testing.expect(t, near(p, {0.3 + 1.25, 0, -0.5}), "the move goes in whole steps from where it started")
}

@(test)
hand_typed_number_sets_the_distance :: proc(t: ^testing.T) {
	d := app.Hand_Drag{way = .Up_Down, start = {0, 1, 0}, grab = {0, 1, 0}}
	app.hand_type(&d, transmute([]u8)string("1x.5"), false)
	testing.expect(t, string(d.typed[:d.typed_len]) == "1.5", "letters are ignored")
	p, ok := app.hand_position(&d, {origin = {0, 1, 10}, dir = {0, 0, -1}}, 0)
	testing.expect(t, ok && near(p, {0, 2.5, 0}), "a still pointer with 1.5 typed lifts it 1.5")

	d2 := app.Hand_Drag{way = .Slide, start = {0, 0, 0}, grab = {0, 0, 0}}
	app.hand_type(&d2, transmute([]u8)string("-2-"), false)
	testing.expect(t, string(d2.typed[:d2.typed_len]) == "-2", "a minus only at the start")
	p, _ = app.hand_position(&d2, down_at(0, 0.3), 0)
	testing.expect(t, near(p, {0, 0, -2}), "the drag's direction, the typed length (backwards for minus)")
	p, _ = app.hand_position(&d2, down_at(0, 0), 0)
	testing.expect(t, near(p, {}), "a slide that has not moved has no direction: it stays")
	app.hand_type(&d2, nil, true)
	app.hand_type(&d2, nil, true)
	_, typed := app.hand_typed_amount(&d2)
	testing.expect(t, !typed, "backspace takes the number away again")

	d3 := app.Hand_Drag{way = .Slide}
	app.hand_type(&d3, transmute([]u8)string("1.2.3"), false)
	_, typed = app.hand_typed_amount(&d3)
	testing.expect(t, !typed, "something that is not a number is not a distance")
	testing.expect(t, app.hand_status(&d3, make([]u8, 128, context.temp_allocator)) != "", "the status line shows it")
}

@(test)
again_repeats_an_extrude_with_its_pull :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	middle :: proc(m: ^scene.Mesh, f: int) -> (c: maths.Vec3) {
		face := m.faces[f]
		for k in 0 ..< face.count do c += m.positions[m.corners[face.first + k].vertex]
		return c / f32(face.count)
	}
	used := app.face_action_apply(&m, {0}, .Extrude)
	testing.expect(t, abs(used - 1) < 1e-4, "a 2-wide face is pushed out half its size")
	app.face_last_set(.Extrude, used, {0})
	n0 := scene.mesh_face_normal(m, 0)
	app.face_last_pulled(&m, {0}, n0 * 1 + {0.3, 0.3, 0.3} - n0 * linalg.dot(n0, maths.Vec3{0.3, 0.3, 0.3}))
	testing.expect(t, abs(app.face_last.distance - 2) < 1e-4, "only the pull along the facing counts")
	app.face_last_pulled(&m, {3}, n0)
	testing.expect(t, abs(app.face_last.distance - 2) < 1e-4, "a drag of other faces is not part of it")

	n1 := scene.mesh_face_normal(m, 1)
	before := middle(&m, 1)
	app.face_action_apply(&m, {1}, app.face_last.action, app.face_last.distance)
	testing.expect(t, near(middle(&m, 1), before + n1 * 2), "Again pushes the next face as far, along its own facing")

	faces := len(m.faces)
	app.face_last_set(.Flip, 0, {2})
	app.face_last_pulled(&m, {2}, n0)
	testing.expect(t, app.face_last.distance == 0, "a pull after Flip is not remembered")
	app.face_action_apply(&m, {2}, .Inset)
	testing.expect(t, len(m.faces) == faces + 4, "Inset leaves a ring of four quads")
	delete(app.face_last.faces)
	app.face_last = {}
}

@(test)
drag_number_ctrl_snaps_to_its_step :: proc(t: ^testing.T) {
	ctx := ui.Context{w = 140, h = 40}
	buf := make([]u32, 140 * 40)
	defer delete(buf)
	ctx.framebuffer = buf
	ctx.pointer = {x = 10, y = 12, down = true, pressed = true}
	v := ui.drag_number(&ctx, 7, 5, 5, 120, 22, "Turn", 0, -720, 720, 1, snap = 15)
	ctx.pointer = {x = 31, y = 12, down = true}
	v = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "Turn", v, -720, 720, 1, snap = 15)
	testing.expect(t, v == 21, "without Ctrl it moves a degree a pixel")
	ctx.pointer = {x = 31, y = 12, down = true, ctrl = true}
	v = ui.drag_number(&ctx, 7, 5, 5, 120, 22, "Turn", v, -720, 720, 1, snap = 15)
	testing.expect(t, v == 15, "with Ctrl it lands on 15 degrees")
	testing.expect(t, math.mod(v, 15) == 0, "a whole step")
}

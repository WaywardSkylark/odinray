// SPDX-License-Identifier: GPL-2.0-or-later
// Dragging in the picture with the right button orbits the view without touching a thing, while
// a Shift+left drag lifts a thing as one undo step and the middle drag moves along one line.
package tests

import "core:testing"
import app "src:."
import "src:maths"
import "src:platform"
import "src:scene"

@(test)
right_drag_turns_the_camera_and_leaves_a_thing_alone :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.3, pitch = 0.2, distance = 6, fov_y = 0.8}
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}, roughness = 0.8})
	box := scene.add_node(&s, "Box", scene.Node_Kind(scene.Shape(scene.Box{size = {1, 1, 1}})), {0, 1, 0}, mat)
	selected: scene.Node_ID = box
	start_pos := scene.find_node(&s, box).xform.position
	edits := len(h.edits)
	yaw0, pitch0 := s.camera.yaw, s.camera.pitch

	rd: app.Right_Drag
	press := platform.Input{mouse_x = 200, mouse_y = 120, other_pressed = 3, other_held = 3}
	testing.expect(t, !app.right_drag_step(&rd, &s, press, false, false), "the right press itself does not turn the view")
	testing.expect(t, s.camera.yaw == yaw0 && s.camera.pitch == pitch0, "the press leaves the camera where it was")

	motion := platform.Input{other_held = 3, right_drag_x = 40, right_drag_y = 10, mouse_x = 240, mouse_y = 130}
	testing.expect(t, app.right_drag_step(&rd, &s, motion, false, false), "moving the held right button turns the camera")
	yaw1, pitch1 := s.camera.yaw, s.camera.pitch
	testing.expect(t, abs(yaw1 - yaw0) > 1e-5, "the camera yaw changed")
	testing.expect(t, abs(pitch1 - pitch0) > 1e-5, "the camera pitch changed")
	testing.expect(t, scene.find_node(&s, box).xform.position == start_pos, "the thing stays where it was")
	testing.expect(t, len(h.edits) == edits && len(h.edits) == 0, "turning the camera records no edit")
	testing.expect(t, selected == box, "the selection is unchanged")

	release := platform.Input{other_released = 3, other_held = 0}
	testing.expect(t, !app.right_drag_step(&rd, &s, release, false, false), "letting go does not turn the view")
	testing.expect(t, s.camera.yaw == yaw1 && s.camera.pitch == pitch1, "letting go leaves the camera where it turned")

	_, ok := app.hand_way_for(.Right, false)
	testing.expect(t, !ok, "a right press never starts moving a thing")

	// A right press that starts on the panel (the shelf's menu) never starts an orbit, even if the
	// pointer then moves.
	panel_yaw, panel_pitch := s.camera.yaw, s.camera.pitch
	panel_rd: app.Right_Drag
	panel_press := platform.Input{mouse_x = 200, mouse_y = 120, other_pressed = 3, other_held = 3}
	testing.expect(t, !app.right_drag_step(&panel_rd, &s, panel_press, true, false), "a right press on the panel does not start an orbit")
	testing.expect(t, !app.right_drag_step(&panel_rd, &s, motion, true, false), "dragging on the panel does not turn the view")
	testing.expect(t, !app.right_drag_step(&panel_rd, &s, motion, false, false), "a drag that started on the panel still does not turn the view")
	testing.expect(t, s.camera.yaw == panel_yaw && s.camera.pitch == panel_pitch, "the shelf's right-click keeps its view")
}

@(test)
shift_left_drag_lifts_a_thing_as_one_undo_step :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	s.camera = scene.Camera{target = {2, 1, 0}, yaw = 0.3, pitch = 0.2, distance = 6, fov_y = 0.8}
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}, roughness = 0.8})
	id := scene.add_node(&s, "Box", scene.Node_Kind(scene.Shape(scene.Box{size = {1, 1, 1}})), {2, 1, 0}, mat)
	before := scene.node_values(scene.find_node(&s, id))
	start := before.xform.position

	slide_way, slide_ok := app.hand_way_for(.Left, false)
	testing.expect(t, slide_ok && slide_way == .Slide, "a plain left drag slides across the floor")
	lift_way, lift_ok := app.hand_way_for(.Left, true)
	testing.expect(t, lift_ok && lift_way == .Up_Down, "Shift+left drag lifts up and down")
	line_way, line_ok := app.hand_way_for(.Middle, false)
	testing.expect(t, line_ok && line_way == .Line, "the middle drag moves along one line")

	d := app.Hand_Drag{way = lift_way, start = start, grab = start}
	moved := false
	_ = app.hand_move_node(&s, &h, id, &d, maths.Ray{origin = {2, 1, 10}, dir = {0, 0, -1}}, 0, &moved)
	_ = app.hand_move_node(&s, &h, id, &d, maths.Ray{origin = {2, 3.5, 10}, dir = {0, 0, -1}}, 0, &moved)

	n := scene.find_node(&s, id)
	p := n.xform.position
	testing.expect(t, abs(p.y - 3.5) < 1e-4, "the box rises to the pointer's height")
	testing.expect(t, abs(p.x - start.x) < 1e-4 && abs(p.z - start.z) < 1e-4, "the box stays on its upright line")
	testing.expect(t, len(h.edits) == 1, "the drag is one undo step")

	_ = app.hand_move_node(&s, &h, id, &d, maths.Ray{origin = {2, 4, 10}, dir = {0, 0, -1}}, 0, &moved)
	testing.expect(t, abs(scene.find_node(&s, id).xform.position.y - 4) < 1e-4, "another move lifts it again")
	testing.expect(t, len(h.edits) == 1, "the whole drag is still one undo step")

	testing.expect(t, scene.undo(&s, &h), "undo takes the drag back")
	testing.expect(t, scene.same_values(scene.node_values(scene.find_node(&s, id)), before), "undo restores the box's starting values")
	testing.expect(t, scene.find_node(&s, id).xform.position == start, "the box is back where it started")
}

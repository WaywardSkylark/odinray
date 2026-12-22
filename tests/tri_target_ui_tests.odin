// SPDX-License-Identifier: GPL-2.0-or-later
// The Shape tab's Sides field and Triangles target field for round shapes: one undo
// step edits, typed and current text, invalid input, and layout clearances that keep the
// box/cylinder size row and the rest of the Shape tab where the interface expects them.
package tests

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:scene"
import "src:ui"

@(private = "file")
tri_ui_frame :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, id: scene.Node_ID) {
	c.modal = false
	_ = app.shape_tab(c, s, h, id, scene.find_node(s, id))
	ui.overlays(c)
	c.text_input = {}
}

@(private = "file")
tri_ui_click :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, id: scene.Node_ID, x, y: int) {
	c.pointer = ui.Pointer{x = x, y = y, down = true, pressed = true}
	tri_ui_frame(c, s, h, id)
	c.pointer = ui.Pointer{x = x, y = y, released = true}
	tri_ui_frame(c, s, h, id)
	c.pointer = ui.Pointer{x = -1, y = -1}
}

@(private = "file")
tri_ui_type_into :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, id: scene.Node_ID, x, y: int, text: string) {
	tri_ui_click(c, s, h, id, x, y)
	c.text_input.bytes = transmute([]u8)text
	tri_ui_frame(c, s, h, id)
	c.text_input.submit = true
	tri_ui_frame(c, s, h, id)
}

@(private = "file")
tri_ui_target_x :: proc() -> int {
	return panellayout.SHAPE_TARGET_FIELD_X + panellayout.SHAPE_TARGET_FIELD_W / 2
}

@(private = "file")
tri_ui_target_y :: proc() -> int {
	return panellayout.SHAPE_QUALITY_Y + panellayout.SHAPE_QUALITY_H / 2
}

@(test)
tri_target_ui_layout_fits_shape_tab :: proc(t: ^testing.T) {
	testing.expect_value(t, app.TRI_TARGET_FIELD_ID, 255)
	testing.expect_value(t, app.SHAPE_SIDES_FIELD_ID, 256)
	testing.expect(t, app.TRI_TARGET_FIELD_ID != app.SHAPE_SIDES_FIELD_ID, "the two fields have different ids")

	// Round shapes keep the standard X/Y/Z and Scale rows, 18 px tall at their usual offsets.
	testing.expect_value(t, panellayout.ITEM_X_Y, panellayout.CONTENT_Y + 20)
	testing.expect_value(t, panellayout.ITEM_Y_Y, panellayout.CONTENT_Y + 39)
	testing.expect_value(t, panellayout.ITEM_Z_Y, panellayout.CONTENT_Y + 58)
	testing.expectf(t, panellayout.CONTENT_Y + 20 + 18 <= panellayout.CONTENT_Y + 39,
		"standard X row clears Y")
	testing.expectf(t, panellayout.CONTENT_Y + 39 + 18 <= panellayout.CONTENT_Y + 58,
		"standard Y row clears Z")
	testing.expectf(t, panellayout.CONTENT_Y + 58 + 18 <= panellayout.CONTENT_Y + 77,
		"standard Z row clears Scale")
	testing.expectf(t, panellayout.CONTENT_Y + 77 + 18 <= panellayout.CONTENT_Y + 96,
		"standard Scale row clears the size row")

	// The two controls share the row side by side and fit the drawer's inner width.
	// Triangles has its row; Sides shares the Reference row's right end, inside the drawer.
	testing.expectf(t, panellayout.SHAPE_TARGET_W == panellayout.CONTENT_W && panellayout.SHAPE_TARGET_LABEL_X == panellayout.CONTENT_X,
		"Triangles takes the whole row")
	testing.expectf(t, panellayout.SHAPE_REFERENCE_W + panellayout.SHAPE_QUALITY_GAP + panellayout.SHAPE_QUALITY_W == panellayout.CONTENT_W &&
		panellayout.SHAPE_SIDES_X + panellayout.SHAPE_QUALITY_W == panellayout.CONTENT_X + panellayout.CONTENT_W,
		"Reference and Sides split the row below")
	testing.expectf(t, panellayout.SHAPE_TARGET_FIELD_X + panellayout.SHAPE_TARGET_FIELD_W == panellayout.CONTENT_X + panellayout.CONTENT_W,
		"the Triangles field ends at the drawer's content edge")
	testing.expectf(t, panellayout.SHAPE_QUALITY_W >= ui.text_width(panellayout.SHAPE_QUALITY_LABEL) + ui.text_width("512") + 2 * ui.PAD,
		"the Sides field fits its label and a three-digit count")
	testing.expectf(t, panellayout.SHAPE_TARGET_LABEL_W >= ui.text_width(panellayout.SHAPE_TARGET_LABEL),
		"the Triangles label fits its width")
	testing.expectf(t, panellayout.SHAPE_TARGET_FIELD_W >= ui.text_width("123456") + 2 * ui.PAD,
		"the Triangles field fits a six-digit triangle count")

	// Existing rows and the bottom of the tab stay put.
	testing.expectf(t, panellayout.CONTENT_Y + 96 + 18 <= panellayout.CONTENT_Y + 115, "the size row clears Turn/Tilt")
	testing.expectf(t, panellayout.CONTENT_Y + 115 + 18 <= panellayout.CONTENT_Y + 136, "Turn/Tilt clears Delete")
	testing.expectf(t, panellayout.CONTENT_Y + 136 + 18 <= panellayout.CONTENT_Y + 158, "Delete clears the combine row")
	testing.expectf(t, panellayout.LOOK_Y == panellayout.CONTENT_Y + 196 && panellayout.LOOK_Y + panellayout.LOOK_H <= panellayout.PANEL_BOTTOM,
		"Look at it stays where it was and inside the panel")
	// Sides/Triangles do not fit inside the old PANEL_BOTTOM (267) without shrinking rows, so they sit
	// on a new row below Look at it, still above the tray in a 360 px window.
	testing.expectf(t, panellayout.SHAPE_QUALITY_Y >= panellayout.LOOK_Y + panellayout.LOOK_H,
		"Sides/Triangles sit below Look at it")
	testing.expectf(t, panellayout.SHAPE_QUALITY_Y + panellayout.SHAPE_QUALITY_H <= panellayout.tray_y(360),
		"Sides/Triangles stay above the tray in a 360 px window")

	testing.expect_value(t, panellayout.SHAPE_QUALITY_LABEL, "Sides")
	testing.expect_value(t, panellayout.SHAPE_TARGET_LABEL, "Triangles")
	testing.expect(t, strings.contains(panellayout.SHAPE_TARGET_TIP, "never under the minimum"),
		"the target tooltip explains the minimum")
}

@(test)
tri_target_ui_target_field_fits_and_undoes :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 0.8})
	sphere := scene.add_node(&s, "Ball", scene.Node_Kind(scene.Shape(scene.Sphere{radius = 1})), {0, 1, 0}, mat)
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	c.focus_id = 0
	tri_ui_frame(&c, &s, &h, sphere)

	initial_count := scene.node_triangle_count(&s, sphere)
	initial_segments := scene.shape_detail_segments(scene.find_node(&s, sphere).detail)
	testing.expect_value(t, app.shape_target_text(&c), fmt.tprintf("%d", initial_count))

	// Focus the Triangles field and type "100": the field shows the typed text while focused and
	// nothing changes until Enter.
	tri_ui_click(&c, &s, &h, sphere, tri_ui_target_x(), tri_ui_target_y())
	testing.expect_value(t, c.focus_id, app.TRI_TARGET_FIELD_ID)
	c.text_input.bytes = transmute([]u8)string("100")
	tri_ui_frame(&c, &s, &h, sphere)
	testing.expect_value(t, c.focus_id, app.TRI_TARGET_FIELD_ID)
	testing.expect_value(t, app.shape_target_text(&c), "100")
	testing.expect_value(t, h.at, 0)

	shape := scene.find_node(&s, sphere).kind.(scene.Shape)
	want_segments, want_triangles := scene.target_shape_segments(shape, 100)
	testing.expect(t, want_triangles <= 100, "the target fits at or under 100 triangles")
	c.text_input.submit = true
	tri_ui_frame(&c, &s, &h, sphere)
	testing.expect_value(t, c.focus_id, 0)
	cur := scene.find_node(&s, sphere)
	testing.expectf(t, scene.shape_detail_segments(cur.detail) == want_segments,
		"Triangles 100 sets %d segments, got %d", want_segments, scene.shape_detail_segments(cur.detail))
	testing.expectf(t, scene.node_triangle_count(&s, sphere) == want_triangles,
		"About 100 gives %d triangles, got %d", want_triangles, scene.node_triangle_count(&s, sphere))
	testing.expect_value(t, h.at, 1)
	tri_ui_frame(&c, &s, &h, sphere)
	testing.expect_value(t, app.shape_target_text(&c), fmt.tprintf("%d", want_triangles))

	// One undo step puts the previous segments and count back, and the field refreshes.
	testing.expect(t, scene.undo(&s, &h))
	cur = scene.find_node(&s, sphere)
	testing.expect_value(t, scene.shape_detail_segments(cur.detail), initial_segments)
	testing.expect_value(t, scene.node_triangle_count(&s, sphere), initial_count)
	testing.expect_value(t, h.at, 0)
	tri_ui_frame(&c, &s, &h, sphere)
	testing.expect_value(t, app.shape_target_text(&c), fmt.tprintf("%d", initial_count))

	// Invalid and empty text are ignored and the field goes back to the current count.
	at := h.at
	tri_ui_type_into(&c, &s, &h, sphere, tri_ui_target_x(), tri_ui_target_y(), "abc")
	testing.expect_value(t, h.at, at)
	testing.expect_value(t, scene.shape_detail_segments(scene.find_node(&s, sphere).detail), initial_segments)
	tri_ui_frame(&c, &s, &h, sphere)
	testing.expect_value(t, app.shape_target_text(&c), fmt.tprintf("%d", initial_count))

	tri_ui_click(&c, &s, &h, sphere, tri_ui_target_x(), tri_ui_target_y())
	c.text_input.backspace = true
	tri_ui_frame(&c, &s, &h, sphere)
	testing.expect_value(t, len(app.shape_target_text(&c)), 0)
	c.text_input.submit = true
	tri_ui_frame(&c, &s, &h, sphere)
	testing.expect_value(t, h.at, at)
	testing.expect_value(t, scene.shape_detail_segments(scene.find_node(&s, sphere).detail), initial_segments)
	tri_ui_frame(&c, &s, &h, sphere)
	testing.expect_value(t, app.shape_target_text(&c), fmt.tprintf("%d", initial_count))

	for text in ([6]string{"", "   ", "0", "-3", "abc", "12x"}) {
		_, ok := app.parse_shape_target(text)
		testing.expectf(t, !ok, "%q is not a positive triangle target", text)
	}
	parsed, ok := app.parse_shape_target(" 100 ")
	testing.expect(t, ok && parsed == 100, "a positive target parses with surrounding spaces")

	// Clicking away commits the typed value too, as one undo step.
	tri_ui_click(&c, &s, &h, sphere, tri_ui_target_x(), tri_ui_target_y())
	c.text_input.bytes = transmute([]u8)string("100")
	tri_ui_frame(&c, &s, &h, sphere)
	c.pointer = ui.Pointer{x = 300, y = 300, down = true, pressed = true}
	tri_ui_frame(&c, &s, &h, sphere)
	c.pointer = ui.Pointer{x = -1, y = -1}
	testing.expect_value(t, c.focus_id, 0)
	testing.expect_value(t, h.at, at + 1)
	testing.expect_value(t, scene.shape_detail_segments(scene.find_node(&s, sphere).detail), want_segments)
	testing.expect_value(t, scene.node_triangle_count(&s, sphere), want_triangles)
}

@(test)
tri_target_ui_sides_field_typed_and_dragged_undoes_once :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 0.8})
	sphere := scene.add_node(&s, "Ball", scene.Node_Kind(scene.Shape(scene.Sphere{radius = 1})), {0, 1, 0}, mat)
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	c.focus_id = 0
	tri_ui_frame(&c, &s, &h, sphere)
	testing.expect_value(t, scene.shape_detail_segments(scene.find_node(&s, sphere).detail), scene.SHAPE_DETAIL_DEFAULT_SEGMENTS)

	// Type 12 into Sides: Enter commits one undo step.
	sx := panellayout.SHAPE_SIDES_X + panellayout.SHAPE_QUALITY_W - 12
	sy := panellayout.SHAPE_SIDES_Y + panellayout.SHAPE_QUALITY_H / 2
	tri_ui_click(&c, &s, &h, sphere, sx, sy)
	testing.expect_value(t, c.focus_id, app.SHAPE_SIDES_FIELD_ID)
	c.text_input.bytes = transmute([]u8)string("12")
	tri_ui_frame(&c, &s, &h, sphere)
	c.text_input.submit = true
	tri_ui_frame(&c, &s, &h, sphere)
	testing.expect_value(t, c.focus_id, 0)
	testing.expect_value(t, scene.shape_detail_segments(scene.find_node(&s, sphere).detail), 12)
	shape := scene.find_node(&s, sphere).kind.(scene.Shape)
	testing.expect_value(t, scene.node_triangle_count(&s, sphere),
		scene.shape_triangle_count_detail(shape, scene.Shape_Detail{segments = 12}))
	testing.expect_value(t, h.at, 1)
	testing.expect(t, scene.undo(&s, &h))
	testing.expect_value(t, scene.shape_detail_segments(scene.find_node(&s, sphere).detail), scene.SHAPE_DETAIL_DEFAULT_SEGMENTS)
	testing.expect_value(t, h.at, 0)

	// Dragging the Sides label by 6 px changes the count once on release, not every frame.
	drag_x := panellayout.CONTENT_X + 8
	c.pointer = ui.Pointer{x = drag_x, y = sy, down = true, pressed = true}
	tri_ui_frame(&c, &s, &h, sphere)
	testing.expect_value(t, h.at, 0)
	c.pointer = ui.Pointer{x = drag_x + 6, y = sy, down = true}
	tri_ui_frame(&c, &s, &h, sphere)
	testing.expect_value(t, h.at, 0)
	c.pointer = ui.Pointer{x = drag_x + 6, y = sy, released = true}
	tri_ui_frame(&c, &s, &h, sphere)
	c.pointer = ui.Pointer{x = -1, y = -1}
	testing.expect_value(t, scene.shape_detail_segments(scene.find_node(&s, sphere).detail), 30)
	testing.expect_value(t, h.at, 1)
	testing.expect(t, scene.undo(&s, &h))
	testing.expect_value(t, scene.shape_detail_segments(scene.find_node(&s, sphere).detail), scene.SHAPE_DETAIL_DEFAULT_SEGMENTS)
	testing.expect_value(t, h.at, 0)
}

@(test)
tri_target_ui_round_rows_keep_box_and_size_clicks :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 0.8})
	box := scene.add_node(&s, "Wall", scene.Node_Kind(scene.Shape(scene.Box{size = {1.5, 1.5, 1.5}})), {0, 1, 0}, mat)
	tube := scene.add_node(&s, "Post", scene.Node_Kind(scene.Shape(scene.Cylinder{radius = 0.7, height = 2})), {3, 1, 0}, mat)
	ball := scene.add_node(&s, "Ball", scene.Node_Kind(scene.Shape(scene.Sphere{radius = 1})), {-3, 1, 0}, mat)
	scene.find_node(&s, box).xform.scale = {2, 2, 2}
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	c.focus_id = 0
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y
	third := W / 3
	size_y := CY + 96 + 9

	// A sphere's size row still does nothing (the new row sits above it, out of the click).
	before := scene.find_node(&s, ball)^
	tri_ui_type_into(&c, &s, &h, ball, X + 20, size_y, "3")
	after := scene.find_node(&s, ball)
	testing.expectf(t, after.kind.(scene.Shape).(scene.Sphere) == before.kind.(scene.Shape).(scene.Sphere) &&
		after.xform == before.xform && after.detail == before.detail,
		"the sphere keeps its form, transform and detail when its empty size row is clicked")

	// A sphere keeps the standard X and Scale rows too.
	tri_ui_type_into(&c, &s, &h, ball, X + W - 20, CY + 20 + 9, "2.5")
	testing.expectf(t, abs(scene.find_node(&s, ball).xform.position.x - 2.5) < 1e-5,
		"sphere X 2.5, got %v", scene.find_node(&s, ball).xform.position.x)
	tri_ui_type_into(&c, &s, &h, ball, X + W - 20, CY + 77 + 9, "3")
	testing.expectf(t, abs(scene.find_node(&s, ball).xform.scale.y - 3) < 1e-5,
		"sphere scale 3, got %v", scene.find_node(&s, ball).xform.scale)

	// A tube still has Radius and Height on the size row.
	tri_ui_type_into(&c, &s, &h, tube, X + 55, size_y, "0.25")
	tri_ui_type_into(&c, &s, &h, tube, X + W / 2 + 55, size_y, "5")
	cyl := scene.find_node(&s, tube).kind.(scene.Shape).(scene.Cylinder)
	testing.expectf(t, abs(cyl.radius - 0.25) < 1e-5 && abs(cyl.height - 5) < 1e-5,
		"tube radius 0.25 height 5, got %v", cyl)

	// A box keeps its size row and its Turn row.
	tri_ui_type_into(&c, &s, &h, box, X + third + 20, size_y, "0.5")
	b := scene.find_node(&s, box).kind.(scene.Shape).(scene.Box)
	testing.expectf(t, abs(b.size.y - 0.25) < 1e-5 && b.size.x == 1.5 && b.size.z == 1.5,
		"box height 0.5 at scale 2 makes size y 0.25 alone, got %v", b.size)
	tri_ui_type_into(&c, &s, &h, box, X + 50, CY + 115 + 9, "90")
	turn, _, _ := linalg.euler_angles_yxz_from_quaternion_f32(scene.find_node(&s, box).xform.rotation)
	testing.expectf(t, abs(math.to_degrees(turn) - 90) < 0.01, "Turn 90, got %v", math.to_degrees(turn))
}

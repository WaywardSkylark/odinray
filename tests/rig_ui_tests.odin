// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the two-row tab bar, Rig panel layout and rig joint picking.
package tests

import "core:math"
import "core:math/linalg"
import "core:testing"
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:ui"

@(private)
rig_ui_click_tab_2row :: proc(c: ^ui.Context, id, current, x, y: int, names: []string) -> int {
	c.pointer = ui.Pointer{x = x, y = y, down = true, pressed = true}
	res := ui.tabs_fit_2rows(c, id, 4, ui.TABS2_Y, panellayout.PANEL_W - 8, names, current)
	c.pointer = ui.Pointer{x = x, y = y, down = false, released = true}
	return ui.tabs_fit_2rows(c, id, 4, ui.TABS2_Y, panellayout.PANEL_W - 8, names, res)
}

@(test)
rig_two_row_tabs_fit_and_click :: proc(t: ^testing.T) {
	names := [6]string{"Shape", "Look", "Add", "Sky", "Paint", "Rig"}
	testing.expectf(t, ui.TABS2_COLS == 3, "the tab bar has three columns per row, got %d", ui.TABS2_COLS)
	testing.expectf(t, ui.TABS2_CONTENT_Y >= 138, "content starts at or below the 138 px row")
	row2_y := ui.TABS2_Y + ui.TABS2_ROW_H + ui.TABS2_ROW_GAP
	testing.expectf(t, row2_y > ui.TABS2_Y, "the second row sits below the first")
	testing.expectf(t, row2_y + ui.TABS2_ROW_H <= ui.TABS2_CONTENT_Y,
		"the two tab rows clear the content start")
	inner := panellayout.PANEL_W - 8
	col_w := inner / ui.TABS2_COLS
	for name in names {
		testing.expectf(t, col_w >= ui.text_width(name) + 4,
			"column width %d fits %s (%d px)", col_w, name, ui.text_width(name))
	}

	fb := make([]u32, 180 * 180)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 180, h = 180}
	for name, i in names {
		_ = name
		row := i / ui.TABS2_COLS
		col := i % ui.TABS2_COLS
		cx := 4 + col * col_w + col_w / 2
		cy := ui.TABS2_Y + row * (ui.TABS2_ROW_H + ui.TABS2_ROW_GAP) + ui.TABS2_ROW_H / 2
		start := 1 if i == 0 else 0
		got := rig_ui_click_tab_2row(&c, 2, start, cx, cy, names[:])
		testing.expectf(t, got == i, "clicking tab %d (%s) selects %d, got %d", i, names[i], i, got)
	}
	// A click in the gap between the two rows changes nothing.
	gap_y := ui.TABS2_Y + ui.TABS2_ROW_H
	got := rig_ui_click_tab_2row(&c, 2, 5, 4 + col_w / 2, gap_y, names[:])
	testing.expectf(t, got == 5, "clicking the gap between rows keeps the current tab, got %d", got)
}

@(test)
rig_panel_layout_fits_above_panel_bottom :: proc(t: ^testing.T) {
	testing.expectf(t, panellayout.RIG_LIST_Y >= panellayout.CONTENT_Y,
		"the bone list starts at the content row")
	testing.expectf(t, panellayout.RIG_LIST_Y + panellayout.RIG_LIST_H <= panellayout.RIG_RENAME_Y,
		"the bone list clears the rename field")
	testing.expectf(t, panellayout.RIG_LIST_H >= 3 * ui.ROW_H,
		"the bone list has room for several rows")
	testing.expectf(t, panellayout.RIG_RENAME_Y + panellayout.RIG_RENAME_H <= panellayout.RIG_TOGGLE_Y,
		"the rename field clears the Weights/X-ray toggle row")
	testing.expectf(t, panellayout.RIG_TOGGLE_Y + panellayout.RIG_TOGGLE_H <= panellayout.RIG_ADD_Y,
		"the toggle row clears Add bone")
	testing.expectf(t, panellayout.RIG_ADD_Y + panellayout.RIG_BTN_H <= panellayout.RIG_RESET_Y,
		"Add bone and Delete clear Reset bone and Reset pose")
	testing.expectf(t, panellayout.RIG_RESET_Y + panellayout.RIG_BTN_H <= panellayout.RIG_KEY_Y,
		"the resets clear Key")
	testing.expectf(t, panellayout.RIG_KEY_Y + panellayout.RIG_BTN_H <= panellayout.RIG_AUTO_Y,
		"Key and Delete key clear Auto weights")
	testing.expectf(t, panellayout.RIG_AUTO_Y + panellayout.RIG_BTN_H <= panellayout.RIG_FRAME_Y,
		"Auto weights clears the Frame slider")
	testing.expectf(t, panellayout.RIG_FRAME_Y + panellayout.RIG_SLIDER_H <= panellayout.RIG_HINT_Y,
		"the Frame slider and Play clear the hint line")
	testing.expectf(t, panellayout.RIG_PLAY_W >= ui.PAD + ui.text_width("Play"), "Play fits its button")
	testing.expectf(t, panellayout.RIG_HINT_Y + ui.GLYPH_H <= panellayout.RIG_STATUS_Y,
		"the hint line clears the status line")
	testing.expectf(t, panellayout.RIG_STATUS_Y + ui.GLYPH_H <= panellayout.PANEL_BOTTOM,
		"the status line stays inside the panel bottom")

	// The Player rows.
	testing.expect(t, panellayout.RIG_PARTS_Y >= panellayout.RIG_MOVE_Y + panellayout.RIG_BTN_H && panellayout.RIG_HEIGHT_Y >= panellayout.RIG_PARTS_Y + ui.GLYPH_H &&
		panellayout.RIG_FRONT_Y >= panellayout.RIG_HEIGHT_Y + panellayout.RIG_SLIDER_H && panellayout.RIG_EXPORT_Y >= panellayout.RIG_FRONT_Y + panellayout.RIG_BTN_H &&
		panellayout.RIG_STATUS_Y >= panellayout.RIG_EXPORT_Y + panellayout.RIG_BTN_H, "the Player rows clear each other and the status line")

	inner := panellayout.PANEL_W - 8
	half := (inner - panellayout.RIG_BTN_GAP) / 2
	testing.expectf(t, half >= ui.text_width("Delete"), "Delete fits its half-width button")
	testing.expectf(t, half >= ui.text_width("Reset bone"), "Reset bone fits its half-width button")
	third := (inner - 2 * panellayout.RIG_BTN_GAP) / 3
	for name in ([?]string{"Key", "Smooth", "Linear", "Step", "Flat", "Del key"}) {
		testing.expectf(t, third >= ui.text_width(name), "%s fits its third of the Key row", name)
	}
	for name in ([?]string{"Weights", "X-ray", "Player", "Loop"}) {
		testing.expectf(t, third >= ui.PAD + ui.text_width(name), "%s fits its third-width toggle", name)
	}
	testing.expectf(t, inner - third - panellayout.RIG_BTN_GAP >= ui.text_width("Auto weights"), "Auto weights fits beside Loop")
	testing.expectf(t, inner >= ui.text_width("Keep pose as frame"), "Keep pose as frame fits the panel width")
	testing.expectf(t, inner >= ui.text_width("Add bone"), "Add bone fits the panel width")
	testing.expectf(t, inner >= ui.text_width("Drag turn; Shift moves"),
		"the panel hint line fits the panel width")
}

@(private)
rig_ui_project :: proc(c: scene.Camera, p: scene.Vec3, w, h: int) -> (x, y: int, ok: bool) {
	view := scene.camera_view(c)
	proj := scene.camera_proj(c, f32(w) / f32(h))
	v := linalg.matrix_mul_vector(view, [4]f32{p.x, p.y, p.z, 1})
	clip := linalg.matrix_mul_vector(proj, v)
	if clip.w <= 1e-5 do return 0, 0, false
	return int((clip.x / clip.w * 0.5 + 0.5) * f32(w)),
		int((0.5 - clip.y / clip.w * 0.5) * f32(h)), true
}

@(private)
rig_ui_box_scene :: proc(node_pos: scene.Vec3) -> (scene.Scene, scene.Node_ID) {
	s: scene.Scene
	m := scene.mesh_box({2, 2, 2})
	append(&m.bones, scene.Mesh_Bone{parent = -1, rest = linalg.matrix4_translate(scene.Vec3{0, 0, 0}), turn = 1})
	append(&m.bones, scene.Mesh_Bone{parent = 0, rest = linalg.matrix4_translate(scene.Vec3{0.5, 0.5, 0}), turn = 1})
	mid := scene.add_mesh(&s, m)
	id := scene.add_node(&s, "Box", scene.Shape(scene.Mesh_Ref{mesh = mid}), node_pos, 0)
	s.camera = scene.Camera{
		target = node_pos,
		yaw = 0,
		pitch = 0,
		distance = 5,
		fov_y = math.to_radians_f32(45),
	}
	return s, id
}

@(test)
rig_joint_pick_finds_dots_on_a_box_and_overlay_draws :: proc(t: ^testing.T) {
	node_pos := scene.Vec3{0.3, 0, 0}
	s, id := rig_ui_box_scene(node_pos)
	defer scene.destroy(&s)
	node := scene.find_node(&s, id)
	w, h := 320, 180

	root_world := node_pos
	tip_world := node_pos + scene.Vec3{0.5, 0.5, 0}
	rx, ry, rok := rig_ui_project(s.camera, root_world, w, h)
	tx, ty, tok := rig_ui_project(s.camera, tip_world, w, h)
	testing.expect(t, rok && tok, "both joints project into the viewport")
	if rok && tok {
		testing.expectf(t, raster.pick_rig_joint(&s, node, tx, ty, w, h) == 1,
			"clicking the tip joint picks bone 1, got %d", raster.pick_rig_joint(&s, node, tx, ty, w, h))
		testing.expectf(t, raster.pick_rig_joint(&s, node, rx, ry, w, h) == 0,
			"clicking the root joint picks bone 0, got %d", raster.pick_rig_joint(&s, node, rx, ry, w, h))
		// A pixel far from both dots picks nothing.
		testing.expectf(t, raster.pick_rig_joint(&s, node, 5, 5, w, h) == -1,
			"a pixel away from the joints picks nothing, got %d", raster.pick_rig_joint(&s, node, 5, 5, w, h))
	}

	// The overlay uses the posed joints: turn the root and the tip moves to its posed place.
	quarter := linalg.quaternion_angle_axis_f32(math.PI / 2, {0, 0, 1})
	m := &s.meshes[0]
	m.bones[0].turn = quarter
	scene.mesh_pose_update(m)
	posed_tip_world := node_pos + scene.Vec3{-0.5, 0.5, 0}
	ptx, pty, ptok := rig_ui_project(s.camera, posed_tip_world, w, h)
	testing.expect(t, ptok, "the posed tip joint projects into the viewport")
	if ptok {
		testing.expectf(t, raster.pick_rig_joint(&s, node, ptx, pty, w, h) == 1,
			"clicking the posed tip joint picks bone 1, got %d", raster.pick_rig_joint(&s, node, ptx, pty, w, h))
	}
	target := raster.target_make(w, h)
	defer raster.target_destroy(&target)
	raster.draw_rig_overlay(&target, &s, node, 1)
	bright := false
	for oy in -6 ..= 6 {
		for ox in -6 ..= 6 {
			x := ptx + ox
			y := pty + oy
			if x < 0 || y < 0 || x >= w || y >= h do continue
			p := target.color[y * w + x]
			r := (p >> 16) & 0xff
			g := (p >> 8) & 0xff
			b := p & 0xff
			if r > 200 && g > 180 && b < 120 do bright = true
		}
	}
	testing.expect(t, bright, "the selected joint dot is drawn bright over the viewport")
}

@(test)
rig_pick_mesh_inside_returns_the_middle_of_the_box :: proc(t: ^testing.T) {
	node_pos := scene.Vec3{0.4, 0, 0}
	s, id := rig_ui_box_scene(node_pos)
	defer scene.destroy(&s)
	node := scene.find_node(&s, id)
	w, h := 320, 180
	cx, cy, ok := rig_ui_project(s.camera, node_pos, w, h)
	testing.expect(t, ok, "the box centre projects into the viewport")
	if ok {
		local, hit := raster.pick_mesh_inside(&s, node, cx, cy, w, h)
		testing.expectf(t, hit, "the ray through the box centre hits the rest mesh")
		if hit {
			testing.expectf(t, linalg.length(local) < 0.05,
				"the midpoint between the near and far faces is the box centre, got %v", local)
		}
	}
	_, miss := raster.pick_mesh_inside(&s, node, 2, 2, w, h)
	testing.expect(t, !miss, "a sky pixel hits no rest mesh triangle")
}

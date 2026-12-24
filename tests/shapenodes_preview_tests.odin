// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:sync"
import "core:math"
import "core:strings"
import "core:os"
import "core:time"
import "core:fmt"
import shapewindow "src:shapenodes/window"
import "src:shapenodes"
import "src:ui"

SHAPE_WINDOW_GRAPH_PATH :: "tests_tmp_shape_window_graph.json"

shape_window_write_box_output_graph :: proc(t: ^testing.T, path: string) {
	g := shapenodes.graph_init()
	defer shapenodes.graph_destroy(&g)
	err: shapenodes.Error
	_, ok := shapenodes.graph_add_node(&g, "box", "box1", 60, 80, &err)
	testing.expectf(t, ok, "add box node: %s", shapenodes.err_text(&err))
	_, ok = shapenodes.graph_add_node(&g, "output", "output1", 380, 80, &err)
	testing.expectf(t, ok, "add output node: %s", shapenodes.err_text(&err))
	_, ok = shapenodes.graph_connect(&g, "box1", "shape", "output1", "value", &err)
	testing.expectf(t, ok, "connect box to output: %s", shapenodes.err_text(&err))
	testing.expectf(t, shapenodes.graph_save_file(&g, path, &err), "save window shape graph: %s", shapenodes.err_text(&err))
}

shape_window_open_box_state :: proc(t: ^testing.T, s: ^shapewindow.State, fb: []u32, path: string) -> bool {
	_ = os.remove(path)
	defer os.remove(path)
	shape_window_write_box_output_graph(t, path)
	ok := shapewindow.open_path(s, path)
	testing.expectf(t, ok, "open window shape graph: %s", shapewindow.status_string(s))
	app_settle_idle(t, s, fb, 400, 500, 0.0)
	return ok
}

shape_window_center_of :: proc(r: ui.Rect) -> (x, y: f32) {
	return f32(r.x) + f32(r.w) / 2.0, f32(r.y) + f32(r.h) / 2.0
}

shape_window_preview_equal :: proc(a, b: shapenodes.Shape) -> bool {
	return shape_points_equal(a.points, b.points) && shape_faces_equal(a.faces, b.faces)
}

shape_w_paint :: proc(buf: []u32, c: u32) {
	for i in 0..<len(buf) do buf[i] = c
}

shape_w_hash_region :: proc(buf: []u32, w: int, r: ui.Rect) -> u64 {
	h: u64 = 14695981039346656037
	for y in r.y..<r.y+r.h {
		for x in r.x..<r.x+r.w {
			v := buf[y*w+x]
			h ~= u64(v & 0xff)
			h *= 1099511628211
			h ~= u64((v >> 8) & 0xff)
			h *= 1099511628211
			h ~= u64((v >> 16) & 0xff)
			h *= 1099511628211
		}
	}
	return h
}

@(test)
shapenodes_app_render_shape_preview_rasterizer_shading_depth_and_safety :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)

	box := shape_compute_ok(t, "box", []TParam{pnum("width", 1.4), pnum("height", 1), pnum("depth", 1)})
	defer shapenodes.shape_destroy(&box)

	W :: 220
	H :: 220
	fb := make([]u32, W * H)
	defer delete(fb)
	rect := ui.Rect{20, 20, 180, 180}
	SENTINEL :: u32(0x00deadbe)
	shape_w_paint(fb[:], SENTINEL)
	ok := shapewindow.render_shape_preview(fb, W, H, rect, box, -35, 20, context.allocator)
	testing.expect(t, ok, "cube preview renders")

	outside_bad := 0
	nonbg := 0
	shades := make(map[u32]bool)
	defer delete(shades)
	min_x, min_y := W, H
	max_x, max_y := -1, -1
	for y in 0..<H {
		for x in 0..<W {
			in_rect := x >= rect.x && x < rect.x + rect.w && y >= rect.y && y < rect.y + rect.h
			px := fb[y*W+x]
			if !in_rect {
				if px != SENTINEL do outside_bad += 1
			} else if px != 0xffffff {
				nonbg += 1
				shades[px] = true
				if x < min_x do min_x = x
				if x > max_x do max_x = x
				if y < min_y do min_y = y
				if y > max_y do max_y = y
			}
		}
	}
	testing.expect_value(t, outside_bad, 0)
	testing.expectf(t, nonbg > 0, "preview draws shaded shape pixels: %d non-background", nonbg)
	testing.expectf(t, len(shades) >= 2, "cube shows at least two face shades: %d", len(shades))
	testing.expectf(t, min_x > rect.x && min_y > rect.y && max_x < rect.x + rect.w - 1 && max_y < rect.y + rect.h - 1,
		"whole shape fits inside rect without touching the border: bbox (%d,%d)-(%d,%d) rect %v", min_x, min_y, max_x, max_y, rect)

	// Deterministic for the same shape, yaw and pitch.
	fb2 := make([]u32, W * H)
	defer delete(fb2)
	shape_w_paint(fb2, SENTINEL)
	ok2 := shapewindow.render_shape_preview(fb2, W, H, rect, box, -35, 20, context.allocator)
	testing.expect(t, ok2, "second cube preview renders")
	hash1 := shape_w_hash_region(fb, W, rect)
	hash2 := shape_w_hash_region(fb2, W, rect)
	testing.expectf(t, hash1 == hash2, "preview is deterministic for same yaw/pitch: %d vs %d", hash1, hash2)

	// Different yaw and different pitch change pixels.
	fb3 := make([]u32, W * H)
	defer delete(fb3)
	shape_w_paint(fb3, SENTINEL)
	testing.expect(t, shapewindow.render_shape_preview(fb3, W, H, rect, box, 20, 20, context.allocator), "yaw-changed preview renders")
	testing.expectf(t, shape_w_hash_region(fb3, W, rect) != hash1, "different yaw changes preview pixels")

	fb4 := make([]u32, W * H)
	defer delete(fb4)
	shape_w_paint(fb4, SENTINEL)
	testing.expect(t, shapewindow.render_shape_preview(fb4, W, H, rect, box, -35, -15, context.allocator), "pitch-changed preview renders")
	testing.expectf(t, shape_w_hash_region(fb4, W, rect) != hash1, "different pitch changes preview pixels")

	// Empty and zero-face shapes return false, stay safe, and touch nothing outside rect.
	empty_alloc := shapenodes.Shape{points = shape_test_empty_points(), faces = shape_test_empty_faces()}
	defer shapenodes.shape_destroy(&empty_alloc)
	for empty_case in ([2]shapenodes.Shape{shapenodes.Shape{}, empty_alloc}) {
		fb_e := make([]u32, W * H)
		defer delete(fb_e)
		shape_w_paint(fb_e, SENTINEL)
		ok_e := shapewindow.render_shape_preview(fb_e, W, H, rect, empty_case, -35, 20, context.allocator)
		testing.expect(t, !ok_e, "empty shape preview returns false")
		bad := 0
		for y in 0..<H {
			for x in 0..<W {
				in_rect := x >= rect.x && x < rect.x + rect.w && y >= rect.y && y < rect.y + rect.h
				px := fb_e[y*W+x]
				if !in_rect {
					if px != SENTINEL do bad += 1
				} else if px != 0xffffff && px != SENTINEL {
					bad += 1
				}
			}
		}
		testing.expect_value(t, bad, 0)
	}

	// Depth buffer: a near tilted triangle hides a far triangle when both occupy the center.
	far_pts := make([]shapenodes.Point3, 3)
	far_pts[0] = shapenodes.Point3{-1, -1, -1}
	far_pts[1] = shapenodes.Point3{1, -1, -1}
	far_pts[2] = shapenodes.Point3{0, 1, -1}
	far_faces := make([]shapenodes.Face, 1)
	far_faces[0] = shapenodes.Face{count = 3, corner = {0, 1, 2, 0}}
	far := shapenodes.Shape{points = far_pts, faces = far_faces}
	defer shapenodes.shape_destroy(&far)

	near_pts := make([]shapenodes.Point3, 3)
	near_pts[0] = shapenodes.Point3{-1, -1, 1}
	near_pts[1] = shapenodes.Point3{1, -1, 1}
	near_pts[2] = shapenodes.Point3{0, 1, 2}
	near_faces := make([]shapenodes.Face, 1)
	near_faces[0] = shapenodes.Face{count = 3, corner = {0, 1, 2, 0}}
	near := shapenodes.Shape{points = near_pts, faces = near_faces}
	defer shapenodes.shape_destroy(&near)

	both_pts := make([]shapenodes.Point3, 6)
	copy(both_pts[:3], far_pts)
	copy(both_pts[3:], near_pts)
	both_faces := make([]shapenodes.Face, 2)
	both_faces[0] = shapenodes.Face{count = 3, corner = {0, 1, 2, 0}}
	both_faces[1] = shapenodes.Face{count = 3, corner = {3, 4, 5, 0}}
	both := shapenodes.Shape{points = both_pts, faces = both_faces}
	defer shapenodes.shape_destroy(&both)

	fb_far := make([]u32, W * H)
	defer delete(fb_far)
	fb_near := make([]u32, W * H)
	defer delete(fb_near)
	fb_both := make([]u32, W * H)
	defer delete(fb_both)
	shape_w_paint(fb_far, SENTINEL)
	shape_w_paint(fb_near, SENTINEL)
	shape_w_paint(fb_both, SENTINEL)
	testing.expect(t, shapewindow.render_shape_preview(fb_far, W, H, rect, far, 0, 0, context.allocator), "far triangle renders")
	testing.expect(t, shapewindow.render_shape_preview(fb_near, W, H, rect, near, 0, 0, context.allocator), "near triangle renders")
	testing.expect(t, shapewindow.render_shape_preview(fb_both, W, H, rect, both, 0, 0, context.allocator), "both triangles render")
	cx := rect.x + rect.w / 2
	cy := rect.y + rect.h / 2
	far_color := fb_far[cy*W+cx]
	near_color := fb_near[cy*W+cx]
	both_color := fb_both[cy*W+cx]
	testing.expectf(t, far_color != near_color, "far and near faces get different shading: %08x vs %08x", far_color, near_color)
	testing.expectf(t, both_color == near_color, "near face hides far face at center: got %08x want near %08x (far %08x)", both_color, near_color, far_color)
}

@(test)
shapenodes_app_render_shape_preview_timing_1k_20k_100k_faces :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)

	W :: 200
	H :: 200
	fb := make([]u32, W * H)
	defer delete(fb)
	rect := ui.Rect{10, 10, 180, 180}
	checker := make([]u32, 256 * 256)
	defer delete(checker)
	for &px, i in checker do px = 0xffffff if (i / 32 + i / 256 / 32) % 2 == 0 else 0x804020

	Case :: struct {
		label:    string,
		cols:     int,
		rows:     int,
		faces:    int,
		bound_ms: f64,
	}
	cases := []Case{
		{"1,000", 40, 25, 1000, 250.0},
		{"20,000", 200, 100, 20000, 1000.0},
		{"100,000", 1000, 100, 100000, 3000.0},
	}
	for cs in cases {
		shape := shape_compute_ok(t, "grid", []TParam{
			pnum("width", 2), pnum("depth", 2), pnum("columns", f64(cs.cols)), pnum("rows", f64(cs.rows)),
		})
		testing.expectf(t, len(shape.faces) == cs.faces, "%s-face grid has %d faces", cs.label, len(shape.faces))
		// Warm up one render (also proves the big shape reaches shaded pixels).
		ok_warm := shapewindow.render_shape_preview(fb, W, H, rect, shape, -35, 20, context.allocator)
		testing.expect(t, ok_warm, "%s-face shape preview renders", cs.label)
		nonbg := 0
		for y in rect.y..<rect.y+rect.h {
			for x in rect.x..<rect.x+rect.w {
				if fb[y*W+x] != 0xffffff do nonbg += 1
			}
		}
		testing.expectf(t, nonbg > 0, "%s-face shape draws pixels: %d", cs.label, nonbg)

		for texture in ([2]shapenodes.Texture{{}, {checker, 256, 256}}) {
			durations: [3]f64
			for run in 0..<3 {
				sw := time.Stopwatch{}
				time.stopwatch_start(&sw)
				ok := shapewindow.render_shape_preview(fb, W, H, rect, shape, -35, 20, context.allocator, texture)
				durations[run] = time.duration_milliseconds(time.stopwatch_duration(sw))
				testing.expect(t, ok, "%s-face timed preview renders", cs.label)
			}
			// Sort three timings and use the median.
			for i in 1..<3 {
				key := durations[i]
				j := i - 1
				for j >= 0 && durations[j] > key {
					durations[j+1] = durations[j]
					j -= 1
				}
				durations[j+1] = key
			}
			median := durations[1]
			fmt.printfln("shape preview %s faces%s: median %.2f ms (runs %.2f, %.2f, %.2f ms)", cs.label, ", textured" if len(texture.pixels) > 0 else "", median, durations[0], durations[1], durations[2])
			testing.expectf(t, median < cs.bound_ms, "%s-face preview median %.2f ms is under %.0f ms", cs.label, median, cs.bound_ms)
		}
		shapenodes.shape_destroy(&shape)
	}
}

@(test)
shapenodes_app_shape_preview_view_drag_title_double_click_undo :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	if !shape_window_open_box_state(t, &s, fb, SHAPE_WINDOW_GRAPH_PATH) do return
	shapewindow.select_node_by_id(&s, "box1")
	app_settle_idle(t, &s, fb, 400, 500, 0.05)

	prect, pok := shapewindow.node_preview_screen_rect(&s, "box1")
	testing.expect(t, pok, "box node has a shape preview rect")
	testing.expectf(t, prect.w > 20 && prect.h > 20, "shape preview rect is usable: %v", prect)
	if !pok do return
	cx, cy := shape_window_center_of(prect)

	def_yaw, def_pitch := shapewindow.preview_view_get(&s, "box1")
	testing.expectf(t, def_yaw == shapewindow.DEFAULT_PREVIEW_YAW && def_pitch == shapewindow.DEFAULT_PREVIEW_PITCH,
		"new shape preview uses default view: (%v, %v)", def_yaw, def_pitch)

	node_before := shapenodes.graph_get_node(&s.graph, "box1")
	testing.expect(t, node_before != nil, "box node exists")
	node_x0 := node_before.x
	node_y0 := node_before.y
	json_before := shapenodes.graph_to_json(&s.graph)
	defer delete(json_before)
	saved_before := strings.clone(s.saved_json)
	defer delete(saved_before)
	hist_len_before := len(s.history.entries)
	hist_index_before := s.history.index
	hist_current_before := strings.clone(s.history.entries[s.history.index])
	defer delete(hist_current_before)
	dirty_before := s.dirty
	testing.expect(t, !dirty_before, "opened shape document starts clean")

	// Drag inside the preview: changes the view only, not position, graph, history or dirty state.
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx, mouse_y = cy, pressed = true, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.00)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx + 20, mouse_y = cy + 10, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.02)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx + 20, mouse_y = cy + 10, released = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.04)
	yaw_after, pitch_after := shapewindow.preview_view_get(&s, "box1")
	testing.expectf(t, math.abs(yaw_after - (def_yaw + 20 * shapewindow.PREVIEW_ROTATE_SPEED)) < 1e-6,
		"preview drag turns yaw: got %v want %v", yaw_after, def_yaw + 20 * shapewindow.PREVIEW_ROTATE_SPEED)
	testing.expectf(t, math.abs(pitch_after - (def_pitch + 10 * shapewindow.PREVIEW_ROTATE_SPEED)) < 1e-6,
		"preview drag turns pitch: got %v want %v", pitch_after, def_pitch + 10 * shapewindow.PREVIEW_ROTATE_SPEED)

	node_after := shapenodes.graph_get_node(&s.graph, "box1")
	testing.expect(t, node_after.x == node_x0 && node_after.y == node_y0, "preview drag does not move the node")
	json_after := shapenodes.graph_to_json(&s.graph)
	defer delete(json_after)
	testing.expect(t, json_after == json_before, "preview drag does not change graph JSON")
	testing.expect(t, s.dirty == dirty_before, "preview drag does not change dirty state")
	testing.expect(t, s.saved_json == saved_before, "preview drag does not change saved JSON")
	testing.expect_value(t, len(s.history.entries), hist_len_before)
	testing.expect_value(t, s.history.index, hist_index_before)
	testing.expect(t, s.history.entries[s.history.index] == hist_current_before, "preview drag does not add history")
	// Idle frames after a view drag do not redraw and keep the view.
	_ = app_settle_idle(t, &s, fb, 400, 500, 1.10)
	r_idle := shape_frame(&s, shapewindow.Input{mouse_x = 400, mouse_y = 500}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.20)
	testing.expect(t, !r_idle.redraw, "no redraw on idle with a static shape node")
	yaw_idle, pitch_idle := shapewindow.preview_view_get(&s, "box1")
	testing.expect(t, yaw_idle == yaw_after && pitch_idle == pitch_after, "view persists across idle frames")

	// Double click preview resets the view to default without touching graph/history/dirty.
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx, mouse_y = cy, pressed = true, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.00)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx, mouse_y = cy, released = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.02)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx, mouse_y = cy, pressed = true, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.15)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = cx, mouse_y = cy, released = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 2.17)
	res_yaw, res_pitch := shapewindow.preview_view_get(&s, "box1")
	testing.expectf(t, res_yaw == shapewindow.DEFAULT_PREVIEW_YAW && res_pitch == shapewindow.DEFAULT_PREVIEW_PITCH,
		"double click resets view to default: got (%v, %v)", res_yaw, res_pitch)
	node_after_dc := shapenodes.graph_get_node(&s.graph, "box1")
	testing.expect(t, node_after_dc.x == node_x0 && node_after_dc.y == node_y0, "double click does not move the node")
	testing.expect_value(t, len(s.history.entries), hist_len_before)
	testing.expect_value(t, s.history.index, hist_index_before)

	// Dragging the node title moves the node but not the view.
	shapewindow.preview_view_set(&s, "box1", 12.5, -7.5)
	nrect, nok := shapewindow.node_screen_rect(&s, "box1")
	testing.expect(t, nok, "box node screen rect exists")
	if nok {
		tx := f32(nrect.x) + f32(nrect.w) / 2.0
		ty := f32(nrect.y) + 12.0
		zoom_before := s.zoom
		_ = shape_frame(&s, shapewindow.Input{mouse_x = tx, mouse_y = ty, pressed = true, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 3.00)
		_ = shape_frame(&s, shapewindow.Input{mouse_x = tx + 30, mouse_y = ty + 20, held = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 3.02)
		_ = shape_frame(&s, shapewindow.Input{mouse_x = tx + 30, mouse_y = ty + 20, released = true}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 3.04)
		node_dragged := shapenodes.graph_get_node(&s.graph, "box1")
		want_dx := 30.0 / zoom_before
		want_dy := 20.0 / zoom_before
		testing.expectf(t, math.abs((node_dragged.x - node_x0) - want_dx) <= 0.21,
			"title drag moves node x by %.2f: got %.2f", want_dx, node_dragged.x - node_x0)
		testing.expectf(t, math.abs((node_dragged.y - node_y0) - want_dy) <= 0.21,
			"title drag moves node y by %.2f: got %.2f", want_dy, node_dragged.y - node_y0)
		testing.expect(t, s.dirty, "title drag marks the graph dirty")
		testing.expectf(t, len(s.history.entries) == hist_len_before + 1, "title drag commits one history entry")
		vy, vp := shapewindow.preview_view_get(&s, "box1")
		testing.expectf(t, vy == 12.5 && vp == -7.5, "title drag leaves preview view unchanged: (%v, %v)", vy, vp)
		dragged_x := node_dragged.x
		dragged_y := node_dragged.y

		// View survives undo and redo and is not part of graph JSON.
		shapewindow.do_undo(&s)
		undone := shapenodes.graph_get_node(&s.graph, "box1")
		testing.expect(t, undone.x == node_x0 && undone.y == node_y0, "undo restores node position")
		vy_undo, vp_undo := shapewindow.preview_view_get(&s, "box1")
		testing.expectf(t, vy_undo == 12.5 && vp_undo == -7.5, "preview view survives undo: (%v, %v)", vy_undo, vp_undo)
		shapewindow.do_redo(&s)
		redone := shapenodes.graph_get_node(&s.graph, "box1")
		testing.expectf(t, math.abs(redone.x - dragged_x) <= 1e-9 && math.abs(redone.y - dragged_y) <= 1e-9, "redo restores dragged position")
		vy_redo, vp_redo := shapewindow.preview_view_get(&s, "box1")
		testing.expectf(t, vy_redo == 12.5 && vp_redo == -7.5, "preview view survives redo: (%v, %v)", vy_redo, vp_redo)
		view_json := shapenodes.graph_to_json(&s.graph)
		defer delete(view_json)
		testing.expect(t, !strings.contains(view_json, "yaw") && !strings.contains(view_json, "pitch") && !strings.contains(view_json, "preview"),
			"preview view is not in graph JSON")
	}
}

@(test)
shapenodes_app_shape_save_button_and_dialog_writes_obj :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	if !shape_window_open_box_state(t, &s, fb, SHAPE_WINDOW_GRAPH_PATH) do return
	shapewindow.select_node_by_id(&s, "box1")
	app_settle_idle(t, &s, fb, 400, 500, 0.05)

	btn, btn_ok := shapewindow.settings_save_shape_rect(&s)
	testing.expect(t, btn_ok, "save shape button enabled for selected shape node")
	testing.expect(t, shapewindow.can_save_selected_shape(&s), "can_save_selected_shape true for box")

	// Clicking the button requests a shape save dialog (does not write a graph file).
	app_click_rect(t, &s, fb, btn, 1.0)
	kind, def_name, serial := shapewindow.dialog_request(&s)
	testing.expect(t, s.dialog_pending, "clicking Save shape requests a dialog")
	testing.expect_value(t, kind, shapewindow.Dialog_Kind.Save_Shape)
	testing.expectf(t, len(def_name) > 0, "shape save dialog has a default file name: %q", def_name)
	testing.expect(t, serial > 0, "shape save dialog has a serial")

	save_path := "tests_tmp_shape_window_save.obj"
	tmp_path := "tests_tmp_shape_window_save.obj.tmp"
	_ = os.remove(save_path)
	_ = os.remove(tmp_path)
	defer os.remove(save_path)
	defer os.remove(tmp_path)
	shapewindow.dialog_result(&s, .Save_Shape, save_path, false, "")
	testing.expect(t, file_exists_at(save_path), "Save shape dialog result writes the .obj file")
	testing.expect(t, !file_exists_at(tmp_path), "Save shape leaves no .tmp file")
	testing.expect(t, strings.contains(shapewindow.status_string(&s), "Saved"), "Save shape sets a saved status")

	shape_val, has_shape := shapenodes.engine_value(&s.engine, "box1")
	testing.expect(t, has_shape && shape_val.kind == .Shape, "box node has a shape value in the engine")
	if has_shape && shape_val.kind == .Shape {
		text, tok := file_text_at(save_path)
		testing.expect(t, tok, "saved shape file reads back")
		if tok {
			parsed := shape_obj_from_text(t, text)
			testing.expect(t, shape_window_preview_equal(parsed, shape_val.shape), "saved OBJ matches the node's shape")
			shapenodes.shape_destroy(&parsed)
			delete(text)
		}
	}

	// Cancel is safe and writes nothing.
	cancel_path := "tests_tmp_shape_window_cancel.obj"
	cancel_tmp := "tests_tmp_shape_window_cancel.obj.tmp"
	_ = os.remove(cancel_path)
	_ = os.remove(cancel_tmp)
	defer os.remove(cancel_path)
	defer os.remove(cancel_tmp)
	testing.expect(t, shapewindow.save_shape_action(&s), "save shape action requests dialog again")
	kind, _, _ = shapewindow.dialog_request(&s)
	testing.expect_value(t, kind, shapewindow.Dialog_Kind.Save_Shape)
	shapewindow.dialog_result(&s, .Save_Shape, cancel_path, true, "")
	testing.expect(t, !file_exists_at(cancel_path) && !file_exists_at(cancel_tmp), "cancelled shape save writes nothing")
	testing.expect(t, strings.contains(shapewindow.status_string(&s), "Canceled"), "cancelled shape save sets Canceled status")

	// A dialog failure is reported plainly and writes nothing.
	fail_path := "tests_tmp_shape_window_fail.obj"
	fail_tmp := "tests_tmp_shape_window_fail.obj.tmp"
	_ = os.remove(fail_path)
	_ = os.remove(fail_tmp)
	defer os.remove(fail_path)
	defer os.remove(fail_tmp)
	testing.expect(t, shapewindow.save_shape_action(&s), "save shape action requests dialog for failure path")
	shapewindow.dialog_result(&s, .Save_Shape, fail_path, false, "disk is full")
	testing.expect(t, !file_exists_at(fail_path) && !file_exists_at(fail_tmp), "failed dialog writes nothing")
	testing.expectf(t, strings.contains(shapewindow.status_string(&s), "disk is full"), "dialog failure status is plain: %q", shapewindow.status_string(&s))
	testing.expect(t, s.status_is_error, "dialog failure status is an error")

	// A write failure inside shape_save_obj also reports safely through dialog_result.
	missing_path := "tests_tmp_shape_missing_window_dir/out.obj"
	missing_tmp := "tests_tmp_shape_missing_window_dir/out.obj.tmp"
	_ = os.remove(missing_tmp)
	testing.expect(t, shapewindow.save_shape_action(&s), "save shape action requests dialog for missing dir")
	shapewindow.dialog_result(&s, .Save_Shape, missing_path, false, "")
	testing.expect(t, s.status_is_error, "shape write failure sets an error status")
	testing.expectf(t, strings.contains(shapewindow.status_string(&s), "write"), "shape write failure status is plain: %q", shapewindow.status_string(&s))
	testing.expect(t, !file_exists_at(missing_path) && !file_exists_at(missing_tmp), "shape write failure leaves no file or temp")

	// Save shape button/action only applies to a selected node with a shape value.
	shapewindow.clear_selection(&s)
	testing.expect(t, !shapewindow.can_save_selected_shape(&s), "no selection cannot save a shape")
	_, btn_none := shapewindow.settings_save_shape_rect(&s)
	testing.expect(t, !btn_none, "save shape button disabled without selection")
	testing.expect(t, !shapewindow.save_shape_action(&s), "save shape action refused without selection")
	_ = shape_frame(&s, shapewindow.Input{mouse_x = 400, mouse_y = 500}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 1.20)
	app_click_rect(t, &s, fb, btn, 1.22)
	testing.expect(t, !s.dialog_pending, "disabled Save shape button does nothing")

	raw_num, num_ok := shapewindow.add_node(&s, "number")
	testing.expect(t, num_ok, "add a number node")
	num_id := strings.clone(raw_num)
	defer delete(num_id)
	testing.expect(t, !shapewindow.can_save_selected_shape(&s), "selected number node cannot save a shape")
	_, btn_num := shapewindow.settings_save_shape_rect(&s)
	testing.expect(t, !btn_num, "save shape button disabled for number node")
	testing.expect(t, !shapewindow.save_shape_action(&s), "save shape action refused for number node")
	app_click_rect(t, &s, fb, btn, 1.30)
	testing.expect(t, !s.dialog_pending, "disabled Save shape button with number selected does nothing")

	// Selecting the Output node (which also gives a shape) enables Save shape again.
	shapewindow.select_node_by_id(&s, "output1")
	app_settle_idle(t, &s, fb, 400, 500, 1.40)
	testing.expect(t, shapewindow.can_save_selected_shape(&s), "selected Output node with a shape can save")
	_, btn_out := shapewindow.settings_save_shape_rect(&s)
	testing.expect(t, btn_out, "save shape button enabled for Output shape node")
}

@(test)
shapenodes_app_shape_legend_wire_colors_output_preview_and_idle :: proc(t: ^testing.T) {
	sync.guard(&PANEL_TEST_LOCK)
	s := shape_empty_state()
	defer shapewindow.state_destroy(&s)
	fb := app_make_fb()
	defer delete(fb)
	if !shape_window_open_box_state(t, &s, fb, SHAPE_WINDOW_GRAPH_PATH) do return

	// Four wire types, each with its own colour.
	types := [4]shapenodes.Type{.Number, .Boolean, .Shape, .Any}
	seen_colors := make(map[u32]bool)
	defer delete(seen_colors)
	for ttype in types {
		c := s.paint.port[ttype]
		testing.expectf(t, !seen_colors[c], "wire colour for %v is unique: %08x", ttype, c)
		seen_colors[c] = true
	}
	testing.expect_value(t, shapewindow.port_type_label(.Shape), "shape")

	// Frame draw includes the legend swatch for shape plus all other types.
	shapewindow.select_node_by_id(&s, "box1")
	r_draw := shape_frame(&s, shapewindow.Input{mouse_x = 400, mouse_y = 500}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.30)
	testing.expect(t, r_draw.redraw, "selection change redraws frame with legend")
	for ttype, i in types {
		y := shapewindow.LEGEND_PANEL_Y + 30 + i * 15
		px := fb[(y + 3) * shapewindow.WINDOW_W + (shapewindow.RIGHT_X + 16)]
		testing.expectf(t, px == s.paint.port_on_panel[ttype], "legend swatch %d (%v): got %08x want %08x", i, ttype, px, s.paint.port_on_panel[ttype])
	}

	// The real window frame renders the box preview inside its preview rect.
	prect, pok := shapewindow.node_preview_screen_rect(&s, "box1")
	testing.expect(t, pok, "box preview rect exists in frame")
	if pok {
		nonbg := 0
		for y in prect.y..<prect.y+prect.h {
			for x in prect.x..<prect.x+prect.w {
				if x >= 0 && x < shapewindow.WINDOW_W && y >= 0 && y < shapewindow.WINDOW_H {
					if fb[y*shapewindow.WINDOW_W+x] != s.paint.canvas do nonbg += 1
				}
			}
		}
		testing.expectf(t, nonbg > 0, "window frame draws shaded shape pixels in the preview: %d", nonbg)
	}

	// Output node preview is larger than a normal shape node preview.
	shapewindow.preview_view_set(&s, "box1", -35, 20)
	_ = shape_frame(&s, shapewindow.Input{mouse_x = 400, mouse_y = 500}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.32)
	box_prect, box_pok := shapewindow.node_preview_screen_rect(&s, "box1")
	out_prect, out_pok := shapewindow.node_preview_screen_rect(&s, "output1")
	testing.expect(t, box_pok && out_pok, "both box and output have shape previews")
	if box_pok && out_pok {
		testing.expectf(t, out_prect.w > box_prect.w && out_prect.h > box_prect.h,
			"output preview is larger than normal preview: output %v vs box %v", out_prect, box_prect)
		testing.expectf(t, out_prect.w * out_prect.h > box_prect.w * box_prect.h, "output preview area is larger")
	}

	// No redraw on idle with shape nodes, even as time passes (the box is not time dependent).
	app_settle_idle(t, &s, fb, 400, 500, 0.50)
	r1 := shape_frame(&s, shapewindow.Input{mouse_x = 400, mouse_y = 500}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 0.52)
	testing.expect(t, !r1.redraw, "idle frame with shape nodes does not redraw")
	time_before := s.time
	r2 := shape_frame(&s, shapewindow.Input{mouse_x = 400, mouse_y = 500}, fb, shapewindow.WINDOW_W, shapewindow.WINDOW_H, 5.0)
	testing.expect(t, !r2.redraw, "time passing with only static shape nodes does not redraw")
	testing.expect_value(t, s.time, time_before)
}

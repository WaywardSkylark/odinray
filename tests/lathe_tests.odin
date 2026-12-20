// SPDX-License-Identifier: GPL-2.0-or-later
// Add > Lathe: an outline spun into a closed mesh, the starters, and the drawer's pad and buttons.
package tests

import "core:math/linalg"
import "core:sync"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:ui"

// Every edge used by exactly two faces (closed), every face of some area, and the faces looking
// outwards (a positive enclosed volume).
@(private = "file")
check_solid :: proc(t: ^testing.T, m: ^scene.Mesh, what: string) {
	edges := make(map[[2]u32]int, context.temp_allocator)
	volume := f32(0)
	for f, fi in m.faces {
		first, count := int(f.first), int(f.count)
		area := scene.Vec3{}
		p0 := m.positions[m.corners[first].vertex]
		for k in 0 ..< count {
			a := m.corners[first + k].vertex
			b := m.corners[first + (k + 1) % count].vertex
			edges[{min(a, b), max(a, b)}] += 1
			if k >= 1 && k + 1 < count {
				p1, p2 := m.positions[a], m.positions[b]
				area += linalg.cross(p1 - p0, p2 - p0)
				volume += linalg.dot(p0, linalg.cross(p1, p2)) / 6
			}
		}
		testing.expectf(t, linalg.length(area) > 1e-6, "%s: face %d has no area", what, fi)
	}
	open := 0
	for _, n in edges do if n != 2 do open += 1
	testing.expectf(t, open == 0, "%s: %d edges are not shared by exactly two faces", what, open)
	testing.expectf(t, volume > 0, "%s: faces look outwards (volume %v)", what, volume)
}

@(test)
lathe_outline_spins_into_a_closed_mesh :: proc(t: ^testing.T) {
	// Both ends on the axis: one point each, a fan of triangles at each end, quads between.
	m, ok := scene.mesh_lathe({{0, 0}, {1, 0}, {1, 1}, {0, 1}}, 8)
	defer scene.mesh_destroy(&m)
	testing.expect(t, ok, "a closed outline makes a mesh")
	testing.expectf(t, len(m.positions) == 1 + 8 + 8 + 1 && len(m.faces) == 8 + 8 + 8, "18 points and 24 faces, got %d and %d", len(m.positions), len(m.faces))
	check_solid(t, &m, "can")

	// Ends off the axis get flat caps.
	tube, tube_ok := scene.mesh_lathe({{1, 0}, {1, 2}}, 6)
	defer scene.mesh_destroy(&tube)
	testing.expectf(t, tube_ok && len(tube.positions) == 12 && len(tube.faces) == 6 + 2, "a capped tube: 12 points, 8 faces, got %d %d", len(tube.positions), len(tube.faces))
	check_solid(t, &tube, "tube")

	// Drawn top to bottom, with a repeated point, a point just off the axis and two axis points
	// in a row: the same solid as the clean outline.
	messy, messy_ok := scene.mesh_lathe({{0, 1}, {0, 1}, {0.005, 1}, {1, 1}, {1, 1}, {1, 0}, {0, 0}, {0, 0}}, 8)
	defer scene.mesh_destroy(&messy)
	testing.expectf(t, messy_ok && len(messy.positions) == 18 && len(messy.faces) == 24, "cleaned to the can, got %d %d", len(messy.positions), len(messy.faces))
	check_solid(t, &messy, "messy can")

	_, one := scene.mesh_lathe({{1, 0}}, 8)
	testing.expect(t, !one, "one point makes nothing")
	_, axis := scene.mesh_lathe({{0, 0}, {0, 2}}, 8)
	testing.expect(t, !axis, "an outline all on the axis makes nothing")
}

@(test)
lathe_starters_are_valid_solids :: proc(t: ^testing.T) {
	for st in app.LATHE_STARTERS {
		for sides in app.LATHE_SIDES {
			m, ok := scene.mesh_lathe(st.outline, sides)
			testing.expectf(t, ok, "%s with %d sides makes a mesh", st.name, sides)
			if ok do check_solid(t, &m, st.name)
			scene.mesh_destroy(&m)
		}
	}
}

@(private = "file")
lathe_click :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, sel: scene.Node_ID, x, y: int, drag_to: [2]int = {-1, -1}) -> scene.Node_ID {
	sel := sel
	c.pointer = ui.Pointer{x = x, y = y, down = true, pressed = true}
	c.modal = false
	sel = app.draw_panel(c, s, h, sel)
	if drag_to.x >= 0 {
		c.pointer = ui.Pointer{x = drag_to.x, y = drag_to.y, down = true}
		c.modal = false
		sel = app.draw_panel(c, s, h, sel)
	}
	c.pointer = ui.Pointer{x = drag_to.x if drag_to.x >= 0 else x, y = drag_to.y if drag_to.x >= 0 else y, released = true}
	c.modal = false
	sel = app.draw_panel(c, s, h, sel)
	c.pointer = ui.Pointer{x = -1, y = -1}
	return app.draw_panel(c, s, h, sel)
}

@(test)
lathe_drawer_draws_drags_removes_and_makes_one_undo_step :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // the panels are program-wide: one panel test at a time
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	s.camera = scene.Camera{target = {2, 0, -1}, yaw = 0.5, pitch = 0.4, distance = 8, fov_y = 0.8}
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	old_tab := app.panel_tab
	defer {
		app.panel_tab = old_tab
		app.lathe_close()
		delete(app.lathe.points)
		app.lathe.points = nil
	}
	app.panel_tab = panellayout.TAB_ADD
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	pad := ui.Rect{X, app.LATHE_PAD_Y, W, app.LATHE_PAD_H}

	// Add > Lathe... opens the lathe with the vase to start from.
	sel := lathe_click(&c, &s, &h, 0, X + 10, panellayout.ADD_PLAYER_Y + 5 * panellayout.ADD_ROW_STEP + 9)
	testing.expect(t, app.lathe.on && len(app.lathe.points) == len(app.LATHE_STARTERS[0].outline), "Lathe... opens it with the vase")
	testing.expectf(t, app.lathe.at == {2, 0, -1}, "it will land at the camera target, on the ground, got %v", app.lathe.at)

	// Pawn replaces the outline.
	third := (W - 4) / 3
	sel = lathe_click(&c, &s, &h, sel, X + 2 * (third + 2) + 5, panellayout.CONTENT_Y + 9)
	testing.expect(t, len(app.lathe.points) == len(app.LATHE_STARTERS[2].outline), "Pawn replaces the outline")

	// A click on empty pad adds a point at the end; near the axis it lands on it.
	n := len(app.lathe.points)
	x, y := app.lathe_to_pad(pad, {2, 1})
	sel = lathe_click(&c, &s, &h, sel, x, y)
	testing.expectf(t, len(app.lathe.points) == n + 1 && linalg.length(app.lathe.points[n] - {2, 1}) < 0.02, "a new point at (2, 1), got %v", app.lathe.points[n])
	testing.expect(t, app.lathe.picked == n, "and it is picked")
	ax, ay := app.lathe_to_pad(pad, {0, 0.5})
	sel = lathe_click(&c, &s, &h, sel, ax + 1, ay)
	testing.expectf(t, app.lathe.points[n + 1].x == 0, "a point dropped by the axis sits on it, got %v", app.lathe.points[n + 1])

	// Dragging a point moves it, and only it.
	x, y = app.lathe_to_pad(pad, app.lathe.points[1])
	tx, ty := app.lathe_to_pad(pad, {1.2, 0.5})
	sel = lathe_click(&c, &s, &h, sel, x, y, {tx, ty})
	testing.expectf(t, len(app.lathe.points) == n + 2 && linalg.length(app.lathe.points[1] - {1.2, 0.5}) < 0.02, "the second point dragged to (1.2, 0.5), got %v", app.lathe.points[1])

	// Remove point takes the picked one out.
	sel = lathe_click(&c, &s, &h, sel, X + 5, app.LATHE_ROWS_Y + 9)
	testing.expect(t, len(app.lathe.points) == n + 1 && app.lathe.points[1] != {1.2, 0.5}, "Remove point takes the picked point out")

	// The preview draws the spun wire into the picture.
	view := raster.Target{w = 160, h = 90, color = make([]u32, 160 * 90), depth = make([]f32, 160 * 90)}
	defer { delete(view.color); delete(view.depth) }
	app.lathe_overlay(&view, &s)
	wire := 0
	for p in view.color do if p == app.LATHE_WIRE do wire += 1
	testing.expectf(t, wire > 20, "the preview draws the wire, %d pixels", wire)

	// Done makes one Lathe mesh at the target, standing on the ground, as one undo step.
	before := len(s.nodes)
	at := h.at
	sel = lathe_click(&c, &s, &h, sel, X + 5, app.LATHE_ROWS_Y + 22 + 9)
	node := scene.find_node(&s, sel)
	testing.expect(t, node != nil && node.name == "Lathe" && len(s.nodes) == before + 1, "Done makes a Lathe node and selects it")
	testing.expect(t, !app.lathe.on, "and leaves the lathe")
	if node != nil {
		r, is_mesh := app.mesh_ref_of(node)
		testing.expect(t, is_mesh && scene.find_mesh(&s, r.mesh) != nil, "an editable mesh")
		testing.expectf(t, node.xform.position == {2, 0, -1}, "at the camera target on the ground, got %v", node.xform.position)
	}
	testing.expectf(t, h.at == at + 1, "one undo step, history %d -> %d", at, h.at)
	testing.expect(t, scene.undo(&s, &h) && scene.find_node(&s, sel).hidden, "one undo takes it away")

	// Esc leaves without making anything.
	sel = lathe_click(&c, &s, &h, 0, X + 10, panellayout.ADD_PLAYER_Y + 5 * panellayout.ADD_ROW_STEP + 9)
	testing.expect(t, app.lathe.on, "open again")
	count := len(s.nodes)
	c.text_input.cancel = true
	sel = app.draw_panel(&c, &s, &h, sel)
	c.text_input = {}
	testing.expect(t, !app.lathe.on && len(s.nodes) == count, "Esc leaves, nothing made")
}

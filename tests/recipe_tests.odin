// SPDX-License-Identifier: GPL-2.0-or-later
// Build: copies, smoothing, pipes and springs whose numbers stay with the model until it is edited
// by hand; undo, saving with the scene, the model formats, and the drawer itself.
package tests

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:meshio"
import "src:panellayout"
import "src:scene"
import "src:scenefile"
import "src:ui"

// How much a closed mesh holds (positive when its faces look outwards), and how many of its edges
// are not shared by exactly two faces.
@(private = "file")
solid :: proc(m: scene.Mesh) -> (volume: f32, open: int) {
	edges := make(map[[2]u32]int, context.temp_allocator)
	for f in m.faces {
		p0 := m.positions[m.corners[f.first].vertex]
		for k in 0 ..< f.count {
			a, b := m.corners[f.first + k].vertex, m.corners[f.first + (k + 1) % f.count].vertex
			edges[{min(a, b), max(a, b)}] += 1
			volume += linalg.dot(p0, linalg.cross(m.positions[a], m.positions[b])) / 6
		}
	}
	for _, n in edges do if n != 2 do open += 1
	return
}

// A scene with one pillar, 0.4 wide and 2 tall, already a mesh.
@(private = "file")
pillar_scene :: proc(s: ^scene.Scene) -> (node: scene.Node_ID, mesh: scene.Mesh_ID) {
	mesh = scene.add_mesh(s, scene.mesh_box({0.4, 2, 0.4}))
	material := scene.add_material(s, {color = {0.8, 0.8, 0.8}, roughness = 1})
	return scene.add_node(s, "Pillar", scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = mesh})), {}, material), mesh
}

@(test)
twelve_pillars_round_a_circle_change_count_and_radius :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	_, id := pillar_scene(&s)
	testing.expect_value(t, scene.recipe_start(&s, &h, id, .Circle), "")
	testing.expect_value(t, scene.recipe_change(&s, &h, id, {12, 5, 0, 360, 0}), "")
	m := scene.find_mesh(&s, id)
	check :: proc(t: ^testing.T, m: ^scene.Mesh, count: int, radius: f32) {
		testing.expectf(t, len(m.positions) == 8 * count && len(m.faces) == 6 * count, "%d pillars, got %d points", count, len(m.positions))
		volume, open := solid(m^)
		testing.expectf(t, open == 0 && abs(volume - 0.32 * f32(count)) < 0.01, "whole pillars facing outwards: %v, %d open edges", volume, open)
		for i in 0 ..< len(m.positions) / 8 {
			mid: scene.Vec3
			for p in m.positions[i * 8:][:8] do mid += p / 8
			testing.expectf(t, abs(linalg.length(mid) - radius) < 1e-3, "pillar %d stands %v from the middle, not %v", i, linalg.length(mid), radius)
		}
	}
	check(t, m, 12, 5)
	at := h.at
	// A drag of two numbers in many small moves: one undo step.
	for i in 1 ..= 10 do scene.recipe_change(&s, &h, id, {f32(12 + i), 5 + f32(i) / 2, 0, 360, 0}, dragging = i > 1)
	check(t, m, 22, 10)
	testing.expect_value(t, h.at, at + 1)
	testing.expect(t, scene.undo(&s, &h) && scene.recipe_live(m), "undo")
	check(t, m, 12, 5)
	testing.expect(t, scene.redo(&s, &h) && scene.recipe_live(m), "redo")
	check(t, m, 22, 10)

	// Row and Grid take the ring's place on the one pillar.
	testing.expect_value(t, scene.recipe_start(&s, &h, id, .Grid), "")
	testing.expect_value(t, len(m.positions), 8 * 9)
	testing.expect_value(t, scene.recipe_start(&s, &h, id, .Row), "")
	testing.expect_value(t, len(m.positions), 8 * 4)
	// Kept as it is, a ring copies the whole row.
	scene.recipe_keep(&s, &h, id)
	testing.expect_value(t, scene.recipe_start(&s, &h, id, .Circle), "")
	testing.expect_value(t, len(m.positions), 8 * 4 * 8)

	// A rising arc has a copy at each end: spiral stairs.
	scene.recipe_keep(&s, &h, id)
	for scene.undo(&s, &h) {}
	testing.expect(t, m.recipe.kind == .None && len(m.positions) == 8, "undone to the one pillar")
	scene.recipe_start(&s, &h, id, .Circle)
	scene.recipe_change(&s, &h, id, {5, 2, 0.5, 180, 0})
	last: scene.Vec3
	for p in m.positions[32:] do last += p / 8
	testing.expectf(t, linalg.length(last - {-2, 2, 0}) < 1e-3, "the fifth is half way round and 2 up, got %v", last)
}

@(test)
a_smoothed_cube_is_round_and_stays_editable :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	m := scene.find_mesh(&s, id)
	testing.expect_value(t, scene.recipe_start(&s, &h, id, .Smooth), "")
	for level in ([4]int{3, 1, 2, 3}) {
		testing.expect_value(t, scene.recipe_change(&s, &h, id, {f32(level), 0, 0, 0, 0}), "")
		testing.expect_value(t, len(m.faces), 6 << (2 * uint(level)))
	}
	low, high := f32(100), f32(0)
	for p in m.positions do low, high = min(low, linalg.length(p)), max(high, linalg.length(p))
	testing.expectf(t, high / low < 1.15, "round: the points are %v to %v from the middle", low, high)
	for f in m.faces do testing.expect(t, f.smooth)

	// Split into a corner of its own for each face, as glTF has them, it still comes out whole.
	split: scene.Mesh
	append(&split.groups, strings.clone("box"))
	box := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&box)
	for f in box.faces {
		face: [4]u32
		for &v, k in face {
			v = u32(len(split.positions))
			append(&split.positions, box.positions[box.corners[f.first + u32(k)].vertex])
		}
		scene.mesh_add_face(&split, face[:])
	}
	split_id := scene.add_mesh(&s, split)
	scene.recipe_start(&s, &h, split_id, .Smooth)
	_, open := solid(scene.find_mesh(&s, split_id)^)
	testing.expect_value(t, open, 0)
	// Too many faces is refused, and the model stays.
	big := scene.Recipe{kind = .Row, values = {200, 1, 0, 0, 0}}
	resize(&big.corners, 5000)
	defer scene.recipe_destroy(&big)
	_, message := scene.recipe_build(big)
	testing.expect_value(t, message, scene.RECIPE_TOO_BIG)
}

@(test)
points_become_a_tube_a_ribbon_and_a_spring :: proc(t: ^testing.T) {
	path := []scene.Vec3{{0, 0, 0}, {0, 0, 0}, {4, 0, 0}, {4, 0, 3}, {4, 5, 3}}   // two right angles, one straight up
	build :: proc(kind: scene.Recipe_Kind, values: [scene.RECIPE_VALUES]f32, points: []scene.Vec3) -> (scene.Mesh, string) {
		r := scene.Recipe{kind = kind, values = values}
		append(&r.points, ..points)
		defer scene.recipe_destroy(&r)
		return scene.recipe_build(r)
	}
	// Mitred bends keep a square tube's width: its volume is its way through the middle times its face.
	square, _ := build(.Pipe, {math.SQRT_TWO, 4, 1, 0, 0}, path)
	defer scene.mesh_destroy(&square)
	volume, open := solid(square)
	testing.expectf(t, open == 0 && abs(volume - 12) < 0.01, "a square tube 12 long holds 12, got %v, %d open edges", volume, open)
	ribbon, _ := build(.Pipe, {2, 8, 0.5, 1, 0}, path[1:4])
	defer scene.mesh_destroy(&ribbon)
	volume, open = solid(ribbon)
	testing.expectf(t, open == 0 && abs(volume - 7) < 0.01, "a ribbon 2 by 0.5, 7 long, holds 7, got %v, %d open edges", volume, open)
	for p in ribbon.positions do testing.expectf(t, abs(abs(p.y) - 0.25) < 1e-4, "the ribbon lies flat, got %v", p)
	curved, _ := build(.Pipe, {0.2, 12, 1, 0, 1}, path)
	defer scene.mesh_destroy(&curved)
	volume, open = solid(curved)
	testing.expectf(t, open == 0 && volume > 0, "a curved tube is whole, %v, %d open edges", volume, open)
	hairpin, _ := build(.Pipe, {0.2, 8, 1, 0, 0}, {{0, 0, 0}, {3, 0, 0}, {0, 0, 0}})
	defer scene.mesh_destroy(&hairpin)
	for p in hairpin.positions do testing.expectf(t, linalg.length(p) < 4, "straight back on itself: no spike, got %v", p)

	spring, _ := build(.Spring, {5, 0.6, 2, 0.16, 8}, {})
	defer scene.mesh_destroy(&spring)
	volume, open = solid(spring)
	// The wire's length times its eight-sided face.
	wire := math.sqrt(math.pow(5 * math.TAU * f32(0.6), 2) + 4) * 4 * math.sin(f32(math.TAU) / 8) * 0.08 * 0.08
	testing.expectf(t, open == 0 && abs(volume - wire) < 0.02 * wire, "a spring holds %v, got %v, %d open edges", wire, volume, open)
	none, message := build(.Pipe, {0.4, 8, 1, 0, 1}, path[:2])
	testing.expect(t, message != "" && len(none.faces) == 0, "two points in one place make nothing")
}

@(test)
a_hand_edit_fixes_the_numbers_and_undo_frees_them :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	_, id := pillar_scene(&s)
	scene.recipe_start(&s, &h, id, .Circle)
	m := scene.find_mesh(&s, id)
	testing.expect(t, scene.recipe_live(m))
	scene.move_mesh_points(&s, &h, id, {3}, {{9, 9, 9}})
	testing.expect(t, !scene.recipe_live(m), "a moved point ends the recipe")
	testing.expect(t, scene.recipe_change(&s, &h, id, {3, 1, 0, 360, 0}) != "" && m.positions[3] == {9, 9, 9}, "a change is refused, the edit kept")
	testing.expect(t, scene.undo(&s, &h) && scene.recipe_live(m), "undo brings it back")
	testing.expect_value(t, scene.recipe_change(&s, &h, id, {3, 1, 0, 360, 0}), "")
	testing.expect_value(t, len(m.positions), 24)
	scene.move_mesh_points(&s, &h, id, {3}, {{9, 9, 9}})
	scene.recipe_start(&s, &h, id, .Row)
	testing.expect_value(t, len(m.positions), 4 * 24)   // built on as it was edited
}

@(test)
a_recipe_is_saved_with_its_scene_and_never_undoes_another_programs_edit :: proc(t: ^testing.T) {
	for glb in ([2]bool{false, true}) {
		s: scene.Scene
		defer scene.destroy(&s)
		h: scene.History
		defer scene.history_destroy(&h)
		s.camera = {distance = 5, fov_y = 0.8}
		_, id := pillar_scene(&s)
		m := scene.find_mesh(&s, id)
		append(&m.groups, strings.clone("top"))
		m.faces[3].group = 1   // two groups whose faces take turns
		scene.recipe_start(&s, &h, id, .Circle)
		scene.recipe_change(&s, &h, id, {7, 1.7, 0.3, 200, 0})
		path := test_temp_path(t, "ring.odinray")
		file := test_temp_path(t, "ring-mesh1.glb" if glb else "ring-mesh1.obj")
		if glb {
			delete(m.source)
			m.source = strings.clone(file)
			m.saved = 0
		}
		testing.expect(t, meshio.save_scene_meshes(&s, path), "the model is written")
		testing.expectf(t, same_path(m.source, file), "in its own file: %s", m.source)
		text := scenefile.write(&s, context.temp_allocator)

		back: scene.Scene
		defer scene.destroy(&back)
		ok, message := scenefile.read(text, &back)
		testing.expectf(t, ok, "opens: %s", message)
		b_id := scene.Mesh_ID(len(back.meshes))
		b_now := scene.find_mesh(&back, b_id)
		testing.expectf(t, b_now != nil && scene.recipe_live(b_now), "%s: its numbers can still be changed", file)
		if b_now == nil do continue
		h2: scene.History
		defer scene.history_destroy(&h2)
		testing.expect_value(t, scene.recipe_change(&back, &h2, b_id, {12, 5, 0, 360, 0}), "")
		testing.expect(t, len(b_now.positions) == 96 && len(b_now.faces) == 72 && len(b_now.groups) == 2, "twelve whole pillars")

		// The same file with one point moved elsewhere: the file wins.
		moved := scene.mesh_clone(m^)
		defer scene.mesh_destroy(&moved)
		moved.positions[5].x += 0.5
		moved.recipe.checked, moved.recipe.live = moved.version + 1, true   // written as if nothing had changed
		testing.expect(t, meshio.save_mesh(file, moved), "written again")
		edited, _, _ := meshio.load_mesh(file)
		defer scene.mesh_destroy(&edited)
		testing.expect(t, len(edited.faces) > 0 && edited.recipe.kind == .None, "an edit made elsewhere is kept, the numbers are not")
	}
	// A damaged recipe is left out; the model still opens.
	for bad in ([]string{"{", "[]", `{"kind":"Circle"}`, `{"kind":"Circle","values":[1,2,3,4,5],"points":[0,0,0],"corners":[9,0,0],"faces":[3,0,0]}`,
		`{"kind":"Circle","values":[1,2,3,4,5],"points":[0,0,0],"corners":[0,0,0],"faces":[99,0,0]}`}) {
		m, ok, _ := meshio.read_obj(fmt.tprintf("%s%s\nv 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n", meshio.OBJ_RECIPE, bad))
		defer scene.mesh_destroy(&m)
		testing.expectf(t, ok && m.recipe.kind == .None, "%s", bad)
	}
}

@(test)
built_models_go_into_every_model_format :: proc(t: ^testing.T) {
	recipes := [?]struct { name: string, kind: scene.Recipe_Kind, values: [scene.RECIPE_VALUES]f32 }{
		{"pillars", .Circle, {12, 5, 0, 360, 0}}, {"round", .Smooth, {2, 0, 0, 0, 0}}, {"spring", .Spring, {2, 0.6, 2, 0.16, 6}},
	}
	for c in recipes {
		m := scene.mesh_box({0.4, 2, 0.4})
		defer scene.mesh_destroy(&m)
		r := scene.Recipe{kind = c.kind, values = c.values}
		append(&r.points, ..m.positions[:])
		append(&r.corners, ..m.corners[:])
		append(&r.faces, ..m.faces[:])
		testing.expect_value(t, scene.recipe_apply(&m, r), "")
		triangles := len(scene.mesh_triangles(m, context.temp_allocator)) / 3
		for ending in ([5]string{"obj", "glb", "md2", "md3", "mdl"}) {
			path := test_temp_path(t, fmt.tprintf("%s.%s", c.name, ending))
			testing.expectf(t, meshio.save_mesh(path, m), "%s: saves", path)
			back, ok, message := meshio.load_mesh(path)
			defer scene.mesh_destroy(&back)
			got := len(scene.mesh_triangles(back, context.temp_allocator)) / 3
			testing.expectf(t, ok && got == triangles, "%s: %d triangles, got %d %s", path, triangles, got, message)
			os.remove(path)
		}
	}
}

@(test)
build_drawer_makes_changes_and_draws :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	s.camera = scene.Camera{target = {2, 0, -1}, yaw = 0.5, pitch = 0.4, distance = 8, fov_y = 0.8}
	material := scene.add_material(&s, {color = {0.8, 0.8, 0.8}, roughness = 1})
	box := scene.add_node(&s, "Box", scene.Node_Kind(scene.Shape(scene.Box{size = {1, 1, 1}})), {}, material)
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	old_tab := app.panel_tab
	defer { app.panel_tab = old_tab; app.build_close() }
	// Press at a place, drag through others with the button held, and let go.
	press :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, sel: scene.Node_ID, x, y: int, through: ..[2]int) -> scene.Node_ID {
		sel := sel
		at := [2]int{x, y}
		c.pointer = {x = x, y = y, down = true, pressed = true}
		c.modal = false
		sel = app.draw_panel(c, s, h, sel)
		for p in through {
			at = p
			c.pointer = {x = p.x, y = p.y, down = true}
			c.modal = false
			sel = app.draw_panel(c, s, h, sel)
		}
		c.pointer = {x = at.x, y = at.y, released = true}
		c.modal = false
		sel = app.draw_panel(c, s, h, sel)
		c.pointer = {x = -1, y = -1}
		return app.draw_panel(c, s, h, sel)
	}
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	testing.expect(t, app.BUILD_END_Y + 18 <= 360 - panellayout.TRAY_H, "the drawer fits the smallest window")
	testing.expect(t, app.BUILD_PIPE_ROWS_Y + 4 * app.BUILD_ROW <= app.BUILD_END_Y, "a pipe's rows clear the last one")

	wide := 0
	for kind, i in app.BUILD_KINDS {
		name, _ := fmt.enum_value_to_string(kind)
		testing.expectf(t, ui.display_width(name) <= app.BUILD_KIND_W[i] - 6, "%s stands clear of its button's edges: %d in %d", name, ui.display_width(name), app.BUILD_KIND_W[i])
		wide += app.BUILD_KIND_W[i]
	}
	testing.expect_value(t, wide, W)

	// From Shape: a plain box becomes a ring of boxes in one undo step.
	app.panel_tab = panellayout.TAB_SHAPE
	sel := press(&c, &s, &h, box, X + W - 10, panellayout.LOOK_Y + 6)
	testing.expect(t, app.build.on, "Build... opens it")
	sel = press(&c, &s, &h, sel, X + app.BUILD_KIND_W[0] + 8, app.BUILD_KIND_Y + 9)
	testing.expect_value(t, h.at, 2)   // the box made a mesh, and the ring, joined
	ref, is_mesh := app.mesh_ref_of(scene.find_node(&s, sel))
	testing.expect(t, is_mesh)
	m := scene.find_mesh(&s, ref.mesh)
	if m == nil do return
	testing.expect_value(t, m.recipe.kind, scene.Recipe_Kind.Circle)
	// Dragging Copies, then Radius: one step each.
	y := app.BUILD_ROWS_Y + 9
	sel = press(&c, &s, &h, sel, X + 8, y, {X + 9, y}, {X + 28, y}, {X + 48, y})
	testing.expect_value(t, m.recipe.values[scene.CIRCLE_COPIES], 12)
	testing.expect_value(t, h.at, 3)
	radius := m.recipe.values[scene.CIRCLE_RADIUS]
	sel = press(&c, &s, &h, sel, X + 8, y + app.BUILD_ROW, {X + 40, y + app.BUILD_ROW}, {X + 58, y + app.BUILD_ROW})
	testing.expectf(t, abs(m.recipe.values[scene.CIRCLE_RADIUS] - radius - 1) < 1e-3, "50 pixels: one unit wider, %v", m.recipe.values)
	testing.expect_value(t, h.at, 4)
	testing.expect(t, scene.undo(&s, &h) && m.recipe.values[scene.CIRCLE_RADIUS] == radius && m.recipe.values[scene.CIRCLE_COPIES] == 12, "undo takes back the radius alone")
	scene.undo(&s, &h)
	scene.undo(&s, &h)
	_, plain := scene.find_node(&s, sel).kind.(scene.Shape).(scene.Box)
	testing.expect(t, plain && h.at == 0, "and the ring with the mesh")

	// Another tool leaves it; from Add, a new pipe, drawn on.
	app.panel_tab = panellayout.TAB_ADD
	sel = app.draw_panel(&c, &s, &h, sel)
	testing.expect(t, !app.build.on, "another tool leaves it")
	sel = press(&c, &s, &h, sel, X + 10, panellayout.ADD_PLAYER_Y + 2 * panellayout.ADD_ROW_STEP + 9)
	sel = press(&c, &s, &h, sel, X + 10, panellayout.CONTENT_Y + 9)
	n := scene.find_node(&s, sel)
	testing.expect(t, n != nil && n.name == "Pipe" && n.xform.position == {2, 0, -1}, "a tube where the camera looks")
	ref, _ = app.mesh_ref_of(n)
	m = scene.find_mesh(&s, ref.mesh)
	if m == nil do return
	testing.expect(t, scene.recipe_live(m) && len(m.recipe.points) == 4)
	pad := ui.Rect{X, app.BUILD_ROWS_Y, W, app.BUILD_PAD_H}
	at := h.at
	px, py := app.build_to_pad(pad, {-4, 0, -2})
	qx, qy := app.build_to_pad(pad, {-2, 0, -2})
	sel = press(&c, &s, &h, sel, px, py, {px + 5, py}, {qx, qy})
	testing.expectf(t, len(m.recipe.points) == 5 && linalg.length(m.recipe.points[4] - {-2, 0.2, -2}) < 0.05, "a point added and dragged, got %v", m.recipe.points)
	testing.expect_value(t, h.at, at + 1)
	sel = press(&c, &s, &h, sel, X + W - 10, app.BUILD_PIPE_ROWS_Y + 9)
	testing.expect(t, len(m.recipe.points) == 4 && app.build.picked == -1, "Remove takes it out")
	sel = press(&c, &s, &h, sel, X + 8, app.BUILD_PIPE_ROWS_Y + 3 * app.BUILD_ROW + 9)
	testing.expect(t, m.recipe.values[scene.PIPE_FLAT] == 1 && scene.recipe_live(m), "Flat makes it a ribbon")
	third := (W - 4) / 3
	for name, i in app.BUILD_NEW {
		sel = press(&c, &s, &h, sel, X + i * (third + 2) + 8, panellayout.CONTENT_Y + 9)
		n = scene.find_node(&s, sel)
		testing.expectf(t, n != nil && n.name == name, "%s", name)
		ref, _ = app.mesh_ref_of(n)
		volume, open := solid(scene.find_mesh(&s, ref.mesh)^)
		testing.expectf(t, volume > 0 && open == 0, "%s is whole, %v, %d open edges", name, volume, open)
	}
	testing.expectf(t, c.labels_cut == 0, "every name fits its button, not %q", c.label_cut)
	// Edited by hand, it says so and offers no numbers.
	scene.move_mesh_points(&s, &h, ref.mesh, {0}, {{9, 9, 9}})
	at = h.at
	sel = press(&c, &s, &h, sel, X + 8, app.BUILD_ROWS_Y + 9, {X + 50, app.BUILD_ROWS_Y + 9})
	testing.expect_value(t, h.at, at)
	sel = press(&c, &s, &h, sel, X + W - 10, app.BUILD_END_Y + 9)
	testing.expect(t, !app.build.on, "Done leaves it")
}

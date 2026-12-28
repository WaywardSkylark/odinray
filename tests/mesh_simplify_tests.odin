// SPDX-License-Identifier: GPL-2.0-or-later
// Far versions: fewer triangles, the same outline, picture, looks and moves.
package tests

import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games/quake"
import "src:games/quake3"
import "src:raster"
import "src:scene"
import "src:ui"

// A ball with a picture round it, its two halves in groups of their own, and a second frame that leans over.
@(private = "file")
ball :: proc() -> (m: scene.Mesh) {
	ROUND, UP :: 40, 20
	append(&m.groups, strings.clone("low"), strings.clone("high"))
	leaning: [dynamic]scene.Vec3
	for j in 0 ..= UP do for i in 0 ..< ROUND {
		if (j == 0 || j == UP) && i > 0 do continue
		s, c := math.sincos(f32(i) / ROUND * math.TAU)
		sv, cv := math.sincos(f32(j) / UP * math.PI)
		p := scene.Vec3{c * sv, -cv, s * sv}
		append(&m.positions, p)
		append(&leaning, scene.Vec3{p.x + 0.4 * p.y * p.y, p.y, p.z})
	}
	append(&m.frames, leaning)
	at :: proc(i, j: int) -> u32 { return 0 if j == 0 else u32(1 + (UP - 1) * ROUND) if j == UP else u32(1 + (j - 1) * ROUND + i % ROUND) }
	uv :: proc(i, j: int) -> [2]f32 { return {f32(i) / ROUND, f32(j) / UP} }
	for j in 0 ..< UP do for i in 0 ..< ROUND {
		g := u16(1 if j >= UP / 2 else 0)
		if j > 0 do scene.mesh_add_face(&m, {at(i, j), at(i + 1, j + 1), at(i + 1, j)}, {uv(i, j), uv(i + 1, j + 1), uv(i + 1, j)}, g, true)
		if j < UP - 1 do scene.mesh_add_face(&m, {at(i, j), at(i, j + 1), at(i + 1, j + 1)}, {uv(i, j), uv(i, j + 1), uv(i + 1, j + 1)}, g, true)
	}
	return
}

// A square of n by n four-sided faces.
@(private = "file")
add_square :: proc(m: ^scene.Mesh, n: int, from, right, up: scene.Vec3) {
	base := u32(len(m.positions))
	for j in 0 ..= n do for i in 0 ..= n do append(&m.positions, from + right * (f32(i) / f32(n)) + up * (f32(j) / f32(n)))
	w := u32(n + 1)
	for j in 0 ..< u32(n) do for i in 0 ..< u32(n) {
		a := base + j * w + i
		x, y := f32(i) / f32(n), f32(j) / f32(n)
		d := 1 / f32(n)
		scene.mesh_add_face(m, {a, a + 1, a + w + 1, a + w}, {{x, y}, {x + d, y}, {x + d, y + d}, {x, y + d}})
	}
}

@(private = "file")
faults :: proc(m: ^scene.Mesh) -> (count: int) {
	for list in scene.mesh_check(m) do count += len(list)
	return
}

@(test)
a_far_ball_keeps_its_outline_picture_looks_and_moves :: proc(t: ^testing.T) {
	m := ball()
	defer scene.mesh_destroy(&m)
	testing.expectf(t, faults(&m) == 0, "the ball is sound: %d", faults(&m))
	Corner :: struct { p: scene.Vec3, uv: [2]f32 }
	had := make(map[Corner]bool, context.temp_allocator)
	for c in m.corners do had[{m.positions[c.vertex], c.uv}] = true
	shares, limits := scene.FAR_SHARES, scene.FAR_OUTLINE
	for share, i in shares {
		far, off := scene.mesh_far(m, share, limits[i])
		defer scene.mesh_destroy(&far)
		testing.expectf(t, off <= limits[i], "at %v the outline is %v off", share, off)
		testing.expectf(t, len(far.faces) <= int(f32(len(m.faces)) * share * 1.5), "at %v there are %d of %d triangles", share, len(far.faces), len(m.faces))
		testing.expectf(t, faults(&far) == 0, "at %v nothing is torn, flat, doubled or turned: %d", share, faults(&far))
		testing.expect(t, len(far.frames) == 1 && len(far.frames[0]) == len(far.positions) && len(far.groups) == 2, "its frames and groups are there")
		for c in far.corners do if !testing.expect(t, Corner{far.positions[c.vertex], c.uv} in had, "each corner has a place and picture position the model had") do break
		for f, fi in far.faces {
			middle: scene.Vec3
			for c in far.corners[f.first:][:3] {
				p := far.positions[c.vertex]
				middle += p
				if !testing.expect(t, p.y >= -1e-5 if f.group == 1 else p.y <= 1e-5, "the border between the looks stays on its line") do return
			}
			if !testing.expect(t, linalg.dot(scene.mesh_face_normal(far, fi), middle) > 0, "each face looks outwards") do return
			lean: [3]scene.Vec3
			for c, k in far.corners[f.first:][:3] do lean[k] = far.frames[0][c.vertex]
			n := linalg.cross(lean[1] - lean[0], lean[2] - lean[0])
			if !testing.expect(t, linalg.length(n) > 0, "and none closes up in the other frame") do return
		}
	}
}

@(test)
a_flat_sided_box_goes_down_to_its_twelve_triangles :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	X, Y, Z :: scene.Vec3{1, 0, 0}, scene.Vec3{0, 1, 0}, scene.Vec3{0, 0, 1}
	add_square(&m, 6, 0, Y, X)
	add_square(&m, 6, Z, X, Y)
	add_square(&m, 6, 0, X, Z)
	add_square(&m, 6, Y, Z, X)
	add_square(&m, 6, 0, Z, Y)
	add_square(&m, 6, X, Y, Z)
	whole := scene.mesh_clone(m)
	defer scene.mesh_destroy(&whole)
	before, after := scene.mesh_simplify(&m, 0.001)
	testing.expectf(t, before == 432 && after == 12 && len(m.faces) == 12, "%d became %d", before, after)
	testing.expect(t, scene.mesh_outline_off(whole, m) == 0, "it looks the same from every side")
	area: f32
	for f in m.faces {
		p := [3]scene.Vec3{m.positions[m.corners[f.first].vertex], m.positions[m.corners[f.first + 1].vertex], m.positions[m.corners[f.first + 2].vertex]}
		area += linalg.length(linalg.cross(p[1] - p[0], p[2] - p[0])) / 2
	}
	testing.expectf(t, abs(area - 6) < 1e-4, "its sides are whole: %v", area)
}

@(test)
open_edges_stay_when_a_part_must_fit_another :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	add_square(&m, 8, 0, {1, 0, 0}, {0, 0, -1})
	held := scene.mesh_clone(m)
	defer scene.mesh_destroy(&held)
	_, after := scene.mesh_simplify(&held, 0.001, keep_rims = true)
	// One point more than the rim's own: moved onto the rim it would leave a triangle with no area.
	testing.expectf(t, after == 32 && len(held.positions) == 33, "the 32 points of the rim are all there: %d points, %d triangles", len(held.positions), after)
	_, after = scene.mesh_simplify(&m, 2.0 / 128)
	testing.expectf(t, after == 2, "without it a flat square is two: %d", after)
}

@(test)
a_model_that_cannot_lose_triangles_says_so :: proc(t: ^testing.T) {
	m := ball()
	defer scene.mesh_destroy(&m)
	files, ok, note := quake3.build_model(m, {{color = 1}}, "models/ball", false, far = true)
	defer quake3.player_entries_free(&files)
	testing.expect(t, ok, note)
	testing.expect(t, files[len(files) - 1].name == "models/ball.md3", "the model itself is the last file")
	found := 0
	for f in files do for name in ([2]string{"models/ball_1.md3", "models/ball_2.md3"}) do if f.name == name {
		found += 1
		far, read, why := quake.read_md3(f.data)
		defer scene.mesh_destroy(&far)
		testing.expect(t, read && len(far.groups) == 2 && far.groups[0] == "low" && far.groups[1] == "high" && len(far.frames) == 1, why)
	}
	testing.expectf(t, found == 2, "both far versions are there: %d", found)

	plain, _, none := quake3.build_model(m, {{color = 1}}, "models/ball", false)
	defer quake3.player_entries_free(&plain)
	testing.expect(t, len(plain) == len(files) - 2 && none == "" && string(plain[len(plain) - 1].data) == string(files[len(files) - 1].data), "without the switch nothing is new")

	box: scene.Mesh
	defer scene.mesh_destroy(&box)
	add_square(&box, 1, 0, {1, 0, 0}, {0, 0, -1})
	small, sok, said := quake3.build_model(box, {{color = 1}}, "square", false, far = true)
	defer quake3.player_entries_free(&small)
	testing.expectf(t, sok && len(small) == 2 && strings.contains(said, "no square_1.md3"), "a square has no far version: %q", said)
}

@(test)
the_check_box_shows_far_versions_and_the_scene_keeps_its_model :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	app.check_box, app.check_left, app.check_passed = {}, {}, {}
	defer app.check_box, app.check_left, app.check_passed = {}, {}, {}
	defer app.edit_message = ""
	defer {
		for &far in app.far_preview.far do scene.mesh_destroy(&far)
		app.far_preview = {}
	}
	s := scene.default_scene()
	defer scene.destroy(&s)
	history: scene.History
	defer scene.history_destroy(&history)
	id := scene.add_mesh(&s, ball())
	node := scene.add_node(&s, "Ball", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 0, 0}, 0)
	m := scene.find_mesh(&s, id)
	full, version := len(m.faces), m.version

	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360}
	click :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, node: scene.Node_ID, x, y: int) {
		c.pointer = {x = x, y = y, down = true, pressed = true}
		app.draw_check_box(c, s, h, node)
		c.pointer = {x = x, y = y, released = true}
		app.draw_check_box(c, s, h, node)
		c.pointer = {x = x, y = y}
		app.draw_check_box(c, s, h, node)
	}
	app.check_open(node)
	app.draw_check_box(&c, &s, &history, node)
	r := app.check_box_rect(640, 360)
	click(&c, &s, &history, node, r.x + 80, r.y + r.h - 12)
	testing.expect(t, app.check_far(id), "the switch is on")
	_, far := app.far_preview_shown(&s)
	testing.expect(t, far == nil, "the view shows the model itself at first")
	view := raster.target_make(320, 180)
	defer raster.target_destroy(&view)
	raster.draw(&view, &s)
	seen := slice.clone(view.color)
	defer delete(seen)
	last := full
	for _ in 1 ..= 2 {
		click(&c, &s, &history, node, r.x + 190, r.y + r.h - 12)
		of: ^scene.Mesh
		of, far = app.far_preview_shown(&s)
		if !testing.expect(t, of == m && far != nil && len(far.faces) < last && far.version != version, "then each far version, smaller each time") do return
		last = len(far.faces)
		of^, far^ = far^, of^   // as the main loop draws it
		raster.draw(&view, &s)
		of^, far^ = far^, of^
		testing.expect(t, !slice.equal(seen, view.color), "and the picture changes")
		copy(seen, view.color)
	}
	click(&c, &s, &history, node, r.x + 190, r.y + r.h - 12)
	_, far = app.far_preview_shown(&s)
	testing.expect(t, far == nil, "and the model again")
	testing.expect(t, len(m.faces) == full && m.version == version && history.at == 0, "nothing has changed in the scene")
	click(&c, &s, &history, node, r.x + 80, r.y + r.h - 12)
	testing.expect(t, !app.check_far(id), "the switch is off again")
}

@(test)
a_script_simplifies_in_one_step_and_exports_far_versions :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	app.check_left = {}
	defer app.check_left = {}
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	sc := app.Script{s = &s, h = &h, w = 640, h_px = 360}
	defer app.script_destroy(&sc)
	why, ok := app.script_run(&sc, "script", "new\nadd sphere A 1 sides 32\nweld A\nfar A\nexport A far_ball.md3 anyway\n")
	if !testing.expect(t, ok, why) do return
	names := 0
	for f in sc.exports[0].files do if f.name == "far_ball_1.md3" || f.name == "far_ball_2.md3" || f.name == "far_ball.md3" do names += 1
	testing.expectf(t, names == 3, "the model and two far versions: %d", names)
	at := h.at
	m := scene.find_mesh(&s, scene.Mesh_ID(len(s.meshes)))
	full := len(m.faces)
	why, ok = app.script_run(&sc, "script", "simplify A 0.5\n")
	testing.expect(t, ok && h.at == at + 1, why)
	testing.expect(t, scene.undo(&s, &h) && len(m.faces) == full, "one undo step brings it back")
	why, ok = app.script_run(&sc, "script", "simplify A 2\n")
	testing.expect(t, !ok && strings.contains(why, "share goes from"), why)
}

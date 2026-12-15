// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"
import "src:meshio"
import "src:scene"
import "src:scenefile"
import "src:trace"

CUBE_OBJ :: `# a cube of quads
v -1 -1 -1
v 1 -1 -1
v 1 1 -1
v -1 1 -1
v -1 -1 1
v 1 -1 1
v 1 1 1
v -1 1 1
vt 0 0
vt 1 0
vt 1 1
vt 0 1
g sides
f 1/1 4/2 3/3 2/4
f 5 6 7 8
f 1 2 6 5
f 2 3 7 6
g top
s 1
f -5 -1 -2 -6
f 4 1 5 8
`

@(test)
an_obj_cube_reads_keeps_its_quads_and_writes_back_the_same :: proc(t: ^testing.T) {
	m, ok, message := meshio.read_obj(CUBE_OBJ)
	defer scene.mesh_destroy(&m)
	testing.expectf(t, ok, "the cube reads: %s", message)
	testing.expect(t, len(m.positions) == 8 && len(m.faces) == 6, "eight points, six faces")
	testing.expect(t, m.faces[0].count == 4, "a quad stays a quad")
	testing.expect(t, m.corners[m.faces[0].first + 2].uv == {1, 0}, "texture positions are kept on corners, v counted from the top")
	testing.expect(t, len(m.groups) == 2 && m.groups[1] == "top" && m.faces[4].group == 1 && m.faces[4].smooth, "groups and smoothing are kept")
	testing.expect(t, m.corners[m.faces[4].first].vertex == 3, "a negative number counts back from the newest point")
	tris := scene.mesh_triangles(m)
	defer delete(tris)
	testing.expect(t, len(tris) == 12 * 3, "six quads make twelve triangles")
	lo, hi := scene.mesh_bounds(m)
	testing.expect(t, lo == {-1, -1, -1} && hi == {1, 1, 1}, "bounds")

	text := meshio.write_obj(m)
	defer delete(text)
	again, ok2, _ := meshio.read_obj(text)
	defer scene.mesh_destroy(&again)
	testing.expect(t, ok2 && len(again.faces) == 6 && len(again.positions) == 8, "what is written reads back")
	same := ok2
	if ok2 do for f, i in m.faces {
		g := again.faces[i]
		if f.count != g.count || f.group != g.group || f.smooth != g.smooth do same = false
		for k in 0 ..< f.count {
			a, b := m.corners[f.first + k], again.corners[g.first + k]
			if a.vertex != b.vertex || a.uv != b.uv do same = false
		}
	}
	testing.expect(t, same, "with the same faces, groups, smoothing and texture positions")
}

@(test)
a_broken_obj_is_refused_with_its_line :: proc(t: ^testing.T) {
	_, ok, message := meshio.read_obj("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 9\n")
	testing.expect(t, !ok && strings.contains(message, "line 4"), "a face naming a missing point is refused, with the line")
	_, ok2, _ := meshio.read_obj("v 0 0 0\n")
	testing.expect(t, !ok2, "a file with no faces is refused")
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	append(&m.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0})
	testing.expect(t, !scene.mesh_add_face(&m, {0, 1}) && !scene.mesh_add_face(&m, {0, 1, 7}), "a mesh never takes a face it cannot draw")
}

@(test)
a_scene_with_a_mesh_saves_and_loads :: proc(t: ^testing.T) {
	dir := os.temp_directory(context.temp_allocator) or_else ""
	obj := strings.concatenate({dir, "/odinray  test-cube.obj"}, context.temp_allocator)
	file := strings.concatenate({dir, "/odinray-test-mesh.odinray"}, context.temp_allocator)
	defer os.remove(obj)
	defer os.remove(file)
	testing.expect(t, os.write_entire_file(obj, transmute([]u8)string(CUBE_OBJ)) == nil, "the cube file is written")

	s := scene.default_scene()
	defer scene.destroy(&s)
	m, ok, _ := meshio.load_obj(obj)
	testing.expect(t, ok, "the cube loads")
	id := scene.add_mesh(&s, m)
	scene.add_node(&s, "Cube", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 1, 0}, 0)
	kept := scene.without_removed(&s)
	defer scene.destroy(&kept)
	testing.expect(t, scenefile.save(file, &kept), "the scene saves")

	back: scene.Scene
	defer scene.destroy(&back)
	ok2, message := scenefile.load(file, &back)
	testing.expectf(t, ok2, "the scene loads: %s", message)
	if message != "" do delete(message)
	if !ok2 do return
	last := back.nodes[len(back.nodes) - 1]
	ref, is_mesh := last.kind.(scene.Shape).(scene.Mesh_Ref)
	testing.expect(t, is_mesh && last.name == "Cube", "the mesh node is back")
	if got := scene.find_mesh(&back, ref.mesh); got != nil {
		testing.expect(t, len(got.faces) == 6 && strings.has_suffix(got.source, "odinray  test-cube.obj"), "with its six faces and its file")
	} else {
		testing.expect(t, false, "the mesh itself is back")
	}
}

@(test)
a_box_mesh_faces_outwards_and_moving_its_points_can_be_undone :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	m := scene.find_mesh(&s, id)
	testing.expect(t, len(m.positions) == 8 && len(m.faces) == 6, "eight points, six quads")
	for f in m.faces {
		a := m.positions[m.corners[f.first].vertex]
		b := m.positions[m.corners[f.first + 1].vertex]
		c := m.positions[m.corners[f.first + 2].vertex]
		n := scene.Vec3{(b.y - a.y) * (c.z - a.z) - (b.z - a.z) * (c.y - a.y), (b.z - a.z) * (c.x - a.x) - (b.x - a.x) * (c.z - a.z), (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)}
		testing.expect(t, n.x * a.x + n.y * a.y + n.z * a.z > 0, "every face is counter-clockwise seen from outside")
	}
	version := m.version
	testing.expect(t, scene.move_mesh_points(&s, &h, id, {7}, {scene.Vec3{1, 3, 1}}), "a point moves")
	testing.expect(t, scene.move_mesh_points(&s, &h, id, {7}, {scene.Vec3{1, 4, 1}}, dragging = true), "and keeps moving in the same drag")
	testing.expect(t, m.positions[7] == {1, 4, 1} && m.version > version, "the mesh changed and says so")
	testing.expect(t, !scene.move_mesh_points(&s, &h, id, {99}, {scene.Vec3{}}), "a point that does not exist cannot move")
	scene.undo(&s, &h)
	testing.expect(t, m.positions[7] == {1, 1, 1}, "one undo takes back the whole drag")
	scene.redo(&s, &h)
	testing.expect(t, m.positions[7] == {1, 4, 1}, "redo brings it back")
	scene.undo(&s, &h)
	scene.move_mesh_points(&s, &h, id, {0}, {scene.Vec3{-2, -1, -1}})   // a new edit drops the undone one without leaking it
}

@(test)
extruding_and_deleting_faces_can_be_undone_and_an_edited_mesh_is_saved_with_its_scene :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	scene.add_node(&s, "Mesh", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 1, 0}, 0)

	top := -1
	for _, i in scene.find_mesh(&s, id).faces do if scene.mesh_face_normal(scene.find_mesh(&s, id)^, i).y > 0.9 do top = i
	testing.expect(t, top >= 0, "the box has a top face")
	before := scene.mesh_edit_begin(&s, id)
	testing.expect(t, scene.mesh_extrude_face(scene.find_mesh(&s, id), top, 1), "the top extrudes")
	scene.mesh_edit_commit(&s, &h, id, before)
	m := scene.find_mesh(&s, id)
	_, hi := scene.mesh_bounds(m^)
	testing.expect(t, len(m.faces) == 10 && len(m.positions) == 12 && hi.y == 2, "four walls and four points more, one unit taller")
	testing.expect(t, scene.mesh_face_normal(m^, top).y > 0.9, "the pushed face still looks up")
	for i in 6 ..< 10 {
		n := scene.mesh_face_normal(m^, i)
		p := m.positions[m.corners[m.faces[i].first].vertex]
		testing.expect(t, abs(n.y) < 0.01 && n.x * p.x + n.z * p.z > 0, "the walls look sideways and outwards")
	}

	before2 := scene.mesh_edit_begin(&s, id)
	scene.mesh_delete_face(scene.find_mesh(&s, id), top)
	scene.mesh_edit_commit(&s, &h, id, before2)
	testing.expect(t, len(scene.find_mesh(&s, id).faces) == 9, "a face is deleted")
	scene.undo(&s, &h)
	testing.expect(t, len(scene.find_mesh(&s, id).faces) == 10, "undo brings the face back")
	scene.undo(&s, &h)
	testing.expect(t, len(scene.find_mesh(&s, id).faces) == 6 && len(scene.find_mesh(&s, id).positions) == 8, "undo takes back the extrude")
	scene.redo(&s, &h)
	testing.expect(t, len(scene.find_mesh(&s, id).faces) == 10, "redo puts it back")

	dir := os.temp_directory(context.temp_allocator) or_else ""
	file := strings.concatenate({dir, "/odinray-test-edited.odinray"}, context.temp_allocator)
	obj := strings.concatenate({dir, "/odinray-test-edited-mesh1.obj"}, context.temp_allocator)
	defer os.remove(file)
	defer os.remove(obj)
	testing.expect(t, meshio.save_scene_meshes(&s, file), "the mesh, which had no file, is written beside the scene")
	testing.expect(t, same_path(scene.find_mesh(&s, id).source, obj), "and named after it")
	{
		m := scene.find_mesh(&s, id)
		own := m.source
		m.source = "/nowhere/someones-model.glb"
		m.version += 1
		glb := strings.concatenate({dir, "/odinray-test-edited-mesh1.glb"}, context.temp_allocator)
		defer os.remove(glb)
		testing.expect(t, meshio.save_scene_meshes(&s, file) && same_path(m.source, glb), "an edited glTF is saved beside the scene, not over the original")
		delete(m.source)
		m.source = own
	}
	kept := scene.without_removed(&s)
	defer scene.destroy(&kept)
	testing.expect(t, scenefile.save(file, &kept), "the scene saves")
	back: scene.Scene
	defer scene.destroy(&back)
	ok, message := scenefile.load(file, &back)
	testing.expectf(t, ok, "the scene loads: %s", message)
	if message != "" do delete(message)
	if ok && len(back.meshes) == 1 {
		testing.expect(t, len(back.meshes[0].faces) == 10 && len(back.meshes[0].positions) == 12, "with the edited mesh")
	} else {
		testing.expect(t, false, "the mesh came back")
	}
}

@(test)
inset_then_extrude_raises_a_panel_in_the_middle_of_a_face :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	top := -1
	for _, i in m.faces do if scene.mesh_face_normal(m, i).y > 0.9 do top = i
	testing.expect(t, scene.mesh_inset_face(&m, top, 0.5), "the top insets")
	testing.expect(t, len(m.faces) == 10, "a ring of four quads is added")
	for i in 0 ..< m.faces[top].count {
		p := m.positions[m.corners[m.faces[top].first + i].vertex]
		testing.expect(t, abs(p.x) == 0.5 && abs(p.z) == 0.5 && p.y == 1, "the face is half its size, still on top")
	}
	for i in 6 ..< 10 do testing.expect(t, scene.mesh_face_normal(m, i).y > 0.99, "the ring lies flat on top")
	scene.mesh_extrude_face(&m, top, 0.5)
	_, hi := scene.mesh_bounds(m)
	testing.expect(t, hi.y == 1.5 && len(m.faces) == 14, "and the panel rises")
}

@(test)
an_element_names_the_points_it_moves_with :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	pts: [dynamic]u32
	defer delete(pts)
	scene.mesh_element_points(m, .Face, 0, &pts)
	testing.expect(t, len(pts) == 4, "a face moves its four points")
	scene.mesh_element_points(m, .Edge, int(m.faces[0].first) + 3, &pts)
	testing.expect(t, len(pts) == 4, "an edge of that face adds no new points")
	f := m.faces[0]
	last := m.corners[f.first + 3].vertex
	first := m.corners[f.first].vertex
	clear(&pts)
	scene.mesh_element_points(m, .Edge, int(f.first) + 3, &pts)
	testing.expect(t, len(pts) == 2 && pts[0] == last && pts[1] == first, "the last edge wraps to the face's first corner")
	clear(&pts)
	scene.mesh_element_points(m, .Point, 99, &pts)
	testing.expect(t, len(pts) == 0, "a stale index adds nothing")
}

@(test)
plain_shapes_become_closed_meshes_that_face_outwards :: proc(t: ^testing.T) {
	volume :: proc(m: scene.Mesh) -> f32 {   // positive only when the faces look outwards
		v: f32
		for f in m.faces {
			a := m.positions[m.corners[f.first].vertex]
			for k in 1 ..< f.count - 1 {
				b := m.positions[m.corners[f.first + k].vertex]
				c := m.positions[m.corners[f.first + k + 1].vertex]
				v += linalg.dot(a, linalg.cross(b, c)) / 6
			}
		}
		return v
	}
	Case :: struct { shape: scene.Shape, want: f32 }
	cases := [?]Case{
		{scene.Box{size = {1, 2, 3}}, 6},
		{scene.Sphere{radius = 1}, 4.18879},
		{scene.Cylinder{radius = 1, height = 2}, 6.28319},
		{scene.Cone{radius = 1, height = 3}, 3.14159},
		{scene.Torus{major = 2, minor = 0.5}, 9.8696},
	}
	for c in cases {
		m, ok := scene.mesh_from_shape(c.shape)
		defer scene.mesh_destroy(&m)
		testing.expectf(t, ok, "%v has a mesh form", c.shape)
		v := volume(m)
		testing.expectf(t, v > 0.93 * c.want && v <= 1.001 * c.want, "%v: volume %v, want about %v", c.shape, v, c.want)
		lo, hi := scene.mesh_bounds(m)
		testing.expectf(t, abs(lo.y + hi.y) < 1e-4, "%v is centred like the plain shape", c.shape)
	}
	_, ok := scene.mesh_from_shape(scene.Plane{})
	testing.expect(t, !ok, "a plane has no mesh form")
}

@(test)
splitting_an_edge_keeps_both_faces_joined_and_joining_points_closes_faces :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	edge := int(m.faces[0].first)
	pts: [dynamic]u32
	defer delete(pts)
	scene.mesh_element_points(m, .Edge, edge, &pts)
	mid := scene.mesh_split_edge(&m, edge)
	testing.expect(t, mid == 8 && m.positions[mid] == (m.positions[pts[0]] + m.positions[pts[1]]) * 0.5, "a new point halfway")
	uses := 0
	for f in m.faces do for k in f.first ..< f.first + f.count do if m.corners[k].vertex == u32(mid) do uses += 1
	testing.expect(t, uses == 2 && len(m.corners) == 26, "both faces of the edge take it, nothing else changes")
	for f in m.faces do for k in f.first ..< f.first + f.count do testing.expect(t, int(m.corners[k].vertex) < len(m.positions), "every corner is a real point")

	// Join the new point with one end of its edge: the two faces get their four corners back.
	kept := scene.mesh_join_points(&m, {u32(mid), pts[0]})
	testing.expect(t, kept >= 0 && len(m.positions) == 8, "the points join and the spare one goes")
	testing.expect(t, len(m.faces) == 6 && len(m.corners) == 24, "the faces are quads again")
	// Join the four points of one face: that face goes, the four sides beside it become triangles.
	f := m.faces[1]
	top := [4]u32{m.corners[f.first].vertex, m.corners[f.first + 1].vertex, m.corners[f.first + 2].vertex, m.corners[f.first + 3].vertex}
	scene.mesh_join_points(&m, top[:])
	tris := 0
	for g in m.faces do if g.count == 3 do tris += 1
	testing.expect(t, len(m.faces) == 5 && tris == 4 && len(m.positions) == 5, "a pyramid: the face is gone, its sides meet at one point, five points left")
	for g in m.faces do for k in g.first ..< g.first + g.count do testing.expect(t, int(m.corners[k].vertex) < len(m.positions), "every corner is a real point")
}

@(test)
tools_keep_every_animation_frame_in_step :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	// Frame 1: the same box lifted by 10.
	f1: [dynamic]scene.Vec3
	for p in m.positions do append(&f1, p + {0, 10, 0})
	append(&m.frames, f1)
	top := -1
	for _, i in m.faces do if scene.mesh_face_normal(m, i).y > 0.9 do top = i
	scene.mesh_inset_face(&m, top, 0.5)
	scene.mesh_extrude_face(&m, top, 1)
	scene.mesh_split_edge(&m, int(m.faces[0].first))
	pts: [dynamic]u32
	defer delete(pts)
	scene.mesh_element_points(m, .Face, 0, &pts)
	scene.mesh_join_points(&m, pts[:2])
	testing.expect(t, len(m.frames[0]) == len(m.positions), "frame 1 has a point for every point")
	for p, i in m.positions do testing.expectf(t, m.frames[0][i] == p + {0, 10, 0}, "point %d moved with its frame", i)
	c := scene.mesh_clone(m)
	defer scene.mesh_destroy(&c)
	testing.expect(t, len(c.frames) == 1 && &c.frames[0][0] != &m.frames[0][0], "a copy has its own frames")
}

@(test)
deleting_a_face_leaves_no_corner_behind :: proc(t: ^testing.T) {
	// Found by the stress test: a deleted face's corners stayed in the list, so after its points
	// were dropped they named points that were gone.
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	scene.mesh_inset_face(&m, 0, 0.5)   // the inner face's four points are used by it and its ring only
	for len(m.faces) > 1 do scene.mesh_delete_face(&m, len(m.faces) - 1)
	scene.mesh_delete_face(&m, 0)
	testing.expect(t, len(m.faces) == 0 && len(m.corners) == 0 && len(m.positions) == 0, "nothing is left over")
	b := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&b)
	scene.mesh_delete_face(&b, 2)
	testing.expect(t, len(b.corners) == 20 && len(b.positions) == 8, "the other faces keep their corners and all eight points")
	for f in b.faces do for k in f.first ..< f.first + f.count do testing.expect(t, int(k) < len(b.corners) && int(b.corners[k].vertex) < len(b.positions), "every face names real corners and points")
}

@(test)
the_renderers_draw_the_frame_on_show :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	m := scene.mesh_box({2, 2, 2})
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p + {6, 0, 0})
	append(&m.frames, moved)
	id := scene.add_mesh(&s, m)
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}})
	scene.add_node(&s, "Box", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 0, 0}, mat)
	_, at_first := trace.hit_scene(&s, scene.Ray{origin = {0, 0, 5}, dir = {0, 0, -1}})
	testing.expect(t, at_first, "frame 0 is drawn at the middle")
	scene.mesh_show_frame(&s, id, 1)
	_, still := trace.hit_scene(&s, scene.Ray{origin = {0, 0, 5}, dir = {0, 0, -1}})
	_, moved_hit := trace.hit_scene(&s, scene.Ray{origin = {6, 0, 5}, dir = {0, 0, -1}})
	testing.expect(t, !still && moved_hit, "frame 1 is drawn where its points are")
	testing.expect(t, scene.find_mesh(&s, id).positions[0].x == -1, "showing a frame does not change the model")
	scene.mesh_show_frame(&s, id, 9)
	testing.expect(t, scene.find_mesh(&s, id).shown == 1, "a frame past the last shows the last")
}

@(test)
flipping_a_face_turns_it_round :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	before := scene.mesh_face_normal(m, 1)
	scene.mesh_flip_face(&m, 1)
	testing.expect(t, scene.mesh_face_normal(m, 1) == -before, "the face looks the other way")
	scene.mesh_flip_face(&m, 1)
	testing.expect(t, scene.mesh_face_normal(m, 1) == before, "twice is where it started")
}

@(test)
a_face_whose_first_corners_lie_on_a_line_still_has_a_direction :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	before := scene.mesh_face_normal(m, 0)
	scene.mesh_split_edge(&m, int(m.faces[0].first))   // a point between face 0's first two corners
	testing.expect(t, linalg.length(scene.mesh_face_normal(m, 0) - before) < 1e-5, "the face still looks the same way")
}

@(test)
moving_points_moves_every_animation_frame_alike :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	box := scene.mesh_box({2, 2, 2})
	later: [dynamic]scene.Vec3
	for p in box.positions do append(&later, p + {0, 5, 0})   // frame 1: the box raised by 5
	append(&box.frames, later)
	id := scene.add_mesh(&s, box)
	m := scene.find_mesh(&s, id)
	scene.move_mesh_points(&s, &h, id, {7}, {scene.Vec3{1, 2, 1}})
	scene.move_mesh_points(&s, &h, id, {7}, {scene.Vec3{1, 3, 1}}, dragging = true)
	testing.expect(t, m.frames[0][7] == {1, 8, 1}, "frame 1 moves by the same offset as frame 0")
	testing.expect(t, m.frames[0][0] == m.positions[0] + {0, 5, 0}, "other points stay put")
	scene.undo(&s, &h)
	testing.expect(t, m.positions[7] == {1, 1, 1} && m.frames[0][7] == {1, 6, 1}, "undo puts every frame back")
	scene.redo(&s, &h)
	testing.expect(t, m.frames[0][7] == {1, 8, 1}, "and redo moves them again")
}

@(test)
a_scene_finds_its_models_beside_it_from_any_folder :: proc(t: ^testing.T) {
	tmp := os.temp_directory(context.temp_allocator) or_else ""
	dir := strings.concatenate({tmp, "/odinray-beside-test"}, context.temp_allocator)
	_ = os.make_directory(dir)
	obj := strings.concatenate({dir, "/cube.obj"}, context.temp_allocator)
	file := strings.concatenate({dir, "/room.odinray"}, context.temp_allocator)
	defer os.remove(dir)
	defer os.remove(obj)
	defer os.remove(file)
	testing.expect(t, os.write_entire_file(obj, transmute([]u8)string(CUBE_OBJ)) == nil, "the cube file is written")

	s := scene.default_scene()
	defer scene.destroy(&s)
	m, ok, _ := meshio.load_obj(obj)
	testing.expect(t, ok, "the cube loads")
	id := scene.add_mesh(&s, m)
	scene.add_node(&s, "Cube", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 1, 0}, 0)
	testing.expect(t, scenefile.save(file, &s), "the scene saves")
	text, _ := os.read_entire_file(file, context.temp_allocator)
	testing.expect(t, strings.contains(string(text), "mesh \"cube.obj\""), "the model is named relative to the scene")

	// The tests run from the project folder, where there is no cube.obj: only the scene's folder has it.
	back: scene.Scene
	defer scene.destroy(&back)
	ok2, message := scenefile.load(file, &back)
	testing.expectf(t, ok2, "the scene loads from elsewhere: %s", message)
	if message != "" do delete(message)
}

@(test)
undo_forgets_the_oldest_mesh_copies_past_its_budget :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	m := scene.find_mesh(&s, id)
	for _ in 0 ..< 10 {
		before := scene.mesh_edit_begin(&s, id)
		scene.mesh_flip_face(m, 0)
		scene.mesh_edit_commit(&s, &h, id, before)
	}
	testing.expect(t, h.at == 10, "ten steps under the real budget")
	scene.history_trim(&h, 1)   // a budget nothing fits in
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "only the newest step is kept")
	testing.expect(t, scene.undo(&s, &h) && !scene.undo(&s, &h), "and it still undoes")
}

@(test)
a_scene_remembers_the_frame_a_model_shows :: proc(t: ^testing.T) {
	tmp := os.temp_directory(context.temp_allocator) or_else ""
	md3 := strings.concatenate({tmp, "/odinray-frame-test.md3"}, context.temp_allocator)
	file := strings.concatenate({tmp, "/odinray-frame-test.odinray"}, context.temp_allocator)
	defer os.remove(md3)
	defer os.remove(file)
	box := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&box)
	later: [dynamic]scene.Vec3
	for p in box.positions do append(&later, p + {0, 1, 0})
	append(&box.frames, later)
	testing.expect(t, meshio.save_mesh(md3, box), "the two-frame model is written")

	s := scene.default_scene()
	defer scene.destroy(&s)
	m, ok, _ := meshio.load_mesh(md3)
	testing.expect(t, ok, "it loads")
	id := scene.add_mesh(&s, m)
	scene.add_node(&s, "Posed", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 0, 0}, 0)
	scene.mesh_show_frame(&s, id, 1)
	testing.expect(t, scenefile.save(file, &s), "the scene saves")

	back: scene.Scene
	defer scene.destroy(&back)
	ok2, message := scenefile.load(file, &back)
	testing.expectf(t, ok2, "the scene loads: %s", message)
	if message != "" do delete(message)
	if !ok2 do return
	last := back.nodes[len(back.nodes) - 1]
	ref := last.kind.(scene.Shape).(scene.Mesh_Ref)
	testing.expect(t, scene.find_mesh(&back, ref.mesh).shown == 1, "the model opens on the frame it was showing")
}

// The same file whichever way its separators lean (Windows paths may mix / and \).
@(private)
same_path :: proc(a, b: string) -> bool {
	x, _ := strings.replace_all(a, "\\", "/", context.temp_allocator)
	y, _ := strings.replace_all(b, "\\", "/", context.temp_allocator)
	return x == y
}

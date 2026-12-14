// SPDX-License-Identifier: MIT
package tests

import "core:os"
import "core:strings"
import "core:testing"
import "src:meshio"
import "src:scene"
import "src:scenefile"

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
	testing.expect(t, m.corners[m.faces[0].first + 2].uv == {1, 1}, "texture positions are kept on corners")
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
	obj := strings.concatenate({dir, "/odinray-test-cube.obj"}, context.temp_allocator)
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
		testing.expect(t, len(got.faces) == 6 && got.source == obj, "with its six faces and its file")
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

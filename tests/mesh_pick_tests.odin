// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for mesh picking: ./build.sh test
package tests

import "core:math"
import "core:math/linalg"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"

// A box node at the origin, seen straight down +z so its face 1 (the +z face) is in front.
@(private)
pick_test_scene :: proc() -> scene.Scene {
	s: scene.Scene
	mid := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	scene.add_node(&s, "Box", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, 0)
	s.camera = scene.Camera{
		target = {0, 0, 0},
		yaw = 0,
		pitch = 0,
		distance = 5,
		fov_y = math.to_radians_f32(45),
	}
	return s
}

@(private)
pick_test_project :: proc(c: scene.Camera, p: maths.Vec3, w, h: int) -> (x, y: int, ok: bool) {
	view := scene.camera_view(c)
	proj := scene.camera_proj(c, f32(w) / f32(h))
	v := linalg.matrix_mul_vector(view, [4]f32{p.x, p.y, p.z, 1})
	clip := linalg.matrix_mul_vector(proj, v)
	if clip.w <= 1e-5 do return 0, 0, false
	return int((clip.x / clip.w * 0.5 + 0.5) * f32(w)),
		int((0.5 - clip.y / clip.w * 0.5) * f32(h)), true
}

@(test)
mesh_pick_face_finds_the_front_face_and_misses_the_sky :: proc(t: ^testing.T) {
	s := pick_test_scene()
	defer scene.destroy(&s)
	w, h := 320, 180
	node := &s.nodes[0]

	cx, cy, ok := pick_test_project(s.camera, {0, 0, 1}, w, h)
	testing.expect(t, ok, "the centre of the front face projects into the viewport")
	if ok {
		got := raster.pick_mesh_face(&s, node, cx, cy, w, h)
		testing.expectf(t, got == 1, "the nearest face is the front face 1, got %d", got)
	}
	testing.expectf(t, raster.pick_mesh_face(&s, node, 2, 2, w, h) == -1,
		"a pixel on the sky hits no face, got %d", raster.pick_mesh_face(&s, node, 2, 2, w, h))
}

@(test)
mesh_pick_edge_finds_a_shared_front_edge_once :: proc(t: ^testing.T) {
	s := pick_test_scene()
	defer scene.destroy(&s)
	w, h := 320, 180
	node := &s.nodes[0]

	// Top edge of the front face, from (-1,1,1) to (1,1,1). It is corners 6-7 in face 1 and
	// corners 13-14 in the top face, so the deduplicated edge index is the earlier corner 6.
	ex, ey, ok := pick_test_project(s.camera, {0, 1, 1}, w, h)
	testing.expect(t, ok, "the middle of the top front edge projects into the viewport")
	if ok {
		got := raster.pick_mesh_edge(&s, node, ex, ey, w, h)
		testing.expectf(t, got == 6, "the top front edge is Mesh.corners[6], got %d", got)
	}

	fx, fy, fok := pick_test_project(s.camera, {0, 0, 1}, w, h)
	testing.expect(t, fok, "the centre of the front face projects into the viewport")
	if fok {
		testing.expectf(t, raster.pick_mesh_edge(&s, node, fx, fy, w, h) == -1,
			"the middle of a face is not within four pixels of an edge, got %d",
			raster.pick_mesh_edge(&s, node, fx, fy, w, h))
	}
}

@(test)
mesh_pick_point_finds_a_box_corner :: proc(t: ^testing.T) {
	s := pick_test_scene()
	defer scene.destroy(&s)
	w, h := 320, 180
	node := &s.nodes[0]

	// Position 7 is (+1,+1,+1), a front corner of the box.
	vx, vy, ok := pick_test_project(s.camera, {1, 1, 1}, w, h)
	testing.expect(t, ok, "the front top right corner projects into the viewport")
	if ok {
		got := raster.pick_mesh_point(&s, node, vx, vy, w, h)
		testing.expectf(t, got == 7, "the nearest point is Mesh.positions[7], got %d", got)
	}

	fx, fy, fok := pick_test_project(s.camera, {0, 0, 1}, w, h)
	testing.expect(t, fok, "the centre of the front face projects into the viewport")
	if fok {
		testing.expectf(t, raster.pick_mesh_point(&s, node, fx, fy, w, h) == -1,
			"the middle of a face is not within four pixels of a point, got %d",
			raster.pick_mesh_point(&s, node, fx, fy, w, h))
	}
	testing.expectf(t, raster.pick_mesh_point(&s, node, 2, 2, w, h) == -1,
		"a pixel on the sky hits no point, got %d", raster.pick_mesh_point(&s, node, 2, 2, w, h))
}

@(test)
a_picked_edge_is_named_by_its_earliest_corner :: proc(t: ^testing.T) {
	s := pick_test_scene()
	defer scene.destroy(&s)
	s.camera.yaw, s.camera.pitch = 0.7, 0.35   // three faces in view, so shared edges show
	node := scene.find_node(&s, 1)
	m := &s.meshes[0]
	w, h := 320, 240
	picked := 0
	for f in m.faces do for k in 0 ..< f.count {
		a := m.positions[m.corners[f.first + k].vertex]
		b := m.positions[m.corners[f.first + (k + 1) % f.count].vertex]
		x, y, ok := pick_test_project(s.camera, (a + b) / 2, w, h)
		if !ok do continue
		got := raster.pick_mesh_edge(&s, node, x, y, w, h)
		if got < 0 do continue
		picked += 1
		pts: [dynamic]u32
		defer delete(pts)
		scene.mesh_element_points(m^, .Edge, got, &pts)
		for g in m.faces do for j in 0 ..< g.count {
			c := int(g.first + j)
			p, q := m.corners[c].vertex, m.corners[int(g.first) + int((j + 1) % g.count)].vertex
			same := (p == pts[0] && q == pts[1]) || (p == pts[1] && q == pts[0])
			testing.expectf(t, !same || c >= got, "edge %d-%d is also corner %d, earlier than %d", pts[0], pts[1], c, got)
		}
	}
	testing.expect(t, picked > 0, "some edges were under the pointer")
}

@(test)
a_duplicated_face_is_picked_over_its_original :: proc(t: ^testing.T) {
	s := pick_test_scene()
	defer scene.destroy(&s)
	node := scene.find_node(&s, 1)
	m := &s.meshes[0]
	x, y, _ := pick_test_project(s.camera, {0, 0, 1}, 320, 240)   // the middle of the front face
	front := raster.pick_mesh_face(&s, node, x, y, 320, 240)
	copies, ok := scene.mesh_duplicate_faces(m, {front})
	testing.expect(t, ok, "the face copies")
	testing.expectf(t, raster.pick_mesh_face(&s, node, x, y, 320, 240) == copies[0], "a click there now picks the copy, so dragging moves the copy")
}

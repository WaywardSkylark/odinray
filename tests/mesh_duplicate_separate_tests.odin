// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:strings"
import "core:testing"
import "src:scene"

@(test)
duplicate_faces_copies_faces_with_shared_new_points :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p + {0, 1, 0})
	append(&m.frames, moved)
	faces, points := len(m.faces), len(m.positions)
	got, ok := scene.mesh_duplicate_faces(&m, {0, 2})
	testing.expect(t, ok, "two adjacent faces duplicate")
	testing.expect(t, len(got) == 2, "two new face numbers returned")
	testing.expect(t, len(m.faces) == faces + 2 && len(m.positions) == points + 6, "two quads, six shared new points")
	testing.expect(t, got[0] == faces && got[1] == faces + 1, "new face numbers are appended")
	testing.expectf(t, len(m.frames[0]) == len(m.positions), "animation frame follows the copies")
	// The two copies share the two points of their common edge, and none of the old points.
	shared := 0
	f0, f1 := m.faces[got[0]], m.faces[got[1]]
	for a in 0 ..< f0.count {
		for b in 0 ..< f1.count {
			if m.corners[f0.first + a].vertex == m.corners[f1.first + b].vertex && m.corners[f0.first + a].vertex >= u32(points) do shared += 1
		}
	}
	testing.expectf(t, shared == 2, "copies share their common edge points, saw %d", shared)
}

@(test)
duplicate_faces_refuses_bad_indices_atomically :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	faces, points := len(m.faces), len(m.positions)
	got, ok := scene.mesh_duplicate_faces(&m, {0, 99})
	testing.expect(t, !ok && len(got) == 0, "a bad index refuses the whole call")
	testing.expect(t, len(m.faces) == faces && len(m.positions) == points, "nothing changed on refusal")
}

@(test)
separate_moves_faces_points_frames_groups_and_images :: proc(t: ^testing.T) {
	m: scene.Mesh
	append(&m.positions, {-1,0,-1}, {0,0,-1}, {0,0,0}, {-1,0,0}, {1,0,1}, {2,0,1}, {2,0,2}, {1,0,2})
	_ = scene.mesh_add_face(&m, {0,1,2,3}, [][2]f32{{0,0},{1,0},{1,1},{0,1}})
	_ = scene.mesh_add_face(&m, {4,5,6,7})
	append(&m.groups, strings.clone("part"))
	append(&m.group_images, strings.clone("tex.png"))
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p + {0, 0, 1})
	append(&m.frames, moved)
	append(&m.frame_names, strings.clone("frame0"), strings.clone("frame1"))
	m.source = strings.clone("model.obj")
	defer scene.mesh_destroy(&m)
	part, ok := scene.mesh_separate(&m, {0})
	testing.expect(t, part.source == "", "the part has no file yet, so saving never writes it over model.obj")
	defer scene.mesh_destroy(&part)
	testing.expect(t, ok, "the face separates")
	testing.expect(t, len(part.faces) == 1 && len(part.positions) == 4, "part has the face and its four points")
	testing.expect(t, len(part.frames) == 1 && len(part.frames[0]) == 4, "part copies the animation frame")
	testing.expect(t, len(m.faces) == 1 && len(m.positions) == 4, "m keeps only the other face and its points")
	testing.expectf(t, len(m.frames[0]) == len(m.positions), "m's frame stays in step after dropping points")
	testing.expect(t, len(part.groups) == 1 && part.groups[0] == "part", "groups copied")
	testing.expect(t, len(part.group_images) == 1 && part.group_images[0] == "tex.png", "group image copied")
	testing.expect(t, len(part.frame_names) == 2 && part.frame_names[1] == "frame1", "frame names copied")
	testing.expect(t, part.corners[0].uv == [2]f32{0, 0}, "UVs copied")
}

@(test)
separate_refuses_bad_indices_atomically :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	faces, points := len(m.faces), len(m.positions)
	part, ok := scene.mesh_separate(&m, {0, 99})
	testing.expect(t, !ok && len(part.faces) == 0, "a bad index refuses the whole call")
	testing.expect(t, len(m.faces) == faces && len(m.positions) == points, "m is untouched on refusal")
}

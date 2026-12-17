// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math/linalg"
import "core:testing"
import "src:scene"

@(private)
mirror_volume :: proc(m: scene.Mesh) -> f32 {
	v: f32
	tris := scene.mesh_triangles(m, context.temp_allocator)
	for i := 0; i < len(tris); i += 3 {
		a := m.positions[m.corners[tris[i]].vertex]
		b := m.positions[m.corners[tris[i + 1]].vertex]
		c := m.positions[m.corners[tris[i + 2]].vertex]
		v += linalg.dot(a, linalg.cross(b, c)) / 6
	}
	return v
}

@(private)
half_box :: proc() -> scene.Mesh {
	m := scene.mesh_box({2, 2, 2})
	// Remove the x = -1 face, then squash the remaining solid onto 0..1 in x.
	for f, fi in m.faces {
		all_left := true
		for k in 0 ..< f.count do if m.positions[m.corners[f.first + k].vertex].x > -0.99 do all_left = false
		if all_left {
			_ = scene.mesh_delete_face(&m, fi)
			break
		}
	}
	// mesh_delete_face may renumber points; the x values are still -1..1.
	for &p in m.positions do p.x = (p.x + 1) * 0.5
	return m
}


@(test)
mirror_a_half_box_closes_it_and_doubles_volume :: proc(t: ^testing.T) {
	m := half_box()
	defer scene.mesh_destroy(&m)
	testing.expectf(t, abs(mirror_volume(m) - 4) < 1e-3, "half box volume %v", mirror_volume(m))
	faces, points := len(m.faces), len(m.positions)
	testing.expect(t, scene.mesh_mirror(&m, 0), "mirror succeeds")
	testing.expectf(t, len(m.positions) == points + 4, "plane points are shared, four are copied: %d -> %d", points, len(m.positions))
	testing.expectf(t, len(m.faces) == faces * 2, "every face copied: %d -> %d", faces, len(m.faces))
	testing.expectf(t, abs(mirror_volume(m) - 8) < 1e-3, "mirrored half box is closed with double volume: %v", mirror_volume(m))
}

@(test)
mirror_keeps_frames_and_uvs_in_step :: proc(t: ^testing.T) {
	m := half_box()
	defer scene.mesh_destroy(&m)
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p + {0, 1, 0})
	append(&m.frames, moved)
	original_last := m.faces[len(m.faces) - 1]
	uv_before := m.corners[original_last.first].uv
	testing.expect(t, scene.mesh_mirror(&m, 0), "mirror succeeds")
	testing.expectf(t, len(m.frames[0]) == len(m.positions), "mirrored animation frame is aligned")
	last := m.faces[len(m.faces) - 1]
	testing.expectf(t, m.corners[last.first + last.count - 1].uv == uv_before, "mirrored corners keep texture positions")
	testing.expect(t, !scene.mesh_mirror(&m, 3), "axis outside 0..2 is refused")
}

@(test)
mirroring_a_closed_half_leaves_no_face_inside :: proc(t: ^testing.T) {
	// A closed half box, x from 0 to 1, with its cut side on the mirror plane.
	m := scene.mesh_box({1, 2, 2})
	defer scene.mesh_destroy(&m)
	for &p in m.positions do p.x += 0.5
	testing.expect(t, scene.mesh_mirror(&m, 0), "it mirrors")
	testing.expectf(t, len(m.faces) == 10, "five outside faces a side, the two cut faces gone: %d", len(m.faces))
	for f in m.faces {
		all_on := true
		for k in f.first ..< f.first + f.count do if m.positions[m.corners[k].vertex].x != 0 do all_on = false
		testing.expect(t, !all_on, "no face lies on the mirror plane")
	}
	testing.expect(t, len(m.positions) == 12, "the four points on the plane are shared")
}

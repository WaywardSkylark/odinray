// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:math/linalg"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:trace"

@(private)
concave_l_mesh :: proc() -> scene.Mesh {
	m: scene.Mesh
	// Counter-clockwise L in the xy plane, z = 0, area 3; notch is x > 1, y > 1.
	append(&m.positions, {0,0,0}, {2,0,0}, {2,1,0}, {1,1,0}, {1,2,0}, {0,2,0})
	_ = scene.mesh_add_face(&m, {0,1,2,3,4,5})
	return m
}

@(test)
mesh_triangles_ear_clips_a_concave_face :: proc(t: ^testing.T) {
	m := concave_l_mesh()
	defer scene.mesh_destroy(&m)
	tris := scene.mesh_triangles(m)
	defer delete(tris)
	testing.expectf(t, len(tris) == 12, "an L hexagon gives four triangles, got %d corners", len(tris))
	area: f32
	for i := 0; i < len(tris); i += 3 {
		a := m.positions[m.corners[tris[i]].vertex]
		b := m.positions[m.corners[tris[i + 1]].vertex]
		c := m.positions[m.corners[tris[i + 2]].vertex]
		area += (((b.x - a.x) * (c.y - a.y)) - ((b.y - a.y) * (c.x - a.x))) * 0.5
	}
	testing.expectf(t, abs(area - 3) < 1e-4, "triangle area matches the L area, got %v", area)
}

@(test)
concave_l_face_renders_picks_and_traces_correctly :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 4, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0, 0, 0}, horizon = {0, 0, 0}}
	append(&s.lights, scene.Light{dir = maths.normalize({0, 0, 1}), color = {1, 1, 1}})
	mat := scene.add_material(&s, scene.Material{color = {1, 0, 0}})
	mid := scene.add_mesh(&s, concave_l_mesh())
	nid := scene.add_node(&s, "L", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	defer scene.destroy(&s)
	node := scene.find_node(&s, nid)

	// Tracer: rays through solid miss nowhere; the notch ray misses.
	_, solid := trace.hit_scene(&s, scene.Ray{origin = {0.5, 0.5, 5}, dir = {0, 0, -1}})
	_, notch := trace.hit_scene(&s, scene.Ray{origin = {1.5, 1.5, 5}, dir = {0, 0, -1}})
	testing.expect(t, solid, "the tracer hits the L solid")
	testing.expect(t, !notch, "the tracer misses the L notch")

	// Picker: project both points to pixels and pick there.
	vp := linalg.matrix_mul(scene.camera_proj(s.camera, 1), scene.camera_view(s.camera))
	sp, _, _ := raster.project(vp, {0.5, 0.5, 0}, 96, 96)
	np, _, _ := raster.project(vp, {1.5, 1.5, 0}, 96, 96)
	testing.expect(t, raster.pick_mesh_face(&s, node, int(sp.x), int(sp.y), 96, 96) == 0, "picking the L solid hits face 0")
	testing.expect(t, raster.pick_mesh_face(&s, node, int(np.x), int(np.y), 96, 96) == -1, "picking the L notch misses")

	// Raster renderer: the notch pixel stays background while the solid pixel is lit.
	v := raster.target_make(96, 96)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	solid_colour := v.color[int(sp.y) * 96 + int(sp.x)]
	notch_colour := v.color[int(np.y) * 96 + int(np.x)]
	testing.expectf(t, solid_colour != notch_colour, "the rendered L differs at the notch: %06x vs %06x", solid_colour, notch_colour)
	testing.expect(t, (solid_colour >> 16) > (solid_colour & 0xff), "the solid pixel is lit red")
}

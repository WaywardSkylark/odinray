// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for UV picking on mesh surfaces: ./build.sh test
package tests

import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"

// A tiny quad and triangle in the z=0 plane, with deliberately asymmetric corner UVs and two
// different group indices so swapped corners, fan order or group reporting all show up.
@(private="file")
paint_pick_test_mesh :: proc() -> scene.Mesh {
	m: scene.Mesh
	append(&m.positions,
		scene.Vec3{-1, -1, 0},   // 0
		scene.Vec3{0, -1, 0},    // 1
		scene.Vec3{0, 1, 0},     // 2
		scene.Vec3{-1, 1, 0},    // 3
		scene.Vec3{1, -1, 0},    // 4
		scene.Vec3{0.5, 1, 0})   // 5
	append(&m.groups, strings.clone("left"), strings.clone("unused"), strings.clone("right"))

	quad := [4]u32{0, 1, 2, 3}
	quad_uvs := [4][2]f32{{0.125, 0.25}, {0.55, 0.30}, {0.70, 0.85}, {0.20, 0.70}}
	scene.mesh_add_face(&m, quad[:], quad_uvs[:], 0)

	tri := [3]u32{1, 4, 5}
	tri_uvs := [3][2]f32{{0.90, 0.10}, {0.75, 0.45}, {0.60, 0.95}}
	scene.mesh_add_face(&m, tri[:], tri_uvs[:], 2)
	return m
}

@(private="file")
paint_pick_xform_point :: proc(xf: scene.Transform, p: maths.Vec3) -> maths.Vec3 {
	return linalg.quaternion_mul_vector3(xf.rotation, p * xf.scale) + xf.position
}

@(private="file")
paint_pick_project :: proc(s: ^scene.Scene, p: maths.Vec3, w, h: int) -> (x, y: int, ok: bool) {
	view := scene.camera_view(s.camera)
	proj := scene.camera_proj(s.camera, f32(w) / f32(h))
	v := linalg.matrix_mul_vector(view, [4]f32{p.x, p.y, p.z, 1})
	clip := linalg.matrix_mul_vector(proj, v)
	if clip.w <= 1e-5 do return 0, 0, false
	return int((clip.x / clip.w * 0.5 + 0.5) * f32(w)),
		int((0.5 - clip.y / clip.w * 0.5) * f32(h)), true
}

// Independent ray/plane barycentric interpolation used as the oracle for the test pixels.
@(private="file")
paint_pick_expected_uv :: proc(ray: maths.Ray, a, b, c: maths.Vec3, uva, uvb, uvc: [2]f32) -> (uv: [2]f32, ok: bool) {
	n := maths.cross(b - a, c - a)
	n2 := maths.dot(n, n)
	if n2 < 1e-16 do return {}, false
	denom := maths.dot(ray.dir, n)
	if math.abs(denom) < 1e-8 do return {}, false
	t := maths.dot(a - ray.origin, n) / denom
	if t <= 1e-4 do return {}, false
	p := ray.origin + ray.dir * t
	wa := maths.dot(maths.cross(b - p, c - p), n) / n2
	wb := maths.dot(maths.cross(c - p, a - p), n) / n2
	wc := 1 - wa - wb
	if wa < -1e-5 || wb < -1e-5 || wc < -1e-5 do return {}, false
	return {
		uva.x * wa + uvb.x * wb + uvc.x * wc,
		uva.y * wa + uvb.y * wb + uvc.y * wc,
	}, true
}

@(private="file")
paint_pick_check :: proc(
	t: ^testing.T,
	s: ^scene.Scene,
	node: ^scene.Node,
	m: ^scene.Mesh,
	xf: scene.Transform,
	c0, c1, c2: int,
	target_local: maths.Vec3,
	want_group: int,
	w, h: int,
	label: string,
) {
	k0 := m.corners[c0]
	k1 := m.corners[c1]
	k2 := m.corners[c2]
	w0 := paint_pick_xform_point(xf, m.positions[int(k0.vertex)])
	w1 := paint_pick_xform_point(xf, m.positions[int(k1.vertex)])
	w2 := paint_pick_xform_point(xf, m.positions[int(k2.vertex)])
	target_w := paint_pick_xform_point(xf, target_local)

	px, py, pok := paint_pick_project(s, target_w, w, h)
	testing.expectf(t, pok, "%s: target projects into the viewport", label)
	if !pok do return

	ray := scene.camera_ray(s.camera, (f32(px) + 0.5) / f32(w), (f32(py) + 0.5) / f32(h), f32(w) / f32(h))
	want_uv, hit := paint_pick_expected_uv(ray, w0, w1, w2, k0.uv, k1.uv, k2.uv)
	testing.expectf(t, hit, "%s: pixel-centre ray hits the intended triangle", label)
	if !hit do return

	got_uv, got_group, ok := raster.pick_mesh_uv(s, node, px, py, w, h)
	testing.expectf(t, ok, "%s: pick hits at pixel (%d,%d)", label, px, py)
	if !ok do return
	testing.expectf(t, got_group == want_group, "%s: group is %d, got %d", label, want_group, got_group)
	err := max(abs(got_uv.x - want_uv.x), abs(got_uv.y - want_uv.y))
	testing.expectf(t, err < 1e-4, "%s: uv is (%f,%f), want (%f,%f)", label, got_uv.x, got_uv.y, want_uv.x, want_uv.y)
}

@(test)
paint_pick_uv_interpolates_across_triangles_and_groups :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mid := scene.add_mesh(&s, paint_pick_test_mesh())
	nid := scene.add_node(&s, "PaintMesh", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, 0)
	s.camera = scene.Camera{
		target = {0, 0, 0},
		yaw = 0,
		pitch = 0,
		distance = 5,
		fov_y = math.to_radians_f32(45),
	}
	node := scene.find_node(&s, nid)
	m := scene.find_mesh(&s, mid)
	w, h := 320, 240

	// Face 0 is a quad fanned as (0,1,2) then (0,2,3); face 1 is triangle (4,5,6) in group 2.
	paint_pick_check(t, &s, node, m, scene.IDENTITY, 0, 1, 2, {-0.35, -0.5, 0}, 0, w, h, "quad triangle 0")
	paint_pick_check(t, &s, node, m, scene.IDENTITY, 0, 2, 3, {-0.65, 0.5, 0}, 0, w, h, "quad triangle 1")
	paint_pick_check(t, &s, node, m, scene.IDENTITY, 4, 5, 6, {0.50, -0.2, 0}, 2, w, h, "triangle group")
	paint_pick_check(t, &s, node, m, scene.IDENTITY, 4, 5, 6, {0.55, 0.2, 0}, 2, w, h, "triangle group upper")
}

@(test)
paint_pick_uv_misses_outside_the_model :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mid := scene.add_mesh(&s, paint_pick_test_mesh())
	nid := scene.add_node(&s, "PaintMesh", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, 0)
	s.camera = scene.Camera{
		target = {0, 0, 0},
		yaw = 0,
		pitch = 0,
		distance = 5,
		fov_y = math.to_radians_f32(45),
	}
	node := scene.find_node(&s, nid)
	w, h := 320, 240

	for p in ([2][2]int{{2, 2}, {w - 3, 2}}) {
		_, _, ok := raster.pick_mesh_uv(&s, node, p.x, p.y, w, h)
		testing.expectf(t, !ok, "pixel (%d,%d) is outside the mesh and misses", p.x, p.y)
	}
}

@(test)
paint_pick_uv_follows_parent_and_tag_transforms :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)

	parent_mesh := scene.mesh_box({1, 1, 1})
	tag := scene.Mesh_Tag{name = strings.clone("mount")}
	append(&tag.frames, scene.Mesh_Tag_Frame{
		origin = {0.5, -0.25, 0},
		axis = {{0, 1, 0}, {-1, 0, 0}, {0, 0, 1}},
	})
	append(&parent_mesh.tags, tag)
	parent_mid := scene.add_mesh(&s, parent_mesh)
	child_mid := scene.add_mesh(&s, paint_pick_test_mesh())

	parent_id := scene.add_node(&s, "Parent", scene.Shape(scene.Mesh_Ref{mesh = parent_mid}), {1, 0.5, 0}, 0)
	pn := scene.find_node(&s, parent_id)
	pn.xform.rotation = linalg.quaternion_from_euler_angle_z_f32(math.to_radians_f32(30))
	pn.xform.scale = {1.5, 1.5, 1.5}

	child_id := scene.add_node(&s, "Child", scene.Shape(scene.Mesh_Ref{mesh = child_mid}), {0.25, -0.25, 0}, 0)
	cn := scene.find_node(&s, child_id)
	cn.parent = parent_id
	cn.tag = strings.clone("mount")
	cn.xform.rotation = linalg.quaternion_from_euler_angle_z_f32(math.to_radians_f32(-20))
	cn.xform.scale = {0.8, 0.8, 0.8}

	xf := scene.node_world_xform(&s, cn)
	s.camera = scene.Camera{
		target = xf.position,
		yaw = 0,
		pitch = 0,
		distance = 6,
		fov_y = math.to_radians_f32(45),
	}
	m := scene.find_mesh(&s, child_mid)
	w, h := 320, 240

	paint_pick_check(t, &s, cn, m, xf, 0, 1, 2, {-0.35, -0.5, 0}, 0, w, h, "parented/tagged quad triangle 0")
	paint_pick_check(t, &s, cn, m, xf, 4, 5, 6, {0.50, -0.2, 0}, 2, w, h, "parented/tagged triangle")
}

@(test)
paint_pick_uv_radius_scales_with_screen_size :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mid := scene.add_mesh(&s, paint_pick_test_mesh())
	nid1 := scene.add_node(&s, "PaintMesh1x", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, 0)
	nid2 := scene.add_node(&s, "PaintMesh2x", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, 0)
	n1 := scene.find_node(&s, nid1)
	n2 := scene.find_node(&s, nid2)
	n2.xform.scale = {2, 2, 2}
	s.camera = scene.Camera{
		target = {0, 0, 0},
		yaw = 0,
		pitch = 0,
		distance = 5,
		fov_y = math.to_radians_f32(45),
	}
	w, h := 320, 240
	px, py, pok := paint_pick_project(&s, {-0.5, -0.4, 0}, w, h)
	testing.expect(t, pok, "the test point projects into the viewport")
	if !pok do return
	size_px := 8
	fallback := f32(0.05)

	radii: [2]f32
	for n, i in ([2]^scene.Node{n1, n2}) {
		uv, group, radius, ok := raster.pick_mesh_uv_radius(&s, n, px, py, w, h, size_px, fallback)
		testing.expectf(t, ok, "node %d: radius pick hits", i)
		if !ok do return
		testing.expectf(t, group == 0, "node %d: group is 0, got %d", i, group)
		centre_uv, centre_group, centre_ok := raster.pick_mesh_uv(&s, n, px, py, w, h)
		testing.expectf(t, centre_ok && centre_group == group && centre_uv == uv,
			"node %d: centre uv/group match pick_mesh_uv", i)
		edge_uv, edge_group, edge_ok := raster.pick_mesh_uv(&s, n, px + size_px, py, w, h)
		testing.expectf(t, edge_ok && edge_group == group, "node %d: offset pixel hits the same group", i)
		if !edge_ok do return
		want_d := linalg.length([2]f32{edge_uv.x - uv.x, edge_uv.y - uv.y})
		testing.expectf(t, want_d > 1e-7, "node %d: uv difference is meaningful (%f)", i, want_d)
		testing.expectf(t, abs(radius - want_d) < 1e-5,
			"node %d: radius %f matches independently picked uv difference %f", i, radius, want_d)
		radii[i] = radius
	}
	// At the same camera plane a 2x world scale halves the UV change per pixel, so the UV
	// radius for a fixed pixel brush should be about half.
	ratio := radii[0] / radii[1]
	testing.expectf(t, abs(ratio - 2) < 0.05,
		"2x node has about half the uv radius: ratio %f (r1=%f, r2=%f)", ratio, radii[0], radii[1])
}

@(test)
paint_pick_uv_radius_stays_local_at_silhouettes_and_seams :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	// Two side-by-side quads in ONE group whose pictures sit far apart: a uv seam down the middle,
	// as on most real models (the Khronos Duck flooded with the old second-pick measurement).
	m: scene.Mesh
	append(&m.positions, scene.Vec3{-1, -1, 0}, {0, -1, 0}, {0, 1, 0}, {-1, 1, 0}, {1, -1, 0}, {1, 1, 0})
	append(&m.groups, strings.clone("one"))
	scene.mesh_add_face(&m, []u32{0, 1, 2, 3}, [][2]f32{{0, 0.1}, {0.1, 0.1}, {0.1, 0}, {0, 0}}, 0)
	scene.mesh_add_face(&m, []u32{1, 4, 5, 2}, [][2]f32{{0.9, 0.9}, {1, 0.9}, {1, 0.8}, {0.9, 0.8}}, 0)
	mid := scene.add_mesh(&s, m)
	nid := scene.add_node(&s, "Seam", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, 0)
	node := scene.find_node(&s, nid)
	s.camera = scene.Camera{target = {0, 0, 0}, distance = 5, fov_y = math.to_radians_f32(45)}
	w, h := 320, 240
	size_px := 24
	fallback := f32(0.037)
	cx, cy, cok := paint_pick_project(&s, {-0.5, 0, 0}, w, h)   // middle of the left quad
	sx, sy, sok := paint_pick_project(&s, {-0.05, 0, 0}, w, h)  // just left of the seam
	ex, ey, eok := paint_pick_project(&s, {-0.95, 0.95, 0}, w, h) // by the outline
	testing.expect(t, cok && sok && eok, "the test points project")
	_, _, inner, iok := raster.pick_mesh_uv_radius(&s, node, cx, cy, w, h, size_px, fallback)
	_, _, seam, seok := raster.pick_mesh_uv_radius(&s, node, sx, sy, w, h, size_px, fallback)
	_, _, edge, edok := raster.pick_mesh_uv_radius(&s, node, ex, ey, w, h, size_px, fallback)
	testing.expect(t, iok && seok && edok, "all three hit the model")
	testing.expectf(t, inner > 0 && inner < 0.1, "a 24 px brush covers part of the 0.1-wide picture patch: %f", inner)
	testing.expectf(t, abs(seam - inner) < inner * 0.05, "next to a seam the radius stays local: %f vs %f", seam, inner)
	testing.expectf(t, abs(edge - inner) < inner * 0.05, "by the outline the radius stays local: %f vs %f", edge, inner)
}

@(test)
paint_pick_uv_radius_nonpositive_size_uses_fallback :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mid := scene.add_mesh(&s, paint_pick_test_mesh())
	nid := scene.add_node(&s, "PaintMesh", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, 0)
	node := scene.find_node(&s, nid)
	s.camera = scene.Camera{
		target = {0, 0, 0},
		yaw = 0,
		pitch = 0,
		distance = 5,
		fov_y = math.to_radians_f32(45),
	}
	w, h := 320, 240
	fallback := f32(0.061)
	px, py := 131, 143

	centre_uv, centre_group, centre_ok := raster.pick_mesh_uv(&s, node, px, py, w, h)
	testing.expect(t, centre_ok, "interior pixel hits")
	for size_px in ([2]int{0, -4}) {
		uv, group, radius, ok := raster.pick_mesh_uv_radius(&s, node, px, py, w, h, size_px, fallback)
		testing.expectf(t, ok, "size_px=%d: interior pixel hits", size_px)
		testing.expectf(t, group == centre_group, "size_px=%d: group matches pick_mesh_uv", size_px)
		testing.expectf(t, uv == centre_uv, "size_px=%d: uv matches pick_mesh_uv", size_px)
		testing.expectf(t, radius == fallback, "size_px=%d: radius falls back to %f, got %f", size_px, fallback, radius)
	}

	_, _, _, miss_ok := raster.pick_mesh_uv_radius(&s, node, 2, 2, w, h, 8, fallback)
	testing.expect(t, !miss_ok, "off-model pixel returns ok=false")
}

@(test)
paint_pick_uv_follows_the_animation_frame_on_show :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	m := paint_pick_test_mesh()
	moved: [dynamic]scene.Vec3   // frame 1: the whole model 3 units up
	for p in m.positions do append(&moved, p + {0, 3, 0})
	append(&m.frames, moved)
	mid := scene.add_mesh(&s, m)
	nid := scene.add_node(&s, "Posed", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, 0)
	s.camera = scene.Camera{target = {0, 1.5, 0}, distance = 9, fov_y = math.to_radians_f32(45)}
	scene.mesh_show_frame(&s, mid, 1)
	w, h := 320, 240
	px, py, ok := paint_pick_project(&s, {-0.5, 3, 0}, w, h)
	testing.expect(t, ok, "the posed quad projects")
	_, _, hit := raster.pick_mesh_uv(&s, scene.find_node(&s, nid), px, py, w, h)
	testing.expect(t, hit, "painting hits the model where the shown frame draws it")
	px, py, ok = paint_pick_project(&s, {-0.5, 0, 0}, w, h)
	_, _, hit = raster.pick_mesh_uv(&s, scene.find_node(&s, nid), px, py, w, h)
	testing.expect(t, !hit, "and not where frame 0 would be")
}

// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the mesh edit overlay: real face edges, point handles and their depth test.
package tests

import "core:math"
import "core:math/linalg"
import "core:sync"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"

MESH_EDIT_WIRE_COLOUR :: u32(0x0012ef34)
MESH_EDIT_POINT_COLOUR :: u32(0x00f0a020)
MESH_EDIT_TINT_COLOUR :: u32(0x003366cc)
MESH_EDIT_HOVER_COLOUR :: u32(0x00ff30a0)

mesh_edit_test_fill_far :: proc(v: ^raster.Target) {
	for &d in v.depth do d = 1 / scene.FAR
	for &c in v.color do c = 0
}

mesh_edit_test_count :: proc(v: ^raster.Target, colour: u32) -> int {
	n := 0
	for c in v.color do if c == colour do n += 1
	return n
}

mesh_edit_test_world :: proc(n: ^scene.Node, p: maths.Vec3) -> maths.Vec3 {
	return linalg.quaternion_mul_vector3(n.xform.rotation, p * n.xform.scale) + n.xform.position
}

mesh_edit_test_box_scene :: proc() -> (s: scene.Scene, id: scene.Node_ID) {
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.7, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	mid := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	id = scene.add_node(&s, "Box", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	return
}

@(test)
mesh_wire_draws_ngon_face_edges :: proc(t: ^testing.T) {
	s, id := mesh_edit_test_box_scene()
	defer scene.destroy(&s)
	v := raster.target_make(96, 64)
	defer raster.target_destroy(&v)
	mesh_edit_test_fill_far(&v)

	raster.draw_mesh_wire(&v, &s, scene.find_node(&s, id), MESH_EDIT_WIRE_COLOUR)
	testing.expect(t, mesh_edit_test_count(&v, MESH_EDIT_WIRE_COLOUR) > 0, "a box mesh draws its face edges")
}

@(test)
mesh_wire_respects_the_depth_buffer :: proc(t: ^testing.T) {
	s, id := mesh_edit_test_box_scene()
	defer scene.destroy(&s)
	v := raster.target_make(96, 64)
	defer raster.target_destroy(&v)
	mesh_edit_test_fill_far(&v)
	for &d in v.depth do d = 1.0   // an occluder at the camera hides the whole box

	raster.draw_mesh_wire(&v, &s, scene.find_node(&s, id), MESH_EDIT_WIRE_COLOUR)
	testing.expect(t, mesh_edit_test_count(&v, MESH_EDIT_WIRE_COLOUR) == 0, "wire behind an occluder is not drawn")
}

@(test)
mesh_points_draw_small_squares :: proc(t: ^testing.T) {
	s, id := mesh_edit_test_box_scene()
	defer scene.destroy(&s)
	v := raster.target_make(96, 64)
	defer raster.target_destroy(&v)
	mesh_edit_test_fill_far(&v)

	raster.draw_mesh_points(&v, &s, scene.find_node(&s, id), MESH_EDIT_POINT_COLOUR)
	n := mesh_edit_test_count(&v, MESH_EDIT_POINT_COLOUR)
	testing.expect(t, n > 0, "a box mesh draws point handles")
	testing.expectf(t, n <= 8 * 9, "eight 3x3 point squares write at most 72 pixels, wrote %d", n)
}

@(test)
mesh_point_behind_an_occluder_is_not_drawn :: proc(t: ^testing.T) {
	s, id := mesh_edit_test_box_scene()
	defer scene.destroy(&s)
	v := raster.target_make(96, 64)
	defer raster.target_destroy(&v)
	mesh_edit_test_fill_far(&v)

	node := scene.find_node(&s, id)
	if node == nil do return
	shape, is_shape := node.kind.(scene.Shape)
	if !is_shape do return
	ref, is_mesh := shape.(scene.Mesh_Ref)
	if !is_mesh do return
	mesh := scene.find_mesh(&s, ref.mesh)
	testing.expect(t, mesh != nil, "the box mesh is found")
	if mesh == nil || len(mesh.positions) == 0 do return

	// Find the pixel of one point, then make the depth buffer claim a near occluder there.
	vp := raster.viewport_matrix(&s, f32(v.w) / f32(v.h))
	screen, _, ok := raster.project(vp, mesh_edit_test_world(node, mesh.positions[0]), v.w, v.h)
	testing.expect(t, ok, "the first point projects")
	if !ok do return
	cx := int(math.floor(screen.x))
	cy := int(math.floor(screen.y))
	if cx < 1 || cy < 1 || cx >= v.w - 1 || cy >= v.h - 1 do return
	for yy in cy - 1 ..= cy + 1 {
		for xx in cx - 1 ..= cx + 1 do v.depth[yy * v.w + xx] = 1.0
	}

	raster.draw_mesh_points(&v, &s, node, MESH_EDIT_POINT_COLOUR)
	hidden := true
	for yy in cy - 1 ..= cy + 1 {
		for xx in cx - 1 ..= cx + 1 {
			if v.color[yy * v.w + xx] == MESH_EDIT_POINT_COLOUR do hidden = false
		}
	}
	testing.expect(t, hidden, "a point behind an occluder writes no pixel")
	testing.expect(t, mesh_edit_test_count(&v, MESH_EDIT_POINT_COLOUR) > 0, "the other points are still drawn")
}

@(test)
mesh_face_tint_fills_a_picked_box_face :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	s, id := mesh_edit_test_box_scene()
	defer scene.destroy(&s)
	v := raster.target_make(96, 64)
	defer raster.target_destroy(&v)
	mesh_edit_test_fill_far(&v)
	raster.draw(&v, &s)   // real surface depth, so the tint is tested against the face itself

	faces := [1]int{1}   // the +z box face, toward the camera
	raster.draw_mesh_faces_tint(&v, &s, scene.find_node(&s, id), faces[:], MESH_EDIT_TINT_COLOUR)
	tinted := 0
	for p in v.color do if p != 0 && p != MESH_EDIT_TINT_COLOUR do tinted += 1
	testing.expect(t, tinted > 0, "a picked box face is tinted through the picture")
}

@(test)
mesh_face_tint_hides_behind_an_occluder :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	s, id := mesh_edit_test_box_scene()
	defer scene.destroy(&s)
	v := raster.target_make(96, 64)
	defer raster.target_destroy(&v)
	mesh_edit_test_fill_far(&v)
	raster.draw(&v, &s)
	for &d in v.depth do d = 1.0   // an occluder at the camera hides the whole box
	for &c in v.color do c = 0

	faces := [1]int{1}
	raster.draw_mesh_faces_tint(&v, &s, scene.find_node(&s, id), faces[:], MESH_EDIT_TINT_COLOUR)
	n := 0
	for p in v.color do if p != 0 do n += 1
	testing.expectf(t, n == 0, "a tinted face behind an occluder writes no pixel (%d)", n)
}

@(test)
mesh_wire_does_not_draw_triangle_diagonals :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 6, fov_y = math.to_radians_f32(45)}
	m: scene.Mesh
	append(&m.positions, scene.Vec3{-1, -1, 0}, scene.Vec3{1, -1, 0}, scene.Vec3{1, 1, 0}, scene.Vec3{-1, 1, 0})
	testing.expect(t, scene.mesh_add_face(&m, {0, 1, 2, 3}), "one quad is added")
	mid := scene.add_mesh(&s, m)
	id := scene.add_node(&s, "Quad", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, 0)
	defer scene.destroy(&s)

	v := raster.target_make(96, 96)
	defer raster.target_destroy(&v)
	mesh_edit_test_fill_far(&v)
	raster.draw_mesh_wire(&v, &s, scene.find_node(&s, id), MESH_EDIT_WIRE_COLOUR)
	testing.expect(t, mesh_edit_test_count(&v, MESH_EDIT_WIRE_COLOUR) > 0, "the quad's perimeter is drawn")
	centre := v.color[(v.h / 2) * v.w + v.w / 2]
	testing.expect(t, centre != MESH_EDIT_WIRE_COLOUR, "the triangle fan's diagonal through the middle is not drawn")
}


@(test)
mesh_wire_on_a_flat_quad_is_solid :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 6, fov_y = math.to_radians_f32(45)}
	m: scene.Mesh
	append(&m.positions, scene.Vec3{-1, -1, 0}, scene.Vec3{1, -1, 0}, scene.Vec3{1, 1, 0}, scene.Vec3{-1, 1, 0})
	_ = scene.mesh_add_face(&m, {0, 1, 2, 3})
	mid := scene.add_mesh(&s, m)
	id := scene.add_node(&s, "Quad", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, 0)
	defer scene.destroy(&s)
	node := scene.find_node(&s, id)
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	raster.draw_mesh_wire(&v, &s, node, MESH_EDIT_WIRE_COLOUR)
	on := mesh_edit_test_count(&v, MESH_EDIT_WIRE_COLOUR)
	for &d in v.depth do d = 1 / scene.FAR
	raster.draw_mesh_wire(&v, &s, node, MESH_EDIT_WIRE_COLOUR)
	// The far pass overwrites the same colour; count just needs to be the same at both depths.
	far := mesh_edit_test_count(&v, MESH_EDIT_WIRE_COLOUR)
	testing.expectf(t, far == on, "quad wire is solid: on %d far %d", on, far)
}

@(test)
mesh_picked_points_draw_bigger_outlined_handles :: proc(t: ^testing.T) {
	s, id := mesh_edit_test_box_scene()
	defer scene.destroy(&s)
	node := scene.find_node(&s, id)
	if node == nil do return
	shape, is_shape := node.kind.(scene.Shape)
	if !is_shape do return
	ref, is_mesh := shape.(scene.Mesh_Ref)
	if !is_mesh do return
	mesh := scene.find_mesh(&s, ref.mesh)
	if mesh == nil do return

	v := raster.target_make(96, 64)
	defer raster.target_destroy(&v)
	mesh_edit_test_fill_far(&v)
	picked := [1]int{7}
	ui_colour := u32(0x00ff2070)
	raster.draw_mesh_points(&v, &s, node, MESH_EDIT_POINT_COLOUR, picked[:], ui_colour)

	vp := raster.viewport_matrix(&s, f32(v.w) / f32(v.h))
	screen, _, ok := raster.project(vp, mesh_edit_test_world(node, mesh.positions[7]), v.w, v.h)
	testing.expect(t, ok, "the picked point projects")
	if ok {
		cx := int(math.floor(screen.x))
		cy := int(math.floor(screen.y))
		testing.expectf(t, v.color[cy * v.w + cx] == MESH_EDIT_POINT_COLOUR,
			"the picked point keeps its normal centre (%08x)", v.color[cy * v.w + cx])
		testing.expectf(t, v.color[cy * v.w + cx + 2] == ui_colour,
			"the picked point has a ring two pixels out (%08x)", v.color[cy * v.w + cx + 2])
	}

	// A normal-only draw must not have the outer ring.
	v2 := raster.target_make(96, 64)
	defer raster.target_destroy(&v2)
	mesh_edit_test_fill_far(&v2)
	raster.draw_mesh_points(&v2, &s, node, MESH_EDIT_POINT_COLOUR)
	if ok {
		cx := int(math.floor(screen.x))
		cy := int(math.floor(screen.y))
		testing.expect(t, v2.color[cy * v2.w + cx + 2] != ui_colour, "the ring belongs to the picked set")
	}
}


@(test)
mesh_picked_edges_draw_thick :: proc(t: ^testing.T) {
	s, _ := mesh_edit_test_box_scene()
	defer scene.destroy(&s)
	cam_view := scene.camera_view(s.camera)
	vp := linalg.matrix_mul(scene.camera_proj(s.camera, 96.0 / 64.0), cam_view)
	a, b := maths.Vec3{-1, 1, 1}, maths.Vec3{1, 1, 1}   // the box's top front edge

	thin := raster.target_make(96, 64)
	defer raster.target_destroy(&thin)
	mesh_edit_test_fill_far(&thin)
	raster.mesh_edit_world_line(&thin, vp, cam_view, a, b, MESH_EDIT_TINT_COLOUR, 1)

	thick := raster.target_make(96, 64)
	defer raster.target_destroy(&thick)
	mesh_edit_test_fill_far(&thick)
	raster.mesh_edit_world_line(&thick, vp, cam_view, a, b, MESH_EDIT_TINT_COLOUR, 2)
	thin_n := mesh_edit_test_count(&thin, MESH_EDIT_TINT_COLOUR)
	thick_n := mesh_edit_test_count(&thick, MESH_EDIT_TINT_COLOUR)
	testing.expectf(t, thick_n > thin_n, "the picked edge is thicker than one pixel: thin %d thick %d", thin_n, thick_n)

	for &d in thick.depth do d = 1.0
	for &c in thick.color do c = 0
	raster.mesh_edit_world_line(&thick, vp, cam_view, a, b, MESH_EDIT_TINT_COLOUR, 2)
	testing.expect(t, mesh_edit_test_count(&thick, MESH_EDIT_TINT_COLOUR) == 0, "the thick edge obeys depth")
}

@(test)
mesh_hover_draws_point_face_and_edge :: proc(t: ^testing.T) {
	s, id := mesh_edit_test_box_scene()
	defer scene.destroy(&s)
	node := scene.find_node(&s, id)
	testing.expect(t, node != nil, "the box node is found")
	if node == nil do return

	// Hover point 7: a 5x5 hover ring around the normal 3x3 point handles.
	vp_t := raster.target_make(96, 64)
	defer raster.target_destroy(&vp_t)
	mesh_edit_test_fill_far(&vp_t)
	raster.draw_mesh_hover(&vp_t, &s, node, .Point, 7, MESH_EDIT_HOVER_COLOUR, MESH_EDIT_POINT_COLOUR)
	testing.expect(t, mesh_edit_test_count(&vp_t, MESH_EDIT_HOVER_COLOUR) > 0, "hover point draws its ring in the hover colour")
	testing.expect(t, mesh_edit_test_count(&vp_t, MESH_EDIT_POINT_COLOUR) > 0, "hover point still draws the normal points")

	// Hover edge 4, the Mesh.corners index starting a +z face edge.
	ve_t := raster.target_make(96, 64)
	defer raster.target_destroy(&ve_t)
	mesh_edit_test_fill_far(&ve_t)
	raster.draw_mesh_hover(&ve_t, &s, node, .Edge, 4, MESH_EDIT_HOVER_COLOUR, MESH_EDIT_POINT_COLOUR)
	testing.expect(t, mesh_edit_test_count(&ve_t, MESH_EDIT_HOVER_COLOUR) > 0, "hover edge draws in the hover colour")

	// Hover face 1, the +z face toward the camera; the tint blends at 45% over the picture.
	vf_t := raster.target_make(96, 64)
	defer raster.target_destroy(&vf_t)
	mesh_edit_test_fill_far(&vf_t)
	raster.draw_mesh_hover(&vf_t, &s, node, .Face, 1, MESH_EDIT_HOVER_COLOUR, MESH_EDIT_POINT_COLOUR)
	a := f32(0.45)
	tinted := u32(clamp(f32((MESH_EDIT_HOVER_COLOUR >> 16) & 0xff) * a, 0, 255)) << 16 |
		u32(clamp(f32((MESH_EDIT_HOVER_COLOUR >> 8) & 0xff) * a, 0, 255)) << 8 |
		u32(clamp(f32(MESH_EDIT_HOVER_COLOUR & 0xff) * a, 0, 255))
	testing.expect(t, mesh_edit_test_count(&vf_t, tinted) > 0, "hover face draws its tint over the picture")
}

@(test)
mesh_hover_hides_behind_an_occluder :: proc(t: ^testing.T) {
	s, id := mesh_edit_test_box_scene()
	defer scene.destroy(&s)
	node := scene.find_node(&s, id)
	testing.expect(t, node != nil, "the box node is found")
	if node == nil do return

	vp_t := raster.target_make(96, 64)
	defer raster.target_destroy(&vp_t)
	mesh_edit_test_fill_far(&vp_t)
	for &d in vp_t.depth do d = 1.0   // an occluder at the camera hides the whole box

	raster.draw_mesh_hover(&vp_t, &s, node, .Point, 7, MESH_EDIT_HOVER_COLOUR, MESH_EDIT_POINT_COLOUR)
	testing.expect(t, mesh_edit_test_count(&vp_t, MESH_EDIT_HOVER_COLOUR) == 0, "a hover point behind an occluder is not drawn")
	testing.expect(t, mesh_edit_test_count(&vp_t, MESH_EDIT_POINT_COLOUR) == 0, "normal points behind an occluder are not drawn")

	raster.draw_mesh_hover(&vp_t, &s, node, .Edge, 4, MESH_EDIT_HOVER_COLOUR, MESH_EDIT_POINT_COLOUR)
	testing.expect(t, mesh_edit_test_count(&vp_t, MESH_EDIT_HOVER_COLOUR) == 0, "a hover edge behind an occluder is not drawn")

	raster.draw_mesh_hover(&vp_t, &s, node, .Face, 1, MESH_EDIT_HOVER_COLOUR, MESH_EDIT_POINT_COLOUR)
	any := 0
	for p in vp_t.color do if p != 0 do any += 1
	testing.expectf(t, any == 0, "a hover face behind an occluder writes no pixel (%d)", any)
}

@(test)
mesh_hover_reads_on_light_and_dark_shapes :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	outline :: u32(0x00101820)
	for tone in ([2]f32{0.85, 0.08}) {
		s, id := mesh_edit_test_box_scene()
		defer scene.destroy(&s)
		s.materials[0].color = {tone, tone, tone}
		scene.touch(&s)
		node := scene.find_node(&s, id)
		v := raster.target_make(160, 90)
		defer raster.target_destroy(&v)
		raster.draw(&v, &s)

		before := make([]u32, len(v.color))
		defer delete(before)
		copy(before, v.color)
		raster.draw_mesh_hover(&v, &s, node, .Point, 7, MESH_EDIT_HOVER_COLOUR, MESH_EDIT_POINT_COLOUR)
		hover_px, outline_px, changed := 0, 0, 0
		for p, i in v.color {
			if p == MESH_EDIT_HOVER_COLOUR do hover_px += 1
			if p == outline do outline_px += 1
			if p != before[i] do changed += 1
		}
		testing.expectf(t, hover_px > 0 && outline_px > 0, "light/dark %v hover point has cyan and dark outline (%d/%d)", tone, hover_px, outline_px)
		testing.expect(t, changed > 0, "the hover changed pixels")

		raster.draw_mesh_hover(&v, &s, node, .Edge, 6, MESH_EDIT_HOVER_COLOUR, MESH_EDIT_POINT_COLOUR)
		edge_hover := mesh_edit_test_count(&v, MESH_EDIT_HOVER_COLOUR)
		edge_outline := mesh_edit_test_count(&v, outline)
		testing.expectf(t, edge_hover > 0 && edge_outline > 0, "light/dark %v hover edge has cyan and dark outline (%d/%d)", tone, edge_hover, edge_outline)

		before_face: [1]u32
		before_face[0] = v.color[45 * v.w + 80]
		raster.draw_mesh_hover(&v, &s, node, .Face, 1, MESH_EDIT_HOVER_COLOUR, MESH_EDIT_POINT_COLOUR)
		face_outline := mesh_edit_test_count(&v, outline)
		testing.expectf(t, face_outline > 0 && v.color[45 * v.w + 80] != before_face[0],
			"light/dark %v hover face changes the interior and gets a dark outline", tone)
	}
}

@(test)
mesh_wire_xray_draws_through_an_occluder :: proc(t: ^testing.T) {
	s, id := mesh_edit_test_box_scene()
	defer scene.destroy(&s)
	node := scene.find_node(&s, id)
	v := raster.target_make(96, 64)
	defer raster.target_destroy(&v)
	mesh_edit_test_fill_far(&v)
	for &d in v.depth do d = 1.0
	raster.draw_mesh_wire(&v, &s, node, MESH_EDIT_WIRE_COLOUR)
	testing.expect(t, mesh_edit_test_count(&v, MESH_EDIT_WIRE_COLOUR) == 0, "normal wire obeys depth")
	raster.draw_mesh_wire(&v, &s, node, MESH_EDIT_WIRE_COLOUR, true)
	testing.expect(t, mesh_edit_test_count(&v, MESH_EDIT_WIRE_COLOUR) > 0, "x-ray wire ignores depth")
}

@(test)
mesh_xray_points_and_faces_draw_through :: proc(t: ^testing.T) {
	s, id := mesh_edit_test_box_scene()
	defer scene.destroy(&s)
	node := scene.find_node(&s, id)
	v := raster.target_make(96, 64)
	defer raster.target_destroy(&v)
	mesh_edit_test_fill_far(&v)
	for &d in v.depth do d = 1.0
	raster.draw_mesh_points(&v, &s, node, MESH_EDIT_POINT_COLOUR, nil, 0, true)
	testing.expect(t, mesh_edit_test_count(&v, MESH_EDIT_POINT_COLOUR) > 0, "x-ray points ignore depth")
	mesh_edit_test_fill_far(&v)
	for &d in v.depth do d = 1.0
	raster.draw_mesh_faces_xray(&v, &s, node, 0x00A8F0FF, 0.14)
	changed := 0
	for p in v.color do if p != 0 do changed += 1
	testing.expect(t, changed > 20, "x-ray faces tint through an occluder")
}

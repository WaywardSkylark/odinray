// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the rig weight heat map, brush hits and brush cursor outline.
package tests

import "core:math"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"

@(private)
rig_wt_pixel_at :: proc(s: ^scene.Scene, v: ^raster.Target, p: scene.Vec3) -> u32 {
	vp := raster.viewport_matrix(s, f32(v.w) / f32(v.h))
	screen, _, ok := raster.project(vp, p, v.w, v.h)
	if !ok do return 0
	x := int(math.floor(screen.x))
	y := int(math.floor(screen.y))
	if x < 0 || x >= v.w || y < 0 || y >= v.h do return 0
	return v.color[y * v.w + x]
}

@(private)
rig_wt_strip_mesh :: proc() -> scene.Mesh {
	m: scene.Mesh
	xs := [4]f32{-1.5, -0.5, 0.5, 1.5}
	for x in xs {
		append(&m.positions, {x, -0.5, 0}, {x, 0.5, 0})
	}
	for c in 0 ..< 3 {
		a := u32(c * 2)
		b := u32((c + 1) * 2)
		_ = scene.mesh_add_face(&m, {a, b, b + 1, a + 1})
	}
	append(&m.bones, scene.Mesh_Bone{parent = -1, rest = 1, turn = 1})
	append(&m.bones, scene.Mesh_Bone{parent = -1, rest = 1, turn = 1})
	for i in 0 ..< len(m.positions) {
		col := i / 2
		if col < 2 {
			append(&m.skin, scene.Mesh_Skin{bone = {0, 1, 0, 0}, weight = {0, 1, 0, 0}})
		} else {
			append(&m.skin, scene.Mesh_Skin{bone = {0, 1, 0, 0}, weight = {1, 0, 0, 0}})
		}
	}
	return m
}

@(private)
rig_wt_strip_scene :: proc() -> (s: scene.Scene, nid: scene.Node_ID, mid: scene.Mesh_ID) {
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.2, 0.3, 0.5}, horizon = {0.5, 0.6, 0.7}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.3, 0.8, 0.5}), color = {1, 1, 1}})
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
	mid = scene.add_mesh(&s, rig_wt_strip_mesh())
	nid = scene.add_node(&s, "Weights", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	return
}

@(private)
rig_wt_quad_scene :: proc(flip: bool) -> (s: scene.Scene, nid: scene.Node_ID) {
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 4, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.2, 0.3, 0.5}, horizon = {0.5, 0.6, 0.7}}
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
	m: scene.Mesh
	append(&m.positions, {-0.6, -0.4, 0}, {0.8, -0.4, 0}, {0.8, 0.7, 0}, {-0.6, 0.7, 0})
	if flip {
		_ = scene.mesh_add_face(&m, {0, 3, 2, 1})
	} else {
		_ = scene.mesh_add_face(&m, {0, 1, 2, 3})
	}
	mid := scene.add_mesh(&s, m)
	nid = scene.add_node(&s, "Quad", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	return
}

@(test)
rig_weight_colour_maps_blue_to_red :: proc(t: ^testing.T) {
	testing.expect(t, raster.rig_weight_colour(0) == 0x000000FF, "0 is blue")
	testing.expect(t, raster.rig_weight_colour(1) == 0x00FF0000, "1 is red")
	testing.expect(t, raster.rig_weight_colour(0.5) == 0x00800080, "half is an equal blend")
	testing.expect(t, raster.rig_weight_colour(0.25) == 0x004000BF, "quarter is linear in the bytes")
	testing.expect(t, raster.rig_weight_colour(-0.5) == 0x000000FF, "negative clamps to blue")
	testing.expect(t, raster.rig_weight_colour(2.5) == 0x00FF0000, "over one clamps to red")
	nan := transmute(f32)u32(0x7fc00000)
	testing.expect(t, raster.rig_weight_colour(nan) == 0x000000FF, "NaN is treated as 0")
}

@(private)
rig_wt_expect_shaded_blend :: proc(t: ^testing.T, c, expected: u32, label: string) {
	r := (c >> 16) & 0xff
	g := (c >> 8) & 0xff
	b := c & 0xff
	er := (expected >> 16) & 0xff
	eg := (expected >> 8) & 0xff
	eb := expected & 0xff
	testing.expectf(t, g == 0 && eg == 0 && abs(int(r) - int(er)) <= 5 && abs(int(b) - int(eb)) <= 5 && abs(int(r) - int(b)) <= 2,
		"%s: expected shaded red/blue blend near %08x, got %08x", label, expected, c)
}

@(private)
rig_wt_expected_colour :: proc(s: ^scene.Scene, weight: f32, normal: maths.Vec3, point: maths.Vec3) -> u32 {
	w := clamp(weight, 0, 1)
	return maths.pack_rgb(raster.shade_point(s, {w, 0, 1 - w}, normal, point))
}

@(test)
draw_rig_weights_paints_blue_red_and_blended_middle :: proc(t: ^testing.T) {
	s, nid, _ := rig_wt_strip_scene()
	defer scene.destroy(&s)
	node := scene.find_node(&s, nid)
	_ = raster.collect_point_lights(&s)
	normal := maths.Vec3{0, 0, 1}
	blue := rig_wt_expected_colour(&s, 0, normal, {-1, 0, 0})
	middle := rig_wt_expected_colour(&s, 0.5, normal, {0, 0, 0})
	red := rig_wt_expected_colour(&s, 1, normal, {1, 0, 0})
	w, h := 321, 180
	v := raster.target_make(w, h)
	defer raster.target_destroy(&v)

	// Fresh target before raster.draw: the heat map is shaded by the scene lighting.
	raster.draw_rig_weights(&v, &s, node, 0)
	testing.expectf(t, rig_wt_pixel_at(&s, &v, {-1, 0, 0}) == blue, "unweighted face is shaded blue")
	rig_wt_expect_shaded_blend(t, rig_wt_pixel_at(&s, &v, {0, 0, 0}), middle, "fresh middle")
	testing.expectf(t, rig_wt_pixel_at(&s, &v, {1, 0, 0}) == red, "fully weighted face is shaded red")

	// After a normal raster.draw the overlay still lands on the visible surface and keeps depth.
	raster.draw(&v, &s)
	before := make([]f32, len(v.depth), context.temp_allocator)
	copy(before, v.depth)
	raster.draw_rig_weights(&v, &s, node, 0)
	testing.expect(t, rig_wt_pixel_at(&s, &v, {-1, 0, 0}) == blue, "after draw: unweighted face is shaded blue")
	rig_wt_expect_shaded_blend(t, rig_wt_pixel_at(&s, &v, {0, 0, 0}), middle, "after draw middle")
	testing.expect(t, rig_wt_pixel_at(&s, &v, {1, 0, 0}) == red, "after draw: weighted face is shaded red")
	depth_same := true
	for d, i in before do if v.depth[i] != d do depth_same = false
	testing.expect(t, depth_same, "draw_rig_weights does not overwrite the depth buffer")

	// Invalid bone leaves the picture alone.
	colour := v.color[0]
	raster.draw_rig_weights(&v, &s, node, -1)
	raster.draw_rig_weights(&v, &s, node, 99)
	testing.expect(t, v.color[0] == colour, "an invalid bone draws nothing")
}

@(test)
weight_brush_skips_back_faces_unless_xray :: proc(t: ^testing.T) {
	s, nid := rig_wt_quad_scene(true)
	defer scene.destroy(&s)
	node := scene.find_node(&s, nid)
	w, h := 160, 90
	out: [dynamic]scene.Weight_Hit
	defer delete(out)

	ok := raster.weight_brush_hits(&s, node, 79, 44, w, h, 100, 0.5, false, nil, &out)
	testing.expect(t, !ok && len(out) == 0, "a back-facing quad gives no hits without x-ray")

	ok = raster.weight_brush_hits(&s, node, 79, 44, w, h, 100, 0.5, true, nil, &out)
	testing.expect(t, ok && len(out) == 4, "x-ray includes the back-facing quad's points")
}

@(test)
weight_brush_centre_falloff_beats_edge_and_appends :: proc(t: ^testing.T) {
	s, nid := rig_wt_quad_scene(false)
	defer scene.destroy(&s)
	node := scene.find_node(&s, nid)
	w, h := 160, 90
	vp := raster.viewport_matrix(&s, f32(w) / f32(h))
	corner, _, ok := raster.project(vp, {-0.6, -0.4, 0}, w, h)
	testing.expect(t, ok, "corner projects")
	if !ok do return
	px := int(math.floor(corner.x))
	py := int(math.floor(corner.y))
	out: [dynamic]scene.Weight_Hit
	defer delete(out)
	append(&out, scene.Weight_Hit{point = 999, falloff = 0.25})   // caller's existing entry must survive

	hit := raster.weight_brush_hits(&s, node, px, py, w, h, 130, 0.8, false, nil, &out)
	testing.expect(t, hit && len(out) == 5, "front-facing quad hits and appends")
	testing.expect(t, out[0].point == 999, "existing output is not cleared")
	center_fall, edge_fall: f32
	center_seen, edge_seen := false, false
	for h in out[1:] {
		if h.point == 0 { center_fall = h.falloff; center_seen = true }
		if h.point == 2 { edge_fall = h.falloff; edge_seen = true }
	}
	testing.expect(t, center_seen && edge_seen, "both the near and far corner are hit")
	testing.expectf(t, center_seen && edge_seen && center_fall > edge_fall && center_fall > 0.99 && edge_fall > 0,
		"centre falloff %f beats edge falloff %f", center_fall, edge_fall)
}

@(test)
weight_brush_respects_depth_occlusion :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 4, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.2, 0.3, 0.5}, horizon = {0.5, 0.6, 0.7}}
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
	m: scene.Mesh
	append(&m.positions,
		{-0.5, -0.5, 0}, {0.5, -0.5, 0}, {0.5, 0.5, 0}, {-0.5, 0.5, 0},
		{-0.5, -0.5, -1}, {0.5, -0.5, -1}, {0.5, 0.5, -1}, {-0.5, 0.5, -1},
	)
	_ = scene.mesh_add_face(&m, {0, 1, 2, 3})
	_ = scene.mesh_add_face(&m, {4, 5, 6, 7})
	mid := scene.add_mesh(&s, m)
	nid := scene.add_node(&s, "TwoQuads", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	defer scene.destroy(&s)
	node := scene.find_node(&s, nid)
	w, h := 160, 90
	v := raster.target_make(w, h)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)

	out: [dynamic]scene.Weight_Hit
	defer delete(out)
	ok := raster.weight_brush_hits(&s, node, 79, 44, w, h, 60, 0.5, false, v.depth, &out)
	testing.expect(t, ok && len(out) == 4, "only the four visible front points hit")
	for hit in out do testing.expect(t, hit.point < 4, "the hidden back points are skipped")

	clear(&out)
	ok = raster.weight_brush_hits(&s, node, 79, 44, w, h, 60, 0.5, true, v.depth, &out)
	testing.expect(t, ok && len(out) == 8, "x-ray includes the occluded back points")
}

@(private)
rig_wt_hits_equal :: proc(a, b: []scene.Weight_Hit) -> bool {
	if len(a) != len(b) do return false
	for i in 0 ..< len(a) {
		if a[i].point != b[i].point || a[i].falloff != b[i].falloff do return false
	}
	return true
}

@(test)
weight_brush_cached_matches_uncached_for_same_points :: proc(t: ^testing.T) {
	s, nid := rig_wt_quad_scene(false)
	defer scene.destroy(&s)
	node := scene.find_node(&s, nid)
	// Move and scale the node so world points and inverse-scale normals are exercised too.
	node.xform.position = {0.15, -0.1, 0.2}
	node.xform.scale = {1.2, 0.8, 1.1}
	w, h := 160, 90
	vp := raster.viewport_matrix(&s, f32(w) / f32(h))
	world_center := scene.Vec3{0.1, 0.15, 0} * node.xform.scale + node.xform.position
	centre, _, ok := raster.project(vp, world_center, w, h)
	testing.expect(t, ok, "quad projects")
	if !ok do return
	px := int(math.floor(centre.x))
	py := int(math.floor(centre.y))

	cache: raster.Weight_Brush_Cache
	defer raster.weight_brush_cache_destroy(&cache)
	testing.expect(t, raster.weight_brush_prepare(&cache, &s, node, w, h), "prepare succeeds for a mesh node")

	old_hits, cached_hits: [dynamic]scene.Weight_Hit
	defer delete(old_hits)
	defer delete(cached_hits)
	for xray in ([2]bool{false, true}) {
		clear(&old_hits)
		clear(&cached_hits)
		old_ok := raster.weight_brush_hits(&s, node, px, py, w, h, 130, 0.8, xray, nil, &old_hits)
		cached_ok := raster.weight_brush_hits_cached(&cache, &s, node, px, py, w, h, 130, 0.8, xray, nil, &cached_hits)
		testing.expectf(t, old_ok == cached_ok, "xray=%v: same bool result", xray)
		testing.expectf(t, rig_wt_hits_equal(old_hits[:], cached_hits[:]),
			"xray=%v: cached hits equal uncached hits (%d vs %d)", xray, len(old_hits), len(cached_hits))
	}
	testing.expect(t, len(old_hits) == 4, "the fixture yields hits")

	// Depth occlusion uses the same cached projections/depths.
	v := raster.target_make(w, h)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	clear(&old_hits)
	clear(&cached_hits)
	old_ok := raster.weight_brush_hits(&s, node, px, py, w, h, 90, 0.5, false, v.depth, &old_hits)
	cached_ok := raster.weight_brush_hits_cached(&cache, &s, node, px, py, w, h, 90, 0.5, false, v.depth, &cached_hits)
	testing.expect(t, old_ok == cached_ok, "occluded query: same bool result")
	testing.expect(t, rig_wt_hits_equal(old_hits[:], cached_hits[:]), "occluded query: cached hits equal uncached hits")
}

@(test)
weight_brush_prepare_once_serves_multiple_hits :: proc(t: ^testing.T) {
	s, nid := rig_wt_quad_scene(false)
	defer scene.destroy(&s)
	node := scene.find_node(&s, nid)
	w, h := 160, 90
	cache: raster.Weight_Brush_Cache
	defer raster.weight_brush_cache_destroy(&cache)
	testing.expect(t, raster.weight_brush_prepare(&cache, &s, node, w, h), "prepare once")

	centres := [3][2]int{{79, 44}, {95, 44}, {60, 30}}
	sizes := [3]f32{130, 70, 160}
	softs := [3]f32{0.8, 0.4, 1.0}
	old_hits, cached_hits: [dynamic]scene.Weight_Hit
	defer delete(old_hits)
	defer delete(cached_hits)
	for c, i in centres {
		for xray in ([2]bool{false, true}) {
			clear(&old_hits)
			clear(&cached_hits)
			old_ok := raster.weight_brush_hits(&s, node, c[0], c[1], w, h, sizes[i], softs[i], xray, nil, &old_hits)
			cached_ok := raster.weight_brush_hits_cached(&cache, &s, node, c[0], c[1], w, h, sizes[i], softs[i], xray, nil, &cached_hits)
			testing.expectf(t, old_ok == cached_ok, "centre %d xray=%v: same bool result", i, xray)
			testing.expectf(t, rig_wt_hits_equal(old_hits[:], cached_hits[:]),
				"centre %d xray=%v: cached hits equal uncached hits", i, xray)
		}
	}
}

@(test)
weight_brush_cache_destroy_and_reuse :: proc(t: ^testing.T) {
	s, nid := rig_wt_quad_scene(false)
	defer scene.destroy(&s)
	node := scene.find_node(&s, nid)
	w, h := 160, 90
	cache: raster.Weight_Brush_Cache
	defer raster.weight_brush_cache_destroy(&cache)
	old_hits, cached_hits: [dynamic]scene.Weight_Hit
	defer delete(old_hits)
	defer delete(cached_hits)

	testing.expect(t, !raster.weight_brush_hits_cached(&cache, &s, node, 79, 44, w, h, 130, 0.8, false, nil, &cached_hits),
		"an unprepared cache refuses hits")

	// First prepare, hit, and destroy.
	testing.expect(t, raster.weight_brush_prepare(&cache, &s, node, w, h), "first prepare")
	raster.weight_brush_hits(&s, node, 79, 44, w, h, 130, 0.8, false, nil, &old_hits)
	testing.expect(t, raster.weight_brush_hits_cached(&cache, &s, node, 79, 44, w, h, 130, 0.8, false, nil, &cached_hits),
		"first cached hit succeeds")
	testing.expect(t, rig_wt_hits_equal(old_hits[:], cached_hits[:]), "first cached hits match")

	raster.weight_brush_cache_destroy(&cache)
	clear(&cached_hits)
	testing.expect(t, !raster.weight_brush_hits_cached(&cache, &s, node, 79, 44, w, h, 130, 0.8, false, nil, &cached_hits),
		"a destroyed cache refuses hits")

	// Re-preparing the same cache works and still matches the uncached path.
	testing.expect(t, raster.weight_brush_prepare(&cache, &s, node, w, h), "reuse after destroy prepares")
	clear(&old_hits)
	clear(&cached_hits)
	raster.weight_brush_hits(&s, node, 79, 44, w, h, 130, 0.8, true, nil, &old_hits)
	testing.expect(t, raster.weight_brush_hits_cached(&cache, &s, node, 79, 44, w, h, 130, 0.8, true, nil, &cached_hits),
		"reused cache hit succeeds")
	testing.expect(t, rig_wt_hits_equal(old_hits[:], cached_hits[:]), "reused cache hits match")
	raster.weight_brush_cache_destroy(&cache)
	raster.weight_brush_cache_destroy(&cache)
}

@(private)
rig_wt_add_oriented_quad :: proc(m: ^scene.Mesh, centre, normal: maths.Vec3, half_x, half_y: f32) {
	n := maths.normalize(normal)
	ref := maths.Vec3{0, 1, 0}
	if math.abs(n.y) > 0.95 do ref = {1, 0, 0}
	u := maths.normalize(maths.cross(ref, n))
	v := maths.cross(n, u)
	base := u32(len(m.positions))
	append(&m.positions,
		centre - u * half_x - v * half_y,
		centre + u * half_x - v * half_y,
		centre + u * half_x + v * half_y,
		centre - u * half_x + v * half_y,
	)
	_ = scene.mesh_add_face(m, {base, base + 1, base + 2, base + 3})
}

@(test)
draw_rig_weights_shades_differently_oriented_faces :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.2, 0.3, 0.5}, horizon = {0.5, 0.6, 0.7}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.3, 0.8, 0.5}), color = {1, 1, 1}})
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
	m: scene.Mesh
	left_centre := scene.Vec3{-1.2, 0, 0}
	right_centre := scene.Vec3{1.2, 0, 0}
	left_n := maths.normalize({0.5, 0.5, 0.7})
	right_n := maths.normalize({-0.5, -0.5, 0.7})
	rig_wt_add_oriented_quad(&m, left_centre, left_n, 0.5, 0.5)
	rig_wt_add_oriented_quad(&m, right_centre, right_n, 0.5, 0.5)
	append(&m.bones, scene.Mesh_Bone{parent = -1, rest = 1, turn = 1})
	mid := scene.add_mesh(&s, m)
	nid := scene.add_node(&s, "Oriented", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	defer scene.destroy(&s)
	node := scene.find_node(&s, nid)
	_ = raster.collect_point_lights(&s)
	w, h := 200, 120
	v := raster.target_make(w, h)
	defer raster.target_destroy(&v)
	raster.draw_rig_weights(&v, &s, node, 0)

	left_pix := rig_wt_pixel_at(&s, &v, left_centre)
	right_pix := rig_wt_pixel_at(&s, &v, right_centre)
	expected_left := rig_wt_expected_colour(&s, 0, left_n, left_centre)
	expected_right := rig_wt_expected_colour(&s, 0, right_n, right_centre)
	testing.expectf(t, left_pix == expected_left, "lit left face matches shade_point: %08x vs %08x", left_pix, expected_left)
	testing.expectf(t, right_pix == expected_right, "lit right face matches shade_point: %08x vs %08x", right_pix, expected_right)
	left_b := left_pix & 0xff
	right_b := right_pix & 0xff
	testing.expectf(t, left_pix != 0 && right_pix != 0 && left_b > right_b + 40,
		"differently oriented faces have different brightness (left=%d right=%d)", left_b, right_b)
	// The heat map shape still reads against the empty target.
	testing.expect(t, v.color[0] == 0, "background around the shape stays empty")
	lit_pixels := 0
	for p in v.color do if p != 0 do lit_pixels += 1
	testing.expectf(t, lit_pixels > 400, "both shaded faces cover a readable area (pixels=%d)", lit_pixels)
}

@(private)
rig_wt_roof_mesh :: proc(smooth: bool) -> scene.Mesh {
	m: scene.Mesh
	append(&m.positions,
		{-1, -1, 0}, {-1, 1, 0},
		{0, -1, 1}, {0, 1, 1},
		{1, -1, 0}, {1, 1, 0},
	)
	_ = scene.mesh_add_face(&m, {0, 2, 3, 1}, smooth = smooth)
	_ = scene.mesh_add_face(&m, {2, 4, 5, 3}, smooth = smooth)
	append(&m.bones, scene.Mesh_Bone{parent = -1, rest = 1, turn = 1})
	return m
}

@(test)
draw_rig_weights_shades_smooth_point_normals :: proc(t: ^testing.T) {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	s.sky = scene.Sky{top = {0.2, 0.3, 0.5}, horizon = {0.5, 0.6, 0.7}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.8, 0.4, 0.4}), color = {1, 1, 1}})
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
	smooth_id := scene.add_mesh(&s, rig_wt_roof_mesh(true))
	flat_id := scene.add_mesh(&s, rig_wt_roof_mesh(false))
	smooth_node := scene.add_node(&s, "SmoothRoof", scene.Shape(scene.Mesh_Ref{mesh = smooth_id}), {0, 0, 0}, mat)
	flat_node := scene.add_node(&s, "FlatRoof", scene.Shape(scene.Mesh_Ref{mesh = flat_id}), {0, 0, 0}, mat)
	defer scene.destroy(&s)
	_ = raster.collect_point_lights(&s)
	w, h := 240, 160
	vs := raster.target_make(w, h)
	defer raster.target_destroy(&vs)
	vf := raster.target_make(w, h)
	defer raster.target_destroy(&vf)
	raster.draw_rig_weights(&vs, &s, scene.find_node(&s, smooth_node), 0)
	raster.draw_rig_weights(&vf, &s, scene.find_node(&s, flat_node), 0)

	ridge_n := maths.Vec3{0, 0, 1}
	expected_ridge := rig_wt_expected_colour(&s, 0, ridge_n, {0, 0, 1})
	smooth_ridge := rig_wt_pixel_at(&s, &vs, {0, 0, 1})
	r := (smooth_ridge >> 16) & 0xff
	g := (smooth_ridge >> 8) & 0xff
	b := smooth_ridge & 0xff
	er := (expected_ridge >> 16) & 0xff
	eg := (expected_ridge >> 8) & 0xff
	eb := expected_ridge & 0xff
	testing.expectf(t, abs(int(r) - int(er)) <= 8 && abs(int(g) - int(eg)) <= 8 && abs(int(b) - int(eb)) <= 8,
		"smooth ridge uses the averaged point normal: got %08x expected %08x", smooth_ridge, expected_ridge)

	flat_left := rig_wt_pixel_at(&s, &vf, {-0.5, 0, 0.5}) & 0xff
	flat_right := rig_wt_pixel_at(&s, &vf, {0.5, 0, 0.5}) & 0xff
	smooth_b := b
	testing.expectf(t, smooth_b > flat_left + 30 && smooth_b + 30 < flat_right,
		"smooth ridge brightness %d lies between the two flat face brightnesses %d and %d", smooth_b, flat_left, flat_right)
}

@(private)
rig_wt_clear_pixels :: proc(pixels: []u32) {
	for &p in pixels do p = 0
}

@(test)
draw_brush_mark_draws_hollow_clipped_circle :: proc(t: ^testing.T) {
	w, h := 32, 32
	pixels := make([]u32, w * h)
	defer delete(pixels)
	col := u32(0xFF00FF00)   // high byte masks off
	raster.draw_brush_mark(pixels, w, h, 16, 16, 8, col)
	testing.expect(t, pixels[16 * w + 24] == 0x0000FF00, "right cardinal pixel on circle")
	testing.expect(t, pixels[16 * w + 8] == 0x0000FF00, "left cardinal pixel on circle")
	testing.expect(t, pixels[24 * w + 16] == 0x0000FF00, "bottom cardinal pixel on circle")
	testing.expect(t, pixels[8 * w + 16] == 0x0000FF00, "top cardinal pixel on circle")
	testing.expect(t, pixels[16 * w + 16] == 0, "centre is hollow")
	count := 0
	on_ring := true
	for py in 0 ..< h {
		for px in 0 ..< w {
			if pixels[py * w + px] == 0 do continue
			count += 1
			dx := f32(px - 16)
			dy := f32(py - 16)
			d := math.sqrt(dx * dx + dy * dy)
			if d < 6.5 || d > 8.6 do on_ring = false
		}
	}
	testing.expectf(t, count >= 32 && on_ring, "every marked pixel lies on the circle (count=%d)", count)

	// Radius <= 0 is a single point, clipped like any other pixel.
	rig_wt_clear_pixels(pixels)
	raster.draw_brush_mark(pixels, w, h, 5, 5, 0, col)
	testing.expect(t, pixels[5 * w + 5] == 0x0000FF00, "zero radius draws its centre point")
	marked := 0
	for p in pixels do if p != 0 do marked += 1
	testing.expect(t, marked == 1, "zero radius draws only one pixel")
	rig_wt_clear_pixels(pixels)
	raster.draw_brush_mark(pixels, w, h, -5, -5, 3, col)   // entirely off screen
	for p in pixels do testing.expect(t, p == 0, "an off-screen mark is clipped away")
	rig_wt_clear_pixels(pixels)
	raster.draw_brush_mark(pixels, w, h, 0, 0, 4, col)
	testing.expect(t, pixels[4] == 0x0000FF00, "a circle clipped at the corner keeps its visible arc")
}

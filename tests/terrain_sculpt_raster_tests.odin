// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for terrain picking and screen-space sculpt brush sample hits.
package tests

import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"

@(private)
ts_world_point :: proc(xf: scene.Transform, p: maths.Vec3) -> maths.Vec3 {
	return linalg.quaternion_mul_vector3(xf.rotation, p * xf.scale) + xf.position
}

@(private)
ts_sample_local :: proc(hf: scene.Heightfield, ix, iz: int) -> maths.Vec3 {
	resx, resz := hf.res[0], hf.res[1]
	return maths.Vec3{
		(f32(ix) / f32(resx - 1) - 0.5) * hf.size.x,
		hf.samples[iz * resx + ix] * hf.size.y,
		(f32(iz) / f32(resz - 1) - 0.5) * hf.size.z,
	}
}

@(private)
ts_bilinear_height :: proc(hf: scene.Heightfield, lx, lz: f32) -> f32 {
	resx, resz := hf.res[0], hf.res[1]
	u := clamp((lx / hf.size.x + 0.5) * f32(resx - 1), 0, f32(resx - 1))
	v := clamp((lz / hf.size.z + 0.5) * f32(resz - 1), 0, f32(resz - 1))
	x0 := clamp(int(math.floor(u)), 0, resx - 2)
	z0 := clamp(int(math.floor(v)), 0, resz - 2)
	tx := u - f32(x0)
	tz := v - f32(z0)
	h00 := hf.samples[z0 * resx + x0] * hf.size.y
	h10 := hf.samples[z0 * resx + x0 + 1] * hf.size.y
	h01 := hf.samples[(z0 + 1) * resx + x0] * hf.size.y
	h11 := hf.samples[(z0 + 1) * resx + x0 + 1] * hf.size.y
	a := h00 + (h10 - h00) * tx
	b := h01 + (h11 - h01) * tx
	return a + (b - a) * tz
}

@(private)
ts_set_camera :: proc(s: ^scene.Scene, target: maths.Vec3, pitch_deg, distance: f32) {
	s.camera = scene.Camera{
		target = target,
		yaw = 0,
		pitch = math.to_radians_f32(pitch_deg),
		distance = distance,
		fov_y = math.to_radians_f32(45),
	}
	s.sky = scene.Sky{top = {0.2, 0.3, 0.5}, horizon = {0.5, 0.6, 0.7}}
}

@(private)
ts_flat_hf :: proc(res: int, sx, sy, sz, value: f32) -> scene.Heightfield {
	samples := make([]f32, res * res)
	for &v in samples do v = value
	return scene.Heightfield{res = {res, res}, samples = samples, size = {sx, sy, sz}, roughness = 0.5}
}

@(test)
terrain_pick_flat_center_and_height :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	hf := ts_flat_hf(17, 4, 2, 4, 0.5)
	nid := scene.add_node(&s, "Flat", scene.Shape(hf), {0, 0, 0}, mat)
	node := scene.find_node(&s, nid)
	ts_set_camera(&s, {0, 1, 0}, 55, 6)

	local, height01, ok := raster.terrain_pick(&s, node, 80, 45, 161, 91)
	testing.expect(t, ok, "the centre pixel hits a flat heightfield")
	if !ok do return
	testing.expectf(t, abs(local.x) < 1e-4 && abs(local.z) < 1e-4 && abs(local.y - 1) < 1e-4,
		"centre hit is at the surface point, got %v", local)
	testing.expectf(t, abs(height01 - 0.5) < 1e-4, "normalised height is 0.5, got %f", height01)
}

@(test)
terrain_pick_bump_and_ridge_surface_accuracy :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})

	// A Gaussian bump with its peak at the centre sample.
	bump := scene.Heightfield{res = {33, 33}, size = {2, 1, 2}, roughness = 0.5}
	bump.samples = make([]f32, 33 * 33)
	for iz in 0 ..< 33 {
		for ix in 0 ..< 33 {
			dx := f32(ix - 16)
			dz := f32(iz - 16)
			bump.samples[iz * 33 + ix] = math.exp(-(dx * dx + dz * dz) / 60)
		}
	}
	bump_id := scene.add_node(&s, "Bump", scene.Shape(bump), {0, 0, 0}, mat)
	bump_node := scene.find_node(&s, bump_id)
	ts_set_camera(&s, {0, 1, 0}, 55, 5)
	bump_local, bump_height01, bump_ok := raster.terrain_pick(&s, bump_node, 80, 45, 161, 91)
	testing.expect(t, bump_ok, "the bump peak is picked")
	if bump_ok {
		testing.expectf(t, abs(bump_local.x) < 1e-3 && abs(bump_local.z) < 1e-3 && abs(bump_local.y - 1) < 1e-3,
			"bump peak hit is the peak, got %v", bump_local)
		testing.expectf(t, abs(bump_height01 - 1) < 1e-3, "bump peak height is 1, got %f", bump_height01)
	}

	// A ridge along X, aimed at a point inside a grid cell to exercise interpolation.
	ridge := scene.Heightfield{res = {33, 33}, size = {2, 1, 2}, roughness = 0.5}
	ridge.samples = make([]f32, 33 * 33)
	for iz in 0 ..< 33 {
		for ix in 0 ..< 33 {
			dz := f32(iz - 16)
			ridge.samples[iz * 33 + ix] = math.exp(-(dz * dz) / 30)
		}
	}
	ridge_id := scene.add_node(&s, "Ridge", scene.Shape(ridge), {0, 0, 0}, mat)
	ridge_node := scene.find_node(&s, ridge_id)
	target_local := maths.Vec3{0.37, 0, 0.18}
	target_local.y = ts_bilinear_height(ridge, target_local.x, target_local.z)
	ts_set_camera(&s, ts_world_point(scene.IDENTITY, target_local), 55, 5)
	hit_local, hit_height01, hit_ok := raster.terrain_pick(&s, ridge_node, 80, 45, 161, 91)
	testing.expect(t, hit_ok, "the ridge interior is picked")
	if hit_ok {
		expected_y := ts_bilinear_height(ridge, hit_local.x, hit_local.z)
		testing.expectf(t, abs(hit_local.x - target_local.x) < 0.03 && abs(hit_local.z - target_local.z) < 0.03,
			"ridge hit is near the aimed cell point, got %v", hit_local)
		testing.expectf(t, abs(hit_local.y - expected_y) < 0.03,
			"ridge hit height matches bilinear surface %.4f vs %.4f", hit_local.y, expected_y)
		testing.expectf(t, abs(hit_height01 - clamp(hit_local.y / ridge.size.y, 0, 1)) < 1e-4,
			"normalised height follows the hit point")
	}
}

@(test)
terrain_pick_handles_parent_and_tag_transforms :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})

	// Parent transform with rotation and non-uniform scale, plus a child transform.
	parent_id := scene.add_node(&s, "Parent", scene.Group{}, {0.4, 0.1, -0.2}, mat)
	parent := scene.find_node(&s, parent_id)
	parent.xform.rotation = linalg.quaternion_from_euler_angle_y_f32(0.5)
	parent.xform.scale = {1.2, 0.9, 0.8}
	hf := ts_flat_hf(17, 4, 2, 4, 0.5)
	child_id := scene.add_node(&s, "Terrain", scene.Shape(hf), {0.1, 0, 0}, mat)
	child := scene.find_node(&s, child_id)
	child.parent = parent_id
	child.xform.rotation = linalg.quaternion_from_euler_angle_z_f32(0.25)
	child.xform.scale = {0.9, 1.1, 1.3}

	xf := scene.node_world_xform(&s, child)
	target_local := maths.Vec3{0.37, 1, 0.22}
	target_world := ts_world_point(xf, target_local)
	ts_set_camera(&s, target_world, 55, 5)
	local, height01, ok := raster.terrain_pick(&s, child, 80, 45, 161, 91)
	testing.expect(t, ok, "a parented, rotated and scaled terrain is picked")
	if ok {
		testing.expectf(t, linalg.length(local - target_local) < 2e-3,
			"parented hit returns mesh-local point %v, expected %v", local, target_local)
		testing.expectf(t, abs(height01 - 0.5) < 1e-3, "parented height is 0.5, got %f", height01)
	}

	// A terrain attached to a parent mesh tag.
	mesh := scene.mesh_box({0.5, 0.5, 0.5})
	tag := scene.Mesh_Tag{name = strings.clone("terrain_socket")}
	append(&tag.frames, scene.Mesh_Tag_Frame{
		origin = {1.5, 0.5, -0.25},
		axis = {{0, 0, -1}, {0, 1, 0}, {1, 0, 0}},
	})
	append(&mesh.tags, tag)
	mesh_id := scene.add_mesh(&s, mesh)
	anchor_id := scene.add_node(&s, "Anchor", scene.Shape(scene.Mesh_Ref{mesh = mesh_id}), {1, 2, 3}, mat)
	anchor := scene.find_node(&s, anchor_id)
	anchor.xform.rotation = linalg.quaternion_from_euler_angle_y_f32(0.3)
	anchor.xform.scale = {1.1, 1.1, 1.1}

	tagged_hf := ts_flat_hf(17, 4, 2, 4, 0.5)
	tagged_id := scene.add_node(&s, "TaggedTerrain", scene.Shape(tagged_hf), {0.2, 0, 0.1}, mat)
	tagged := scene.find_node(&s, tagged_id)
	tagged.parent = anchor_id
	tagged.tag = strings.clone("terrain_socket")
	tagged.xform.scale = {0.8, 1.2, 0.9}
	tag_xf := scene.node_world_xform(&s, tagged)
	tag_target_local := maths.Vec3{-0.3, 1.0, 0.25}
	tag_target_world := ts_world_point(tag_xf, tag_target_local)
	ts_set_camera(&s, tag_target_world, 55, 5)
	tag_local, tag_height01, tag_ok := raster.terrain_pick(&s, tagged, 80, 45, 161, 91)
	testing.expect(t, tag_ok, "a tag-attached terrain is picked")
	if tag_ok {
		testing.expectf(t, linalg.length(tag_local - tag_target_local) < 2e-3,
			"tag-attached hit returns mesh-local point %v, expected %v", tag_local, tag_target_local)
		testing.expectf(t, abs(tag_height01 - 0.5) < 1e-3, "tag-attached height is 0.5, got %f", tag_height01)
	}
}

@(test)
terrain_pick_misses_outside_and_invalid_nodes :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	hf := ts_flat_hf(17, 2, 1, 2, 0.5)
	nid := scene.add_node(&s, "Small", scene.Shape(hf), {0, 0, 0}, mat)
	node := scene.find_node(&s, nid)

	ts_set_camera(&s, {20, 0, 0}, 55, 5)
	_, _, outside := raster.terrain_pick(&s, node, 80, 45, 161, 91)
	testing.expect(t, !outside, "a ray pointing away from the terrain misses")

	// A corner pixel looking above the terrain misses too.
	ts_set_camera(&s, {0, 0.5, 0}, 55, 5)
	_, _, sky_pick := raster.terrain_pick(&s, node, 0, 0, 161, 91)
	testing.expect(t, !sky_pick, "a sky pixel misses the terrain")

	node.hidden = true
	_, _, hidden_pick := raster.terrain_pick(&s, node, 80, 45, 161, 91)
	testing.expect(t, !hidden_pick, "a hidden terrain is not picked")

	sphere_id := scene.add_node(&s, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, mat)
	sphere := scene.find_node(&s, sphere_id)
	_, _, non_terrain := raster.terrain_pick(&s, sphere, 80, 45, 161, 91)
	testing.expect(t, !non_terrain, "a non-heightfield node is not picked")

	bad_id := scene.add_node(&s, "BadTerrain", scene.Shape(scene.Heightfield{res = {1, 1}}), {0, 0, 0}, mat)
	bad := scene.find_node(&s, bad_id)
	_, _, bad_pick := raster.terrain_pick(&s, bad, 80, 45, 161, 91)
	testing.expect(t, !bad_pick, "an undersized heightfield is rejected")
}

@(private)
ts_expected_brush :: proc(
	s: ^scene.Scene, node: ^scene.Node, hf: scene.Heightfield,
	px, py, w, h: int, size_px, softness: f32,
) -> []f32 {
	resx, resz := hf.res[0], hf.res[1]
	expected := make([]f32, resx * resz)
	for &v in expected do v = -1
	radius_px := max(size_px, f32(0)) * 0.5
	if !(radius_px > 0) do return expected
	hit_local, _, picked := raster.terrain_pick(s, node, px, py, w, h)
	if !picked do return expected
	xf := scene.node_world_xform(s, node)
	vp := raster.viewport_matrix(s, f32(w) / f32(h))
	_, view_depth, projected := raster.project(vp, ts_world_point(xf, hit_local), w, h)
	if !projected || !(view_depth > 0) do return expected
	tan_half := math.tan(s.camera.fov_y * 0.5)
	world_radius := radius_px * 2 * tan_half * view_depth / f32(h)
	local_rx := world_radius / max(math.abs(xf.scale.x), f32(1e-9))
	local_rz := world_radius / max(math.abs(xf.scale.z), f32(1e-9))
	if !(local_rx > 0) || !(local_rz > 0) do return expected
	soft := clamp(softness, 0, 1)
	inner := 1 - soft
	for iz in 0 ..< resz {
		for ix in 0 ..< resx {
			local := ts_sample_local(hf, ix, iz)
			dx := (local.x - hit_local.x) / local_rx
			dz := (local.z - hit_local.z) / local_rz
			d := math.sqrt(dx * dx + dz * dz)
			if d > 1 do continue
			falloff := f32(1)
			if d > inner && inner < 1 {
				u := clamp((1 - d) / (1 - inner), 0, 1)
				falloff = u * u * (3 - 2 * u)
			}
			expected[iz * resx + ix] = falloff
		}
	}
	return expected
}

@(private)
ts_match_brush_hits :: proc(
	t: ^testing.T, out: []scene.Terrain_Hit, expected: []f32, label: string,
) {
	count := 0
	for e in expected do if e >= 0 do count += 1
	testing.expectf(t, len(out) == count, "%s: %d hits match brute force %d", label, len(out), count)
	seen := make([]bool, len(expected))
	defer delete(seen)
	for hit in out {
		idx := int(hit.sample)
		if idx < 0 || idx >= len(expected) {
			testing.expectf(t, false, "%s: sample index %d out of bounds", label, idx)
			continue
		}
		testing.expectf(t, expected[idx] >= 0, "%s: sample %d is outside the local XZ radius", label, idx)
		if expected[idx] >= 0 {
			testing.expectf(t, abs(hit.falloff - expected[idx]) < 1e-4,
				"%s: sample %d falloff %f vs expected %f", label, idx, hit.falloff, expected[idx])
		}
		testing.expectf(t, !seen[idx], "%s: duplicate sample %d", label, idx)
		seen[idx] = true
	}
}

@(test)
terrain_brush_hits_center_falloff_size_and_softness :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	hf := ts_flat_hf(33, 4, 1.5, 4, 0.4)
	nid := scene.add_node(&s, "Terrain", scene.Shape(hf), {0, 0, 0}, mat)
	node := scene.find_node(&s, nid)
	ts_set_camera(&s, {0, 0.6, 0}, 60, 6)
	w, h := 161, 91
	px, py := 80, 45
	center_sample := u32(16 * 33 + 16)

	out: [dynamic]scene.Terrain_Hit
	defer delete(out)
	append(&out, scene.Terrain_Hit{sample = 9999, falloff = 0.25})
	ok := raster.terrain_brush_hits(&s, node, px, py, w, h, 44, 0.5, &out)
	testing.expect(t, ok, "the brush at the terrain centre hits")
	testing.expect(t, len(out) > 1 && out[0].sample == 9999 && out[0].falloff == 0.25,
		"existing output entries are preserved and new hits are appended")
	center_falloff, edge_min := f32(-1), f32(2)
	found_center := false
	for hit in out[1:] {
		testing.expect(t, int(hit.sample) < 33 * 33, "hit sample index is in bounds")
		testing.expect(t, hit.falloff >= 0 && hit.falloff <= 1, "falloff is normalised")
		if hit.sample == center_sample {
			found_center = true
			center_falloff = hit.falloff
		}
		edge_min = min(edge_min, hit.falloff)
	}
	testing.expectf(t, found_center && center_falloff > 0.999,
		"the centre sample is hit with full falloff, got %f", center_falloff)
	testing.expectf(t, edge_min < 0.35, "soft brush edge falloff is low, min %f", edge_min)

	expected := ts_expected_brush(&s, node, hf, px, py, w, h, 44, 0.5)
	defer delete(expected)
	ts_match_brush_hits(t, out[1:], expected, "soft brush")

	// Softness 0 gives a hard disc: every sample inside the radius has falloff 1.
	clear(&out)
	hard_ok := raster.terrain_brush_hits(&s, node, px, py, w, h, 44, 0, &out)
	testing.expect(t, hard_ok && len(out) == len(expected) - count_negative(expected),
		"hardness changes falloff, not membership")
	for hit in out do testing.expect(t, hit.falloff > 0.999, "softness 0 makes every hit full strength")

	// Increasing softness reduces the edge falloff further.
	clear(&out)
	very_soft_ok := raster.terrain_brush_hits(&s, node, px, py, w, h, 44, 1, &out)
	soft_min := f32(2)
	for hit in out do soft_min = min(soft_min, hit.falloff)
	testing.expect(t, very_soft_ok && soft_min < edge_min, "softness 1 lowers the edge more than 0.5")

	// A larger brush reaches more grid samples.
	small_hits, large_hits: [dynamic]scene.Terrain_Hit
	defer delete(small_hits)
	defer delete(large_hits)
	small_ok := raster.terrain_brush_hits(&s, node, px, py, w, h, 14, 0.4, &small_hits)
	large_ok := raster.terrain_brush_hits(&s, node, px, py, w, h, 70, 0.4, &large_hits)
	testing.expect(t, small_ok && large_ok && len(large_hits) > len(small_hits),
		"a larger size_px hits more samples")

	// Every reported hit lies inside the local-XZ brush disc around the picked point.
	hit_local, _, pick_ok := raster.terrain_pick(&s, node, px, py, w, h)
	testing.expect(t, pick_ok, "the brush cursor picks the terrain")
	xf := scene.node_world_xform(&s, node)
	vp := raster.viewport_matrix(&s, f32(w) / f32(h))
	_, view_depth, proj_ok := raster.project(vp, ts_world_point(xf, hit_local), w, h)
	testing.expect(t, proj_ok && view_depth > 0, "the picked point projects")
	world_radius := f32(70) * 0.5 * 2 * math.tan(s.camera.fov_y * 0.5) * view_depth / f32(h)
	local_rx := world_radius / max(math.abs(xf.scale.x), f32(1e-9))
	local_rz := world_radius / max(math.abs(xf.scale.z), f32(1e-9))
	for hit in large_hits {
		idx := int(hit.sample)
		local := ts_sample_local(hf, idx % 33, idx / 33)
		dx := (local.x - hit_local.x) / local_rx
		dz := (local.z - hit_local.z) / local_rz
		testing.expectf(t, dx * dx + dz * dz <= 1 + 1e-4,
			"hit sample %d lies inside the local XZ brush radius", idx)
	}
}

@(private)
count_negative :: proc(values: []f32) -> int {
	n := 0
	for v in values do if v < 0 do n += 1
	return n
}

@(test)
terrain_brush_hits_match_bruteforce_on_transformed_terrain :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	hf := ts_flat_hf(25, 3, 1.2, 3, 0.5)
	parent_id := scene.add_node(&s, "Parent", scene.Group{}, {0.2, 0, -0.1}, mat)
	parent := scene.find_node(&s, parent_id)
	parent.xform.rotation = linalg.quaternion_from_euler_angle_y_f32(0.45)
	parent.xform.scale = {1.25, 0.9, 0.95}
	terrain_id := scene.add_node(&s, "Terrain", scene.Shape(hf), {0.1, 0, 0.05}, mat)
	node := scene.find_node(&s, terrain_id)
	node.parent = parent_id
	node.xform.rotation = linalg.quaternion_from_euler_angle_y_f32(-0.25)
	node.xform.scale = {0.9, 1.1, 1.2}

	w, h := 161, 91
	px, py := 80, 45
	xf := scene.node_world_xform(&s, node)
	center_local := ts_sample_local(hf, 12, 12)
	ts_set_camera(&s, ts_world_point(xf, center_local), 58, 6)

	out: [dynamic]scene.Terrain_Hit
	defer delete(out)
	ok := raster.terrain_brush_hits(&s, node, px, py, w, h, 40, 0.65, &out)
	testing.expect(t, ok, "brush hits transformed terrain")
	expected := ts_expected_brush(&s, node, hf, px, py, w, h, 40, 0.65)
	defer delete(expected)
	ts_match_brush_hits(t, out[:], expected, "transformed brush")

	// Brute-force agreement includes the centre sample with full strength.
	center_sample := u32(12 * 25 + 12)
	center_seen := false
	for hit in out {
		if hit.sample == center_sample {
			center_seen = true
			testing.expectf(t, hit.falloff > 0.999, "transformed centre falloff %f", hit.falloff)
		}
	}
	testing.expect(t, center_seen, "transformed centre sample is hit")
}

@(test)
terrain_brush_hits_steep_wall_has_no_comb_holes :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})

	// Alternating raised and low columns make steep walls across the whole brush footprint.
	hf := scene.Heightfield{res = {33, 33}, size = {4, 2, 4}, roughness = 0.5}
	hf.samples = make([]f32, 33 * 33)
	for iz in 0 ..< 33 {
		for ix in 0 ..< 33 {
			hf.samples[iz * 33 + ix] = 1 if ix % 2 == 0 else 0
		}
	}
	nid := scene.add_node(&s, "SteepWall", scene.Shape(hf), {0, 0, 0}, mat)
	node := scene.find_node(&s, nid)
	w, h := 161, 91
	px, py := 80, 45
	// Aim at a point on the steep face between the raised and low columns.
	ts_set_camera(&s, {0.06, 1.0, 0.15}, 55, 5)

	hit_local, _, pick_ok := raster.terrain_pick(&s, node, px, py, w, h)
	testing.expect(t, pick_ok, "the steep wall is picked")
	if !pick_ok do return
	testing.expectf(t, math.abs(hit_local.y - 1.0) < 0.35,
		"the pick lands on the steep face, got %v", hit_local)

	xf := scene.node_world_xform(&s, node)
	vp := raster.viewport_matrix(&s, f32(w) / f32(h))
	_, view_depth, proj_ok := raster.project(vp, ts_world_point(xf, hit_local), w, h)
	testing.expect(t, proj_ok && view_depth > 0, "the steep-wall hit projects")
	radius_px := f32(60) * 0.5
	world_radius := radius_px * 2 * math.tan(s.camera.fov_y * 0.5) * view_depth / f32(h)
	local_rx := world_radius / max(math.abs(xf.scale.x), f32(1e-9))
	local_rz := world_radius / max(math.abs(xf.scale.z), f32(1e-9))

	out: [dynamic]scene.Terrain_Hit
	defer delete(out)
	softness := f32(0.35)
	ok := raster.terrain_brush_hits(&s, node, px, py, w, h, 60, softness, &out)
	testing.expect(t, ok, "the brush on a steep wall hits")

	// Brute-force every grid sample inside the local-XZ radius, independent of height.
	expected_count := 0
	inner := 1 - clamp(softness, 0, 1)
	expected := make([]f32, 33 * 33)
	defer delete(expected)
	for &v in expected do v = -1
	for iz in 0 ..< 33 {
		for ix in 0 ..< 33 {
			local := ts_sample_local(hf, ix, iz)
			dx := (local.x - hit_local.x) / local_rx
			dz := (local.z - hit_local.z) / local_rz
			d := math.sqrt(dx * dx + dz * dz)
			if d > 1 do continue
			falloff := f32(1)
			if d > inner && inner < 1 {
				u := clamp((1 - d) / (1 - inner), 0, 1)
				falloff = u * u * (3 - 2 * u)
			}
			expected[iz * 33 + ix] = falloff
			expected_count += 1
		}
	}
	testing.expectf(t, expected_count > 20, "the steep-wall brush footprint spans rows and columns, got %d", expected_count)

	seen := make([]bool, len(expected))
	defer delete(seen)
	for hit in out {
		idx := int(hit.sample)
		if idx < 0 || idx >= len(expected) {
			testing.expectf(t, false, "steep-wall hit index %d out of bounds", idx)
			continue
		}
		testing.expectf(t, expected[idx] >= 0, "steep-wall sample %d is outside the local XZ radius", idx)
		testing.expectf(t, !seen[idx], "steep-wall sample %d is duplicated", idx)
		seen[idx] = true
		if expected[idx] >= 0 {
			testing.expectf(t, abs(hit.falloff - expected[idx]) < 1e-4,
				"steep-wall sample %d falloff %f vs expected %f", idx, hit.falloff, expected[idx])
		}
	}
	// Every sample inside the radius must be present: no comb holes caused by raised heights.
	for idx in 0 ..< len(expected) {
		if expected[idx] >= 0 {
			testing.expectf(t, seen[idx], "steep-wall sample %d inside the local XZ radius was skipped", idx)
		}
	}
	testing.expectf(t, len(out) == expected_count,
		"steep-wall brush hit count %d matches brute-force %d", len(out), expected_count)

	expected_brute := ts_expected_brush(&s, node, hf, px, py, w, h, 60, softness)
	defer delete(expected_brute)
	ts_match_brush_hits(t, out[:], expected_brute, "steep wall")
}

@(test)
terrain_brush_misses_and_1025_grid_stays_local :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	hf := ts_flat_hf(1025, 8, 1, 8, 0.5)
	nid := scene.add_node(&s, "Terrain1025", scene.Shape(hf), {0, 0, 0}, mat)
	node := scene.find_node(&s, nid)
	w, h := 161, 91
	px, py := 80, 45
	ts_set_camera(&s, {0, 0.5, 0}, 60, 12)

	pick_local, pick_height01, pick_ok := raster.terrain_pick(&s, node, px, py, w, h)
	testing.expect(t, pick_ok, "the 1025 grid centre picks")
	if pick_ok {
		testing.expectf(t, abs(pick_local.y - 0.5) < 1e-3 && abs(pick_height01 - 0.5) < 1e-3,
			"the 1025 flat hit height is 0.5, got %v / %f", pick_local, pick_height01)
	}

	out: [dynamic]scene.Terrain_Hit
	defer delete(out)
	ok := raster.terrain_brush_hits(&s, node, px, py, w, h, 4, 0.5, &out)
	testing.expect(t, ok, "a tiny brush on a 1025 grid hits nearby samples")
	testing.expectf(t, len(out) > 0 && len(out) < 1025 * 1025 / 100,
		"a tiny brush only visits a small local region, got %d hits", len(out))
	min_ix, max_ix, min_iz, max_iz := 1025, -1, 1025, -1
	for hit in out {
		idx := int(hit.sample)
		testing.expect(t, idx >= 0 && idx < 1025 * 1025, "sample index stays in bounds")
		if idx < 0 || idx >= 1025 * 1025 do continue
		ix := idx % 1025
		iz := idx / 1025
		min_ix = min(min_ix, ix)
		max_ix = max(max_ix, ix)
		min_iz = min(min_iz, iz)
		max_iz = max(max_iz, iz)
	}
	testing.expectf(t, max_ix - min_ix < 80 && max_iz - min_iz < 80,
		"hits stay in a local index box (%d..%d, %d..%d)", min_ix, max_ix, min_iz, max_iz)

	clear(&out)
	ts_set_camera(&s, {50, 0, 50}, 60, 12)
	miss_ok := raster.terrain_brush_hits(&s, node, px, py, w, h, 20, 0.5, &out)
	testing.expect(t, !miss_ok && len(out) == 0, "a brush picking empty space misses and appends nothing")

	node.hidden = true
	hidden_ok := raster.terrain_brush_hits(&s, node, px, py, w, h, 20, 0.5, &out)
	testing.expect(t, !hidden_ok, "a hidden terrain brush misses")
}

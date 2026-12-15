// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for incremental heightfield tessellation caching: ./build.sh test
package tests

import "core:math"
import "core:math/linalg"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:terrain"

@(private="file")
trc_hf_ptr :: proc(n: ^scene.Node) -> ^scene.Heightfield {
	kind_ptr := &n.kind
	shape_ptr := &kind_ptr.(scene.Shape)
	switch &hf in shape_ptr^ {
	case scene.Heightfield:
		return &hf
	case scene.Sphere, scene.Box, scene.Cylinder, scene.Torus, scene.Plane, scene.Mesh_Ref, scene.Cone:
	}
	return nil
}

@(private="file")
trc_scene :: proc(res: int, size: maths.Vec3) -> scene.Scene {
	s: scene.Scene
	s.camera = scene.Camera{
		target = {0, 0.55, 0},
		yaw = math.to_radians_f32(25),
		pitch = math.to_radians_f32(38),
		distance = 13,
		fov_y = math.to_radians_f32(45),
	}
	s.sky = scene.Sky{top = {0.3, 0.45, 0.8}, horizon = {0.8, 0.86, 0.93}}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 0.97, 0.9}})
	mat := scene.add_material(&s, scene.Material{
		color = {0.3, 0.55, 0.3},
		pattern = scene.Pattern{kind = .Terrain, color_b = {0.42, 0.4, 0.38}, color_c = {0.95, 0.95, 0.97}, low = 0, high = 1, slope = 0.3},
	})
	samples := terrain.generate(res, 17, 0.5)
	scene.add_node(&s, "Terrain", scene.Shape(scene.Heightfield{res = {res, res}, samples = samples, size = size}), {0, 0, 0}, mat)
	return s
}

@(private="file")
trc_project :: proc(c: scene.Camera, p: maths.Vec3, w, h: int) -> (x, y: int, ok: bool) {
	view := scene.camera_view(c)
	proj := scene.camera_proj(c, f32(w) / f32(h))
	clip := linalg.matrix_mul_vector(proj, linalg.matrix_mul_vector(view, [4]f32{p.x, p.y, p.z, 1}))
	if clip.w <= 1e-5 do return 0, 0, false
	return int((clip.x / clip.w * 0.5 + 0.5) * f32(w)), int((0.5 - clip.y / clip.w * 0.5) * f32(h)), true
}

// Screen rectangle covering every triangle the dirty sample rectangle can touch.  Heights are
// bounded by 0..size.y and only cells overlapped by the expanded dirty rectangle are re-tessellated.
@(private="file")
trc_dirty_screen_rect :: proc(s: ^scene.Scene, node: ^scene.Node, hf: scene.Heightfield, minx, minz, maxx, maxz, w, h: int) -> (x0, y0, x1, y1: int, ok: bool) {
	resx, resz := hf.res[0], hf.res[1]
	stride := raster.heightfield_stride(hf)
	nx, nz := raster.heightfield_cells(hf, stride)
	pad := stride + 1
	ex0 := max(minx - pad, 0)
	ex1 := min(maxx + pad, resx - 1)
	ez0 := max(minz - pad, 0)
	ez1 := min(maxz + pad, resz - 1)
	i0 := clamp(ex0 / stride, 0, nx - 1)
	i1 := clamp(ex1 / stride, 0, nx - 1)
	j0 := clamp(ez0 / stride, 0, nz - 1)
	j1 := clamp(ez1 / stride, 0, nz - 1)
	if i0 > i1 || j0 > j1 do return 0, 0, w - 1, h - 1, true
	ix0 := i0 * stride
	ix1 := min((i1 + 1) * stride, resx - 1)
	iz0 := j0 * stride
	iz1 := min((j1 + 1) * stride, resz - 1)
	xa := (f32(ix0) / f32(resx - 1) - 0.5) * hf.size.x
	xb := (f32(ix1) / f32(resx - 1) - 0.5) * hf.size.x
	za := (f32(iz0) / f32(resz - 1) - 0.5) * hf.size.z
	zb := (f32(iz1) / f32(resz - 1) - 0.5) * hf.size.z
	xlo := min(xa, xb)
	xhi := max(xa, xb)
	zlo := min(za, zb)
	zhi := max(za, zb)
	ylo := min(f32(0), hf.size.y)
	yhi := max(f32(0), hf.size.y)
	xf := node.xform
	first := true
	for yy in ([2]f32{ylo, yhi}) {
		for zz in ([2]f32{zlo, zhi}) {
			for xx in ([2]f32{xlo, xhi}) {
				world := linalg.quaternion_mul_vector3(xf.rotation, maths.Vec3{xx, yy, zz} * xf.scale) + xf.position
				px, py, proj_ok := trc_project(s.camera, world, w, h)
				if !proj_ok do continue
				if first {
					x0, x1, y0, y1 = px, px, py, py
					first = false
				} else {
					x0 = min(x0, px); x1 = max(x1, px)
					y0 = min(y0, py); y1 = max(y1, py)
				}
			}
		}
	}
	if first do return 0, 0, w - 1, h - 1, true
	x0 = max(x0 - 2, 0); x1 = min(x1 + 2, w - 1)
	y0 = max(y0 - 2, 0); y1 = min(y1 + 2, h - 1)
	return x0, y0, x1, y1, true
}

@(private="file")
trc_expect_same_image :: proc(t: ^testing.T, a, b: ^raster.Target, what: string) {
	testing.expectf(t, len(a.color) == len(b.color), "%s: same image size", what)
	diff := 0
	for p, i in a.color {
		if i < len(b.color) && p != b.color[i] do diff += 1
	}
	testing.expectf(t, diff == 0, "%s: %d pixels differ from a fresh full draw", what, diff)
}

@(private="file")
trc_expect_far_pixels_unchanged :: proc(t: ^testing.T, before, after: []u32, w, h, bx0, by0, bx1, by1: int, what: string) {
	inside := 0
	outside := 0
	for y in 0 ..< h {
		for x in 0 ..< w {
			i := y * w + x
			if before[i] == after[i] do continue
			if x >= bx0 && x <= bx1 && y >= by0 && y <= by1 {
				inside += 1
			} else {
				outside += 1
			}
		}
	}
	testing.expectf(t, inside > 0, "%s: pixels inside the dirty region change", what)
	testing.expectf(t, outside == 0, "%s: %d pixels outside the dirty region changed", what, outside)
}

@(test)
terrain_cache_partial_dirty_update_matches_full_draw :: proc(t: ^testing.T) {
	s := trc_scene(257, {10, 2, 10})
	defer scene.destroy(&s)
	hf := trc_hf_ptr(&s.nodes[0])
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	count0 := v.triangles_submitted
	testing.expect(t, count0 > 0 && count0 <= 20000, "the 257 terrain draws within the cap")
	before := make([]u32, len(v.color))
	defer delete(before)
	copy(before, v.color)

	// Sculpt a small central patch: mutate samples, bump version and mark the exact dirty box.
	w := hf.res[0]
	minx, maxx := w / 2 - 4, w / 2 + 4
	minz, maxz := w / 2 - 4, w / 2 + 4
	for z in minz ..= maxz {
		for x in minx ..= maxx {
			hf.samples[z * w + x] = clamp(hf.samples[z * w + x] + 0.35, 0, 1)
		}
	}
	scene.terrain_mark_dirty(hf, minx, minz, maxx, maxz)
	hf.version += 1
	hf.sculpted = true
	scene.touch(&s)

	raster.draw(&v, &s)
	testing.expect(t, v.triangles_submitted == count0, "partial dirty update keeps the triangle count")
	testing.expect(t, !hf.dirty, "partial dirty update clears the dirty flag")
	bx0, by0, bx1, by1, box_ok := trc_dirty_screen_rect(&s, &s.nodes[0], hf^, minx, minz, maxx, maxz, v.w, v.h)
	testing.expect(t, box_ok, "dirty region projects into the viewport")
	trc_expect_far_pixels_unchanged(t, before, v.color, v.w, v.h, bx0, by0, bx1, by1, "257 partial update")

	fresh := raster.target_make(v.w, v.h)
	defer raster.target_destroy(&fresh)
	raster.draw(&fresh, &s)
	trc_expect_same_image(t, &v, &fresh, "257 partial update")

	// No change: the cached triangles are reused as-is and the picture is identical.
	sig := v.cache_sig
	static_sig := v.cache_static_sig
	cached_count := v.cache_count
	cached_saved := v.triangles_saved
	cached_tris := raw_data(v.tris)
	cached_hf_version := v.hf_cache[0].version
	copy(before, v.color)
	raster.draw(&v, &s)
	testing.expect(t, v.cache_sig == sig && v.cache_static_sig == static_sig, "unchanged redraw reuses the cache signature")
	testing.expect(t, v.cache_count == cached_count && v.triangles_submitted == cached_count, "unchanged redraw keeps the cached triangle count")
	testing.expect(t, v.triangles_saved == cached_saved, "unchanged redraw keeps the skipped-triangle count")
	testing.expect(t, raw_data(v.tris) == cached_tris, "unchanged redraw reuses the triangle buffer")
	testing.expect(t, v.hf_cache[0].version == cached_hf_version && !hf.dirty, "unchanged redraw leaves the terrain cache alone")
	testing.expect(t, len(before) == len(v.color), "same target size")
	for p, i in v.color do if p != before[i] {
		testing.expect(t, false, "unchanged redraw is pixel-identical")
		break
	}
}

@(test)
terrain_cache_falls_back_when_static_scene_changes :: proc(t: ^testing.T) {
	s := trc_scene(65, {8, 2, 8})
	defer scene.destroy(&s)
	hf := trc_hf_ptr(&s.nodes[0])
	v := raster.target_make(128, 72)
	defer raster.target_destroy(&v)
	fresh := raster.target_make(v.w, v.h)
	defer raster.target_destroy(&fresh)
	raster.draw(&v, &s)
	count0 := v.triangles_submitted
	static0 := v.cache_static_sig
	before := make([]u32, len(v.color))
	defer delete(before)

	// Size changes force a full rebuild even without a dirty rectangle.
	copy(before, v.color)
	hf.size.x = 9.5
	hf.version += 1
	scene.touch(&s)
	raster.draw(&v, &s)
	testing.expect(t, v.cache_static_sig != static0, "changing terrain size changes the static signature")
	raster.draw(&fresh, &s)
	trc_expect_same_image(t, &v, &fresh, "size change rebuild")
	changed := 0
	for p, i in before do if p != v.color[i] do changed += 1
	testing.expect(t, changed > 0, "changing terrain size changes the picture")

	// Resolution/sample-count changes also force a full rebuild.
	static1 := v.cache_static_sig
	old_samples := hf.samples
	new_samples := terrain.generate(129, 23, 0.5)
	hf.samples = new_samples
	hf.res = {129, 129}
	hf.version += 1
	scene.touch(&s)
	delete(old_samples)
	raster.draw(&v, &s)
	testing.expect(t, v.cache_static_sig != static1, "changing terrain resolution changes the static signature")
	raster.draw(&fresh, &s)
	trc_expect_same_image(t, &v, &fresh, "resolution change rebuild")

	// Adding a node (any static scene change) forces a full rebuild too.
	static2 := v.cache_static_sig
	marker_mat := scene.add_material(&s, scene.Material{color = {0.8, 0.2, 0.2}})
	scene.add_node(&s, "Marker", scene.Shape(scene.Box{size = {0.5, 0.5, 0.5}}), {3.5, 1.0, 3.5}, marker_mat)
	scene.touch(&s)
	raster.draw(&v, &s)
	testing.expect(t, v.cache_static_sig != static2, "adding a node changes the static signature")
	raster.draw(&fresh, &s)
	trc_expect_same_image(t, &v, &fresh, "node change rebuild")

	// A sculpted version change without a dirty rectangle cannot update partially: full rebuild.
	hf = trc_hf_ptr(&s.nodes[0])
	hf.samples[64 * 129 + 64] = clamp(hf.samples[64 * 129 + 64] + 0.2, 0, 1)
	hf.version += 1
	scene.touch(&s)
	raster.draw(&v, &s)
	testing.expect(t, !hf.dirty, "full rebuild clears any dirty flag")
	raster.draw(&fresh, &s)
	trc_expect_same_image(t, &v, &fresh, "version without dirty rebuild")
}

@(test)
terrain_cache_falls_back_for_children_and_saved_triangle_changes :: proc(t: ^testing.T) {
	// A terrain with a child must always use the full tessellation path.
	s := trc_scene(33, {6, 2, 6})
	defer scene.destroy(&s)
	child_mat := scene.add_material(&s, scene.Material{color = {0.2, 0.3, 0.9}})
	scene.add_node(&s, "Child", scene.Shape(scene.Box{size = {0.2, 0.2, 0.2}}), {0.5, 1.2, 0.5}, child_mat)
	s.nodes[len(s.nodes) - 1].parent = s.nodes[0].id
	scene.touch(&s)
	hf := trc_hf_ptr(&s.nodes[0])
	v := raster.target_make(96, 54)
	defer raster.target_destroy(&v)
	fresh := raster.target_make(v.w, v.h)
	defer raster.target_destroy(&fresh)
	raster.draw(&v, &s)
	count0 := v.triangles_submitted
	for z in 15 ..= 18 {
		for x in 15 ..= 18 {
			hf.samples[z * hf.res[0] + x] = 0.9
		}
	}
	scene.terrain_mark_dirty(hf, 15, 15, 18, 18)
	hf.version += 1
	scene.touch(&s)
	raster.draw(&v, &s)
	testing.expect(t, !hf.dirty, "child terrain dirty flag is consumed by the full rebuild")
	testing.expect(t, v.triangles_submitted >= count0, "child terrain still draws its child")
	raster.draw(&fresh, &s)
	trc_expect_same_image(t, &v, &fresh, "terrain with child")

	// Turning a whole cell to zero changes its 0/1/2 triangle count: fall back to full rebuild.
	z2 := trc_scene(17, {6, 2, 6})
	defer scene.destroy(&z2)
	hf2 := trc_hf_ptr(&z2.nodes[0])
	for &sample in hf2.samples do sample = 0.4
	hf2.version = 1
	scene.touch(&z2)
	v2 := raster.target_make(96, 54)
	defer raster.target_destroy(&v2)
	fresh2 := raster.target_make(v2.w, v2.h)
	defer raster.target_destroy(&fresh2)
	raster.draw(&v2, &z2)
	count_before := v2.triangles_submitted
	// Make the top-left cell completely flat zero so its two triangles become saved.
	hf2.samples[0 * 17 + 0] = 0
	hf2.samples[0 * 17 + 1] = 0
	hf2.samples[1 * 17 + 0] = 0
	hf2.samples[1 * 17 + 1] = 0
	scene.terrain_mark_dirty(hf2, 0, 0, 1, 1)
	hf2.version += 1
	scene.touch(&z2)
	raster.draw(&v2, &z2)
	testing.expect(t, !hf2.dirty, "saved-triangle change fallback clears dirty")
	testing.expect(t, v2.triangles_submitted == count_before - 2, "the all-zero cell saves two triangles")
	raster.draw(&fresh2, &z2)
	trc_expect_same_image(t, &v2, &fresh2, "saved triangle count change rebuild")
}

@(test)
terrain_cache_1025_small_dirty_update_works :: proc(t: ^testing.T) {
	s := trc_scene(1025, {10, 2, 10})
	defer scene.destroy(&s)
	hf := trc_hf_ptr(&s.nodes[0])
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	count0 := v.triangles_submitted
	testing.expect(t, count0 > 0 && count0 <= 20000, "the 1025 terrain draws within the cap")
	before := make([]u32, len(v.color))
	defer delete(before)
	copy(before, v.color)

	w := hf.res[0]
	minx, maxx := w / 2 - 16, w / 2 + 16
	minz, maxz := w / 2 - 16, w / 2 + 16
	for z in minz ..= maxz {
		for x in minx ..= maxx {
			hf.samples[z * w + x] = clamp(hf.samples[z * w + x] + 0.4, 0, 1)
		}
	}
	scene.terrain_mark_dirty(hf, minx, minz, maxx, maxz)
	hf.version += 1
	hf.sculpted = true
	scene.touch(&s)

	raster.draw(&v, &s)
	testing.expect(t, v.triangles_submitted == count0, "1025 partial update keeps the triangle count")
	testing.expect(t, !hf.dirty, "1025 partial update clears dirty")
	bx0, by0, bx1, by1, box_ok := trc_dirty_screen_rect(&s, &s.nodes[0], hf^, minx, minz, maxx, maxz, v.w, v.h)
	testing.expect(t, box_ok, "1025 dirty region projects into the viewport")
	trc_expect_far_pixels_unchanged(t, before, v.color, v.w, v.h, bx0, by0, bx1, by1, "1025 partial update")

	fresh := raster.target_make(v.w, v.h)
	defer raster.target_destroy(&fresh)
	raster.draw(&fresh, &s)
	trc_expect_same_image(t, &v, &fresh, "1025 partial update")
}

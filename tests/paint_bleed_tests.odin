// SPDX-License-Identifier: GPL-2.0-or-later
// UV layouts of fresh primitives and paint isolation between faces.
package tests

import "core:sync"
import "core:testing"
import "src:paint"
import "src:scene"
import "src:texture"

@(private)
paint_bleed_face_area :: proc(m: scene.Mesh, fi: int) -> f32 {
	f := m.faces[fi]
	area := f32(0)
	for k in 0 ..< int(f.count) {
		a := m.corners[f.first + u32(k)].uv
		b := m.corners[f.first + u32((k + 1) % int(f.count))].uv
		area += a.x * b.y - b.x * a.y
	}
	return abs(area) * 0.5
}

@(private)
paint_bleed_check_uvs :: proc(t: ^testing.T, m: scene.Mesh, label: string, disjoint_bounds := false) {
	unwrap_check_range(t, m, label)
	unwrap_check_no_overlap(t, m, label)
	for f, fi in m.faces do testing.expectf(t, paint_bleed_face_area(m, fi) > 1e-5, "%s face %d has positive UV area", label, fi)
	if !disjoint_bounds do return
	for i in 0 ..< len(m.faces) {
		bi := paint_bleed_face_bounds(m, i)
		for j in i + 1 ..< len(m.faces) {
			bj := paint_bleed_face_bounds(m, j)
			overlap := bi.min.x < bj.max.x - 1e-5 && bj.min.x < bi.max.x - 1e-5 &&
				bi.min.y < bj.max.y - 1e-5 && bj.min.y < bi.max.y - 1e-5
			testing.expectf(t, !overlap, "%s faces %d and %d have separate UV cells", label, i, j)
		}
	}
}

@(private)
UV_Bounds :: struct { min, max: [2]f32 }

@(private)
paint_bleed_face_bounds :: proc(m: scene.Mesh, fi: int) -> UV_Bounds {
	f := m.faces[fi]
	lo := [2]f32{1e30, 1e30}
	hi := [2]f32{-1e30, -1e30}
	for k in 0 ..< int(f.count) {
		uv := m.corners[f.first + u32(k)].uv
		lo.x = min(lo.x, uv.x); lo.y = min(lo.y, uv.y)
		hi.x = max(hi.x, uv.x); hi.y = max(hi.y, uv.y)
	}
	return {lo, hi}
}

@(private)
paint_bleed_face_centre :: proc(m: scene.Mesh, fi: int) -> [2]f32 {
	f := m.faces[fi]
	centre: [2]f32
	for k in 0 ..< int(f.count) do centre += m.corners[f.first + u32(k)].uv
	return centre / f32(f.count)
}

@(private)
paint_bleed_uv_in_face :: proc(m: scene.Mesh, fi: int, p: [2]f32) -> bool {
	f := m.faces[fi]
	max_tris := max(int(f.count) - 2, 1)
	buf := make([]u32, max_tris * 3, context.temp_allocator)
	tn := scene.mesh_face_triangles(m, m.positions[:], f, buf)
	for t in 0 ..< tn {
		a := m.corners[buf[t * 3]].uv
		b := m.corners[buf[t * 3 + 1]].uv
		c := m.corners[buf[t * 3 + 2]].uv
		den := (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
		if abs(den) < 1e-12 do continue
		wa := ((b.y - c.y) * (p.x - c.x) + (c.x - b.x) * (p.y - c.y)) / den
		wb := ((c.y - a.y) * (p.x - c.x) + (a.x - c.x) * (p.y - c.y)) / den
		wc := 1 - wa - wb
		if wa >= -1e-4 && wb >= -1e-4 && wc >= -1e-4 do return true
	}
	return false
}

@(test)
fresh_box_and_converted_primitives_have_non_overlapping_uvs :: proc(t: ^testing.T) {
	box := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&box)
	paint_bleed_check_uvs(t, box, "fresh mesh_box", true)

	converted_box, bok := scene.mesh_from_shape(scene.Shape(scene.Box{size = {2, 1, 3}}))
	testing.expect(t, bok, "box converts to a mesh")
	if bok {
		defer scene.mesh_destroy(&converted_box)
		paint_bleed_check_uvs(t, converted_box, "converted box", true)
	}
	shapes := [?]scene.Shape{
		scene.Sphere{radius = 1},
		scene.Cylinder{radius = 0.7, height = 2},
		scene.Cone{radius = 0.8, height = 2},
		scene.Torus{major = 1, minor = 0.3},
	}
	names := [4]string{"sphere", "cylinder", "cone", "torus"}
	for shape, i in shapes {
		m, ok := scene.mesh_from_shape(shape)
		testing.expectf(t, ok, "%s converts to a mesh", names[i])
		if !ok do continue
		paint_bleed_check_uvs(t, m, names[i])
		scene.mesh_destroy(&m)
	}
}

@(test)
paint_stroke_on_one_box_face_changes_only_that_faces_texels :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()

	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, scene.mesh_box({2, 2, 2}))
	tex, ok, msg := paint.paint_prepare(&s, &h, id, 0)
	testing.expectf(t, ok && tex != nil, "paint texture prepared: %s", msg)
	if !ok do return
	m := scene.find_mesh(&s, id)
	before := make([]u8, len(tex.pixels))
	copy(before, tex.pixels)
	defer delete(before)

	target := 0
	centre := paint_bleed_face_centre(m^, target)
	bounds := paint_bleed_face_bounds(m^, target)
	radius := min(min(centre.x - bounds.min.x, bounds.max.x - centre.x), min(centre.y - bounds.min.y, bounds.max.y - centre.y)) * 0.35
	testing.expectf(t, radius > 0.005, "box face has room for a test brush (radius %.4f)", radius)
	testing.expect(t, paint.paint_stroke_begin(&s, &h, id, 0), "stroke begins")
	paint.paint_stamp(tex, centre, radius, {1, 0, 0}, 1, 1)
	testing.expect(t, paint.paint_stroke_end(&s, &h, id, 0), "stroke ends")

	tx := int(centre.x * f32(tex.width))
	ty := int(centre.y * f32(tex.height))
	centre_idx := (ty * tex.width + tx) * 4
	testing.expectf(t, tex.pixels[centre_idx] > 240 && tex.pixels[centre_idx + 1] < 15 && tex.pixels[centre_idx + 2] < 15,
		"target face centre is painted red: %v", tex.pixels[centre_idx:centre_idx + 4])

	changed, outside := 0, 0
	x0 := max(int(bounds.min.x * f32(tex.width)) - 2, 0)
	x1 := min(int(bounds.max.x * f32(tex.width)) + 3, tex.width)
	y0 := max(int(bounds.min.y * f32(tex.height)) - 2, 0)
	y1 := min(int(bounds.max.y * f32(tex.height)) + 3, tex.height)
	for y in y0 ..< y1 {
		for x in x0 ..< x1 {
			at := (y * tex.width + x) * 4
			did_change := false
			for c in 0 ..< 4 do if tex.pixels[at + c] != before[at + c] do did_change = true
			if !did_change do continue
			changed += 1
			uv := [2]f32{(f32(x) + 0.5) / f32(tex.width), (f32(y) + 0.5) / f32(tex.height)}
			if !paint_bleed_uv_in_face(m^, target, uv) do outside += 1
		}
	}
	testing.expectf(t, changed > 0 && outside == 0, "paint changed %d texels, all inside face %d (%d outside)", changed, target, outside)
	for fi in 0 ..< len(m.faces) {
		if fi == target do continue
		other := paint_bleed_face_centre(m^, fi)
		ox := clamp(int(other.x * f32(tex.width)), 0, tex.width - 1)
		oy := clamp(int(other.y * f32(tex.height)), 0, tex.height - 1)
		at := (oy * tex.width + ox) * 4
		testing.expectf(t, tex.pixels[at] == 255 && tex.pixels[at + 1] == 255 && tex.pixels[at + 2] == 255,
			"face %d centre texel stays white: %v", fi, tex.pixels[at:at + 3])
	}
}

// SPDX-License-Identifier: GPL-2.0-or-later
// A ray-traced glass sphere must not show isolated speckles or dark trapped-ray dots.
package tests

import "core:math"
import "core:strings"
import "core:testing"
import "src:maths"
import "src:scene"
import "src:trace"

@(private)
glass_speck_luma :: proc(p: u32) -> f32 {
	r := f32((p >> 16) & 0xff)
	g := f32((p >> 8) & 0xff)
	b := f32(p & 0xff)
	return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

// A coarse smooth-shaded UV sphere: facets small enough to look round, large enough that
// the face normal differs from the interpolated shading normal.
@(private)
glass_speck_sphere_mesh :: proc(radius: f32) -> scene.Mesh {
	SEGMENTS :: 6
	RINGS :: 4
	m: scene.Mesh
	for j in 0 ..= RINGS {
		a := math.PI * f32(j) / f32(RINGS)
		y := radius * math.cos(a)
		rr := radius * math.sin(a)
		for i in 0 ..< SEGMENTS {
			th := 2 * math.PI * f32(i) / f32(SEGMENTS)
			append(&m.positions, scene.Vec3{rr * math.cos(th), y, rr * math.sin(th)})
		}
	}
	append(&m.groups, strings.clone("glass"))
	idx :: proc(j, i: int) -> u32 {
		return u32(j * SEGMENTS + (i % SEGMENTS))
	}
	for j in 0 ..< RINGS {
		for i in 0 ..< SEGMENTS {
			a := idx(j, i)
			b := idx(j + 1, i)
			c := idx(j + 1, i + 1)
			d := idx(j, i + 1)
			face: [4]u32
			n := 0
			switch {
			case j == 0:
				face[0] = a; face[1] = c; face[2] = b; n = 3
			case j == RINGS - 1:
				face[0] = a; face[1] = d; face[2] = c; n = 3
			case:
				face[0] = a; face[1] = d; face[2] = c; face[3] = b; n = 4
			}
			_ = scene.mesh_add_face(&m, face[:n], nil, 0, true)
		}
	}
	return m
}

@(private)
glass_speck_render_sphere :: proc(s: ^scene.Scene, w, h: int) -> []u32 {
	r := trace.make_renderer(w, h, true, true, 8, 0, false, 1, false, 4, false)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, s)
	out := make([]u32, w * h)
	trace.resolve(&r, out)
	return out
}

@(test)
glass_mesh_sphere_render_has_no_isolated_outlier_pixels :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	glass := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 0.02, ior = 1.5, transmission = 1})
	id := scene.add_mesh(&s, glass_speck_sphere_mesh(1.08))
	scene.add_node(&s, "Glass", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 0, 0}, glass)
	s.sky = scene.Sky{top = {1, 1, 1}, horizon = {1, 1, 1}}
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.4, pitch = 0.15, distance = 4, fov_y = math.to_radians_f32(45)}

	W, H := 64, 64
	out := glass_speck_render_sphere(&s, W, H)
	defer delete(out)
	radius := f32(W) * 0.5 * math.tan(math.asin(f32(1.08 / 4))) / math.tan(s.camera.fov_y * 0.5)
	inner := radius - 2
	bad := 0
	for y in 1 ..< H - 1 {
		for x in 1 ..< W - 1 {
			dx := f32(x) + 0.5 - f32(W) * 0.5
			dy := f32(y) + 0.5 - f32(H) * 0.5
			if dx * dx + dy * dy > inner * inner do continue
			l := glass_speck_luma(out[y * W + x])
			neighbours: [8]f32
			n := 0
			for oy in -1 ..= 1 {
				for ox in -1 ..= 1 {
					if ox == 0 && oy == 0 do continue
					neighbours[n] = glass_speck_luma(out[(y + oy) * W + x + ox])
					n += 1
				}
			}
			for i in 0 ..< 8 {
				for j in i + 1 ..< 8 {
					if neighbours[j] < neighbours[i] do neighbours[i], neighbours[j] = neighbours[j], neighbours[i]
				}
			}
			if neighbours[4] > 5 && abs(l - neighbours[4]) / max(neighbours[4], 5) > 0.25 do bad += 1
		}
	}
	testing.expectf(t, bad == 0, "glass mesh sphere render has no isolated outlier pixels, got %d", bad)
}

@(test)
glass_mesh_hit_carries_geometric_normal :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	glass := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 0.02, ior = 1.5, transmission = 1})
	id := scene.add_mesh(&s, glass_speck_sphere_mesh(1.08))
	scene.add_node(&s, "Glass", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 0, 0}, glass)
	h, ok := trace.hit_scene(&s, scene.Ray{origin = {0, 0, 4}, dir = {0, 0, -1}})
	testing.expect(t, ok, "ray hits the glass mesh sphere")
	if !ok do return
	testing.expectf(t, maths.length(h.shadow_normal) > 0.5, "mesh hit carries a unit geometric normal")
	testing.expectf(t, maths.dot(h.shadow_normal, h.normal) < 0.999, "geometric facet normal differs from smooth shading normal: dot %.4f", maths.dot(h.shadow_normal, h.normal))
}

@(test)
glass_scaled_sphere_render_is_not_darkened_by_trapped_rays :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	glass := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 0.02, ior = 1.5, transmission = 1})
	id := scene.add_node(&s, "Glass", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, glass)
	scene.find_node(&s, id).xform.scale = {2, 1, 0.7}
	s.sky = scene.Sky{top = {1, 1, 1}, horizon = {1, 1, 1}}
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.4, pitch = 0.15, distance = 4, fov_y = math.to_radians_f32(45)}
	W, H := 64, 64
	out := glass_speck_render_sphere(&s, W, H)
	defer delete(out)
	dark, min_l := 0, f32(999)
	for y in 1 ..< H - 1 {
		for x in 1 ..< W - 1 {
			l := glass_speck_luma(out[y * W + x])
			if l < min_l do min_l = l
			if l < 200 do dark += 1
		}
	}
	testing.expectf(t, dark == 0 && min_l > 240, "trapped glass rays do not leave dark pixels on a white sky: dark=%d min=%.1f", dark, min_l)
}

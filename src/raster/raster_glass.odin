// SPDX-License-Identifier: GPL-2.0-or-later
// See-through materials in the 3D view. Opaque shapes are drawn first; each glass pixel then
// looks up the picture behind it, bent by the surface, tinted, with the sky reflected toward its
// edges. A game preview instead blends flat, as the game itself would.
package raster

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"
import "src:texture"

// How far, as a share of the picture height, a surface facing straight sideways bends the view.
GLASS_BEND :: f32(0.08)

// The bend for one surface, in pixels: toward where its view-space normal leans, more for a
// higher ior. Facing the camera head on bends nothing.
glass_offset :: proc(normal_view: maths.Vec3, ior: f32, picture_h: int) -> [2]f32 {
	strength := (1 - 1 / max(ior, 1)) * GLASS_BEND * f32(picture_h)
	// Screen y runs down while view y runs up.
	return {-normal_view.x * strength, normal_view.y * strength}
}

// Schlick's share of light reflected at a surface seen at cos_view (1 = head on, 0 = grazing).
glass_fresnel :: proc(cos_view: f32, ior: f32) -> f32 {
	r0 := (1 - ior) / (1 + ior)
	r0 *= r0
	k := 1 - clamp(cos_view, 0, 1)
	return r0 + (1 - r0) * k * k * k * k * k
}

// One glass pixel in linear light: what is behind, filtered by the tint as much as the material
// is clear, then the sky reflected by the Fresnel share.
glass_color :: proc(surface, behind, tint, sky: maths.Vec3, transmission, fresnel: f32) -> maths.Vec3 {
	through := surface + (behind * tint - surface) * clamp(transmission, 0, 1)
	return through + (sky - through) * fresnel
}

// What one glass triangle needs per pixel, worked out once per triangle.
Glass :: struct {
	offset:       [2]int,
	// glass_color is linear in its inputs, so a pixel is k_surface*surface + k_behind*behind + k_sky.
	k_surface, k_behind, k_sky: maths.Vec3,
	see_surface:  bool,   // k_surface is not zero
	opacity:      f32,    // game preview: the flat blend share of the surface; < 0 for the full look
}

glass_for_triangle :: proc(t: ^Target, s: ^scene.Scene, tri: World_Tri, view: maths.Mat4) -> (g: Glass, ok: bool) {
	if tri.glass_opacity > 0 {   // an imported level's see-through surface, as its game blends it
		g.opacity = tri.glass_opacity
		return g, true
	}
	n := scene.find_node(s, scene.Node_ID(tri.node))
	if n == nil || int(n.material) < 0 || int(n.material) >= len(s.materials) do return
	m := s.materials[int(n.material)]
	g.opacity = -1
	if t.game_glass != nil {
		g.opacity = clamp(t.game_glass(m.transmission), 0, 1)
		return g, true
	}
	nv := linalg.matrix_mul_vector(view, [4]f32{tri.normal.x, tri.normal.y, tri.normal.z, 0})
	off := glass_offset({nv.x, nv.y, nv.z}, m.ior, t.h)
	g.offset = {int(math.round(off.x)), int(math.round(off.y))}
	eye := scene.camera_eye(s.camera)
	to_eye := maths.normalize(eye - (tri.a + tri.b + tri.c) / 3)
	cos_view := math.abs(maths.dot(tri.normal, to_eye))
	fresnel := glass_fresnel(cos_view, max(m.ior, 1))
	mirror := tri.normal * (2 * maths.dot(tri.normal, to_eye)) - to_eye
	sky_table_build(t, s)
	sky := texture.sky_colour(&t.sky_pic, s.sky, mirror) if t.sky_pic.on else unpack_linear(t.sky_lut[int(clamp(mirror.y, 0, 1) * 511 + 0.5)])
	g.k_sky = glass_color(0, 0, m.color, sky, m.transmission, fresnel)
	g.k_behind = glass_color(0, 1, m.color, 0, m.transmission, fresnel)
	g.k_surface = glass_color(1, 0, m.color, 0, m.transmission, fresnel)
	g.see_surface = g.k_surface != 0
	return g, true
}

unpack_linear :: #force_inline proc(c: u32) -> maths.Vec3 #no_bounds_check {
	return {SRGB_INV[(c >> 16) & 0xff], SRGB_INV[(c >> 8) & 0xff], SRGB_INV[c & 0xff]}
}

// Shade pixel i (at x, y, view depth 1/iw) of a glass triangle whose own colour is already there.
glass_pixel :: #force_inline proc(t: ^Target, g: ^Glass, i, x, y: int, iw: f32) #no_bounds_check {
	if g.opacity >= 0 {
		surface := unpack_linear(t.color[i])
		behind := unpack_linear(t.behind[i])
		t.color[i] = pack_rgb_fast(behind + (surface - behind) * g.opacity)
		return
	}
	sx := clamp(x + g.offset.x, 0, t.w - 1)
	sy := clamp(y + g.offset.y, 0, t.h - 1)
	j := sy * t.w + sx
	// Something in front of the glass where the bent ray lands would leak in: look straight through.
	if t.behind_depth[j] > iw do j = i
	c := g.k_behind * unpack_linear(t.behind[j]) + g.k_sky
	if g.see_surface do c += g.k_surface * unpack_linear(t.color[i])
	t.color[i] = pack_rgb_fast(c)
}

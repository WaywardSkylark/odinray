// SPDX-License-Identifier: GPL-2.0-or-later
// Sky atmosphere, distance haze and procedural material patterns.
package trace

import "core:math"
import "core:math/linalg"
import "core:slice"
import "src:maths"
import "src:scene"
import "src:texture"

@(private)
sky_color_at :: proc(fs: ^Flat_Scene, dir: Vec3) -> Vec3 {
	base := scene.sky_color(fs.sky, dir)
	if len(fs.sky_tex.pixels) > 0 {
		c := texture.sample(&fs.sky_tex, scene.sky_image_uv(fs.sky, dir))
		base = {c[0], c[1], c[2]}
	}
	a := fs.sky
	if !a.sun_disc || !fs.has_sun do return base
	radius := SUN_RADIUS
	cos_ang := clamp(dot(dir, fs.sun_dir), -1, 1)
	ang := math.acos(cos_ang)
	if ang <= radius {
		base += fs.sun_color * (4 + 2 * a.sun_glow)
	} else {
		glow := math.exp(-(ang - radius) / (radius * 3)) * a.sun_glow
		base += fs.sun_color * glow
	}
	// The horizon warms toward the sun's side; y fades it out overhead.
	hd := normalize_or({dir.x, 0, dir.z}, {0, 0, 1})
	hs := normalize_or({fs.sun_dir.x, 0, fs.sun_dir.z}, {0, 0, 1})
	side := max(0, dot(hd, hs))
	base += fs.sun_color * (a.horizon_glow * side * max(0, 1 - abs(dir.y)))
	return base
}

@(private)
apply_haze :: proc(fs: ^Flat_Scene, color: Vec3, distance: f32) -> Vec3 {
	d := fs.sky.haze
	if d <= 0 do return color
	f := 1 - math.exp(-d * max(0, distance))
	return color * (1 - f) + fs.sky.horizon * f
}

@(private)
pattern_color :: proc(h: Hit) -> Vec3 {
	c := scene.pattern_color(h.color, h.pattern, h.local, h.normal)
	if h.picture != nil {
		s := texture.sample(h.picture, h.uv)
		c = {c.x * s[0], c.y * s[1], c.z * s[2]}
	}
	return c
}

// Metal between 0 and 1 is a chance, so the picture settles on the mix of both. Works out the material
// graph at a hit, if its material has one, in place of the material's own settings and pattern.
@(private)
graph_hit :: proc(fs: ^Flat_Scene, h: ^Hit, rng: ^maths.Rng) {
	if h.metal > 0 && h.metal < 1 do h.metal = 1 if maths.rng_f32(rng) < h.metal else 0
	if len(fs.graphs) == 0 do return
	use, found := fs.graphs[h.node]
	if !found do return
	m := &fs.graph_materials[use.mat]
	f := scene.material_surface(m, h.local, h.normal, use.over)
	h.color, h.roughness, h.pattern = f.color, f.roughness, {}
	if m.graph.out[.Metal] > 0 do h.metal = 1 if maths.rng_f32(rng) < f.metal else 0
	if m.graph.out[.Glow] > 0 do h.emission += f.glow
	if f.bumps == {} do return
	if dot(h.shadow_normal, h.shadow_normal) < 1e-12 do h.shadow_normal = h.normal
	across, up := scene.picture_axes(h.normal)
	n := h.normal
	x := linalg.quaternion_mul_vector3(use.rot, across)
	y := linalg.quaternion_mul_vector3(use.rot, up)
	x = normalize_or(x - n * dot(n, x), x)
	y = normalize_or(y - n * dot(n, y), y)
	h.normal = normalize_or(x * f.bumps.x + y * f.bumps.y + n * max(f.bumps.z, 0.01), n)
}

// Test/tool entry points; the renderer uses the same procedures internally.
pattern_at :: proc(p: Material_Pattern, base: Vec3, local, normal: Vec3) -> Vec3 {
	return scene.pattern_color(base, p, local, normal)
}

sky_at :: proc(s: ^scene.Scene, dir: Vec3, a: scene.Sky) -> Vec3 {
	fs := Flat_Scene{sky = a}
	if len(s.lights) > 0 {
		fs.has_sun = true
		fs.sun_dir = maths.normalize(s.lights[0].dir)
		fs.sun_color = s.lights[0].color
	}
	return sky_color_at(&fs, dir)
}

haze_at :: proc(color, horizon: Vec3, density, distance: f32) -> Vec3 {
	fs := Flat_Scene{sky = scene.Sky{horizon = horizon, haze = density}}
	return apply_haze(&fs, color, distance)
}

// Give the snapshot its own copy of the sky picture, so it never depends on the texture cache or
// the scene's path string while it renders. A picture that will not load leaves the gradient.
@(private)
snapshot_sky_image :: proc(fs: ^Flat_Scene, k: scene.Sky) {
	delete(fs.sky_tex.pixels)
	fs.sky_tex = {}
	if k.image == "" do return
	tex, ok, _ := texture.texture_load(k.image)
	if !ok || tex == nil do return
	fs.sky_tex = texture.Texture{width = tex.width, height = tex.height, pixels = slice.clone(tex.pixels)}
}

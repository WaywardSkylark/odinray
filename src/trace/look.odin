// SPDX-License-Identifier: GPL-2.0-or-later
// Sky atmosphere, distance haze and procedural material patterns.
package trace

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"
import "src:texture"

@(private)
sky_color_at :: proc(fs: ^Flat_Scene, dir: Vec3) -> Vec3 {
	return sky_sun_glow(fs, texture.sky_colour(&fs.sky_pic, fs.sky, dir), dir)
}

// The sky with the sun's disc and glow over it.
@(private)
sky_sun_glow :: proc(fs: ^Flat_Scene, base, dir: Vec3) -> Vec3 {
	base := base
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

// The surface at a hit: its look, and what is painted over it. A painted finish takes the place of the
// look's roughness and metal; its glow is seen but, not being a lamp, lights nothing near it.
@(private)
surface_hit :: proc(fs: ^Flat_Scene, h: ^Hit, rng: ^maths.Rng) {
	graph_hit(fs, h, rng)
	if h.mask == nil do return
	finish := transmute([scene.Finish]f32)texture.sample_raw(h.mask, h.uv)
	h.roughness = clamp(finish[.Rough], 0.04, 1)
	if h.transmission > 0 do return   // glass takes no more, as in Boxer
	h.metal = 1 if maths.rng_f32(rng) < finish[.Metal] else 0
	base := pattern_color(h^)
	if !(finish[.Glow] >= 1 && h.emission != {}) {
		h.glow = scene.finish_glow(base, h.emission) * finish[.Glow]
		h.emission = {}
	}
	h.color, h.picture, h.pattern = base * scene.finish_shade(finish[.Shade]), nil, {}
}

// Metal between 0 and 1 is a chance, so the picture settles on the mix of both. Works out the material
// graph at a hit, if its material has one, in place of the material's own settings and pattern.
@(private)
graph_hit :: proc(fs: ^Flat_Scene, h: ^Hit, rng: ^maths.Rng) {
	if h.metal > 0 && h.metal < 1 do h.metal = 1 if maths.rng_f32(rng) < h.metal else 0
	if len(fs.graphs) == 0 do return
	use, found := fs.graphs[{h.node, u32(h.mat)}]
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
	texture.sky_copy_free(&fs.sky_pic)
	p := texture.sky_open(k)
	defer texture.sky_close(&p)
	if !p.on do return
	fs.sky_pic = texture.sky_copy(p)
	sky_soften(fs)
}

SKY_SOFT_W :: 16
SKY_SOFT_H :: 8

// The light a surface gets from the sky comes from four fixed directions, so a small bright cloud, or
// a sun in the picture, would light it or not as it turned. Those directions look at the picture
// blurred over about a quarter of the sky each instead.
@(private)
sky_soften :: proc(fs: ^Flat_Scene) {
	W :: 48
	H :: 24
	N :: 4   // looks each way in one cell
	colour := new([H][W]Vec3, context.temp_allocator)
	way := new([H][W]Vec3, context.temp_allocator)
	at :: proc(u, v: f32) -> Vec3 {   // u round, v down from the top
		a, b := u * math.TAU, v * math.PI
		return {math.sin(b) * math.sin(a), math.cos(b), -math.sin(b) * math.cos(a)}
	}
	for y in 0 ..< H do for x in 0 ..< W {
		sum := Vec3{}
		for j in 0 ..< N do for i in 0 ..< N {
			sum += texture.sky_colour(&fs.sky_pic, fs.sky, at((f32(x) + (f32(i) + 0.5) / N) / W, (f32(y) + (f32(j) + 0.5) / N) / H))
		}
		colour[y][x] = sum / (N * N)
		way[y][x] = at((f32(x) + 0.5) / W, (f32(y) + 0.5) / H)
	}
	for &row, j in fs.sky_soft do for &out, i in row {
		d := at((f32(i) + 0.5) / SKY_SOFT_W, (f32(j) + 0.5) / SKY_SOFT_H)
		sum, whole := Vec3{}, f32(0)
		for y in 0 ..< H {
			wide := math.sin((f32(y) + 0.5) / H * math.PI)   // cells near the poles are smaller
			for x in 0 ..< W {
				c := max(dot(d, way[y][x]), 0)
				c *= c
				weight := c * c * wide
				sum += colour[y][x] * weight
				whole += weight
			}
		}
		out = sum / whole
	}
}

@(private)
sky_soft_at :: proc(fs: ^Flat_Scene, dir: Vec3) -> Vec3 {
	x := math.atan2(dir.x, -dir.z) / math.TAU * SKY_SOFT_W - 0.5
	y := clamp(math.acos(clamp(dir.y, -1, 1)) / math.PI * SKY_SOFT_H - 0.5, 0, SKY_SOFT_H - 1)
	x0, y0 := int(math.floor(x)), int(y)
	fx, fy := x - f32(x0), y - f32(y0)
	x1, y1 := (x0 + 1) %% SKY_SOFT_W, min(y0 + 1, SKY_SOFT_H - 1)
	x0 = x0 %% SKY_SOFT_W
	s := &fs.sky_soft
	c := (s[y0][x0] * (1 - fx) + s[y0][x1] * fx) * (1 - fy) + (s[y1][x0] * (1 - fx) + s[y1][x1] * fx) * fy
	return sky_sun_glow(fs, c, dir)
}

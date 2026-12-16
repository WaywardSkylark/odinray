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
hash01 :: proc(x, y, z: int) -> f32 {
	h := hash3(u64(x + 4096), u64(y + 4096), u64(z + 4096))
	return f32(h & 0xffffff) / f32(0xffffff)
}

@(private)
value_noise :: proc(p: Vec3) -> f32 {
	x := math.floor(p.x)
	y := math.floor(p.y)
	z := math.floor(p.z)
	fx := p.x - x
	fy := p.y - y
	fz := p.z - z
	ix, iy, iz := int(x), int(y), int(z)
	u := fx * fx * (3 - 2 * fx)
	v := fy * fy * (3 - 2 * fy)
	w := fz * fz * (3 - 2 * fz)
	c000 := hash01(ix, iy, iz)
	c100 := hash01(ix + 1, iy, iz)
	c010 := hash01(ix, iy + 1, iz)
	c110 := hash01(ix + 1, iy + 1, iz)
	c001 := hash01(ix, iy, iz + 1)
	c101 := hash01(ix + 1, iy, iz + 1)
	c011 := hash01(ix, iy + 1, iz + 1)
	c111 := hash01(ix + 1, iy + 1, iz + 1)
	x00 := c000 + (c100 - c000) * u
	x10 := c010 + (c110 - c010) * u
	x01 := c001 + (c101 - c001) * u
	x11 := c011 + (c111 - c011) * u
	y0 := x00 + (x10 - x00) * v
	y1 := x01 + (x11 - x01) * v
	return y0 + (y1 - y0) * w
}

@(private)
pattern_color :: proc(h: Hit) -> Vec3 {
	p := h.pattern
	c := h.color
	if p.kind != .None {
		scale := p.scale if p.scale > 0 else 1
		switch p.kind {
		case .Checker:
			i := int(math.floor(h.local.x / scale)) + int(math.floor(h.local.y / scale)) + int(math.floor(h.local.z / scale))
			c = p.color_b if i & 1 != 0 else h.color
		case .Stripes:
			c = p.color_b if int(math.floor(h.local.x / scale)) & 1 != 0 else h.color
		case .Noise:
			c = h.color + (p.color_b - h.color) * value_noise(h.local / scale)
		case .Zigzag:
			x := h.local.x / scale
			v := h.local.z / scale + abs((x - math.floor(x)) * 2 - 1)
			c = p.color_b if int(math.floor(v)) & 1 != 0 else h.color
		case .Terrain:
			low := p.low
			high := p.high if p.high > p.low else p.low + 1
			height := clamp((h.local.y - low) / (high - low), 0, 1)
			slope := clamp((1 - abs(h.normal.y) - p.slope) * 4, 0, 1)
			c = h.color + (p.color_b - h.color) * slope
			c = c + (p.color_c - c) * height
		case .None:
		}
	}
	if h.picture != nil {
		s := texture.sample(h.picture, h.uv)
		c = {c.x * s[0], c.y * s[1], c.z * s[2]}
	}
	return c
}

// Test/tool entry points; the renderer uses the same procedures internally.
pattern_at :: proc(p: Material_Pattern, base: Vec3, local, normal: Vec3) -> Vec3 {
	return pattern_color(Hit{color = base, local = local, normal = normal, pattern = p})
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

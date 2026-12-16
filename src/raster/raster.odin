// SPDX-License-Identifier: GPL-2.0-or-later
// The software viewport: tessellates simple shapes, clips them at the near plane and fills them.
package raster

import "core:math"
import "core:math/linalg"
import "core:time"
import "core:thread"
import "src:maths"
import "src:scene"
import "core:simd"
import "src:texture"

// One terrain grid cell's slice of the cached triangles.
Hf_Cell :: struct {
	tri_start: int,
	tri_count: int,
}

// The cached tessellation of one top-level Heightfield node.  t.tris[tri_start..tri_start+tri_count]
// holds its triangles; cells gives each cell's offset inside that range for partial updates.
Hf_Cache :: struct {
	node:       scene.Node_ID,
	version:    u64,
	stride:     int,
	nx, nz:     int,
	tri_start:  int,
	tri_count:  int,
	partial_ok: bool,
	cells:      []Hf_Cell,
}

Point_Light :: struct { pos, color: maths.Vec3 }
Point_Lights :: struct { items: [4]Point_Light, count: int }

// Pixels are 0x00RRGGBB, row by row from the top. Depth is 1/view-distance: larger is nearer.
Target :: struct {
	w, h:  int,
	color: []u32,
	depth: []f32,
	sky:  []u32,     // cached sky for a still camera
	sky_key: u64,
	sky_valid: bool,
	sky_lut: [512]u32,   // per-target sky gradient, rebuilt when the sky colours change
	sky_lut_top, sky_lut_horizon: maths.Vec3,
	sky_lut_ready: bool,
	ids: []u32,       // node id of the pixel in font, 0 for sky
	tris: []World_Tri,
	triangles_submitted: int,
	triangles_drawn: int,
	csg_of: []Csg_Ancestor,
	cache_sig: u64,
	cache_static_sig: u64,
	cache_count: int,
	cache_ready: bool,
	cache_partial_ok: bool,
	hf_cache: [dynamic]Hf_Cache,
	tex_cache: [dynamic]Mesh_Textures,
	tex_groups: [dynamic]^Mesh_Group_Tex,
	tex_generation: u64,
	point_lights: Point_Lights,   // collected fresh for each draw
}

Mesh_Group_Tex :: struct {
	tex:     ^texture.Texture,
	version: u64,            // tex.version this copy was made from
	w, h:    int,
	pw, ph:  int,            // padded with a wrapped one-texel border for branch-free bilinear
	fw, fh:  f32,
	linear:  []simd.f32x4,   // RGB in linear light (fourth lane unused); alpha is not part of the face colour
}

Mesh_Textures :: struct {
	mesh:    scene.Mesh_ID,
	version: u64,
	groups:  []^Mesh_Group_Tex,
}

Profile :: struct {
	sky, tessellate, fill, haze, outline: f64,
}

target_make :: proc(w, h: int) -> Target {
	return Target{
		w = w,
		h = h,
		color = make([]u32, w * h),
		depth = make([]f32, w * h),
		sky = make([]u32, w * h),
		ids = make([]u32, w * h),
		tris = make([]World_Tri, 1024),
	}
}

target_destroy :: proc(t: ^Target) {
	delete(t.color)
	delete(t.depth)
	delete(t.sky)
	delete(t.ids)
	delete(t.tris)
	for hf in t.hf_cache do delete(hf.cells)
	delete(t.hf_cache)
	for set in t.tex_cache do delete(set.groups)
	delete(t.tex_cache)
	for g in t.tex_groups {
		delete(g.linear)
		free(g)
	}
	delete(t.tex_groups)
	delete(t.csg_of)
}

Vec2 :: [2]f32
Tri_Vertex :: struct { p: maths.Vec3, w: f32, color: maths.Vec3, local: maths.Vec3, uv: [2]f32 }
World_Tri :: struct {
	a, b, c: maths.Vec3,
	normal:  maths.Vec3,
	c0, c1, c2: maths.Vec3,
	two_sided: bool,
	node: u32,
	ghost: bool,
	transmissive: bool,
	pattern: scene.Pattern,
	pattern_base: maths.Vec3,
	pattern_pixel: bool,
	back_dark: bool,
	tex: ^Mesh_Group_Tex,
	uv0, uv1, uv2: [2]f32,
}

MAX_POLY :: 8
TILE :: 32
AMBIENT :: 0.16
POINT_STRENGTH :: f32(0.07)
POINT_FALLOFF :: f32(0.55)
POINT_AMBIENT :: f32(0.0)

// Fixed colour and haze tables, filled once before main() and only read afterwards so any
// thread may sample them without synchronisation.
SRGB_INV: [256]f32
SRGB_OUT: [4096]u8
HAZE_LUT: [1024]f32

@(init, private)
fill_fixed_tables :: proc "contextless" () {
	for i in 0 ..< 256 {
		c := f32(i) / 255
		SRGB_INV[i] = c / 12.92 if c <= 0.04045 else math.pow((c + 0.055) / 1.055, 2.4)
	}
	for i in 0 ..< len(SRGB_OUT) do SRGB_OUT[i] = u8(maths.to_srgb8(f32(i) / f32(len(SRGB_OUT) - 1)))
	for i in 0 ..< len(HAZE_LUT) do HAZE_LUT[i] = 1 - math.exp(-f32(i) / f32(len(HAZE_LUT) - 1) * 8)
}

fast_inv_sqrt :: proc(x: f32) -> f32 {
	// One Newton step from the usual bit trick; the sky is smooth enough for it.
	i := transmute(u32)x
	i = 0x5f3759df - (i >> 1)
	y := transmute(f32)i
	return y * (1.5 - 0.5 * x * y * y)
}

srgb_to_linear :: proc(v: f32) -> f32 {
	return SRGB_INV[int(clamp(v, 0, 255) + 0.5)]
}

// Kept as a no-op for callers: the table is filled at startup.
srgb_out_build :: proc() {
}

@(private)
pack_rgb_fast :: #force_inline proc(c: maths.Vec3) -> u32 #no_bounds_check {
	i := int(clamp(c.x, 0, 1) * 4095 + 0.5)
	j := int(clamp(c.y, 0, 1) * 4095 + 0.5)
	k := int(clamp(c.z, 0, 1) * 4095 + 0.5)
	return u32(SRGB_OUT[i]) << 16 | u32(SRGB_OUT[j]) << 8 | u32(SRGB_OUT[k])
}

sky_table_build :: proc(t: ^Target, s: ^scene.Scene) {
	if !t.sky_lut_ready || t.sky_lut_top != s.sky.top || t.sky_lut_horizon != s.sky.horizon {
		for i in 0 ..< 512 {
			f := f32(i) / 511
			t.sky_lut[i] = maths.pack_rgb(s.sky.horizon + (s.sky.top - s.sky.horizon) * f)
		}
		t.sky_lut_top = s.sky.top; t.sky_lut_horizon = s.sky.horizon
		t.sky_lut_ready = true
	}
}

add_tri :: proc(out: []World_Tri, count: ^int, tri: World_Tri) {
	if count^ >= len(out) do return
	out[count^] = tri
	count^ += 1
}

local_normal :: proc(n: ^scene.Node, v: maths.Vec3) -> maths.Vec3 {
	// Normals are inverse-transformed by scale, then rotated.
	inv := maths.Vec3{
		1 / (n.xform.scale.x if math.abs(n.xform.scale.x) > 1e-9 else 1),
		1 / (n.xform.scale.y if math.abs(n.xform.scale.y) > 1e-9 else 1),
		1 / (n.xform.scale.z if math.abs(n.xform.scale.z) > 1e-9 else 1),
	}
	return maths.normalize(linalg.quaternion_mul_vector3(n.xform.rotation, v * inv))
}

shade :: proc(s: ^scene.Scene, color, normal: maths.Vec3) -> maths.Vec3 {
	return shade_point(s, color, normal, {0, 0, 0})
}

// Backward-compatible entry point; internal rendering calls shade_point_lit with Target.point_lights.
shade_point :: proc(s: ^scene.Scene, color, normal, point: maths.Vec3) -> maths.Vec3 {
	return shade_point_lit(s, collect_point_lights(s), color, normal, point)
}

shade_point_lit :: proc(s: ^scene.Scene, lights: Point_Lights, color, normal, point: maths.Vec3) -> maths.Vec3 {
	light := maths.Vec3{0, 1, 0}
	light_col := maths.Vec3{1, 1, 1}
	if len(s.lights) > 0 {
		light = s.lights[0].dir
		light_col = s.lights[0].color
	}
	d := max(maths.dot(normal, light), 0)
	amb := POINT_AMBIENT if lights.count > 0 else AMBIENT
	out := color * (maths.Vec3{amb, amb, amb} + light_col * d)
	for i in 0 ..< lights.count {
		p := lights.items[i]
		v := p.pos - point
		d2 := maths.dot(v, v)
		if d2 < 1e-6 do continue
		nl := max(maths.dot(normal, v) / math.sqrt(d2), 0)
		out += color * p.color * (nl * POINT_STRENGTH / (1 + POINT_FALLOFF * d2))
	}
	return out
}

collect_point_lights :: proc(s: ^scene.Scene) -> Point_Lights {
	out: Point_Lights
	for &n in s.nodes {
		if n.hidden do continue
		i := int(n.material)
		if i < 0 || i >= len(s.materials) do continue
		e := s.materials[i].emission
		if maths.length(e) < 1e-6 do continue
		xf := scene.node_world_xform(s, &n)
		if out.count < len(out.items) {
			out.items[out.count] = {xf.position, e}
			out.count += 1
		}
	}
	return out
}

world_to_local :: proc(n: ^scene.Node, p: maths.Vec3) -> maths.Vec3 {
	q := n.xform.rotation
	inv := quaternion(w = q.w, x = -q.x, y = -q.y, z = -q.z)
	v := linalg.quaternion_mul_vector3(inv, p - n.xform.position)
	return v / n.xform.scale
}

pattern_color :: proc(base: maths.Vec3, p: scene.Pattern, local, normal: maths.Vec3) -> maths.Vec3 {
	if p.kind == .None do return base
	scale := p.scale if p.scale > 0 else 1
	switch p.kind {
	case .Checker:
		i := int(math.floor(local.x / scale)) + int(math.floor(local.y / scale)) + int(math.floor(local.z / scale))
		return p.color_b if i & 1 != 0 else base
	case .Stripes:
		return p.color_b if int(math.floor(local.x / scale)) & 1 != 0 else base
	case .Noise:
		return base + (p.color_b - base) * value_noise3(local / scale)
	case .Zigzag:
		x := local.x / scale
		v := local.z / scale + abs((x - math.floor(x)) * 2 - 1)
		return p.color_b if int(math.floor(v)) & 1 != 0 else base
	case .Terrain:
		high := p.high if p.high > p.low else p.low + 1
		height := clamp((local.y - p.low) / (high - p.low), 0, 1)
		slope := clamp((1 - abs(normal.y) - p.slope) * 4, 0, 1)
		c := base + (p.color_b - base) * slope
		return c + (p.color_c - c) * height
	case .None:
	}
	return base
}

hash3 :: proc(x, y, z: int) -> u32 {
	h := u64(x + 4096) * 0x9E3779B97F4A7C15 ~ u64(y + 4096) * 0xC2B2AE3D27D4EB4F ~ u64(z + 4096)
	h ~= h >> 30; h *= 0xBF58476D1CE4E5B9; h ~= h >> 27; h *= 0x94D049BB133111EB; h ~= h >> 31
	return u32(h >> 32)
}

value_noise3 :: proc(p: maths.Vec3) -> f32 {
	x := math.floor(p.x); y := math.floor(p.y); z := math.floor(p.z)
	fx := p.x - x; fy := p.y - y; fz := p.z - z
	ix, iy, iz := int(x), int(y), int(z)
	u := fx * fx * (3 - 2 * fx); v := fy * fy * (3 - 2 * fy); w := fz * fz * (3 - 2 * fz)
	c000 := f32(hash3(ix, iy, iz) & 0xffffff) / f32(0xffffff)
	c100 := f32(hash3(ix+1, iy, iz) & 0xffffff) / f32(0xffffff)
	c010 := f32(hash3(ix, iy+1, iz) & 0xffffff) / f32(0xffffff)
	c110 := f32(hash3(ix+1, iy+1, iz) & 0xffffff) / f32(0xffffff)
	c001 := f32(hash3(ix, iy, iz+1) & 0xffffff) / f32(0xffffff)
	c101 := f32(hash3(ix+1, iy, iz+1) & 0xffffff) / f32(0xffffff)
	c011 := f32(hash3(ix, iy+1, iz+1) & 0xffffff) / f32(0xffffff)
	c111 := f32(hash3(ix+1, iy+1, iz+1) & 0xffffff) / f32(0xffffff)
	x00 := c000 + (c100-c000)*u; x10 := c010 + (c110-c010)*u
	x01 := c001 + (c101-c001)*u; x11 := c011 + (c111-c011)*u
	y0 := x00 + (x10-x00)*v; y1 := x01 + (x11-x01)*v
	return y0 + (y1-y0)*w
}

// Backward-compatible entry point; internal rendering calls shade_node_lit with Target.point_lights.
shade_node :: proc(s: ^scene.Scene, n: ^scene.Node, normal: maths.Vec3, point: maths.Vec3) -> maths.Vec3 {
	return shade_node_lit(s, collect_point_lights(s), n, normal, point)
}

shade_node_lit :: proc(s: ^scene.Scene, lights: Point_Lights, n: ^scene.Node, normal: maths.Vec3, point: maths.Vec3) -> maths.Vec3 {
	i := int(n.material)
	if i >= 0 && i < len(s.materials) {
		m := s.materials[i]
		if m.pattern.kind == .None && m.metal == 0 && maths.length(m.emission) < 1e-6 {
			return shade_point_lit(s, lights, m.color, normal, point)
		}
	}
	return shade_node_local_lit(s, lights, n, normal, point, world_to_local(n, point))
}

// Backward-compatible entry point; internal rendering calls shade_node_local_lit with Target.point_lights.
shade_node_local :: proc(
	s: ^scene.Scene, n: ^scene.Node, normal: maths.Vec3, point, local: maths.Vec3,
) -> maths.Vec3 {
	return shade_node_local_lit(s, collect_point_lights(s), n, normal, point, local)
}

shade_node_local_lit :: proc(
	s: ^scene.Scene, lights: Point_Lights, n: ^scene.Node, normal: maths.Vec3, point, local: maths.Vec3,
) -> maths.Vec3 {
	i := int(n.material)
	if i < 0 || i >= len(s.materials) do return {0.8, 0.8, 0.8}
	m := s.materials[i]
	if maths.length(m.emission) > 1e-6 do return m.emission
	base := m.color
	if m.pattern.kind != .None do base = pattern_color(m.color, m.pattern, local, normal)
	light := maths.Vec3{0, 1, 0}
	light_col := maths.Vec3{1, 1, 1}
	if len(s.lights) > 0 {
		light = s.lights[0].dir
		light_col = s.lights[0].color
	}
	d := max(maths.dot(normal, light), 0)
	amb := POINT_AMBIENT if lights.count > 0 else AMBIENT
	ambient := maths.Vec3{amb, amb, amb}
	if _, is_hf := scene.as_heightfield(n^); is_hf {
		slope := clamp(1 - abs(normal.y), 0, 1)
		sky := (s.sky.top + s.sky.horizon) * 0.5
		ambient = ambient * (1 - slope) + sky * (0.22 * slope)
	}
	out := base * (ambient + light_col * d)
	for pi in 0 ..< lights.count {
		pl := lights.items[pi]
		v := pl.pos - point
		d2 := maths.dot(v, v)
		if d2 < 1e-6 do continue
		nl := max(maths.dot(normal, v) / math.sqrt(d2), 0)
		out += base * pl.color * (nl * POINT_STRENGTH / (1 + POINT_FALLOFF * d2))
	}
	if m.metal > 0 {
		eye := maths.normalize(scene.camera_eye(s.camera) - point)
		half := maths.normalize(light + eye)
		spec := math.pow(max(maths.dot(normal, half), 0), 8) * m.metal
		out += light_col * (spec * 0.8)
	}
	return out
}

flat_tri :: proc(a, b, c, normal, color: maths.Vec3, two_sided: bool) -> World_Tri {
	return World_Tri{a = a, b = b, c = c, normal = normal, c0 = color, c1 = color, c2 = color, two_sided = two_sided, pattern_base = color}
}

smooth_tri :: proc(a, b, c, normal, c0, c1, c2: maths.Vec3) -> World_Tri {
	return World_Tri{a = a, b = b, c = c, normal = normal, c0 = c0, c1 = c1, c2 = c2}
}

push_quad :: proc(out: []World_Tri, count: ^int, a, b, c, d: maths.Vec3, normal: maths.Vec3, color: maths.Vec3, s: ^scene.Scene, node: ^scene.Node, lights: Point_Lights) {
	shaded := shade_node_lit(s, lights, node, normal, node.xform.position)
	add_tri(out, count, flat_tri(a, b, c, normal, shaded, false))
	add_tri(out, count, flat_tri(a, c, d, normal, shaded, false))
}

push_cap :: proc(out: []World_Tri, count: ^int, n: ^scene.Node, y, radius: f32, normal: maths.Vec3, color: maths.Vec3, s: ^scene.Scene, lights: Point_Lights) {
	centre := local_point(n, {0, y, 0}, 1)
	prev := local_point(n, {radius, y, 0}, 1)
	for i in 1 ..= 24 {
		angle := math.PI * 2 * f32(i) / 24
		next := local_point(n, {radius * math.cos(angle), y, radius * math.sin(angle)}, 1)
		add_tri(out, count, flat_tri(centre, prev, next, normal, shade_node_lit(s, lights, n, normal, n.xform.position), false))
		prev = next
	}
}

heightfield_stride :: proc(hf: scene.Heightfield) -> int {
	if hf.res[0] < 2 || hf.res[1] < 2 do return 1
	for stride in 1 ..< max(hf.res[0], hf.res[1]) {
		nx := (hf.res[0] - 1 + stride - 1) / stride
		nz := (hf.res[1] - 1 + stride - 1) / stride
		if nx * nz * 2 <= 20000 do return stride
	}
	return max(hf.res[0], hf.res[1])
}

heightfield_cells :: proc(hf: scene.Heightfield, stride: int) -> (nx, nz: int) {
	nx = (hf.res[0] - 1 + stride - 1) / stride
	nz = (hf.res[1] - 1 + stride - 1) / stride
	return
}

heightfield_height :: proc(hf: scene.Heightfield, ix, iz: int) -> f32 {
	x := clamp(ix, 0, hf.res[0] - 1)
	z := clamp(iz, 0, hf.res[1] - 1)
	return hf.samples[z * hf.res[0] + x] * hf.size.y
}

heightfield_slope :: proc(hf: scene.Heightfield, ix, iz: int, dx, dz: f32) -> (gx, gz: f32) {
	if ix <= 0 {
		gx = (heightfield_height(hf, 1, iz) - heightfield_height(hf, 0, iz)) / dx
	} else if ix >= hf.res[0] - 1 {
		gx = (heightfield_height(hf, hf.res[0] - 1, iz) - heightfield_height(hf, hf.res[0] - 2, iz)) / dx
	} else {
		gx = (heightfield_height(hf, ix + 1, iz) - heightfield_height(hf, ix - 1, iz)) / (2 * dx)
	}
	if iz <= 0 {
		gz = (heightfield_height(hf, ix, 1) - heightfield_height(hf, ix, 0)) / dz
	} else if iz >= hf.res[1] - 1 {
		gz = (heightfield_height(hf, ix, hf.res[1] - 1) - heightfield_height(hf, ix, hf.res[1] - 2)) / dz
	} else {
		gz = (heightfield_height(hf, ix, iz + 1) - heightfield_height(hf, ix, iz - 1)) / (2 * dz)
	}
	return
}

material_pattern :: proc(s: ^scene.Scene, id: scene.Material_ID) -> (pattern: scene.Pattern, base: maths.Vec3, pixel: bool) {
	base = {0.8, 0.8, 0.8}
	if int(id) >= 0 && int(id) < len(s.materials) {
		m := s.materials[int(id)]
		pattern = m.pattern
		base = m.color
	}
	pixel = pattern.kind == .Checker || pattern.kind == .Stripes || pattern.kind == .Noise || pattern.kind == .Zigzag
	return
}

heightfield_node_transmissive :: proc(s: ^scene.Scene, n: ^scene.Node) -> bool {
	if int(n.material) >= 0 && int(n.material) < len(s.materials) {
		return s.materials[int(n.material)].transmission > 1e-5
	}
	return false
}

// Build one terrain cell's 0, 1 or 2 triangles into out (which must have room for the triangles
// it writes).  Both the full tessellation and the partial cache update use this so every field
// is filled identically.
@(private)
heightfield_cell_triangles :: proc(
	s: ^scene.Scene, n: ^scene.Node, sh: scene.Heightfield,
	resx, resz, stride: int, dx, dz: f32,
	pattern: scene.Pattern, pattern_base: maths.Vec3, pattern_pixel: bool,
	transmissive: bool, i, j: int, out: []World_Tri, lights: Point_Lights,
) -> (built: int) {
	ix0 := min(i * stride, resx - 1)
	ix1 := min(ix0 + stride, resx - 1)
	iz0 := min(j * stride, resz - 1)
	iz1 := min(iz0 + stride, resz - 1)
	if ix1 <= ix0 || iz1 <= iz0 do return
	h00 := heightfield_height(sh, ix0, iz0)
	h10 := heightfield_height(sh, ix1, iz0)
	h01 := heightfield_height(sh, ix0, iz1)
	h11 := heightfield_height(sh, ix1, iz1)
	p00 := local_point(n, {(f32(ix0) / f32(resx - 1) - 0.5) * sh.size.x, h00, (f32(iz0) / f32(resz - 1) - 0.5) * sh.size.z}, 1)
	p10 := local_point(n, {(f32(ix1) / f32(resx - 1) - 0.5) * sh.size.x, h10, (f32(iz0) / f32(resz - 1) - 0.5) * sh.size.z}, 1)
	p01 := local_point(n, {(f32(ix0) / f32(resx - 1) - 0.5) * sh.size.x, h01, (f32(iz1) / f32(resz - 1) - 0.5) * sh.size.z}, 1)
	p11 := local_point(n, {(f32(ix1) / f32(resx - 1) - 0.5) * sh.size.x, h11, (f32(iz1) / f32(resz - 1) - 0.5) * sh.size.z}, 1)
	gx00, gz00 := heightfield_slope(sh, ix0, iz0, dx, dz)
	gx10, gz10 := heightfield_slope(sh, ix1, iz0, dx, dz)
	gx01, gz01 := heightfield_slope(sh, ix0, iz1, dx, dz)
	gx11, gz11 := heightfield_slope(sh, ix1, iz1, dx, dz)
	n00 := local_normal(n, {-gx00, 1, -gz00})
	n10 := local_normal(n, {-gx10, 1, -gz10})
	n01 := local_normal(n, {-gx01, 1, -gz01})
	n11 := local_normal(n, {-gx11, 1, -gz11})
	l00 := maths.Vec3{(f32(ix0) / f32(resx - 1) - 0.5) * sh.size.x, h00, (f32(iz0) / f32(resz - 1) - 0.5) * sh.size.z}
	l10 := maths.Vec3{(f32(ix1) / f32(resx - 1) - 0.5) * sh.size.x, h10, (f32(iz0) / f32(resz - 1) - 0.5) * sh.size.z}
	l01 := maths.Vec3{(f32(ix0) / f32(resx - 1) - 0.5) * sh.size.x, h01, (f32(iz1) / f32(resz - 1) - 0.5) * sh.size.z}
	l11 := maths.Vec3{(f32(ix1) / f32(resx - 1) - 0.5) * sh.size.x, h11, (f32(iz1) / f32(resz - 1) - 0.5) * sh.size.z}
	c00 := shade_node_local_lit(s, lights, n, n00, p00, l00)
	c10 := shade_node_local_lit(s, lights, n, n10, p10, l10)
	c01 := shade_node_local_lit(s, lights, n, n01, p01, l01)
	c11 := shade_node_local_lit(s, lights, n, n11, p11, l11)
	{
		tri := smooth_tri(p00, p10, p11, maths.normalize(n00 + n10 + n11), c00, c10, c11)
		tri.node = u32(n.id)
		tri.pattern = pattern
		tri.pattern_base = pattern_base
		tri.pattern_pixel = pattern_pixel
		tri.transmissive = transmissive
		if built < len(out) do out[built] = tri
		built += 1
	}
	{
		tri := smooth_tri(p00, p11, p01, maths.normalize(n00 + n11 + n01), c00, c11, c01)
		tri.node = u32(n.id)
		tri.pattern = pattern
		tri.pattern_base = pattern_base
		tri.pattern_pixel = pattern_pixel
		tri.transmissive = transmissive
		if built < len(out) do out[built] = tri
		built += 1
	}
	return
}

shape_triangles :: proc(s: ^scene.Scene, n: ^scene.Node) -> int {
	if n.hidden do return 0
	shape, ok := n.kind.(scene.Shape)
	if !ok do return 0
	switch sh in shape {
	case scene.Sphere: return 24 * 16 * 2
	case scene.Plane: return 2
	case scene.Box: return 6 * 2
	case scene.Cylinder: return 24 * 2 + 2 * 24
	case scene.Torus: return 24 * 12 * 2
	case scene.Cone: return 24 * 2 + 24
	case scene.Heightfield:
		if sh.res[0] < 2 || sh.res[1] < 2 do return 0
		nx, nz := heightfield_cells(sh, heightfield_stride(sh))
		return nx * nz * 2
	case scene.Mesh_Ref:
		m := scene.find_mesh(s, sh.mesh)
		if m == nil do return 0
		n := 0
		for f in m.faces do n += int(f.count) - 2
		return n
	}
	return 0
}


ensure_triangles :: proc(t: ^Target, needed: int) {
	if len(t.tris) >= needed do return
	delete(t.tris)
	capacity := max(needed, 1024)
	t.tris = make([]World_Tri, capacity)
}

mesh_face_normal :: proc(m: ^scene.Mesh, f: scene.Mesh_Face) -> maths.Vec3 {
	if f.count < 3 do return {}
	// All corners count, so a face whose first three lie on one line is still drawn.
	return scene.mesh_face_direction(m^, scene.mesh_points(m^), f)
}

// One tessellation procedure per shape; adding a shape means another case here and nothing else.
tessellate_node :: proc(s: ^scene.Scene, n: ^scene.Node, t: ^Target, out: []World_Tri, count: ^int, lights: Point_Lights) {
	if n.hidden do return
	shape, is_shape := n.kind.(scene.Shape)
	if !is_shape do return
	start := count^
	switch sh in shape {
	case scene.Sphere:
		SEG, RING :: 24, 16
		for j in 0 ..< RING {
			t0 := math.PI * f32(j) / f32(RING)
			t1 := math.PI * f32(j + 1) / f32(RING)
			for i in 0 ..< SEG {
				p0 := math.PI * 2 * f32(i) / f32(SEG)
				p1 := math.PI * 2 * f32(i + 1) / f32(SEG)
				v00 := local_point(n, {math.sin(t0) * math.cos(p0), math.cos(t0), math.sin(t0) * math.sin(p0)}, sh.radius)
				v01 := local_point(n, {math.sin(t0) * math.cos(p1), math.cos(t0), math.sin(t0) * math.sin(p1)}, sh.radius)
				v10 := local_point(n, {math.sin(t1) * math.cos(p0), math.cos(t1), math.sin(t1) * math.sin(p0)}, sh.radius)
				v11 := local_point(n, {math.sin(t1) * math.cos(p1), math.cos(t1), math.sin(t1) * math.sin(p1)}, sh.radius)
				// Unit-sphere normals at each corner; the inverse scale happens in local_normal.
				n00 := local_normal(n, {math.sin(t0) * math.cos(p0), math.cos(t0), math.sin(t0) * math.sin(p0)})
				n01 := local_normal(n, {math.sin(t0) * math.cos(p1), math.cos(t0), math.sin(t0) * math.sin(p1)})
				n10 := local_normal(n, {math.sin(t1) * math.cos(p0), math.cos(t1), math.sin(t1) * math.sin(p0)})
				n11 := local_normal(n, {math.sin(t1) * math.cos(p1), math.cos(t1), math.sin(t1) * math.sin(p1)})
				col := material_color(s, n.material)
				face := maths.cross(v10 - v00, v01 - v00)
				if maths.length(face) < 1e-9 do face = maths.cross(v10 - v01, v11 - v01)
				face = maths.normalize(face)
				if maths.dot(face, n00) < 0 do face = -face
				add_tri(out, count, smooth_tri(v00, v10, v01, face,
					shade_node_lit(s, lights, n, n00, v00), shade_node_lit(s, lights, n, n10, v10), shade_node_lit(s, lights, n, n01, v01)))
				add_tri(out, count, smooth_tri(v01, v10, v11, face,
					shade_node_lit(s, lights, n, n01, v01), shade_node_lit(s, lights, n, n10, v10), shade_node_lit(s, lights, n, n11, v11)))
			}
		}
	case scene.Plane:
		h := f32(100000)   // effectively infinite; a finite edge bends the horizon near the sides
		v00 := local_point(n, {-h, 0, -h}, 1)
		v01 := local_point(n, { h, 0, -h}, 1)
		v10 := local_point(n, {-h, 0,  h}, 1)
		v11 := local_point(n, { h, 0,  h}, 1)
		pn := local_normal(n, maths.Vec3{0, 1, 0})
		col := shade_node_lit(s, lights, n, pn, n.xform.position)
		add_tri(out, count, flat_tri(v00, v10, v01, pn, col, true))
		add_tri(out, count, flat_tri(v01, v10, v11, pn, col, true))
	case scene.Box:
		h := sh.size * 0.5
		x0 := local_point(n, {-h.x, -h.y, -h.z}, 1)
		x1 := local_point(n, { h.x, -h.y, -h.z}, 1)
		x2 := local_point(n, { h.x,  h.y, -h.z}, 1)
		x3 := local_point(n, {-h.x,  h.y, -h.z}, 1)
		x4 := local_point(n, {-h.x, -h.y,  h.z}, 1)
		x5 := local_point(n, { h.x, -h.y,  h.z}, 1)
		x6 := local_point(n, { h.x,  h.y,  h.z}, 1)
		x7 := local_point(n, {-h.x,  h.y,  h.z}, 1)
		col := material_color(s, n.material)
		push_quad(out, count, x0, x1, x2, x3, local_normal(n, {0, 0, -1}), col, s, n, lights)
		push_quad(out, count, x4, x7, x6, x5, local_normal(n, {0, 0, 1}), col, s, n, lights)
		push_quad(out, count, x0, x4, x5, x1, local_normal(n, {0, -1, 0}), col, s, n, lights)
		push_quad(out, count, x3, x2, x6, x7, local_normal(n, {0, 1, 0}), col, s, n, lights)
		push_quad(out, count, x0, x3, x7, x4, local_normal(n, {-1, 0, 0}), col, s, n, lights)
		push_quad(out, count, x1, x5, x6, x2, local_normal(n, {1, 0, 0}), col, s, n, lights)
	case scene.Cylinder:
		col := material_color(s, n.material)
		top := local_normal(n, {0, 1, 0})
		bottom := local_normal(n, {0, -1, 0})
		push_cap(out, count, n, sh.height * 0.5, sh.radius, top, col, s, lights)
		push_cap(out, count, n, -sh.height * 0.5, sh.radius, bottom, col, s, lights)
		for i in 0 ..< 24 {
			a0 := math.PI * 2 * f32(i) / 24
			a1 := math.PI * 2 * f32(i + 1) / 24
			p00 := local_point(n, {sh.radius * math.cos(a0), -sh.height * 0.5, sh.radius * math.sin(a0)}, 1)
			p01 := local_point(n, {sh.radius * math.cos(a1), -sh.height * 0.5, sh.radius * math.sin(a1)}, 1)
			p10 := local_point(n, {sh.radius * math.cos(a0),  sh.height * 0.5, sh.radius * math.sin(a0)}, 1)
			p11 := local_point(n, {sh.radius * math.cos(a1),  sh.height * 0.5, sh.radius * math.sin(a1)}, 1)
			n00 := local_normal(n, {math.cos(a0), 0, math.sin(a0)})
			n01 := local_normal(n, {math.cos(a1), 0, math.sin(a1)})
			c00 := shade_node_lit(s, lights, n, n00, p00)
			c01 := shade_node_lit(s, lights, n, n01, p01)
			face := maths.normalize(maths.cross(p01 - p00, p11 - p00))
			if maths.dot(face, n00) < 0 do face = -face
			add_tri(out, count, smooth_tri(p00, p01, p11, face, c00, c01, c01))
			add_tri(out, count, smooth_tri(p00, p11, p10, face, c00, c01, c00))
		}
	case scene.Torus:
		col := material_color(s, n.material)
		for j in 0 ..< 24 {
			u0 := math.PI * 2 * f32(j) / 24
			u1 := math.PI * 2 * f32(j + 1) / 24
			for i in 0 ..< 12 {
				v0 := math.PI * 2 * f32(i) / 12
				v1 := math.PI * 2 * f32(i + 1) / 12
				r0 := sh.major + sh.minor * math.cos(v0)
				r1 := sh.major + sh.minor * math.cos(v1)
				y0 := sh.minor * math.sin(v0)
				y1 := sh.minor * math.sin(v1)
				p00 := local_point(n, {r0 * math.cos(u0), y0, r0 * math.sin(u0)}, 1)
				p01 := local_point(n, {r1 * math.cos(u0), y1, r1 * math.sin(u0)}, 1)
				p10 := local_point(n, {r0 * math.cos(u1), y0, r0 * math.sin(u1)}, 1)
				p11 := local_point(n, {r1 * math.cos(u1), y1, r1 * math.sin(u1)}, 1)
				n00 := local_normal(n, {math.cos(v0) * math.cos(u0), math.sin(v0), math.cos(v0) * math.sin(u0)})
				n01 := local_normal(n, {math.cos(v1) * math.cos(u0), math.sin(v1), math.cos(v1) * math.sin(u0)})
				n10 := local_normal(n, {math.cos(v0) * math.cos(u1), math.sin(v0), math.cos(v0) * math.sin(u1)})
				n11 := local_normal(n, {math.cos(v1) * math.cos(u1), math.sin(v1), math.cos(v1) * math.sin(u1)})
				c00 := shade_node_lit(s, lights, n, n00, p00)
				c01 := shade_node_lit(s, lights, n, n01, p01)
				c10 := shade_node_lit(s, lights, n, n10, p10)
				c11 := shade_node_lit(s, lights, n, n11, p11)
				face := maths.normalize(maths.cross(p01 - p00, p11 - p00))
				if maths.dot(face, n00) < 0 do face = -face
				add_tri(out, count, smooth_tri(p00, p01, p11, face, c00, c01, c11))
				add_tri(out, count, smooth_tri(p00, p11, p10, face, c00, c11, c10))
			}
		}
	case scene.Heightfield:
		resx, resz := sh.res[0], sh.res[1]
		if resx < 2 || resz < 2 || len(sh.samples) < resx * resz do return
		stride := heightfield_stride(sh)
		nx, nz := heightfield_cells(sh, stride)
		dx := sh.size.x / f32(resx - 1)
		dz := sh.size.z / f32(resz - 1)
		pattern, base, pattern_pixel := material_pattern(s, n.material)
		transmissive := heightfield_node_transmissive(s, n)
		for j in 0 ..< nz {
			for i in 0 ..< nx {
				remaining := out[count^:]
				built := heightfield_cell_triangles(s, n, sh, resx, resz, stride, dx, dz,
					pattern, base, pattern_pixel, transmissive, i, j, remaining, lights)
				count^ += min(built, len(remaining))
			}
		}
	case scene.Mesh_Ref:
		m := scene.find_mesh(s, sh.mesh)
		if m == nil do break
		mesh_start := count^
		// Smooth points average the face normals of the smooth faces that meet there.
		point_n: []maths.Vec3
		if len(m.positions) > 0 {
			point_n = make([]maths.Vec3, len(m.positions))
			for f in m.faces {
				if !f.smooth || f.count < 3 do continue
				fn := mesh_face_normal(m, f)
				for k in 0 ..< f.count do point_n[m.corners[int(f.first) + int(k)].vertex] += fn
			}
			for &v in point_n do if maths.length(v) > 1e-9 do v = maths.normalize(v)
		}
		group_tex := mesh_group_textures(t, s, m, sh.mesh)
		pts := scene.mesh_points(m^)
		max_tris := 0
		for f in m.faces do if f.count >= 3 do max_tris = max(max_tris, int(f.count) - 2)
		tri_buf := make([]u32, max_tris * 3)
		defer delete(tri_buf)
		for f in m.faces {
			if f.count < 3 do continue
			fn := mesh_face_normal(m, f)
			if maths.length(fn) < 1e-9 do continue
			face_n := local_normal(n, fn)
			tn := scene.mesh_face_triangles(m^, pts, f, tri_buf)
			face_tex: ^Mesh_Group_Tex
			if int(f.group) < len(group_tex) do face_tex = group_tex[f.group]
			for ti in 0 ..< tn {
				ci := [3]int{int(tri_buf[ti * 3]), int(tri_buf[ti * 3 + 1]), int(tri_buf[ti * 3 + 2])}
				pw: [3]maths.Vec3
				nw: [3]maths.Vec3
				uvs: [3][2]f32
				for j in 0 ..< 3 {
					c := m.corners[ci[j]]
					pw[j] = local_point(n, pts[c.vertex], 1)
					uvs[j] = c.uv
					ln := point_n[c.vertex] if f.smooth else fn
					if maths.length(ln) < 1e-9 do ln = fn
					nw[j] = local_normal(n, ln)
				}
				face := maths.normalize(maths.cross(pw[1] - pw[0], pw[2] - pw[0]))
				if maths.dot(face, face_n) < 0 do face = -face
				tri: World_Tri
				if f.smooth {
					tri = smooth_tri(pw[0], pw[1], pw[2], face,
						shade_node_lit(s, lights, n, nw[0], pw[0]),
						shade_node_lit(s, lights, n, nw[1], pw[1]),
						shade_node_lit(s, lights, n, nw[2], pw[2]))
				} else {
					c := shade_node_lit(s, lights, n, face_n, pw[0])
					tri = flat_tri(pw[0], pw[1], pw[2], face, c, false)
				}
				tri.tex = face_tex
				tri.uv0, tri.uv1, tri.uv2 = uvs[0], uvs[1], uvs[2]
				add_tri(out, count, tri)
			}
		}
		for i in mesh_start ..< count^ {
			out[i].two_sided = true
			out[i].back_dark = true
		}
		delete(point_n)
	case scene.Cone:
		col := material_color(s, n.material)
		bottom := local_normal(n, {0, -1, 0})
		push_cap(out, count, n, -sh.height * 0.5, sh.radius, bottom, col, s, lights)
		apex := local_point(n, {0, sh.height * 0.5, 0}, 1)
		n_apex := local_normal(n, {0, 1, 0})
		c_apex := shade_node_lit(s, lights, n, n_apex, apex)
		for i in 0 ..< 24 {
			a0 := math.PI * 2 * f32(i) / 24
			a1 := math.PI * 2 * f32(i + 1) / 24
			p00 := local_point(n, {sh.radius * math.cos(a0), -sh.height * 0.5, sh.radius * math.sin(a0)}, 1)
			p01 := local_point(n, {sh.radius * math.cos(a1), -sh.height * 0.5, sh.radius * math.sin(a1)}, 1)
			n00 := local_normal(n, {math.cos(a0) * sh.height, sh.radius, math.sin(a0) * sh.height})
			n01 := local_normal(n, {math.cos(a1) * sh.height, sh.radius, math.sin(a1) * sh.height})
			face := maths.normalize(maths.cross(p01 - p00, apex - p00))
			if maths.dot(face, n00) < 0 do face = -face
			add_tri(out, count, smooth_tri(p00, p01, apex, face,
				shade_node_lit(s, lights, n, n00, p00), shade_node_lit(s, lights, n, n01, p01), c_apex))
		}
	}
	pattern: scene.Pattern
	base := material_color(s, n.material)
	if int(n.material) >= 0 && int(n.material) < len(s.materials) {
		pattern = s.materials[int(n.material)].pattern
		base = s.materials[int(n.material)].color
	}
	for i in start ..< count^ {
		out[i].node = u32(n.id)
		out[i].pattern = pattern
		out[i].pattern_base = base
		out[i].pattern_pixel = pattern.kind == .Checker || pattern.kind == .Stripes || pattern.kind == .Noise || pattern.kind == .Zigzag
	}
}

// Local shape point -> world. Rotation is a quaternion, then scale, then position.
local_point :: proc(n: ^scene.Node, p: maths.Vec3, radius: f32) -> maths.Vec3 {
	q := n.xform.rotation
	v := linalg.quaternion_mul_vector3(q, p * (radius * n.xform.scale))
	return v + n.xform.position
}

material_color :: proc(s: ^scene.Scene, id: scene.Material_ID) -> maths.Vec3 {
	i := int(id)
	if i < 0 || i >= len(s.materials) do return {0.8, 0.8, 0.8}
	return s.materials[i].color
}

viewport_matrix :: proc(s: ^scene.Scene, aspect: f32) -> maths.Mat4 {
	return linalg.matrix_mul(scene.camera_proj(s.camera, aspect), scene.camera_view(s.camera))
}

// The picture for every group of a mesh, loaded through texture.load_mesh_group once per
// mesh version (keyed by mesh id, so camera moves and repeated draws do not reload).  Each
// group keeps its ^Texture and a linear-light copy for fast perspective-correct sampling.
mesh_group_textures :: proc(t: ^Target, s: ^scene.Scene, m: ^scene.Mesh, mesh_id: scene.Mesh_ID) -> []^Mesh_Group_Tex {
	for &set in t.tex_cache {
		if set.mesh == mesh_id && set.version == m.version && len(set.groups) == len(m.groups) do return set.groups
	}
	for &set in t.tex_cache {
		if set.mesh != mesh_id do continue
		delete(set.groups)
		set.version = m.version
		set.groups = make([]^Mesh_Group_Tex, len(m.groups))
		for g in 0 ..< len(m.groups) {
			tex, ok, _ := texture.load_mesh_group(m, g)
			if ok do set.groups[g] = cached_group_tex(t, tex)
		}
		return set.groups
	}
	set := Mesh_Textures{mesh = mesh_id, version = m.version, groups = make([]^Mesh_Group_Tex, len(m.groups))}
	for g in 0 ..< len(m.groups) {
		tex, ok, _ := texture.load_mesh_group(m, g)
		if ok do set.groups[g] = cached_group_tex(t, tex)
	}
	append(&t.tex_cache, set)
	return set.groups
}

@(private)
cached_group_tex :: proc(t: ^Target, tex: ^texture.Texture) -> ^Mesh_Group_Tex {
	g: ^Mesh_Group_Tex
	for old in t.tex_groups do if old.tex == tex {
		if old.version == tex.version do return old
		g = old   // painted since: refill the copy in place
		break
	}
	if g == nil {
		g = new(Mesh_Group_Tex)
		append(&t.tex_groups, g)
	}
	delete(g.linear)
	g.tex = tex
	g.version = tex.version
	g.w, g.h = tex.width, tex.height
	g.pw, g.ph = tex.width + 2, tex.height + 2
	g.fw, g.fh = f32(tex.width), f32(tex.height)
	g.linear = make([]simd.f32x4, max(g.pw * g.ph, 0))
	pix := tex.pixels
	for y in 0 ..< g.ph {
		sy := y - 1
		if sy < 0 do sy += g.h
		if sy >= g.h do sy -= g.h
		for x in 0 ..< g.pw {
			sx := x - 1
			if sx < 0 do sx += g.w
			if sx >= g.w do sx -= g.w
			b := (sy * g.w + sx) * 4
			if b + 2 >= len(pix) do continue
			g.linear[y * g.pw + x] = simd.f32x4{srgb_to_linear(f32(pix[b])), srgb_to_linear(f32(pix[b + 1])), srgb_to_linear(f32(pix[b + 2])), 1}
		}
	}
	return g
}

@(private)
fast_texture_sample :: #force_inline proc(tex: ^Mesh_Group_Tex, uv: [2]f32) -> maths.Vec3 #no_bounds_check {
	w, h := tex.w, tex.h
	if w <= 0 || h <= 0 do return {1, 1, 1}
	u := uv.x
	if u < 0 || u >= 1 do u -= math.floor(u)
	v := uv.y
	if v < 0 || v >= 1 do v -= math.floor(v)
	x := u * tex.fw - 0.5
	y := v * tex.fh - 0.5
	xi := int(x)
	if f32(xi) > x do xi -= 1
	yi := int(y)
	if f32(yi) > y do yi -= 1
	fx := x - f32(xi)
	fy := y - f32(yi)
	row0 := (yi + 1) * tex.pw + xi + 1
	row1 := row0 + tex.pw
	pix := tex.linear
	c00 := pix[row0]
	c10 := pix[row0 + 1]
	c01 := pix[row1]
	c11 := pix[row1 + 1]
	f1x := 1 - fx
	f1y := 1 - fy
	out := (c00 * f1x + c10 * fx) * f1y + (c01 * f1x + c11 * fx) * fy
	return {simd.extract(out, 0), simd.extract(out, 1), simd.extract(out, 2)}
}

// A world point to screen and view depth. The camera ray and this use the same matrices.
project :: proc(vp: maths.Mat4, p: maths.Vec3, w, h: int) -> (Vec2, f32, bool) {
	clip := linalg.matrix_mul_vector(vp, [4]f32{p.x, p.y, p.z, 1})
	if clip.w <= 1e-6 do return {}, 0, false
	ndc := Vec2{clip.x / clip.w, clip.y / clip.w}
	// clip.w is the distance along the view, which is what the depth buffer holds.
	return { (ndc.x * 0.5 + 0.5) * f32(w), (0.5 - ndc.y * 0.5) * f32(h) }, clip.w, true
}

// Sutherland-Hodgman against the view-space near plane, then project the resulting fan.
draw_triangle :: proc(t: ^Target, vp: maths.Mat4, tri_arg: World_Tri, s: ^scene.Scene, view: maths.Mat4, lights: Point_Lights) {
	tri := tri_arg
	eye := scene.camera_eye(s.camera)
	// Closed plain shapes are culled before touching the clipper or any pixel. Meshes are
	// two-sided: their back faces are drawn darker so an open or flipped face does not vanish.
	if !tri.ghost && !tri.two_sided && maths.dot(tri.normal, eye - tri.a) <= 0 do return
	if tri.back_dark && maths.dot(tri.normal, eye - tri.a) < 0 {
		tri.c0 *= 0.42
		tri.c1 *= 0.42
		tri.c2 *= 0.42
	}
	t.triangles_drawn += 1
	node := &s.nodes[0]
	placed_node: scene.Node
	if tri.pattern.kind != .None {
		for &n in s.nodes {
			if n.id == scene.Node_ID(tri.node) {
				if n.parent != 0 {
					placed_node = n
					placed_node.xform = scene.node_world_xform(s, &n)
					node = &placed_node
				} else {
					node = &n
				}
				break
			}
		}
	}
	poly: [MAX_POLY]Tri_Vertex
	n := 0
	pts := [3]maths.Vec3{tri.a, tri.b, tri.c}
	cols := [3]maths.Vec3{tri.c0, tri.c1, tri.c2}
	locals: [3]maths.Vec3
	uvs: [3][2]f32 = {tri.uv0, tri.uv1, tri.uv2}
	if tri.pattern_pixel {
		locals = {world_to_local(node, tri.a), world_to_local(node, tri.b), world_to_local(node, tri.c)}
	}
	for i in 0 ..< 3 {
		a := pts[i]
		b := pts[(i + 1) % 3]
		ca := cols[i]
		cb := cols[(i + 1) % 3]
		la := locals[i]
		lb := locals[(i + 1) % 3]
		ua := uvs[i]
		ub := uvs[(i + 1) % 3]
		va := linalg.matrix_mul_vector(view, [4]f32{a.x, a.y, a.z, 1})
		vb := linalg.matrix_mul_vector(view, [4]f32{b.x, b.y, b.z, 1})
		ain := va.z <= -scene.NEAR
		bin := vb.z <= -scene.NEAR
		if ain {
			poly[n] = Tri_Vertex{a, -va.z, ca, la, ua}
			n += 1
			if n >= MAX_POLY do return
		}
		if ain != bin {
			k := (-scene.NEAR - va.z) / (vb.z - va.z)
			p := a + (b - a) * k
			poly[n] = Tri_Vertex{p, scene.NEAR, ca + (cb - ca) * k, la + (lb - la) * k, ua + (ub - ua) * k}
			n += 1
			if n >= MAX_POLY do return
		}
	}
	if n < 3 do return
	// Fan the convex clip polygon. Shade colours are interpolated across the screen triangle.
	for i in 1 ..< n - 1 {
		draw_projected(t, vp, poly[0], poly[i], poly[i + 1], tri.node, tri.ghost, tri.transmissive, tri.pattern, tri.pattern_base, tri.pattern_pixel, tri.normal, s, node, tri.tex, lights)
	}
}

draw_projected :: proc(
	t: ^Target, vp: maths.Mat4, a, b, c: Tri_Vertex, node: u32,
	ghost, transmissive: bool, pattern: scene.Pattern, pattern_base: maths.Vec3, pattern_pixel: bool,
	normal: maths.Vec3, s: ^scene.Scene, node_ptr: ^scene.Node, tex: ^Mesh_Group_Tex, lights: Point_Lights,
) #no_bounds_check {
	pa, wa, oka := project(vp, a.p, t.w, t.h)
	pb, wb, okb := project(vp, b.p, t.w, t.h)
	pc, wc, okc := project(vp, c.p, t.w, t.h)
	if !oka || !okb || !okc || wa <= 0 || wb <= 0 || wc <= 0 do return
	area := (pb.x - pa.x) * (pc.y - pa.y) - (pb.y - pa.y) * (pc.x - pa.x)
	if math.abs(area) < 1e-5 do return
	ca, cb, cc := a.color, b.color, c.color
	la, lb, lc := a.local, b.local, c.local
	ua, ub, uc := a.uv, b.uv, c.uv
	if area < 0 {
		pb, pc = pc, pb
		wb, wc = wc, wb
		cb, cc = cc, cb
		lb, lc = lc, lb
		ub, uc = uc, ub
	}
	has_tex := tex != nil && tex.w > 0 && tex.h > 0 && len(tex.linear) >= tex.pw * tex.ph
	col0 := maths.pack_rgb(ca)
	col1 := maths.pack_rgb(cb)
	col2 := maths.pack_rgb(cc)
	den := (pb.y - pc.y) * (pa.x - pc.x) + (pc.x - pb.x) * (pa.y - pc.y)
	ps := [3]Vec2{pa, pb, pc}
	ws := [3]f32{wa, wb, wc}
	miny := max(int(math.floor(min(pa.y, min(pb.y, pc.y)))), 0)
	maxy := min(int(math.ceil(max(pa.y, max(pb.y, pc.y)))), t.h - 1)
	if miny > maxy do return
	need_weights := pattern_pixel || has_tex
	inv_wa, inv_wb, inv_wc := 1 / wa, 1 / wb, 1 / wc
	db0_dx := (pb.y - pc.y) / den
	db1_dx := (pc.y - pa.y) / den
	dp0_dx := db0_dx * inv_wa
	dp1_dx := db1_dx * inv_wb
	flat_col := col0 == col1 && col1 == col2
	uax, ubx, ucx := ua.x, ub.x, uc.x
	uay, uby, ucy := ua.y, ub.y, uc.y
	du0x, du1x := uax - ucx, ubx - ucx
	du0y, du1y := uay - ucy, uby - ucy
	for y in miny ..= maxy {
		py := f32(y) + 0.5
		xs: [3]f32
		zs: [3]f32
		n := 0
		for e in 0 ..< 3 {
			p0 := ps[e]
			p1 := ps[(e + 1) % 3]
			w0 := ws[e]
			w1 := ws[(e + 1) % 3]
			lo := min(p0.y, p1.y)
			hi := max(p0.y, p1.y)
			if py < lo || py >= hi do continue
			k := (py - p0.y) / (p1.y - p0.y)
			xs[n] = p0.x + (p1.x - p0.x) * k
			zs[n] = 1 / w0 + (1 / w1 - 1 / w0) * k
			n += 1
		}
		if n < 2 do continue
		if xs[0] > xs[1] {
			xs[0], xs[1] = xs[1], xs[0]
			zs[0], zs[1] = zs[1], zs[0]
		}
		xa := max(int(math.ceil(xs[0] - 0.5)), 0)
		xb := min(int(math.floor(xs[1] - 0.5)), t.w - 1)
		if xa > xb do continue
		diw := (zs[1] - zs[0]) / max(xs[1] - xs[0], 1e-6)
		iw := zs[0] + (f32(xa) + 0.5 - xs[0]) * diw
		p0, p1: f32
		if need_weights {
			px0 := f32(xa) + 0.5
			b0r := ((pb.y - pc.y) * (px0 - pc.x) + (pc.x - pb.x) * (py - pc.y)) / den
			b1r := ((pc.y - pa.y) * (px0 - pc.x) + (pa.x - pc.x) * (py - pc.y)) / den
			p0 = b0r * inv_wa
			p1 = b1r * inv_wb
		}
		for x in xa ..= xb {
			if (ghost || transmissive) && (x + y) % 2 != 0 {
				iw += diw
				if need_weights {
					p0 += dp0_dx; p1 += dp1_dx
				}
				continue
			}
			i := y * t.w + x
			if ghost || iw > t.depth[i] {
				if !ghost do t.depth[i] = iw
				if has_tex && !pattern_pixel {
					inv_sum := 1 / iw
					u := ucx + (du0x * p0 + du1x * p1) * inv_sum
					v := ucy + (du0y * p0 + du1y * p1) * inv_sum
					tex_col := fast_texture_sample(tex, {u, v})
					if flat_col {
						t.color[i] = pack_rgb_fast(ca * tex_col)
					} else {
						sb0 := p0 * wa
						sb1 := p1 * wb
						c := (ca * sb0 + cb * sb1 + cc * (1 - sb0 - sb1)) * tex_col
						t.color[i] = pack_rgb_fast(c)
					}
				} else if pattern_pixel {
					p2 := iw - p0 - p1
					inv_sum := 1 / iw
					tex_col := maths.Vec3{1, 1, 1}
					if has_tex {
						u := (uax * p0 + ubx * p1 + ucx * p2) * inv_sum
						v := (uay * p0 + uby * p1 + ucy * p2) * inv_sum
						tex_col = fast_texture_sample(tex, {u, v})
					}
					n0 := p0 * inv_sum
					n1 := p1 * inv_sum
					n2 := p2 * inv_sum
					local := la * n0 + lb * n1 + lc * n2
					point := a.p * n0 + b.p * n1 + c.p * n2
					if shape, ok := node_ptr.kind.(scene.Shape); ok {
						if _, is_plane := shape.(scene.Plane); is_plane {
							ray := scene.camera_ray(s.camera, (f32(x) + .5) / f32(t.w), (f32(y) + .5) / f32(t.h), f32(t.w) / f32(t.h))
							n := local_normal(node_ptr, {0, 1, 0})
							d2 := maths.dot(ray.dir, n)
							if math.abs(d2) > 1e-8 {
								tt := maths.dot(node_ptr.xform.position - ray.origin, n) / d2
								local = world_to_local(node_ptr, ray.origin + ray.dir * tt)
								local.y = 0   // exactly on the plane, or the checker flickers between two layers
							}
						}
					}
					pcol := pattern_color(pattern_base * tex_col, pattern, local, normal)
					t.color[i] = maths.pack_rgb(shade_point_lit(s, lights, pcol, normal, point))
				} else if flat_col {
					t.color[i] = col0
				} else {
					px := f32(x) + 0.5
					w0 := ((pb.y - pc.y) * (px - pc.x) + (pc.x - pb.x) * (py - pc.y)) / den
					w1 := ((pc.y - pa.y) * (px - pc.x) + (pa.x - pc.x) * (py - pc.y)) / den
					w2 := 1 - w0 - w1
					r := int(f32((col0 >> 16) & 0xff) * w0 + f32((col1 >> 16) & 0xff) * w1 + f32((col2 >> 16) & 0xff) * w2)
					g := int(f32((col0 >> 8) & 0xff) * w0 + f32((col1 >> 8) & 0xff) * w1 + f32((col2 >> 8) & 0xff) * w2)
					b := int(f32(col0 & 0xff) * w0 + f32(col1 & 0xff) * w1 + f32(col2 & 0xff) * w2)
					t.color[i] = u32(clamp(r, 0, 255)) << 16 | u32(clamp(g, 0, 255)) << 8 | u32(clamp(b, 0, 255))
				}
				if ghost {
					c := t.color[i]
					t.color[i] = u32(f32((c >> 16) & 0xff) * 0.55) << 16 |
						u32(f32((c >> 8) & 0xff) * 0.55) << 8 |
						u32(f32(c & 0xff) * 0.55)
				}
				t.ids[i] = node
			}
			iw += diw
			if need_weights {
				p0 += dp0_dx; p1 += dp1_dx
			}
		}
	}
}

under_selected :: proc(s: ^scene.Scene, id: u32, selected: scene.Node_ID) -> bool {
	if selected == 0 do return false
	if id == u32(selected) do return true
	cur := scene.Node_ID(id)
	for _ in 0 ..< len(s.nodes) {
		found := false
		for n in s.nodes do if n.id == cur {
			if n.parent == selected do return true
			if n.parent == 0 do return false
			cur = n.parent
			found = true
			break
		}
		if !found do return false
	}
	return false
}

outline :: proc(t: ^Target, selected: scene.Node_ID, s: ^scene.Scene) {
	bright := u32(0x00FFE040)
	same :: proc(s: ^scene.Scene, a, b: u32, selected: scene.Node_ID) -> bool {
		return under_selected(s, a, selected) && under_selected(s, b, selected)
	}
	for y in 0 ..< t.h {
		for x in 0 ..< t.w {
			i := y * t.w + x
			if !under_selected(s, t.ids[i], selected) do continue
			left := x > 0 && same(s, t.ids[i], t.ids[i - 1], selected)
			right := x < t.w - 1 && same(s, t.ids[i], t.ids[i + 1], selected)
			up := y > 0 && same(s, t.ids[i], t.ids[i - t.w], selected)
			down := y < t.h - 1 && same(s, t.ids[i], t.ids[i + t.w], selected)
			edge := !left || !right || !up || !down
			if edge do t.color[i] = bright
		}
	}
}

Camera_Frame :: struct { eye, f, r, up: maths.Vec3, h, aspect: f32 }

camera_frame :: proc(c: scene.Camera, aspect: f32) -> Camera_Frame {
	eye := scene.camera_eye(c)
	f := maths.normalize(c.target - eye)
	r := maths.normalize(maths.cross(f, {0, 1, 0}))
	up := maths.cross(r, f)
	return {eye, f, r, up, math.tan(c.fov_y * 0.5), aspect}
}

// Same direction as scene.camera_ray, with the camera basis computed once for the whole picture.
sky_dir :: proc(cf: Camera_Frame, u, v: f32) -> maths.Vec3 {
	return maths.normalize(cf.f + cf.r * ((u * 2 - 1) * cf.h * cf.aspect) + cf.up * ((1 - v * 2) * cf.h))
}

sky_tile :: proc(t: ^Target, s: ^scene.Scene, cf: Camera_Frame, x0, y0, x1, y1: int) {
	for y in y0 ..< y1 {
		v := (f32(y) + 0.5) / f32(t.h)
		vy := (1 - v * 2) * cf.h
		// The sky is a smooth gradient; sample every fourth column and fill the run. Shapes are
		// still tested per pixel, and the copies keep the sky correct behind every pixel.
		for x := x0; x < x1; x += 4 {
			u := (f32(x) + 0.5) / f32(t.w)
			ux := (u * 2 - 1) * cf.h * cf.aspect
			dx := cf.f.x + cf.r.x * ux + cf.up.x * vy
			dy := cf.f.y + cf.r.y * ux + cf.up.y * vy
			dz := cf.f.z + cf.r.z * ux + cf.up.z * vy
			inv := fast_inv_sqrt(max(dx * dx + dy * dy + dz * dz, 1e-12))
			c := t.sky_lut[int(clamp(dy * inv, 0, 1) * 511 + 0.5)]
			t.color[y * t.w + x] = c
			t.depth[y * t.w + x] = 1 / scene.FAR
			t.ids[y * t.w + x] = 0
			for k in 1 ..< 4 {
				if x + k < x1 {
					t.color[y * t.w + x + k] = c
					t.depth[y * t.w + x + k] = 1 / scene.FAR
					t.ids[y * t.w + x + k] = 0
				}
			}
		}
	}
}

haze_factor :: proc(x: f32) -> f32 {
	t := clamp(x, 0, 8) / 8 * f32(len(HAZE_LUT) - 1)
	i := int(t)
	j := min(i + 1, len(HAZE_LUT) - 1)
	return HAZE_LUT[i] + (HAZE_LUT[j] - HAZE_LUT[i]) * (t - f32(i))
}

THREADS :: 3
Sky_Job :: struct { t: ^Target, s: ^scene.Scene, cf: Camera_Frame, y0, y1: int }
Haze_Job :: struct { t: ^Target, haze: f32, horizon: maths.Vec3, y0, y1: int }

sky_worker :: proc(data: rawptr) {
	job := cast(^Sky_Job)data
	for ty := job.y0; ty < job.y1; ty += TILE {
		for tx := 0; tx < job.t.w; tx += TILE {
			x1 := min(tx + TILE, job.t.w)
			y1 := min(ty + TILE, job.y1)
			sky_tile(job.t, job.s, job.cf, tx, ty, x1, y1)
		}
	}
}

haze_worker :: proc(data: rawptr) {
	job := cast(^Haze_Job)data
	for y in job.y0 ..< job.y1 {
		for x in 0 ..< job.t.w {
			i := y * job.t.w + x
			if job.t.ids[i] == 0 do continue
			d := job.t.depth[i]
			if d <= 0 do continue
			f := haze_factor(job.haze / d)
			p := job.t.color[i]
			c := maths.Vec3{
				srgb_to_linear(f32((p >> 16) & 0xff)) * (1 - f) + job.horizon.x * f,
				srgb_to_linear(f32((p >> 8) & 0xff)) * (1 - f) + job.horizon.y * f,
				srgb_to_linear(f32(p & 0xff)) * (1 - f) + job.horizon.z * f,
			}
			job.t.color[i] = maths.pack_rgb(c)
		}
	}
}

parallel_sky :: proc(t: ^Target, s: ^scene.Scene, cf: Camera_Frame) {
	if t.h < 128 { sky_tile(t, s, cf, 0, 0, t.w, t.h); return }
	jobs: [THREADS]Sky_Job
	threads: [THREADS]^thread.Thread
	for i in 0 ..< THREADS {
		y0 := t.h * i / THREADS
		y1 := t.h * (i + 1) / THREADS
		jobs[i] = {t, s, cf, y0, y1}
		threads[i] = thread.create_and_start_with_data(&jobs[i], sky_worker)
	}
	for i in 0 ..< THREADS do if threads[i] != nil do thread.destroy(threads[i])
}

parallel_haze :: proc(t: ^Target, haze: f32, horizon: maths.Vec3) {
	if haze <= 0 do return
	if t.h < 128 {
		for p, i in t.color {
			if t.ids[i] == 0 do continue
			d := t.depth[i]
			if d <= 0 do continue
			f := haze_factor(haze / d)
			c := maths.Vec3{
				srgb_to_linear(f32((p >> 16) & 0xff)) * (1 - f) + horizon.x * f,
				srgb_to_linear(f32((p >> 8) & 0xff)) * (1 - f) + horizon.y * f,
				srgb_to_linear(f32(p & 0xff)) * (1 - f) + horizon.z * f,
			}
			t.color[i] = maths.pack_rgb(c)
		}
		return
	}
	jobs: [THREADS]Haze_Job
	threads: [THREADS]^thread.Thread
	for i in 0 ..< THREADS {
		jobs[i] = {t, haze, horizon, t.h * i / THREADS, t.h * (i + 1) / THREADS}
		threads[i] = thread.create_and_start_with_data(&jobs[i], haze_worker)
	}
	for i in 0 ..< THREADS do if threads[i] != nil do thread.destroy(threads[i])
}


hash_u64 :: proc(hash: u64, v: u64) -> u64 { return (hash ~ v) * 0x100000001B3 }

draw_sun :: proc(t: ^Target, s: ^scene.Scene, cf: Camera_Frame) {
	if !s.sky.sun_disc || len(s.lights) == 0 do return
	light := s.lights[0].dir
	if maths.dot(light, cf.f) <= 1e-4 do return
	u := (maths.dot(light, cf.r) / (maths.dot(light, cf.f) * cf.h * cf.aspect) + 1) * 0.5
	v := (1 - maths.dot(light, cf.up) / (maths.dot(light, cf.f) * cf.h)) * 0.5
	cx := u * f32(t.w)
	cy := v * f32(t.h)
	r := max(f32(1), math.tan(f32(0.02)) / cf.h * f32(t.h) * 0.5)
	color := maths.pack_rgb(s.lights[0].color * 1.35)
	y0 := max(int(cy - r), 0)
	y1 := min(int(cy + r), t.h - 1)
	x0 := max(int(cx - r), 0)
	x1 := min(int(cx + r), t.w - 1)
	for y in y0 ..= y1 {
		for x in x0 ..= x1 {
			dx := f32(x) + 0.5 - cx
			dy := f32(y) + 0.5 - cy
			if dx * dx + dy * dy <= r * r {
				t.color[y * t.w + x] = color
				t.depth[y * t.w + x] = 1 / scene.FAR
				t.ids[y * t.w + x] = 0
			}
		}
	}
}

camera_key :: proc(t: ^Target, s: ^scene.Scene) -> u64 {
	h: u64 = 1469598103934665603
	h = hash_u64(h, u64(t.w)); h = hash_u64(h, u64(t.h))
	for v in s.camera.target do h = hash_u64(h, u64(transmute(u32)v))
	yawpitch := [3]f32{s.camera.yaw, s.camera.pitch, s.camera.distance}
	for v in yawpitch do h = hash_u64(h, u64(transmute(u32)v))
	h = hash_u64(h, u64(transmute(u32)s.camera.fov_y))
	for v in s.sky.top do h = hash_u64(h, u64(transmute(u32)v))
	for v in s.sky.horizon do h = hash_u64(h, u64(transmute(u32)v))
	h = hash_u64(h, u64(s.sky.sun_disc))
	h = hash_u64(h, u64(transmute(u32)s.sky.sun_glow))
	h = hash_u64(h, u64(transmute(u32)s.sky.horizon_glow))
	h = hash_u64(h, u64(transmute(u32)s.sky.haze))
	if len(s.lights) > 0 {
		for v in s.lights[0].dir do h = hash_u64(h, u64(transmute(u32)v))
		for v in s.lights[0].color do h = hash_u64(h, u64(transmute(u32)v))
	}
	return h
}

hu32 :: proc(h: u64, v: u32) -> u64 { return (h ~ u64(v)) * 0x100000001B3 }
hstr :: proc(h: u64, s: string) -> u64 {
	r := hu32(h, u32(len(s)))
	for i in 0 ..< len(s) do r = hu32(r, u32(s[i]))
	return r
}
hf32 :: proc(h: u64, v: f32) -> u64 { return hu32(h, transmute(u32)v) }
hvec :: proc(h: u64, v: maths.Vec3) -> u64 {
	r := h
	for c in v do r = hf32(r, c)
	return r
}
hxf :: proc(h: u64, x: scene.Transform) -> u64 {
	r := hvec(h, x.position)
	r = hf32(r, x.rotation.x)
	r = hf32(r, x.rotation.y)
	r = hf32(r, x.rotation.z)
	r = hf32(r, x.rotation.w)
	return hvec(r, x.scale)
}

scene_signature_impl :: proc(s: ^scene.Scene, static_terrain: bool) -> u64 {
	h: u64 = 1469598103934665603
	for n in s.nodes {
		h = hu32(h, u32(n.id))
		h = hu32(h, u32(n.parent))
		h = hu32(h, u32(n.hidden))
		h = hu32(h, u32(n.material))
		h = hstr(h, n.tag)
		h = hxf(h, n.xform)
		if shape, ok := n.kind.(scene.Shape); ok {
			switch sh in shape {
			case scene.Sphere: h = hu32(h, 1)
			case scene.Box: h = hu32(h, 2)
			case scene.Cylinder: h = hu32(h, 3)
			case scene.Torus: h = hu32(h, 4)
			case scene.Cone: h = hu32(h, 8)
			case scene.Plane: h = hu32(h, 5)
			case scene.Heightfield: h = hu32(h, 6)
			case scene.Mesh_Ref: h = hu32(h, 7)
			}
			switch sh in shape {
			case scene.Sphere: h = hf32(h, sh.radius)
			case scene.Box: h = hvec(h, sh.size)
			case scene.Cylinder: h = hf32(h, sh.radius); h = hf32(h, sh.height)
			case scene.Torus: h = hf32(h, sh.major); h = hf32(h, sh.minor)
			case scene.Cone: h = hf32(h, sh.radius); h = hf32(h, sh.height)
			case scene.Plane:
			case scene.Heightfield:
				h = hu32(h, u32(sh.res[0])); h = hu32(h, u32(sh.res[1])); h = hvec(h, sh.size)
				h = hu32(h, u32(sh.seed)); h = hf32(h, sh.roughness)
				if !static_terrain {
					if sh.version > 0 {
						h = hu32(h, u32(sh.version))
						h = hu32(h, u32(sh.version >> 32))
					} else {
						for sample in sh.samples do h = hf32(h, sample)
					}
				}
			case scene.Mesh_Ref:
				h = hu32(h, u32(sh.mesh))
				if m := scene.find_mesh(s, sh.mesh); m != nil {
					h = hu32(h, u32(m.version))
					h = hu32(h, u32(m.shown))
					for tag in m.tags {
						h = hstr(h, tag.name)
						h = hu32(h, u32(len(tag.frames)))
						for frame in tag.frames {
							h = hvec(h, frame.origin)
							for axis in frame.axis do h = hvec(h, axis)
						}
					}
				}
			}
		}
		if op, is_op := n.kind.(scene.CSG_Op); is_op do h = hu32(h, u32(op) + 10)
		if _, is_group := n.kind.(scene.Group); is_group do h = hu32(h, 20)
		if _, is_player := n.kind.(scene.Player_Start); is_player do h = hu32(h, 21)
	}
	for m in s.materials {
		h = hvec(h, m.color); h = hf32(h, m.roughness); h = hf32(h, m.metal)
		h = hf32(h, m.ior); h = hf32(h, m.transmission); h = hvec(h, m.emission)
		h = hu32(h, u32(m.pattern.kind)); h = hvec(h, m.pattern.color_b); h = hvec(h, m.pattern.color_c)
		h = hf32(h, m.pattern.scale); h = hf32(h, m.pattern.low)
		h = hf32(h, m.pattern.high); h = hf32(h, m.pattern.slope)
	}
	for l in s.lights { h = hvec(h, l.dir); h = hvec(h, l.color) }
	h = hvec(h, s.sky.top); h = hvec(h, s.sky.horizon)
	return h
}

scene_signature :: proc(s: ^scene.Scene) -> u64 {
	return scene_signature_impl(s, false)
}

@(private)
scene_static_signature :: proc(s: ^scene.Scene) -> u64 {
	return scene_signature_impl(s, true)
}

scene_has_metal :: proc(s: ^scene.Scene) -> bool {
	for m in s.materials do if m.metal > 0 do return true
	return false
}

tessellate_scene_node :: proc(
	s: ^scene.Scene, index: int, parent: scene.Transform, ghost: bool,
	t: ^Target, out: []World_Tri, count: ^int, lights: Point_Lights,
) {
	n := s.nodes[index]
	if n.hidden do return
	xf := scene.node_place(s, &n, parent)
	shape, is_shape := n.kind.(scene.Shape)
	if is_shape {
		node := n
		node.xform = xf
		start := count^
		tessellate_node(s, &node, t, out, count, lights)
		transmissive := false
		if int(node.material) >= 0 && int(node.material) < len(s.materials) {
			transmissive = s.materials[int(node.material)].transmission > 1e-5
		}
		for i in start ..< count^ {
			out[i].ghost = ghost
			out[i].transmissive = transmissive
		}
		// Children of a shape (such as a node attached to one of its mesh tags) sit under
		// the shape's world transform.
		for child, ci in s.nodes {
			if child.hidden || child.parent != n.id do continue
			tessellate_scene_node(s, ci, xf, ghost, t, out, count, lights)
		}
		return
	}
	if _, is_op := n.kind.(scene.CSG_Op); is_op {
		child_index := 0
		for child, ci in s.nodes {
			if child.hidden || child.parent != n.id do continue
			child_ghost := ghost
			switch n.kind.(scene.CSG_Op) {
			case .Difference: if child_index > 0 do child_ghost = true
			case .Intersection: child_ghost = true
			case .Union:
			}
			tessellate_scene_node(s, ci, xf, child_ghost, t, out, count, lights)
			child_index += 1
		}
		return
	}
	if _, is_group := n.kind.(scene.Group); is_group {
		for child, ci in s.nodes {
			if child.hidden || child.parent != n.id do continue
			tessellate_scene_node(s, ci, xf, ghost, t, out, count, lights)
		}
	}
}

Csg_Ancestor :: struct { id: u32, kind: scene.CSG_Op }

csg_ancestor :: proc(s: ^scene.Scene, node: u32) -> Csg_Ancestor {
	cur := scene.Node_ID(node)
	for _ in 0 ..< len(s.nodes) {
		found := false
		for n in s.nodes do if n.id == cur {
			if op, is_op := n.kind.(scene.CSG_Op); is_op do return {u32(n.id), op}
			if n.parent == 0 do return {}
			cur = n.parent
			found = true
			break
		}
		if !found do return {}
	}
	return {}
}

csg_skips_fill :: proc(t: ^Target, node: u32) -> bool {
	if int(node) >= len(t.csg_of) do return false
	a := t.csg_of[node]
	return a.id != 0 && a.kind != .Union
}

build_csg_cache :: proc(t: ^Target, s: ^scene.Scene) {
	if len(t.csg_of) != len(s.nodes) + 1 {
		delete(t.csg_of)
		t.csg_of = make([]Csg_Ancestor, len(s.nodes) + 1)
	}
	for n in s.nodes do t.csg_of[int(n.id)] = csg_ancestor(s, u32(n.id))
}

Csg_Hit :: struct { t, u, v: f32, tri: int }
Csg_Screen :: struct { tri: int, x0, x1, y0, y1: int }

ray_triangle :: proc(origin, dir, a, b, c: maths.Vec3) -> (f32, f32, f32, bool) {
	e1 := b - a
	e2 := c - a
	h := maths.cross(dir, e2)
	det := maths.dot(e1, h)
	if math.abs(det) < 1e-7 do return 0, 0, 0, false
	inv := 1 / det
	s := origin - a
	u := inv * maths.dot(s, h)
	if u < 0 || u > 1 do return 0, 0, 0, false
	q := maths.cross(s, e1)
	v := inv * maths.dot(dir, q)
	if v < 0 || u + v > 1 do return 0, 0, 0, false
	t := inv * maths.dot(e2, q)
	if t <= 1e-4 do return 0, 0, 0, false
	return t, u, v, true
}

csg_node :: proc(s: ^scene.Scene, id: scene.Node_ID) -> ^scene.Node {
	for i in 0 ..< len(s.nodes) do if s.nodes[i].id == id do return &s.nodes[i]
	return nil
}

// If the leaf is under a subtractor child of a Difference, return that Difference's node id.
csg_cut_owner :: proc(s: ^scene.Scene, leaf: u32) -> scene.Node_ID {
	cur := scene.Node_ID(leaf)
	for _ in 0 ..< len(s.nodes) {
		n := csg_node(s, cur)
		if n == nil || n.parent == 0 do return 0
		parent := csg_node(s, n.parent)
		if parent == nil do return 0
		if op, is_op := parent.kind.(scene.CSG_Op); is_op && op == .Difference {
			// Find which direct child of the parent contains the leaf.
			direct := cur
			for _ in 0 ..< len(s.nodes) {
				d := csg_node(s, direct)
				if d == nil || d.parent == parent.id do break
				direct = d.parent
			}
			index := 0
			for ch in s.nodes {
				if ch.parent != parent.id || ch.hidden do continue
				if ch.id == direct do break
				index += 1
			}
			if index > 0 do return parent.id
		}
		cur = parent.id
	}
	return 0
}

csg_first_shape :: proc(s: ^scene.Scene, op_id: scene.Node_ID) -> ^scene.Node {
	for ch in s.nodes {
		if ch.parent != op_id || ch.hidden do continue
		if _, is_shape := ch.kind.(scene.Shape); is_shape do return csg_node(s, ch.id)
		if _, is_group := ch.kind.(scene.Group); is_group {
			found := csg_first_shape(s, ch.id)
			if found != nil do return found
		}
	}
	return nil
}

draw_csg_ops :: proc(t: ^Target, s: ^scene.Scene, vp: maths.Mat4, view: maths.Mat4, lights: Point_Lights) {
	_ = view
	for op_node in s.nodes {
		if op_node.hidden do continue
		kind, is_op := op_node.kind.(scene.CSG_Op)
		if !is_op || kind == .Union do continue
		child_ids: [32]u32
		child_count := 0
		for ch in s.nodes {
			if !ch.hidden && ch.parent == op_node.id && child_count < len(child_ids) {
				child_ids[child_count] = u32(ch.id)
				child_count += 1
			}
		}
		if child_count == 0 do continue
		// Triangles directly belonging to this op, with screen bounds so each pixel
		// tests only the triangles that cover it.
		idx: [4096]Csg_Screen
		idx_count := 0
		minx, miny := t.w, t.h
		maxx, maxy := -1, -1
		for tri, i in t.tris {
			if int(tri.node) >= len(t.csg_of) do continue
			a := t.csg_of[tri.node]
			if a.id != u32(op_node.id) do continue
			if idx_count >= len(idx) do break
			sp_minx, sp_miny := t.w, t.h
			sp_maxx, sp_maxy := -1, -1
			behind := false
			pts: [3]maths.Vec3 = {tri.a, tri.b, tri.c}
			for p in pts {
				sp, _, ok := project(vp, p, t.w, t.h)
				if !ok { behind = true; break }
				sp_minx = min(sp_minx, int(math.floor(sp.x)))
				sp_maxx = max(sp_maxx, int(math.ceil(sp.x)))
				sp_miny = min(sp_miny, int(math.floor(sp.y)))
				sp_maxy = max(sp_maxy, int(math.ceil(sp.y)))
			}
			if behind do continue
			idx[idx_count] = {i, sp_minx, sp_maxx, sp_miny, sp_maxy}
			idx_count += 1
			minx = min(minx, sp_minx); maxx = max(maxx, sp_maxx)
			miny = min(miny, sp_miny); maxy = max(maxy, sp_maxy)
		}
		if idx_count == 0 || maxx < minx || maxy < miny do continue
		minx = max(minx, 0); maxx = min(maxx, t.w - 1)
		miny = max(miny, 0); maxy = min(maxy, t.h - 1)
		// Bin the screen-bounded triangles into 32-pixel tiles.  Each pixel then sees
		// only its tile's short list instead of every triangle in the boolean.
		TS :: 32
		tw := (t.w + TS - 1) / TS
		th := (t.h + TS - 1) / TS
		tile_counts: [2048]int
		tile_start: [2049]int
		tile_items: [16384]int
		if tw * th > 2048 do continue
		for i in 0 ..< idx_count {
			si := idx[i]
			tx0 := max(si.x0 / TS, 0); tx1 := min(si.x1 / TS, tw - 1)
			ty0 := max(si.y0 / TS, 0); ty1 := min(si.y1 / TS, th - 1)
			for ty in ty0 ..= ty1 do for tx in tx0 ..= tx1 do tile_counts[ty * tw + tx] += 1
		}
		acc := 0
		for i in 0 ..< tw * th {
			tile_start[i] = acc
			acc += tile_counts[i]
		}
		tile_start[tw * th] = acc
		fillpos: [2048]int
		for i in 0 ..< idx_count {
			si := idx[i]
			tx0 := max(si.x0 / TS, 0); tx1 := min(si.x1 / TS, tw - 1)
			ty0 := max(si.y0 / TS, 0); ty1 := min(si.y1 / TS, th - 1)
			for ty in ty0 ..= ty1 do for tx in tx0 ..= tx1 {
				ti := ty * tw + tx
				if tile_start[ti] + fillpos[ti] < len(tile_items) {
					tile_items[tile_start[ti] + fillpos[ti]] = i
					fillpos[ti] += 1
				}
			}
		}
		step := 2 if t.w >= 640 else 1
		for y in miny ..= maxy {
			for x in minx ..= maxx {
				if step > 1 && (x - minx) % step != 0 do continue
				if step > 1 && (y - miny) % step != 0 do continue
				tile := (y / TS) * tw + x / TS
				if tile_counts[tile] == 0 do continue
				ray := scene.camera_ray(s.camera, (f32(x) + .5) / f32(t.w), (f32(y) + .5) / f32(t.h), f32(t.w) / f32(t.h))
				hits: [512]Csg_Hit = ---   // not cleared: only the first hn are read
				hn := 0
				for k in tile_start[tile] ..< tile_start[tile] + tile_counts[tile] {
					si := idx[tile_items[k]]
					tri := t.tris[si.tri]
					tt, uu, vv, ok := ray_triangle(ray.origin, ray.dir, tri.a, tri.b, tri.c)
					if !ok do continue
					if hn < len(hits) {
						hits[hn] = {tt, uu, vv, si.tri}
						hn += 1
					}
				}
				if hn == 0 do continue
				// insertion sort by distance
				for i in 1 ..< hn {
					h := hits[i]
					j := i
					for j > 0 && hits[j - 1].t > h.t {
						hits[j] = hits[j - 1]
						j -= 1
					}
					hits[j] = h
				}
				inside: [32]bool
				entered := false
				for hi in 0 ..< hn {
					node := t.tris[hits[hi].tri].node
					ci := -1
					for k in 0 ..< child_count do if child_ids[k] == node { ci = k; break }
					if ci < 0 do continue
					inside[ci] = !inside[ci]
					ok := true
					if kind == .Difference {
						ok = inside[0]
						for k in 1 ..< child_count do if inside[k] do ok = false
					} else {
						for k in 0 ..< child_count do if !inside[k] do ok = false
					}
					if ok && !entered {
						entered = true
						iw := 1 / max(hits[hi].t, 1e-6)
						tri := t.tris[hits[hi].tri]
						w0 := 1 - hits[hi].u - hits[hi].v
						c := tri.c0 * w0 + tri.c1 * hits[hi].u + tri.c2 * hits[hi].v
						owner := csg_cut_owner(s, tri.node)
						if owner != 0 {
							if first := csg_first_shape(s, owner); first != nil {
								point := ray.origin + ray.dir * hits[hi].t
								c = shade_node_lit(s, lights, first, -tri.normal, point)
							}
						}
						packed := maths.pack_rgb(c)
						for yy in y ..< min(y + step, t.h) {
							for xx in x ..< min(x + step, t.w) {
								i := yy * t.w + xx
								if iw > t.depth[i] {
									t.color[i] = packed
									t.depth[i] = iw
									t.ids[i] = tri.node
								}
							}
						}
					}
				}
			}
		}
	}
}

@(private)
node_has_children :: proc(s: ^scene.Scene, id: scene.Node_ID) -> bool {
	for n in s.nodes do if n.parent == id do return true
	return false
}

@(private)
terrain_clear_node_dirty :: proc(s: ^scene.Scene, index: int) {
	if index < 0 || index >= len(s.nodes) do return
	if _, ok := scene.as_heightfield(s.nodes[index]); !ok do return
	kind_ptr := &s.nodes[index].kind
	shape_ptr := &kind_ptr.(scene.Shape)
	switch &hf in shape_ptr^ {
	case scene.Heightfield:
		if hf.dirty do scene.terrain_dirty_clear(&hf)
	case scene.Sphere, scene.Box, scene.Cylinder, scene.Torus, scene.Plane, scene.Mesh_Ref, scene.Cone:
	}
}

@(private)
terrain_clear_all_dirty :: proc(s: ^scene.Scene) {
	for i in 0 ..< len(s.nodes) {
		if _, ok := scene.as_heightfield(s.nodes[i]); ok {
			terrain_clear_node_dirty(s, i)
		}
	}
}

@(private)
scene_has_dirty_terrain :: proc(s: ^scene.Scene) -> bool {
	for n in s.nodes {
		if hf, ok := scene.as_heightfield(n); ok && hf.dirty do return true
	}
	return false
}

@(private)
hf_cache_clear :: proc(t: ^Target) {
	for hf in t.hf_cache do delete(hf.cells)
	clear(&t.hf_cache)
}

// Per-cell triangle offsets for a terrain, computed from the same zero-height skipping rules as
// heightfield_cell_triangles.  Used when the cache entries are rebuilt.
@(private)
heightfield_fill_cells :: proc(sh: scene.Heightfield, stride, nx, nz: int, cells: []Hf_Cell) -> (total: int) {
	offset := 0
	for j in 0 ..< nz {
		for i in 0 ..< nx {
			ix0 := min(i * stride, sh.res[0] - 1)
			ix1 := min(ix0 + stride, sh.res[0] - 1)
			iz0 := min(j * stride, sh.res[1] - 1)
			iz1 := min(iz0 + stride, sh.res[1] - 1)
			built := 0
			if ix1 > ix0 && iz1 > iz0 do built = 2   // every cell is drawn, flat ones too, as the raytracer does
			cells[j * nx + i] = Hf_Cell{tri_start = offset, tri_count = built}
			offset += built
		}
	}
	return offset
}

@(private)
rebuild_scene_cache :: proc(t: ^Target, s: ^scene.Scene, sig, static_sig: u64, lights: Point_Lights) -> int {
	needed := 0
	for &n in s.nodes do needed += shape_triangles(s, &n)
	ensure_triangles(t, needed)
	hf_cache_clear(t)
	t.cache_partial_ok = true
	for n in s.nodes {
		if _, is_hf := scene.as_heightfield(n); is_hf {
			if n.parent != 0 || node_has_children(s, n.id) do t.cache_partial_ok = false
		}
	}
	count := 0
	for ni in 0 ..< len(s.nodes) {
		n := &s.nodes[ni]
		if n.parent != 0 do continue
		start := count
		tessellate_scene_node(s, ni, scene.IDENTITY, false, t, t.tris, &count, lights)
		hf, is_hf := scene.as_heightfield(n^)
		if !is_hf do continue
		entry := Hf_Cache{node = n.id, version = hf.version}
		if !n.hidden {
			resx, resz := hf.res[0], hf.res[1]
			if resx >= 2 && resz >= 2 && len(hf.samples) >= resx * resz {
				stride := heightfield_stride(hf)
				nx, nz := heightfield_cells(hf, stride)
				entry.stride = stride
				entry.nx, entry.nz = nx, nz
				entry.tri_start = start
				if nx > 0 && nz > 0 {
					entry.cells = make([]Hf_Cell, nx * nz)
					total := heightfield_fill_cells(hf, stride, nx, nz, entry.cells)
					entry.tri_count = total
					has_children := node_has_children(s, n.id)
					entry.partial_ok = !has_children && start + total <= count
					if !has_children && start + total != count do entry.partial_ok = false
				}
			}
		}
		append(&t.hf_cache, entry)
	}
	terrain_clear_all_dirty(s)
	t.cache_sig = sig
	t.cache_static_sig = static_sig
	t.cache_count = count
	t.cache_ready = !scene_has_metal(s)
	return count
}

// Try to refresh only the dirty terrain cells in the cached triangle buffer.  Returns false when
// anything about the request is unsafe, leaving the caller to rebuild the whole scene cache.
@(private)
partial_heightfield_update :: proc(t: ^Target, s: ^scene.Scene, lights: Point_Lights) -> bool {
	if !t.cache_ready || !t.cache_partial_ok do return false
	if len(t.hf_cache) == 0 do return false
	entry_idx := 0
	for ni in 0 ..< len(s.nodes) {
		node := &s.nodes[ni]
		if node.parent != 0 do continue
		hf, is_hf := scene.as_heightfield(node^)
		if !is_hf do continue
		if entry_idx >= len(t.hf_cache) do return false
		entry := &t.hf_cache[entry_idx]
		entry_idx += 1
		if entry.node != node.id do return false
		// An unsculpted terrain's samples are only tracked by the full signature; if the full
		// signature differed we cannot tell where an untouched version-0 terrain changed.
		if hf.version == 0 && !hf.dirty do return false
		changed := hf.version != entry.version || hf.dirty
		if !changed do continue
		if !entry.partial_ok do return false
		if !hf.dirty do return false
		minx, maxx := hf.dirty_min[0], hf.dirty_max[0]
		minz, maxz := hf.dirty_min[1], hf.dirty_max[1]
		if minx > maxx || minz > maxz do return false
		resx, resz := hf.res[0], hf.res[1]
		if resx < 2 || resz < 2 || len(hf.samples) < resx * resz do return false
		stride := heightfield_stride(hf)
		nx, nz := heightfield_cells(hf, stride)
		if stride != entry.stride || nx != entry.nx || nz != entry.nz do return false
		if len(entry.cells) != nx * nz do return false
		pad := stride + 1
		dx0 := clamp(minx, 0, resx - 1)
		dx1 := clamp(maxx, 0, resx - 1)
		dz0 := clamp(minz, 0, resz - 1)
		dz1 := clamp(maxz, 0, resz - 1)
		ex0 := max(dx0 - pad, 0)
		ex1 := min(dx1 + pad, resx - 1)
		ez0 := max(dz0 - pad, 0)
		ez1 := min(dz1 + pad, resz - 1)
		i0 := clamp(ex0 / stride, 0, nx - 1)
		i1 := clamp(ex1 / stride, 0, nx - 1)
		j0 := clamp(ez0 / stride, 0, nz - 1)
		j1 := clamp(ez1 / stride, 0, nz - 1)
		node_copy := node^
		node_copy.xform = scene.node_place(s, node, scene.IDENTITY)
		pattern, base, pattern_pixel := material_pattern(s, node.material)
		transmissive := heightfield_node_transmissive(s, &node_copy)
		dx := hf.size.x / f32(resx - 1)
		dz := hf.size.z / f32(resz - 1)
		for j in j0 ..= j1 {
			for i in i0 ..= i1 {
				cell := entry.cells[j * nx + i]
				scratch: [2]World_Tri
				built := heightfield_cell_triangles(s, &node_copy, hf, resx, resz, stride, dx, dz,
					pattern, base, pattern_pixel, transmissive, i, j, scratch[:], lights)
				if built != cell.tri_count do return false
				if cell.tri_start < 0 || cell.tri_start + built > len(t.tris) do return false
				for k in 0 ..< built {
					t.tris[cell.tri_start + k] = scratch[k]
				}
			}
		}
		entry.version = hf.version
		terrain_clear_node_dirty(s, ni)
	}
	if entry_idx != len(t.hf_cache) do return false
	return true
}

// Draw the scene as its camera sees it.  An optional profile records the phases; the cache keeps
// world triangles across camera-only moves (vertex colours here do not depend on the eye).
draw :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID = 0) {
	draw_impl(t, s, selected, nil)
}

draw_profile :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID = 0) -> Profile {
	p: Profile
	draw_impl(t, s, selected, &p)
	return p
}


@(private)
raster_node_visible :: proc(s: ^scene.Scene, n: ^scene.Node) -> bool {
	if n.hidden do return false
	cur := n.parent
	for _ in 0 ..< len(s.nodes) {
		if cur == 0 do break
		p := scene.find_node(s, cur)
		if p == nil do break
		if p.hidden do return false
		cur = p.parent
	}
	return true
}

@(private)
draw_line_3d :: proc(t: ^Target, vp: maths.Mat4, a, b: maths.Vec3, color: u32) {
	pa, wa, oka := project(vp, a, t.w, t.h)
	pb, wb, okb := project(vp, b, t.w, t.h)
	if !oka || !okb || wa <= 1e-4 || wb <= 1e-4 do return
	dx := pb.x - pa.x
	dy := pb.y - pa.y
	steps := int(max(abs(dx), abs(dy))) + 1
	steps = clamp(steps, 1, 2000)
	for k in 0 ..= steps {
		f := f32(k) / f32(steps)
		x := int(math.floor(pa.x + dx * f + 0.5))
		y := int(math.floor(pa.y + dy * f + 0.5))
		if x < 0 || x >= t.w || y < 0 || y >= t.h do continue
		w := wa + (wb - wa) * f
		inv := 1 / max(w, 1e-4)
		i := y * t.w + x
		if inv >= t.depth[i] - 0.0001 do t.color[i] = color
	}
}

// A small upright marker for each Player start.  It is viewport-only: the raytracer's flattening
// only accepts Shape nodes, so Player_Start never enters its scene.
draw_player_starts :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID) {
	aspect := f32(t.w) / f32(t.h)
	vp := viewport_matrix(s, aspect)
	for &n in s.nodes {
		if _, is_player := n.kind.(scene.Player_Start); !is_player do continue
		if !raster_node_visible(s, &n) do continue
		xf := scene.node_world_xform(s, &n)
		q := linalg.normalize(xf.rotation)
		origin := xf.position
		feet := origin - scene.Vec3{0, 0.75, 0}
		head := origin + scene.Vec3{0, 0.75, 0}
		fwd := linalg.quaternion_mul_vector3(q, scene.Vec3{1, 0, 0})
		mid := origin + scene.Vec3{0, 0.15, 0}
		tip := mid + fwd * 0.38
		back := mid + fwd * 0.24
		side := maths.normalize(maths.cross(fwd, scene.Vec3{0, 1, 0}))
		if maths.length(side) < 1e-4 do side = scene.Vec3{0, 0, 1}
		col := u32(0x00FFE040) if n.id == selected else u32(0x00E0B840)
		draw_line_3d(t, vp, feet, head, col)
		draw_line_3d(t, vp, mid, tip, col)
		draw_line_3d(t, vp, tip, back + side * 0.12, col)
		draw_line_3d(t, vp, tip, back - side * 0.12, col)
	}
}

draw_impl :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID, profile: ^Profile) {
	t0: time.Tick
	if profile != nil do t0 = time.tick_now()
	t.point_lights = collect_point_lights(s)
	sky_table_build(t, s)
	tex_generation := texture.texture_cache_generation()
	if t.tex_generation != tex_generation {
		// The texture package may have freed every Texture; drop cached pointers/copies and
		// rebuild triangles next so they cannot refer to old Mesh_Group_Tex values.
		t.tex_generation = tex_generation
		t.cache_ready = false
		t.cache_partial_ok = false
		hf_cache_clear(t)
		for set in t.tex_cache do delete(set.groups)
		clear(&t.tex_cache)
		for g in t.tex_groups {
			delete(g.linear)
			free(g)
		}
		clear(&t.tex_groups)
	}
	aspect := f32(t.w) / f32(t.h)
	vp := viewport_matrix(s, aspect)
	view := scene.camera_view(s.camera)
	key := camera_key(t, s)
	if !t.sky_valid || key != t.sky_key {
		cf := camera_frame(s.camera, aspect)
		parallel_sky(t, s, cf)
		draw_sun(t, s, cf)
		copy(t.sky, t.color)
		t.sky_key = key
		t.sky_valid = true
	} else {
		copy(t.color, t.sky)
	}
	if profile != nil {
		now := time.tick_now()
		profile.sky = time.duration_milliseconds(time.tick_diff(t0, now))
		t0 = now
	}
	for &d in t.depth do d = 1 / scene.FAR
	for &id in t.ids do id = 0
	build_csg_cache(t, s)
	sig := scene_signature(s)
	metal := scene_has_metal(s)
	dirty_terrain := scene_has_dirty_terrain(s)
	reuse := t.cache_ready && t.cache_sig == sig && !dirty_terrain && !metal
	count := 0
	if reuse {
		count = t.cache_count
	} else {
		partial_done := false
		static_sig := scene_static_signature(s)
		if t.cache_ready && !metal && t.cache_partial_ok && t.cache_static_sig == static_sig {
			if partial_heightfield_update(t, s, t.point_lights) {
				count = t.cache_count
				t.cache_sig = sig
				partial_done = true
			}
		}
		if !partial_done {
			count = rebuild_scene_cache(t, s, sig, static_sig, t.point_lights)
		}
	}
	t.triangles_submitted = count
	if profile != nil {
		now := time.tick_now()
		profile.tessellate = time.duration_milliseconds(time.tick_diff(t0, now))
		t0 = now
	}
	t.triangles_drawn = 0
	for i in 0 ..< count {
		if !t.tris[i].ghost && !t.tris[i].transmissive && !csg_skips_fill(t, t.tris[i].node) do draw_triangle(t, vp, t.tris[i], s, view, t.point_lights)
	}
	for i in 0 ..< count {
		if t.tris[i].transmissive && !t.tris[i].ghost && !csg_skips_fill(t, t.tris[i].node) do draw_triangle(t, vp, t.tris[i], s, view, t.point_lights)
	}
	for i in 0 ..< count {
		if t.tris[i].ghost && !csg_skips_fill(t, t.tris[i].node) do draw_triangle(t, vp, t.tris[i], s, view, t.point_lights)
	}
	draw_csg_ops(t, s, vp, view, t.point_lights)
	if profile != nil {
		now := time.tick_now()
		profile.fill = time.duration_milliseconds(time.tick_diff(t0, now))
		t0 = now
	}
	parallel_haze(t, s.sky.haze, s.sky.horizon)
	if profile != nil {
		now := time.tick_now()
		profile.haze = time.duration_milliseconds(time.tick_diff(t0, now))
		t0 = now
	}
	if selected != 0 do outline(t, selected, s)
	draw_player_starts(t, s, selected)
	if profile != nil {
		profile.outline = time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
	}
}

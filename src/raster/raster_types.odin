// SPDX-License-Identifier: GPL-2.0-or-later
package raster

import "core:math"
import "core:simd"
import "src:maths"
import "src:scene"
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

// A top-level thing's part of the cached triangles, and the signature of all that made it.
Thing_Cache :: struct { node: scene.Node_ID, sig: u64, start, count: int }

// A glowing shape's light, or with is_lamp a Lamp's: lamp holds its size and spot, aim its way.
Point_Light :: struct { pos, color: maths.Vec3, is_lamp: bool, lamp: scene.Lamp, aim: maths.Vec3 }
Point_Lights :: struct { items: [4]Point_Light, count: int, glows: int, metal: []Metal_Light }   // glows: how many are glowing shapes; metal: what metal things mirror

// Pixels are 0x00RRGGBB, row by row from the top. Depth is 1/view-distance: larger is nearer.
Target :: struct {
	w, h:  int,
	color: []u32,
	depth: []f32,
	sky:  []u32,     // cached sky for a still camera
	sky_key: u64,
	sky_valid: bool,
	sky_pic: texture.Sky_Picture,   // the sky's pictures, for sky_pic_key
	sky_pic_key: u64,
	sky_bright: [256]u32,   // its bytes, as bright as the sky has it
	sky_lut: [512]u32,   // per-target sky gradient, rebuilt when the sky colours change
	sky_lut_top, sky_lut_horizon: maths.Vec3,
	sky_lut_ready: bool,
	ids: []u32,       // node id of the pixel in font, 0 for sky
	sel_box: [4]int,  // the selection's x0, y0, x1, y1 on screen, from the last draw
	sel_visible: bool,
	tris: []World_Tri,
	spans: []Span,            // where each triangle is on screen, for this draw
	things: [dynamic]Thing_Cache,   // the part of tris each top-level thing and what's under it has
	things_shared: u64,
	triangles_submitted: int,
	triangles_drawn: int,
	points_drawn: int,
	texture_ns: i64,     // spent copying pictures in this draw
	profile: Profile,    // of the last draw
	csg_of: []Csg_Ancestor,
	cache_sig: u64,
	cache_static_sig: u64,
	cache_count: int,
	cache_ready: bool,
	cache_partial_ok: bool,
	hf_cache: [dynamic]Hf_Cache,
	tex_cache: [dynamic]Mesh_Textures,
	tex_groups: [dynamic]^Mesh_Group_Tex,
	tex_side:   int,   // the longest side a copy in tex_groups may have, once they are many; 0: any
	tex_generation: u64,
	point_lights: Point_Lights,   // collected fresh for each draw
	metal:        [dynamic]Metal_Light,   // around each metal thing, as of metal_sig; their colours are for metal_eye
	metal_sig:    u64,
	metal_eye:    maths.Vec3,
	metal_hold:   bool,   // set by the caller while a thing is dragged: metal mirrors what was around it before
	metal_late:   bool,   // and so it does now: draw again when the drag ends
	behind:       []u32,          // the picture before glass is drawn, for glass to look through
	behind_depth: []f32,
	facing:       []maths.Vec3,   // a place for the way each pixel's surface looks, for who wants it; else empty. Depth is finer with it
	game_glass:   proc(transmission: f32) -> f32,   // a game preview: glass opacity in that game; nil for the full look
}

Mesh_Group_Tex :: struct {
	tex:     ^texture.Texture,
	version: u64,            // tex.version this copy was made from
	w, h:    int,
	pw, ph:  int,            // padded with a wrapped one-texel border for branch-free bilinear
	fw, fh:  f32,
	linear:  []simd.f32x4,   // RGB in linear light (fourth lane unused); alpha is not part of the face colour
	stale:   bool,           // its size is settled but linear not filled yet
	whole:   bool,           // never made smaller: painted on, a tile sheet or a lightmap
	raw:     bool,           // a painted finish: four plain numbers a texel, not a colour
	sharp:   bool,           // a tile sheet: each texel drawn as a hard square, not blended with its neighbours
}

Mesh_Textures :: struct {
	mesh:    scene.Mesh_ID,
	version: u64,
	groups:  []^Mesh_Group_Tex,
	light:   ^Mesh_Group_Tex,   // the mesh's lightmap, or nil
	masks:   []^Mesh_Group_Tex,   // per group: its painted finish (Mesh.group_mask), nil entries for none
	bright:  []^Mesh_Group_Tex,   // per group: its fullbright texels (Mesh.group_fullbright), nil entries for none
}

// What one draw took, in milliseconds, and how much it drew. There are no draw calls or shaders to
// count: the viewport fills its triangles itself.
Profile :: struct {
	sky, prepare, textures, fill, cuts, haze, marks: f64,   // prepare: world triangles; textures: their pictures' copies; cuts: shapes cut by others; marks: outlines and markers
	total: f64,
	triangles, triangles_drawn, points_drawn: int,
	texture_bytes: int,   // the view's own copies of the pictures
}

target_make :: proc(w, h: int) -> Target {
	return Target{
		w = w,
		h = h,
		color = make([]u32, w * h),
		depth = make([]f32, w * h),
		sky = make([]u32, w * h),
		ids = make([]u32, w * h),
		behind = make([]u32, w * h),
		behind_depth = make([]f32, w * h),
		tris = make([]World_Tri, 1024),
	}
}

target_destroy :: proc(t: ^Target) {
	delete(t.color)
	delete(t.depth)
	delete(t.sky)
	texture.sky_close(&t.sky_pic, texture.cache_allocator())
	delete(t.ids)
	delete(t.behind)
	delete(t.behind_depth)
	delete(t.tris)
	delete(t.spans)
	delete(t.things)
	delete(t.metal)
	for hf in t.hf_cache do delete(hf.cells)
	delete(t.hf_cache)
	for set in t.tex_cache { delete(set.groups); delete(set.masks); delete(set.bright) }
	delete(t.tex_cache)
	for g in t.tex_groups {
		delete(g.linear)
		free(g)
	}
	delete(t.tex_groups)
	delete(t.csg_of)
}

Vec2 :: [2]f32
Tri_Vertex :: struct { p: maths.Vec3, w: f32, color: maths.Vec3, local: maths.Vec3, uv: [2]f32, luv: [2]f32 }

World_Tri :: struct {
	a, b, c: maths.Vec3,
	normal:  maths.Vec3,
	c0, c1, c2: maths.Vec3,
	two_sided: bool,
	node: u32,
	material: scene.Material_ID,   // the look it wears
	ghost: bool,
	transmissive: bool,
	pattern: scene.Pattern,
	pattern_base: maths.Vec3,
	pattern_pixel: bool,
	back_dark: bool,
	back_lit: bool,                // b0..b2 are its colours lit from its back: used when the back faces the eye
	b0, b1, b2: maths.Vec3,
	tex: ^Mesh_Group_Tex,
	uv0, uv1, uv2: [2]f32,
	mask: ^Mesh_Group_Tex,    // its painted finish, read at uv0..2, or nil; shaded pixel by pixel then, with n0..n2
	n0, n1, n2: maths.Vec3,   // the corners' normals, only with a mask
	light: ^Mesh_Group_Tex,   // Game light: the mesh's baked lightmap, read at luv0..2; nil otherwise
	bright: ^Mesh_Group_Tex,  // Game light: the texels drawn unlit (read at uv0..2), or nil
	glass_opacity: f32,       // a mesh's see-through group, blended flat at this share; 0 for solid
	luv0, luv1, luv2: [2]f32,
}

MAX_POLY :: 8
TILE :: 32
AMBIENT :: 0.16
// Quake, Quake II and Quake III (one overbright bit) all draw texture x light x 2 on their gamma
// (sRGB) values; on linear values here that is x 2^2.2.
LIGHTMAP_GAIN :: f32(4.5948)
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

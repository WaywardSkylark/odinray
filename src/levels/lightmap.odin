// SPDX-License-Identifier: GPL-2.0-or-later
// A compiled level's baked light, packed into one picture per model: each face's (or Quake III
// surface's) block of light samples goes into the atlas on a shelf, with a one-sample border
// copied from its edge so filtering never reaches a neighbour, and the face's corners get a
// second UV into it. The games' own display rule (light x2) is applied when it is drawn.
package levels

import "core:encoding/base64"
import "core:image"
import "core:image/png"
import "core:math"
import "core:strings"
import "src:scene"

LIGHTMAP_ATLAS_W :: 1024

Lightmap_Atlas :: struct {
	width, height: int,
	pixels: [dynamic]u8,   // RGB, width * height * 3
	shelf_x, shelf_y, shelf_h: int,
	white_x, white_y: int,   // a full-light sample, for faces the compiler gave none
	has_white: bool,
}

lightmap_atlas_destroy :: proc(a: ^Lightmap_Atlas) {
	delete(a.pixels)
	a^ = {}
}

// Put a w x h block of RGB samples into the atlas. Returns where its first sample sits.
lightmap_atlas_add :: proc(a: ^Lightmap_Atlas, w, h: int, rgb: []u8) -> (x, y: int, ok: bool) {
	if w <= 0 || h <= 0 || len(rgb) < w * h * 3 || w + 2 > (a.width if a.width > 0 else LIGHTMAP_ATLAS_W) do return 0, 0, false
	if a.width == 0 do a.width = LIGHTMAP_ATLAS_W
	if a.shelf_x + w + 2 > a.width {
		a.shelf_y += a.shelf_h
		a.shelf_x, a.shelf_h = 0, 0
	}
	bx, by := a.shelf_x, a.shelf_y
	a.shelf_x += w + 2
	a.shelf_h = max(a.shelf_h, h + 2)
	if by + h + 2 > a.height {
		a.height = by + h + 2
		resize(&a.pixels, a.width * a.height * 3)
	}
	for yy in -1 ..= h {
		sy := clamp(yy, 0, h - 1)
		for xx in -1 ..= w {
			sx := clamp(xx, 0, w - 1)
			d := ((by + 1 + yy) * a.width + bx + 1 + xx) * 3
			s := (sy * w + sx) * 3
			a.pixels[d], a.pixels[d + 1], a.pixels[d + 2] = rgb[s], rgb[s + 1], rgb[s + 2]
		}
	}
	return bx + 1, by + 1, true
}

// Set a 1 x 1 block placed at (x, y), its border included, to one colour.
lightmap_atlas_fill :: proc(a: ^Lightmap_Atlas, x, y: int, rgb: [3]u8) {
	for yy in y - 1 ..= y + 1 do for xx in x - 1 ..= x + 1 {
		if xx < 0 || yy < 0 || xx >= a.width || yy >= a.height do continue
		d := (yy * a.width + xx) * 3
		a.pixels[d], a.pixels[d + 1], a.pixels[d + 2] = rgb[0], rgb[1], rgb[2]
	}
}

// Where sample (sx, sy) of a block placed at (x, y) is, in atlas pixels (sample centres at whole
// sample coordinates). Corners keep pixels while the atlas grows; build_imported_meshes divides
// by its final size.
lightmap_atlas_px :: proc(x, y: int, sx, sy: f32) -> [2]f32 {
	return {f32(x) + sx + 0.5, f32(y) + sy + 0.5}
}

// The UV of one sample of full light, for faces without baked light (Quake draws them unlit at
// full brightness: water, sky, faces the light compiler skipped). Light 128 is full under x2.
lightmap_atlas_white :: proc(a: ^Lightmap_Atlas) -> (x, y: int) {
	if !a.has_white {
		full := [3]u8{128, 128, 128}
		a.white_x, a.white_y, _ = lightmap_atlas_add(a, 1, 1, full[:])
		a.has_white = true
	}
	return a.white_x, a.white_y
}

// The atlas as a PNG data URI (caller owns it), or "" when it holds nothing.
lightmap_atlas_uri :: proc(a: ^Lightmap_Atlas) -> string {
	if a.width <= 0 || a.height <= 0 do return ""
	pix := make([dynamic]u8, a.width * a.height * 4, context.allocator)
	defer delete(pix)
	for i in 0 ..< a.width * a.height {
		pix[i * 4], pix[i * 4 + 1], pix[i * 4 + 2], pix[i * 4 + 3] = a.pixels[i * 3], a.pixels[i * 3 + 1], a.pixels[i * 3 + 2], 255
	}
	img := image.Image{width = a.width, height = a.height, channels = 4, depth = 8, pixels = pix}
	png_bytes: [dynamic]u8
	defer delete(png_bytes)
	if png.save_to_buffer(&png_bytes, &img, allocator = context.allocator) != nil do return ""
	b64, berr := base64.encode(png_bytes[:], base64.ENC_TABLE, context.allocator)
	defer delete(b64)
	if berr != nil do return ""
	return strings.concatenate({"data:image/png;base64,", b64})
}

// Light for a game's own lightmaps ---------------------------------------------------------

// Gives each point its light: one colour per point, linear, what a white matte surface there
// would show. False stops the bake.
Lightmap_Bake_Proc :: #type proc(user: rawptr, points, normals: []scene.Vec3, out: []scene.Vec3) -> bool

// What metal has around it: the light that comes from each direction (unit vectors) to the middle of
// a metal thing, and how far it comes, -1 from the sky. False when nothing is metal or the bake stops.
Metal_Look_Proc :: #type proc(user: rawptr, dirs: []scene.Vec3, light: []scene.Vec3, far: []f32) -> (eye: scene.Vec3, ok: bool)

Lightmap_Baker :: struct {
	bake: Lightmap_Bake_Proc,
	user: rawptr,
	look: Metal_Look_Proc,   // may be nil
}

// How a baked colour is stored. The engine doubles lightmap values (its overbright shift), and a
// texture is already in sRGB, so storing half the sRGB of the light makes texture x lightmap x 2
// come out as the sRGB of colour x light: odinray's own picture. Light brighter than the byte can
// hold is scaled down as a whole, keeping its colour, as q3map2 does. share: one over what the engine
// multiplies by, for one that doesn't double.
lightmap_rgb :: proc(c: scene.Vec3, share := f32(0.5)) -> [3]u8 {
	enc :: proc(v, share: f32) -> f32 {
		c := max(v, 0)
		s := c * 12.92 if c <= 0.0031308 else 1.055 * math.pow(c, 1 / 2.4) - 0.055
		return s * share * 255
	}
	v := [3]f32{enc(c.x, share), enc(c.y, share), enc(c.z, share)}
	top := max(v[0], v[1], v[2])
	if top > 255 do v *= 255 / top
	return {u8(v[0] + 0.5), u8(v[1] + 0.5), u8(v[2] + 0.5)}
}

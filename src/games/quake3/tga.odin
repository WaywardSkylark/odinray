// SPDX-License-Identifier: GPL-2.0-or-later
// Palette-free 24-bit TGA generation for Quake III level textures and skybox faces.
package quake3

import "core:image"
import "core:image/tga"
import "src:maths"
import "src:scene"
import "src:levels"

TGA_DEFAULT_SIZE :: 64
Q3_TILES :: levels.Tile_Rule{max = 1024, powers = true}

tga_max_size :: 4096

// Clamp requested dimensions so the allocation always has at least one pixel and stays bounded.
tga_dim :: proc(value: int) -> int {
	return clamp(value, 1, tga_max_size)
}

// Encode RGB rows (top row first) as an uncompressed 24-bit TGA; caller deletes the result.
@(private)
encode_tga :: proc(rgb: [dynamic]u8, w, h: int) -> []u8 {
	return encode_tga_of(rgb, w, h, 3)
}

// A picture (RGBA rows, top first) as a TGA the game reads, 32-bit only if something in it is see-through; caller
// deletes the result.
picture_tga :: proc(rgba: []u8, w, h: int) -> []u8 {
	clear_ := false
	for i := 3; i < len(rgba); i += 4 do if rgba[i] != 255 do clear_ = true
	n := 4 if clear_ else 3
	pixels := make([dynamic]u8, 0, w * h * n)
	for i := 0; i < len(rgba); i += 4 do append(&pixels, ..rgba[i:][:n])
	return encode_tga_of(pixels, w, h, n)
}

@(private = "file")
encode_tga_of :: proc(pixels: [dynamic]u8, w, h, channels: int) -> []u8 {
	img := image.Image{width = w, height = h, channels = channels, depth = 8, pixels = pixels}
	defer delete(pixels)
	out: [dynamic]u8
	if tga.save_to_buffer(&out, &img) != nil {
		delete(out)
		return nil
	}
	// core:image/tga writes rows top first and says so in the header; ioquake3 ignores that flag
	// and would draw the picture upside down. Store rows bottom first, the TGA default.
	HEADER :: 18
	row := w * channels
	if len(out) == HEADER + row * h {
		for y in 0 ..< h / 2 {
			top := out[HEADER + y * row:][:row]
			bottom := out[HEADER + (h - 1 - y) * row:][:row]
			for i in 0 ..< row do top[i], bottom[i] = bottom[i], top[i]
		}
		out[17] &~= 0x20
	}
	return out[:]
}

@(private)
srgb_bytes :: proc(c: scene.Vec3) -> [3]u8 {
	return {u8(maths.to_srgb8(c.x)), u8(maths.to_srgb8(c.y)), u8(maths.to_srgb8(c.z))}
}

// Uncompressed 24-bit TGA filled with one linear colour; caller deletes the returned slice.
build_solid_tga :: proc(color: scene.Vec3, width := TGA_DEFAULT_SIZE, height := TGA_DEFAULT_SIZE) -> []u8 {
	w := tga_dim(width)
	h := tga_dim(height)
	rgb := make([dynamic]u8, 0, w * h * 3)
	px := srgb_bytes(color)
	for _ in 0 ..< w * h do append(&rgb, px[0], px[1], px[2])
	return encode_tga(rgb, w, h)
}

// Uncompressed 24-bit TGA of a material's picture, pattern or flat colour, in true colour.
build_material_tga :: proc(m: levels.Material) -> []u8 {
	if !levels.patterned(m) do return build_solid_tga(m.color)
	size := levels.tile_size(m, Q3_TILES)
	tile := levels.render_material_tile(m, size)
	defer delete(tile)
	rgb := make([dynamic]u8, 0, size.x * size.y * 3)
	for i in 0 ..< size.x * size.y do append(&rgb, tile[i * 4 + 0], tile[i * 4 + 1], tile[i * 4 + 2])
	return encode_tga(rgb, size.x, size.y)
}

// A small self-contained reflection map: low sky above, a horizon band, dark ground below.
// The colours follow the scene's sky but are normalized to the faint metal sheen level; the
// shader also tints them by the material colour, so metal stays its own colour.
build_env_tga :: proc(top, horizon: scene.Vec3, width := TGA_DEFAULT_SIZE, height := TGA_DEFAULT_SIZE) -> []u8 {
	w := tga_dim(width)
	h := tga_dim(height)
	src_top := scene.Vec3{max(top.x, 0), max(top.y, 0), max(top.z, 0)}
	src_horizon := scene.Vec3{max(horizon.x, 0), max(horizon.y, 0), max(horizon.z, 0)}
	peak := max(src_top.x, max(src_top.y, max(src_top.z, max(src_horizon.x, max(src_horizon.y, src_horizon.z)))))
	if peak <= 1e-6 {
		src_top = {1, 1, 1}
		src_horizon = {1, 1, 1}
		peak = 1
	}
	scale := METAL_ENV_MAX / peak
	env_top := src_top * scale
	env_horizon := src_horizon * scale
	ground := scene.Vec3{METAL_ENV_GROUND, METAL_ENV_GROUND, METAL_ENV_GROUND * 1.1}
	rgb := make([dynamic]u8, 0, w * h * 3)
	for y in 0 ..< h {
		t := f32(y) / f32(h - 1) if h > 1 else 0
		c: scene.Vec3
		if t < 0.5 {
			c = env_top + (env_horizon - env_top) * (t / 0.5)
		} else {
			c = env_horizon + (ground - env_horizon) * ((t - 0.5) / 0.5)
		}
		c = {min(c.x, METAL_ENV_MAX), min(c.y, METAL_ENV_MAX), min(c.z, METAL_ENV_MAX)}
		px := srgb_bytes(c)
		for _ in 0 ..< w do append(&rgb, px[0], px[1], px[2])
	}
	return encode_tga(rgb, w, h)
}

// Uncompressed 24-bit TGA with a linear vertical gradient from top (row 0) to bottom.
// Caller deletes the returned slice.
build_gradient_tga :: proc(top, bottom: scene.Vec3, width := TGA_DEFAULT_SIZE, height := TGA_DEFAULT_SIZE) -> []u8 {
	w := tga_dim(width)
	h := tga_dim(height)
	rgb := make([dynamic]u8, 0, w * h * 3)
	for y in 0 ..< h {
		t := f32(y) / f32(h - 1) if h > 1 else 0
		px := srgb_bytes(top + (bottom - top) * t)
		for _ in 0 ..< w do append(&rgb, px[0], px[1], px[2])
	}
	return encode_tga(rgb, w, h)
}

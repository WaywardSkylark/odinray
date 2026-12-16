// SPDX-License-Identifier: GPL-2.0-or-later
// Palette-free 24-bit TGA generation for Quake III level textures and skybox faces.
package quake3

import "src:maths"
import "src:scene"

TGA_DEFAULT_SIZE :: 64

tga_header_size :: 18
tga_max_size :: 4096

// Clamp requested dimensions so the allocation always has at least one pixel and stays bounded.
tga_dim :: proc(value: int) -> int {
	return clamp(value, 1, tga_max_size)
}

// Write an uncompressed true-colour TGA header with a top-left image origin.
tga_write_header :: proc(out: []u8, width, height: int) {
	out[0] = 0    // image ID length
	out[1] = 0    // colour map type
	out[2] = 2    // image type: uncompressed true-colour
	out[3] = 0    // colour map spec: first entry
	out[4] = 0
	out[5] = 0    // colour map spec: length
	out[6] = 0
	out[7] = 0    // colour map spec: entry size
	out[8] = 0    // x origin
	out[9] = 0
	out[10] = 0   // y origin
	out[11] = 0
	out[12] = u8(width)
	out[13] = u8(width >> 8)
	out[14] = u8(height)
	out[15] = u8(height >> 8)
	out[16] = 24  // pixel depth
	out[17] = 0x20 // image descriptor: top-left origin
}

tga_write_pixel :: proc(out: []u8, at: int, r, g, b: u8) {
	out[at] = b
	out[at + 1] = g
	out[at + 2] = r
}

// Uncompressed 24-bit TGA filled with one linear colour; caller deletes the returned slice.
build_solid_tga :: proc(color: scene.Vec3, width := TGA_DEFAULT_SIZE, height := TGA_DEFAULT_SIZE) -> []u8 {
	w := tga_dim(width)
	h := tga_dim(height)
	out := make([]u8, tga_header_size + w * h * 3, context.allocator)
	tga_write_header(out, w, h)
	r := u8(maths.to_srgb8(color.x))
	g := u8(maths.to_srgb8(color.y))
	b := u8(maths.to_srgb8(color.z))
	for i in 0 ..< w * h {
		tga_write_pixel(out, tga_header_size + i * 3, r, g, b)
	}
	return out
}

// Uncompressed 24-bit TGA with a linear vertical gradient from top (row 0) to bottom.
// Caller deletes the returned slice.
build_gradient_tga :: proc(top, bottom: scene.Vec3, width := TGA_DEFAULT_SIZE, height := TGA_DEFAULT_SIZE) -> []u8 {
	w := tga_dim(width)
	h := tga_dim(height)
	out := make([]u8, tga_header_size + w * h * 3, context.allocator)
	tga_write_header(out, w, h)
	for y in 0 ..< h {
		t := f32(0)
		if h > 1 do t = f32(y) / f32(h - 1)
		c := scene.Vec3{
			top.x + (bottom.x - top.x) * t,
			top.y + (bottom.y - top.y) * t,
			top.z + (bottom.z - top.z) * t,
		}
		r := u8(maths.to_srgb8(c.x))
		g := u8(maths.to_srgb8(c.y))
		b := u8(maths.to_srgb8(c.z))
		row := tga_header_size + y * w * 3
		for x in 0 ..< w {
			tga_write_pixel(out, row + x * 3, r, g, b)
		}
	}
	return out
}

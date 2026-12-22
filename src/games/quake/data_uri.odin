// SPDX-License-Identifier: GPL-2.0-or-later
// Shared data-URI image helpers for textures decoded from game archives (WAD, PAK, PK3).
package quake

import "core:encoding/base64"
import "core:image"
import "core:image/png"
import "core:strings"

// Base64 data URI for raw image file bytes (TGA, PNG, JPEG...) or a PNG buffer. Caller deletes it.
bytes_to_data_uri :: proc(data: []u8, mime: string) -> string {
	if len(data) == 0 do return ""
	b64, err := base64.encode(data, base64.ENC_TABLE, context.allocator)
	if err != nil {
		delete(b64)
		return ""
	}
	defer delete(b64)
	return strings.concatenate({"data:", mime, ";base64,", b64})
}

// Encode RGBA8 pixels as a PNG data URI; caller deletes it.
rgba_to_data_uri :: proc(width, height: int, rgba: []u8) -> string {
	if width <= 0 || height <= 0 || len(rgba) < width * height * 4 do return ""
	pix := make([dynamic]u8, len(rgba), context.allocator)
	defer delete(pix)
	copy(pix[:], rgba)
	img := image.Image{width = width, height = height, channels = 4, depth = 8, pixels = pix}
	png_bytes: [dynamic]u8
	// a map brings in tens of millions of pixels: the quick setting is about 3 times as fast, for 11% more bytes
	if png.save_to_buffer(&png_bytes, &img, level = .Fastest, filter = .Sub, allocator = context.allocator) != nil {
		delete(png_bytes)
		return ""
	}
	defer delete(png_bytes)
	return bytes_to_data_uri(png_bytes[:], "image/png")
}

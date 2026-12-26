// SPDX-License-Identifier: GPL-2.0-or-later
package texture

import "core:image"
import "core:image/tga"

// Rows of 3 or 4 bytes a pixel, top first, as an uncompressed TGA; caller deletes the result, nil when it can't be made.
tga_bytes :: proc(pixels: []u8, w, h, channels: int) -> []u8 {
	img := image.Image{width = w, height = h, channels = channels, depth = 8}
	img.pixels = make([dynamic]u8, len(pixels))
	defer delete(img.pixels)
	copy(img.pixels[:], pixels)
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

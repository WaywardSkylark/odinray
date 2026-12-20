// SPDX-License-Identifier: GPL-2.0-or-later
// Turn the pixel formats Unreal textures are stored in into plain RGBA8: 8-bit with a palette,
// the three S3TC block formats (DXT1, DXT3, DXT5) and raw 32-bit.
package unreal

// Texture formats as numbered in the Format property of both engines.
Texture_Format :: enum u8 {
	P8    = 0,
	DXT1  = 3,
	RGB8  = 4,
	RGBA8 = 5,
	DXT3  = 7,
	DXT5  = 8,
	L8    = 9,
}

// How many bytes one picture of this format and size takes, or 0 for a format not read.
format_bytes :: proc(format: Texture_Format, w, h: int) -> int {
	blocks := ((w + 3) / 4) * ((h + 3) / 4)
	#partial switch format {
	case .P8, .L8:      return w * h
	case .DXT1:         return blocks * 8
	case .DXT3, .DXT5:  return blocks * 16
	case .RGB8:         return w * h * 3
	case .RGBA8:        return w * h * 4
	}
	return 0
}

@(private)
rgb565 :: proc(c: u16) -> [4]u8 {
	r := u32(c >> 11) & 31
	g := u32(c >> 5) & 63
	b := u32(c) & 31
	return {u8((r * 255 + 15) / 31), u8((g * 255 + 31) / 63), u8((b * 255 + 15) / 31), 255}
}

// The 4 x 4 colours of one S3TC colour block (8 bytes). With punch_through, a block whose first
// colour is not the larger one has a see-through fourth colour (DXT1 only).
@(private)
dxt_colours :: proc(b: []u8, punch_through: bool) -> (out: [16][4]u8) {
	c0 := u16(b[0]) | u16(b[1]) << 8
	c1 := u16(b[2]) | u16(b[3]) << 8
	pal: [4][4]u8
	pal[0] = rgb565(c0)
	pal[1] = rgb565(c1)
	if c0 > c1 || !punch_through {
		for k in 0 ..< 3 {
			pal[2][k] = u8((2 * u32(pal[0][k]) + u32(pal[1][k]) + 1) / 3)
			pal[3][k] = u8((u32(pal[0][k]) + 2 * u32(pal[1][k]) + 1) / 3)
		}
		pal[2][3], pal[3][3] = 255, 255
	} else {
		for k in 0 ..< 3 do pal[2][k] = u8((u32(pal[0][k]) + u32(pal[1][k])) / 2)
		pal[2][3] = 255
		pal[3] = {0, 0, 0, 0}
	}
	bits := u32(b[4]) | u32(b[5]) << 8 | u32(b[6]) << 16 | u32(b[7]) << 24
	for i in 0 ..< 16 do out[i] = pal[(bits >> uint(i * 2)) & 3]
	return
}

// Decode one stored picture to RGBA8 (temp allocator). nil when the format is not read or the
// bytes are too few. palette holds 256 RGBA colours for P8.
decode_pixels :: proc(format: Texture_Format, w, h: int, src: []u8, palette: []u8 = nil) -> []u8 {
	need := format_bytes(format, w, h)
	if w <= 0 || h <= 0 || w > 8192 || h > 8192 || need == 0 || len(src) < need do return nil
	out := make([]u8, w * h * 4, context.temp_allocator)
	#partial switch format {
	case .P8:
		if len(palette) < 256 * 4 do return nil
		for i in 0 ..< w * h {
			c := int(src[i]) * 4
			out[i * 4 + 0] = palette[c + 0]
			out[i * 4 + 1] = palette[c + 1]
			out[i * 4 + 2] = palette[c + 2]
			out[i * 4 + 3] = 255
		}
	case .L8:
		for i in 0 ..< w * h {
			out[i * 4 + 0], out[i * 4 + 1], out[i * 4 + 2], out[i * 4 + 3] = src[i], src[i], src[i], 255
		}
	case .RGB8:
		for i in 0 ..< w * h {
			out[i * 4 + 0], out[i * 4 + 1], out[i * 4 + 2], out[i * 4 + 3] = src[i * 3 + 2], src[i * 3 + 1], src[i * 3], 255
		}
	case .RGBA8:
		// stored blue first
		for i in 0 ..< w * h {
			out[i * 4 + 0], out[i * 4 + 1], out[i * 4 + 2], out[i * 4 + 3] = src[i * 4 + 2], src[i * 4 + 1], src[i * 4], src[i * 4 + 3]
		}
	case .DXT1, .DXT3, .DXT5:
		step := 8 if format == .DXT1 else 16
		at := 0
		for by := 0; by < h; by += 4 {
			for bx := 0; bx < w; bx += 4 {
				block := src[at:][:step]
				at += step
				alpha: [16]u8
				for &a in alpha do a = 255
				colour := block
				if format == .DXT3 {
					for i in 0 ..< 16 do alpha[i] = (block[i / 2] >> uint((i & 1) * 4) & 15) * 17
					colour = block[8:]
				} else if format == .DXT5 {
					a0, a1 := u32(block[0]), u32(block[1])
					ramp: [8]u8
					ramp[0], ramp[1] = u8(a0), u8(a1)
					if a0 > a1 {
						for k in 1 ..< 7 do ramp[k + 1] = u8(((7 - u32(k)) * a0 + u32(k) * a1 + 3) / 7)
					} else {
						for k in 1 ..< 5 do ramp[k + 1] = u8(((5 - u32(k)) * a0 + u32(k) * a1 + 2) / 5)
						ramp[6], ramp[7] = 0, 255
					}
					bits := u64(0)
					for k in 0 ..< 6 do bits |= u64(block[2 + k]) << uint(k * 8)
					for i in 0 ..< 16 do alpha[i] = ramp[(bits >> uint(i * 3)) & 7]
					colour = block[8:]
				}
				cols := dxt_colours(colour, format == .DXT1)
				for i in 0 ..< 16 {
					x, y := bx + i % 4, by + i / 4
					if x >= w || y >= h do continue
					c := cols[i]
					if format != .DXT1 do c[3] = alpha[i]
					o := (y * w + x) * 4
					out[o], out[o + 1], out[o + 2], out[o + 3] = c[0], c[1], c[2], c[3]
				}
			}
		}
	}
	return out
}

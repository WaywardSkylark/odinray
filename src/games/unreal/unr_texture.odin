// SPDX-License-Identifier: GPL-2.0-or-later
// A picture as a texture of the map's own package (MyLevel), laid out as the game's maps keep
// theirs: 8-bit, with its own Palette, and each mip size down to 1x1.
package unreal

import "core:fmt"

// The picture (size x size RGBA, size a power of two) as a Texture export; returns it.
@(private)
unr_texture :: proc(w: ^Package_Writer, name: string, size: int, rgba: []u8, alpha := false) -> int {
	assert(size > 0 && size & (size - 1) == 0 && len(rgba) == size * size * 4)
	// Each mip halves the one before it, each texel the mean of four.
	mips := make([dynamic][]u8, 0, 12, context.temp_allocator)
	append(&mips, rgba)
	for s := size / 2; s >= 1; s /= 2 {
		prev, out := mips[len(mips) - 1], make([]u8, s * s * 4, context.temp_allocator)
		for y in 0 ..< s do for x in 0 ..< s do for c in 0 ..< 4 {
			sum := 0
			for d in ([4][2]int{{0, 0}, {1, 0}, {0, 1}, {1, 1}}) do sum += int(prev[((2 * y + d.y) * 2 * s + 2 * x + d.x) * 4 + c])
			out[(y * s + x) * 4 + c] = u8((sum + 2) / 4)
		}
		append(&mips, out)
	}
	// The palette: every colour, or with fewer bits per channel until 256 are enough.
	shift: uint
	slot: map[u32]int
	palette := make([dynamic][4]u8, 0, 256, context.temp_allocator)
	for !alpha {
		slot = make(map[u32]int, 256, context.temp_allocator)
		clear(&palette)
		for m in mips do for i := 0; i < len(m) && len(palette) <= 256; i += 4 {
			key := u32(m[i] >> shift) | u32(m[i + 1] >> shift) << 8 | u32(m[i + 2] >> shift) << 16
			if key in slot do continue
			slot[key] = len(palette)
			append(&palette, [4]u8{m[i], m[i + 1], m[i + 2], 255})
		}
		if len(palette) <= 256 do break
		shift += 1
	}

	pal := 0
	if !alpha {
		pal = pw_export(w, pw_class(w, "Engine", "Palette"), fmt.tprintf("%sPal", name), RF_LOAD_ALL | RF_PUBLIC | RF_STANDALONE)
		o := pw_data(w, pal)
		put_end(w, o)
		w_index(o, 256)
		for i in 0 ..< 256 {
			c := palette[i] if i < len(palette) else [4]u8{0, 0, 0, 255}
			for b in c do w_u8(o, b)
		}
	}

	tex := pw_export(w, pw_class(w, "Engine", "Texture"), name, RF_LOAD_ALL | RF_PUBLIC | RF_STANDALONE)
	o := pw_data(w, tex)
	bits := 0
	for 1 << uint(bits) < size do bits += 1
	if alpha {
		put_bool(w, o, "bAlphaTexture", true)
		put_byte(w, o, "Format", int(Texture_Format.RGBA8))
	} else {
		put_object(w, o, "Palette", pal)
	}
	put_byte(w, o, "UBits", bits)
	put_byte(w, o, "VBits", bits)
	put_int(w, o, "USize", size)
	put_int(w, o, "VSize", size)
	put_int(w, o, "UClamp", size)
	put_int(w, o, "VClamp", size)
	mean := mips[len(mips) - 1]
	prop_head(w, o, "MipZero", .Struct, 4, "Color")
	for c in 0 ..< 3 do w_u8(o, mean[c])
	w_u8(o, 0)
	put_end(w, o)
	w_index(o, len(mips))
	s := size
	for m in mips {
		n := s * s * (4 if alpha else 1)
		// where this mip's bytes end: the game skips to it without reading them
		append(&w.exports[tex - 1].fixups, len(o))
		w_u32(o, u32(len(o) + 4 + index_size(n) + n))
		w_index(o, n)
		if alpha do for i := 0; i < n; i += 4 do append(o, m[i + 2], m[i + 1], m[i], m[i + 3])   // blue first
		else do for i in 0 ..< n {
			k := u32(m[i * 4] >> shift) | u32(m[i * 4 + 1] >> shift) << 8 | u32(m[i * 4 + 2] >> shift) << 16
			w_u8(o, u8(slot[k]))
		}
		w_i32(o, s)
		w_i32(o, s)
		w_u8(o, u8(bits))
		w_u8(o, u8(bits))
		s /= 2
		bits = max(bits - 1, 0)
	}
	return tex
}

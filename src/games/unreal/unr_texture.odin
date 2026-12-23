// SPDX-License-Identifier: GPL-2.0-or-later
// A picture as a texture of the map's own package (MyLevel), laid out as the game's maps keep
// theirs: 8-bit, with its own Palette, and each mip size down to 1x1. UT2004 takes a bigger one as
// DXT1, as most of its own are: 256 colours are few for one.
package unreal

import "core:fmt"
import "core:slice"
import "src:levels"

// The picture (RGBA, each side a power of two) as a Texture export; returns it.
@(private)
unr_texture :: proc(w: ^Package_Writer, name: string, size: [2]int, rgba: []u8, alpha := false) -> int {
	assert(size.x > 0 && size.y > 0 && size.x & (size.x - 1) == 0 && size.y & (size.y - 1) == 0 && len(rgba) == size.x * size.y * 4)
	format := Texture_Format.P8
	if alpha do format = .RGBA8
	else if w.ue2 && max(size.x, size.y) > levels.MATERIAL_TILE_SIZE do format = .DXT1
	// Each mip halves the one before it, each texel the mean of four.
	mips := make([dynamic][]u8, 0, 12, context.temp_allocator)
	append(&mips, rgba)
	for s := size; s != 1; {
		big := s
		s = {max(s.x / 2, 1), max(s.y / 2, 1)}
		prev, out := mips[len(mips) - 1], make([]u8, s.x * s.y * 4, context.temp_allocator)
		for y in 0 ..< s.y do for x in 0 ..< s.x do for c in 0 ..< 4 {
			sum := 0
			for d in ([4][2]int{{0, 0}, {1, 0}, {0, 1}, {1, 1}}) do sum += int(prev[(min(2 * y + d.y, big.y - 1) * big.x + min(2 * x + d.x, big.x - 1)) * 4 + c])
			out[(y * s.x + x) * 4 + c] = u8((sum + 2) / 4)
		}
		append(&mips, out)
	}
	palette: [][4]u8
	slot: map[u32]u8
	if format == .P8 do palette, slot = palette_of(mips[:])

	pal := 0
	if format == .P8 {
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
	bits: [2]int
	for &n, k in bits do for 1 << uint(n) < size[k] do n += 1
	if alpha do put_bool(w, o, "bAlphaTexture", true)
	if format == .P8 do put_object(w, o, "Palette", pal)
	else do put_byte(w, o, "Format", int(format))
	put_byte(w, o, "UBits", bits.x)
	put_byte(w, o, "VBits", bits.y)
	put_int(w, o, "USize", size.x)
	put_int(w, o, "VSize", size.y)
	put_int(w, o, "UClamp", size.x)
	put_int(w, o, "VClamp", size.y)
	mean := mips[len(mips) - 1]
	prop_head(w, o, "MipZero", .Struct, 4, "Color")
	for c in 0 ..< 3 do w_u8(o, mean[c])
	w_u8(o, 0)
	put_end(w, o)
	w_index(o, len(mips))
	s := size
	for m in mips {
		bytes := make([dynamic]u8, 0, len(m), context.temp_allocator)
		#partial switch format {
		case .RGBA8: for i := 0; i < len(m); i += 4 do append(&bytes, m[i + 2], m[i + 1], m[i], m[i + 3])   // blue first
		case .DXT1:  append(&bytes, ..dxt1_encode(m, s.x, s.y, 4))
		case:        for i := 0; i < len(m); i += 4 do append(&bytes, slot[color_key(m[i:])])
		}
		// where this mip's bytes end: the game skips to it without reading them
		append(&w.exports[tex - 1].fixups, len(o))
		w_u32(o, u32(len(o) + 4 + index_size(len(bytes)) + len(bytes)))
		w_index(o, len(bytes))
		append(o, ..bytes[:])
		w_i32(o, s.x)
		w_i32(o, s.y)
		w_u8(o, u8(bits.x))
		w_u8(o, u8(bits.y))
		for k in 0 ..< 2 do s[k], bits[k] = max(s[k] / 2, 1), max(bits[k] - 1, 0)
	}
	return tex
}

@(private = "file")
color_key :: proc(c: []u8) -> u32 { return u32(c[0]) | u32(c[1]) << 8 | u32(c[2]) << 16 }

// At most 256 colours for a picture, and which one each of its own gets: its own when they are few
// enough, else the means of groups, made by halving the one whose colours are the most spread out.
@(private = "file")
palette_of :: proc(mips: [][]u8) -> (palette: [][4]u8, slot: map[u32]u8) {
	Color :: struct { c: [3]u8, count: int }
	colors := make([dynamic]Color, 0, 1024, context.temp_allocator)
	at := make(map[u32]int, 1024, context.temp_allocator)
	for m in mips do for i := 0; i < len(m); i += 4 {
		key := color_key(m[i:])
		if k, seen := at[key]; seen {
			colors[k].count += 1
			continue
		}
		at[key] = len(colors)
		append(&colors, Color{{m[i], m[i + 1], m[i + 2]}, 1})
	}
	Group :: struct { colors: []Color, axis, spread: int }   // spread: how far apart they are, for how many texels
	group :: proc(colors: []Color) -> (g: Group) {
		lo, hi := colors[0].c, colors[0].c
		count := 0
		for e in colors {
			for k in 0 ..< 3 do lo[k], hi[k] = min(lo[k], e.c[k]), max(hi[k], e.c[k])
			count += e.count
		}
		for k in 0 ..< 3 do if hi[k] - lo[k] > hi[g.axis] - lo[g.axis] do g.axis = k
		wide := int(hi[g.axis] - lo[g.axis])
		return {colors, g.axis, wide * wide * count}
	}
	groups := make([dynamic]Group, 0, 256, context.temp_allocator)
	if len(colors) <= 256 do for i in 0 ..< len(colors) do append(&groups, Group{colors = colors[i:][:1]})
	else do append(&groups, group(colors[:]))
	for len(colors) > 256 && len(groups) < 256 {
		worst := 0
		for g, i in groups do if g.spread > groups[worst].spread do worst = i
		g := groups[worst]
		context.user_index = g.axis
		slice.stable_sort_by(g.colors, proc(a, b: Color) -> bool { return a.c[context.user_index] < b.c[context.user_index] })
		all, half, cut := 0, 0, 0
		for e in g.colors do all += e.count
		for cut < len(g.colors) - 1 && (cut == 0 || half + g.colors[cut].count <= all / 2) {
			half += g.colors[cut].count
			cut += 1
		}
		groups[worst] = group(g.colors[:cut])
		append(&groups, group(g.colors[cut:]))
	}
	palette = make([][4]u8, len(groups), context.temp_allocator)
	slot = make(map[u32]u8, len(colors), context.temp_allocator)
	for g, i in groups {
		sum: [3]int
		count := 0
		for &e in g.colors {
			for k in 0 ..< 3 do sum[k] += int(e.c[k]) * e.count
			count += e.count
			slot[color_key(e.c[:])] = u8(i)
		}
		for k in 0 ..< 3 do palette[i][k] = u8((sum[k] + count / 2) / count)
		palette[i][3] = 255
	}
	return
}

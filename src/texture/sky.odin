// SPDX-License-Identifier: GPL-2.0-or-later
// Pictures for the sky: one tiled over it, one wide picture all the way round, or six sides of a box.
// The view, the raytracer and the level exports all look the sky up here, so it is the same picture,
// the same way round, in each of them.
package texture

import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strings"
import "src:maths"
import "src:scene"

// The sides as Quake II and III name them, seen from the middle: Rt is where x grows, Bk where z
// falls (straight ahead of a new camera), Lf and Ft are across from those.
Sky_Side :: enum { Rt, Bk, Lf, Ft, Up, Dn }

// A sky's pictures. sky_open's are the cache's own; sky_copy's belong to the copy.
Sky_Picture :: struct {
	on:      bool,
	kind:    scene.Sky_Kind,
	sides:   [Sky_Side]Texture,   // the box's; the other kinds have one picture, in .Rt
	quarter: bool,                // see Side_Names
	made:    []u8,                // pixels put together here
	turn:    [2]f32,              // cosine and sine
	light:   f32,
}

// How a box's six files are told apart: by what their names end in. In the games' names bk has rt on
// its right hand; in the others that side is pz or front, so those stand a quarter turn on.
@(private)
Side_Names :: struct { names: [Sky_Side]string, quarter: bool }
@(private, rodata)
SIDE_NAMES := [?]Side_Names{
	{{.Rt = "rt", .Bk = "bk", .Lf = "lf", .Ft = "ft", .Up = "up", .Dn = "dn"}, false},
	{{.Rt = "pz", .Bk = "nx", .Lf = "nz", .Ft = "px", .Up = "py", .Dn = "ny"}, true},
	{{.Rt = "posz", .Bk = "negx", .Lf = "negz", .Ft = "posx", .Up = "posy", .Dn = "negy"}, true},
	{{.Rt = "front", .Bk = "left", .Lf = "back", .Ft = "right", .Up = "top", .Dn = "bottom"}, true},
	{{.Rt = "front", .Bk = "left", .Lf = "back", .Ft = "right", .Up = "up", .Dn = "down"}, true},
}
BOX_SIDES_MIN :: 4   // files that belong together before a picture is taken for a box by itself

Sky_Box :: struct {
	sides:   [Sky_Side]^Texture,
	files:   [Sky_Side]string,   // each side's file, there or not (temp memory)
	quarter: bool,
	found:   int,
}

// The name without the side it ends in: "env/hills_" of env/hills_rt.tga.
sky_side_of :: proc(name: string, row := 0) -> (side: Sky_Side, before, ending: string, ok: bool) {
	dot := strings.last_index_byte(name, '.')
	if dot < 0 || strings.last_index_any(name, "/\\#;") > dot do return
	stem := name[:dot]
	names := SIDE_NAMES[row].names
	for n, s in names do if len(stem) >= len(n) && strings.equal_fold(stem[len(stem) - len(n):], n) {
		return s, stem[:len(stem) - len(n)], name[dot:], true
	}
	return
}

// The box that a file is one side of: the way of naming that finds the most of its files.
sky_box :: proc(name: string) -> (box: Sky_Box) {
	for names, row in SIDE_NAMES {
		own, before, ending := sky_side_of(name, row) or_continue
		// The other names are spelled as this one is: RT, Rt or rt.
		first := name[len(before)]
		second := name[len(before) + 1]
		b := Sky_Box{quarter = names.quarter}
		for word, side in names.names {
			word := word
			if second >= 'A' && second <= 'Z' do word = strings.to_upper(word, context.temp_allocator)
			else if first >= 'A' && first <= 'Z' do word = strings.concatenate({strings.to_upper(word[:1], context.temp_allocator), word[1:]}, context.temp_allocator)
			b.files[side] = name if side == own else strings.concatenate({before, word, ending}, context.temp_allocator)
			for e in ([?]string{ending, ".tga", ".png", ".jpg", ".pcx"}) {
				file := strings.concatenate({before, word, e}, context.temp_allocator)
				tex, read, _ := texture_load(name if side == own else file)
				if !read do continue
				b.sides[side] = tex
				b.files[side] = name if side == own else file
				b.found += 1
				break
			}
		}
		if b.found > box.found do box = b
		if box.found == len(Sky_Side) do return
	}
	return
}

// The files of a box that can't be read, by name (temp memory); "" when all are there.
sky_missing :: proc(k: scene.Sky) -> string {
	if k.image_kind != .Box || k.image == "" do return ""
	box := sky_box(k.image)
	names := make([dynamic]string, context.temp_allocator)
	for tex, side in box.sides do if tex == nil && box.files[side] != "" {
		append(&names, box.files[side][strings.last_index_any(box.files[side], "/\\;") + 1:])
	}
	return strings.join(names[:], ", ", context.temp_allocator)
}

// The files the sky's picture is in, there or not (temp memory).
sky_files :: proc(k: scene.Sky) -> []string {
	files := make([dynamic]string, context.temp_allocator)
	if k.image == "" do return nil
	box: Sky_Box
	if k.image_kind == .Box do box = sky_box(k.image)
	if box.found == 0 do append(&files, k.image)
	else do for file in box.files do append(&files, file)
	return files[:]
}

// What a picture most likely is: a side of a box, a wide picture twice as wide as high, or a tile.
sky_kind_of :: proc(name: string) -> scene.Sky_Kind {
	if sky_box(name).found >= BOX_SIDES_MIN do return .Box
	WIDE_MIN :: 512   // a smaller one is an old game's texture
	if tex, ok, _ := texture_load(name); ok && tex.width >= WIDE_MIN && tex.width == tex.height * 2 do return .Wide
	return .Tiles
}

// Whether a picture is one of Quake's own sky textures: two halves, the clouds in front on the left.
sky_is_quake :: proc(name: string, tex: ^Texture) -> bool {
	if !strings.has_prefix(name, GAME_FILE + "q1;") || tex.width != tex.height * 2 do return false
	at := strings.last_index_byte(name, '#')
	return at >= 0 && len(name) >= at + 4 && strings.equal_fold(name[at + 1:][:3], "sky")
}

// A sky's pictures, ready to look up; .on is false when there are none, and then the sky's colours
// stand. A side that is missing has no pixels. sky_close it.
sky_open :: proc(k: scene.Sky, allocator := context.allocator) -> (p: Sky_Picture) {
	if k.image == "" do return
	p.kind = k.image_kind
	turn := math.to_radians(k.image_turn)
	p.turn = {math.cos(turn), math.sin(turn)}
	p.light = k.image_light if k.image_light > 0 else 1
	if k.image_kind == .Box {
		box := sky_box(k.image)
		for tex, side in box.sides do if tex != nil do p.sides[side] = view_of(tex)
		p.quarter, p.on = box.quarter, box.found > 0
		return
	}
	tex, ok, _ := texture_load(k.image)
	if !ok || tex == nil do return
	p.on = true
	p.sides[.Rt] = view_of(tex)
	if k.image_kind != .Tiles || !sky_is_quake(k.image, tex) do return
	// As the game shows it: the clouds in front over the ones behind, and the rows the other way up.
	n := tex.height
	p.made = make([]u8, n * n * 4, allocator)
	for y in 0 ..< n do for x in 0 ..< n {
		front := tex.pixels[(y * tex.width + x) * 4:][:4]
		back := tex.pixels[(y * tex.width + n + x) * 4:][:4]
		from := back if front[0] == 0 && front[1] == 0 && front[2] == 0 else front
		copy(p.made[((n - 1 - y) * n + x) * 4:][:4], from)
	}
	p.sides[.Rt] = {width = n, height = n, pixels = p.made}
	return
}

@(private)
view_of :: proc(tex: ^Texture) -> Texture { return {width = tex.width, height = tex.height, pixels = tex.pixels} }

// The same with pixels of its own, for a render that must not depend on the cache. Free it with
// sky_copy_free, not sky_close.
sky_copy :: proc(p: Sky_Picture) -> Sky_Picture {
	out := p
	out.made = nil
	for &side in out.sides do side.pixels = slice.clone(side.pixels)
	return out
}

sky_copy_free :: proc(p: ^Sky_Picture) {
	for side in p.sides do delete(side.pixels)
	p^ = {}
}

sky_close :: proc(p: ^Sky_Picture, allocator := context.allocator) {
	delete(p.made, allocator)
	p^ = {}
}

// Which picture a direction meets, and where in it.
sky_place :: proc(p: ^Sky_Picture, k: scene.Sky, dir: scene.Vec3) -> (side: Sky_Side, uv: [2]f32) {
	// Turning by 90 brings what was straight ahead to the right.
	d := scene.Vec3{dir.x * p.turn[0] + dir.z * p.turn[1], dir.y, dir.z * p.turn[0] - dir.x * p.turn[1]}
	switch p.kind {
	case .Tiles:
		uv = scene.sky_image_uv(k, d)
	case .Wide:   // its middle straight ahead of a new camera, its edges behind
		l := max(math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z), 1e-6)
		uv = {0.5 + math.atan2(d.x, -d.z) / math.TAU, math.acos(clamp(d.y / l, -1, 1)) / math.PI}
	case .Box:
		q := sky_games_dir(d)
		if p.quarter do q = {q.y, -q.x, q.z}
		return sky_side_at(q)
	}
	return .Rt, uv
}

// The picture's colour in a direction (linear); not ok where it has none.
sky_sample :: proc(p: ^Sky_Picture, k: scene.Sky, dir: scene.Vec3) -> (colour: scene.Vec3, ok: bool) {
	if !p.on do return
	side, uv := sky_place(p, k, dir)
	tex := &p.sides[side]
	if len(tex.pixels) == 0 do return
	if p.kind != .Tiles {   // no wrapping round at an edge
		half := [2]f32{0.5 / f32(tex.width), 0.5 / f32(tex.height)}
		if p.kind == .Box do uv.x = clamp(uv.x, half.x, 1 - half.x)
		uv.y = clamp(uv.y, half.y, 1 - half.y)
	}
	c := sample(tex, uv)
	return scene.Vec3{c[0], c[1], c[2]} * p.light, true
}

// The games' axes: x as here, y ahead, z up.
@(private)
sky_games_dir :: proc(d: scene.Vec3) -> scene.Vec3 { return {d.x, -d.z, d.y} }

// Where a direction in the games' axes meets the box, as Quake II and III lay their skies.
@(private)
sky_side_at :: proc(q: scene.Vec3) -> (side: Sky_Side, uv: [2]f32) {
	a := scene.Vec3{abs(q.x), abs(q.y), abs(q.z)}
	s, t, m: f32
	switch {
	case a.x >= a.y && a.x >= a.z:
		m = a.x
		if q.x > 0 do side, s, t = .Rt, -q.y, q.z
		else do side, s, t = .Lf, q.y, q.z
	case a.y >= a.z:
		m = a.y
		if q.y > 0 do side, s, t = .Bk, q.x, q.z
		else do side, s, t = .Ft, -q.x, q.z
	case:
		m = a.z
		if q.z > 0 do side, s, t = .Up, -q.y, -q.x
		else do side, s, t = .Dn, -q.y, q.x
	}
	m = max(m, 1e-12)
	return side, {0.5 + 0.5 * s / m, 0.5 - 0.5 * t / m}
}

// The direction (odinray's axes) that a point of a side is seen in: sky_side_at the other way.
sky_side_dir :: proc(side: Sky_Side, uv: [2]f32) -> scene.Vec3 {
	s, t := uv.x * 2 - 1, 1 - uv.y * 2
	q: scene.Vec3
	switch side {
	case .Rt: q = {1, -s, t}
	case .Lf: q = {-1, s, t}
	case .Bk: q = {s, 1, t}
	case .Ft: q = {-s, -1, t}
	case .Up: q = {-t, -s, 1}
	case .Dn: q = {t, -s, -1}
	}
	return {q.x, q.z, -q.y}
}

// The sky's colour in a direction, with its own colours where the picture has none.
sky_colour :: proc(p: ^Sky_Picture, k: scene.Sky, dir: scene.Vec3) -> scene.Vec3 {
	if c, ok := sky_sample(p, k, dir); ok do return c
	l := max(math.sqrt(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z), 1e-6)
	return scene.sky_color(k, dir / l)
}

// How large a game's sky sides should be to show the picture as it is: a power of two.
sky_side_size :: proc(p: ^Sky_Picture, most: int) -> int {
	want := p.sides[.Rt].width
	for side in p.sides do want = max(want, side.width)
	if p.kind == .Wide do want /= 4
	if p.kind == .Tiles do want = 512
	size := 64
	for size < want && size * 2 <= most do size *= 2
	return size
}

// One side of a game's sky box as a .tga file (24 bits, bottom row first, as the games read it),
// whatever kind of picture the sky has, with its turn and brightness in it. The caller owns it.
sky_side_tga :: proc(p: ^Sky_Picture, k: scene.Sky, side: Sky_Side, size: int) -> []u8 {
	out := make([]u8, 18 + size * size * 3)
	out[2], out[16] = 2, 24
	out[12], out[13], out[14], out[15] = u8(size), u8(size >> 8), u8(size), u8(size >> 8)
	for y in 0 ..< size do for x in 0 ..< size {
		uv := [2]f32{(f32(x) + 0.5) / f32(size), (f32(y) + 0.5) / f32(size)}
		c := sky_colour(p, k, sky_side_dir(side, uv))
		at := 18 + ((size - 1 - y) * size + x) * 3
		out[at], out[at + 1], out[at + 2] = sky_byte(c.z), sky_byte(c.y), sky_byte(c.x)
	}
	return out
}

@(private)
sky_byte :: proc(c: f32) -> u8 { return u8(maths.to_srgb8(c)) }

// Write the six sides into dir as STEMrt.tga, STEMbk.tga and so on; which one could not be, or "".
sky_write_sides :: proc(k: scene.Sky, dir, stem: string, most: int) -> (failed: string) {
	p := sky_open(k)
	defer sky_close(&p)
	size := sky_side_size(&p, most)
	for word, side in SIDE_NAMES[0].names {
		data := sky_side_tga(&p, k, side, size)
		defer delete(data)
		path := fmt.tprintf("%s/%s%s.tga", dir, stem, word)
		if os.write_entire_file(path, data) != nil do return path
	}
	return ""
}

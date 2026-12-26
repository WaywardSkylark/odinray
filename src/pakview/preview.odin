// SPDX-License-Identifier: GPL-2.0-or-later
// What the middle shows of a file: made on any thread, for one size of the space it has.
package pakview

import "base:runtime"
import "core:fmt"
import "core:image"
import "core:mem"
import "core:strings"
import _ "core:image/jpeg"
import _ "core:image/png"
import _ "core:image/tga"
import pak "src:lib/archive"
import "src:lib/bsp/q3bsp"

// Longer texts are cut.
TEXT_MAX :: 256 << 10

Picture :: struct {
	w, h:   int,      // of the file
	alpha:  bool,     // something in it is see-through
	pw, ph: int,      // of pixels, made to fit
	pixels: []u32,    // 0xAARRGGBB
}

Preview :: struct {
	// What it is of.
	pack:   ^Pack,
	member: int,
	box:    [2]int,
	from:   From,

	picture: Picture,      // of a map: its levelshot
	lines:   []string,     // of a text, or a map's numbers
	why:     string,       // why there is nothing to see
	is_map:  bool,
	shape:   Shape,        // of a model
	sound:   Sound,

	// Not for callers.
	arena:   mem.Dynamic_Arena,
	allocator: mem.Allocator,
	archive: ^pak.Archive,
	entry:   int,
	key:     string,
	paints:  Paints,
	checked: int,
	shot:    struct { archive: ^pak.Archive, entry: int, from: From, on: bool },
}

// Nil when `old` still shows this file at this size. Until preview_end nothing is saved.
preview_begin :: proc(s: ^State, ref: Ref, w, h: int, old: ^Preview) -> ^Preview {
	if ref.kind != .File do return nil
	m := ref.pack.members[ref.member]
	is_model := strings.has_suffix(m.key, ".md3")
	// Which picture a model wears is only known after a check.
	if old != nil && (!is_model || old.checked == s.checked_version) && old.pack == ref.pack && old.member == ref.member && old.from == m.from && old.box == {w, h} && old.key == m.key do return nil
	p := new(Preview, s.allocator)
	p.allocator = s.allocator
	mem.dynamic_arena_init(&p.arena, s.allocator, s.allocator)
	p.pack, p.member, p.box = ref.pack, ref.member, {w, h}
	p.archive, p.entry = &ref.pack.archive, m.entry
	// Its own, to outlive a save.
	arena := mem.dynamic_arena_allocator(&p.arena)
	p.key, p.from = strings.clone(m.key, arena), m.from
	p.from.path = strings.clone(m.from.path, arena)
	p.checked = s.checked_version
	if is_model do p.paints = find_paints(s, m.key, arena)
	if strings.has_suffix(m.key, ".bsp") {
		p.is_map = true
		name := m.key[strings.last_index_byte(m.key, '/') + 1:len(m.key) - 4]
		buf: [300]u8
		for end in ([?]string{".jpg", ".tga", ".png"}) do if !p.shot.on {
			key := fmt.bprintf(buf[:], "levelshots/%s%s", name, end)
			for q in s.packs do for n in q.members do if !n.gone && !n.hidden && n.key == key do p.shot = {&q.archive, n.entry, n.from, true}
		}
	}
	s.reading += 1
	return p
}

// On any thread, if the state's allocator allows it.
preview_run :: proc(p: ^Preview) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	context.allocator = p.allocator
	arena := mem.dynamic_arena_allocator(&p.arena)
	kind := kind_of(p.key)
	if kind == .Other {
		p.why = "There is no preview for this kind of file."
		return
	}
	data, err := read_member(p.archive, p.entry, p.from)
	if f, bad := err.(pak.Failure); bad {
		p.why = fmt.aprintf("It can't be read: %s", f.reason, allocator = arena)
		return
	}
	defer delete(data)
	switch kind {
	case .Picture: p.why = load_picture(&p.picture, data, p.box, arena)
	case .Model: p.why = load_shape(p, data, arena)
	case .Sound: p.why = load_sound(&p.sound, data)
	case .Text: p.lines = text_lines(string(data), arena)
	case .Map:
		p.why = map_lines(p, data, arena)
		if !p.shot.on do break
		if shot, no := read_member(p.shot.archive, p.shot.entry, p.shot.from); no == nil {
			defer delete(shot)
			_ = load_picture(&p.picture, shot, {p.box.x, p.box.y - 60}, arena)
		}
	case .Other:
	}
}

// Once it has run and is no longer needed for reading.
preview_end :: proc(s: ^State, p: ^Preview) { s.reading -= 1 }

preview_free :: proc(p: ^Preview) {
	if p == nil do return
	delete(p.sound.pcm, p.allocator)
	mem.dynamic_arena_destroy(&p.arena)
	free(p, p.allocator)
}

@(private) File_Kind :: enum { Other, Picture, Text, Map, Model, Sound }

@(private)
kind_of :: proc(key: string) -> File_Kind {
	for e in ([?]string{".tga", ".jpg", ".jpeg", ".png"}) do if strings.has_suffix(key, e) do return .Picture
	for e in ([?]string{".cfg", ".shader", ".arena", ".skin", ".txt", ".menu", ".bot", ".c", ".h", ".script", ".def", ".map"}) do if strings.has_suffix(key, e) do return .Text
	if strings.has_suffix(key, ".wav") || strings.has_suffix(key, ".ogg") do return .Sound
	if strings.has_suffix(key, ".md3") do return .Model
	return .Map if strings.has_suffix(key, ".bsp") else .Other
}

@(private)
load_picture :: proc(p: ^Picture, data: []byte, box: [2]int, arena: mem.Allocator) -> string {
	img, err := image.load_from_bytes(data)
	if err != nil || img == nil do return "It is damaged or not a picture this program knows."
	defer image.destroy(img)
	n := img.channels
	if img.width <= 0 || img.height <= 0 || n < 1 || n > 4 || img.depth != 8 || len(img.pixels) < img.width * img.height * n do return "This kind of picture can't be shown."
	p.w, p.h = img.width, img.height
	px := img.pixels[:]
	if n == 2 || n == 4 do for i := n - 1; i < p.w * p.h * n; i += n do if px[i] != 255 do p.alpha = true
	// As large as fits. A small one grows by whole steps, so its pixels stay square.
	bw, bh := max(box.x, 1), max(box.y, 1)
	if up := min(bw / p.w, bh / p.h, 4); up >= 1 {
		p.pw, p.ph = p.w * up, p.h * up
	} else {
		f := min(f64(bw) / f64(p.w), f64(bh) / f64(p.h))
		p.pw, p.ph = clamp(int(f64(p.w) * f), 1, bw), clamp(int(f64(p.h) * f), 1, bh)
	}
	p.pixels = make([]u32, p.pw * p.ph, arena)
	for y in 0 ..< p.ph do for x in 0 ..< p.pw {
		// The mean of all that falls into this pixel, with colours counted by how solid they are.
		x0, y0 := x * p.w / p.pw, y * p.h / p.ph
		x1, y1 := max((x + 1) * p.w / p.pw, x0 + 1), max((y + 1) * p.h / p.ph, y0 + 1)
		sum: [3]int
		solid, count := 0, (x1 - x0) * (y1 - y0)
		for sy in y0 ..< y1 do for sx in x0 ..< x1 {
			at := px[(sy * p.w + sx) * n:]
			a := int(at[n - 1]) if n == 2 || n == 4 else 255
			for k in 0 ..< 3 do sum[k] += int(at[k if n >= 3 else 0]) * a
			solid += a
		}
		c := u32(solid / count) << 24
		if solid > 0 do for k in 0 ..< 3 do c |= u32(sum[k] / solid) << uint(16 - 8 * k)
		p.pixels[y * p.pw + x] = c
	}
	return ""
}

@(private)
text_lines :: proc(text: string, arena: mem.Allocator) -> []string {
	lines := make([dynamic]string, arena)
	cut := text[:min(len(text), TEXT_MAX)]
	for line in strings.split_lines_iterator(&cut) {
		s, _ := strings.replace_all(line, "\t", "  ", context.temp_allocator)
		append(&lines, strings.clone(s, arena))
	}
	if len(text) > TEXT_MAX do append(&lines, "(The rest is not shown.)")
	return lines[:]
}

@(private)
map_lines :: proc(p: ^Preview, data: []byte, arena: mem.Allocator) -> string {
	raw, _ := mem.make_aligned([]byte, len(data), 16)
	defer delete(raw)
	copy(raw, data)
	level, err := q3bsp.read(raw)
	if err != "" do return fmt.aprintf("The game can't read this map: %s", err, allocator = arena)
	defer q3bsp.destroy(&level)
	things, starts := 0, 0
	rest := level.entities
	for line in strings.split_lines_iterator(&rest) {
		if strings.trim_space(line) == "{" do things += 1
		if strings.contains(line, "\"info_player_deathmatch\"") || strings.contains(line, "\"info_player_start\"") do starts += 1
	}
	lines := make([]string, 3, arena)
	lines[0] = fmt.aprintf("%d surfaces, %d corners", len(level.surfaces), len(level.vertices), allocator = arena)
	lines[1] = fmt.aprintf("%d shaders and pictures", len(level.shaders), allocator = arena)
	lines[2] = fmt.aprintf("%d things, %d player starts", things, starts, allocator = arena)
	p.lines = lines
	return ""
}

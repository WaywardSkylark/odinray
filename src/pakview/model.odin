// SPDX-License-Identifier: GPL-2.0-or-later
// A model with its pictures, and a small routine that draws it into memory.
package pakview

import "core:math"
import "core:mem"
import "core:strings"
import pak "src:lib/archive"
import "src:lib/models/md3"
import "src:ui"

Shape :: struct {
	points:   []Corner,       // three for each triangle
	paint:    []int,          // of each triangle: in pictures, -1 for none
	pictures: []Picture,
	middle:   [3]f32,
	radius:   f32,
	surfaces: int,
	frames:   int,
	lacking:  int,            // surfaces without a picture
}

Corner :: struct { at, normal: [3]f32, uv: [2]f32 }

// How it is looked at. The person changes it with the mouse.
Look_At :: struct { yaw, pitch, near: f32 }
FRONT :: Look_At{yaw = 0.5, pitch = 0.25, near = 1}

@(private) Source :: struct { archive: ^pak.Archive, entry: int, from: From }

// Where a model's pictures can come from, looked up before the thread starts.
@(private)
Paints :: struct {
	pictures: map[string]Source,   // by name without its ending
	shaders:  map[string]string,   // the first picture of each shader, both without endings
	skin:     Source,              // what a player's parts wear
	has_skin: bool,
	atlas:    Source,              // Boxer toy and weapon parts share base.tga
}

@(private)
stem :: proc(name: string) -> string {
	dot := strings.last_index_byte(name, '.')
	return name[:dot] if dot > strings.last_index_byte(name, '/') else name
}

@(private)
find_paints :: proc(s: ^State, key: string, arena: mem.Allocator) -> (p: Paints) {
	p.pictures.allocator, p.shaders.allocator = arena, arena
	// The smaller copies x_1.md3 and x_2.md3 wear the skin of x.md3.
	whole := stem(key)
	if strings.has_suffix(whole, "_1") || strings.has_suffix(whole, "_2") do whole = whole[:len(whole) - 2]
	dir := key[:strings.last_index_byte(key, '/')+1]
	toy := strings.concatenate({dir, "toy.json5"}, arena)
	weapon := strings.concatenate({dir, "weapon.json5"}, arena)
	base := strings.concatenate({dir, "base.tga"}, arena)
	shared := false
	skin := strings.concatenate({whole, "_default.skin"}, arena)
	for q in s.packs do for m in q.members do if !m.gone && !m.hidden {
		if kind_of(m.key) == .Picture do p.pictures[stem(m.key)] = {&q.archive, m.entry, m.from}
		if m.key == toy || m.key == weapon do shared = true
		if m.key == base do p.atlas = {&q.archive, m.entry, m.from}
		if m.key == skin do p.skin, p.has_skin = {&q.archive, m.entry, m.from}, true
	}
	if !shared do p.atlas = {}
	// The result can be replaced while the thread works, so the names are copied.
	for l in s.result.links do if l.how == .Stage || l.how == .Frame {
		from, to := s.result.files[l.from], s.result.files[l.to]
		if from.kind == .Shader && to.state == .Found && from.name not_in p.shaders do p.shaders[strings.clone(from.name, arena)] = strings.clone(stem(to.path), arena)
	}
	return
}

// The picture of each of the model's surfaces, one without an archive for none. In temporary memory.
@(private)
worn :: proc(paints: ^Paints, m: ^md3.Model) -> []Source {
	// A skin has a line for each part: its name, a comma and a shader.
	skin := make(map[string]string, context.temp_allocator)
	if paints.has_skin {
		if text, bad := read_member(paints.skin.archive, paints.skin.entry, paints.skin.from); bad == nil {
			defer delete(text)
			rest := string(text)
			for line in strings.split_lines_iterator(&rest) {
				comma := strings.index_byte(line, ',')
				if comma < 0 do continue
				skin[pak.normalize(strings.trim_space(line[:comma]), context.temp_allocator)] = strings.clone(strings.trim_space(line[comma + 1:]), context.temp_allocator)
			}
		}
	}

	out := make([]Source, len(m.surfaces), context.temp_allocator)
	for &sf, i in m.surfaces {
		if paints.atlas.archive != nil { out[i] = paints.atlas; continue }
		shader := ""
		if len(sf.shaders) > 0 do shader, _ = md3.name(sf.shaders[0].name[:])
		part := pak.normalize(sf.name, context.temp_allocator)
		if len(part) > 2 && part[len(part) - 2] == '_' do part = part[:len(part) - 2]   // so does the game: "legs" of "legs_1"
		if its, ok := skin[part]; ok do shader = its
		name := stem(pak.normalize(shader, context.temp_allocator))
		if first, ok := paints.shaders[name]; ok do name = first
		out[i] = paints.pictures[name]
	}
	return out
}

// A model as it is now, saved or not, with the pictures its preview shows: pictures are the contents of their files,
// and wears has a place in them for each surface, -1 for none. All of it in the allocator.
read_model :: proc(s: ^State, ref: Ref, allocator := context.allocator) -> (data: []byte, pictures: [][]byte, wears: []int, why: string) {
	key := ref.pack.members[ref.member].key
	raw, err := read(ref.pack, ref.member, context.temp_allocator)
	if err != nil do return nil, nil, nil, say(s, "%s can't be read", key)
	data, _ = mem.make_aligned([]byte, len(raw), 16, allocator)
	copy(data, raw)
	m, bad := md3.read(data)
	if bad != "" {
		delete(data, allocator)
		return nil, nil, nil, say(s, "The game can't read this model: %s", bad)
	}
	defer md3.destroy(&m)
	paints := find_paints(s, key, context.temp_allocator)
	found := make([dynamic][]byte, allocator)
	places := make(map[Source]int, context.temp_allocator)
	wears = make([]int, len(m.surfaces), allocator)
	for src, i in worn(&paints, &m) {
		at, known := places[src]
		if !known {
			at = -1
			if src.archive != nil do if file, no := read_member(src.archive, src.entry, src.from, allocator); no == nil {
				at = len(found)
				append(&found, file)
			}
			places[src] = at
		}
		wears[i] = at
	}
	return data, found[:], wears, ""
}

@(private)
load_shape :: proc(p: ^Preview, data: []byte, arena: mem.Allocator) -> string {
	raw, _ := mem.make_aligned([]byte, len(data), 16)
	defer delete(raw)
	copy(raw, data)
	m, err := md3.read(raw)
	if err != "" do return strings.concatenate({"The game can't read this model: ", err}, arena)
	defer md3.destroy(&m)

	corners := make([dynamic]Corner, arena)
	paint := make([dynamic]int, arena)
	pictures := make([dynamic]Picture, arena)
	loaded := make(map[Source]int, context.temp_allocator)
	for src, at in worn(&p.paints, &m) {
		sf := &m.surfaces[at]
		which, known := loaded[src]
		if !known {
			which = -1
			if src.archive != nil do if bytes_, bad := read_member(src.archive, src.entry, src.from); bad == nil {
				defer delete(bytes_)
				pic: Picture
				if load_picture(&pic, bytes_, {256, 256}, arena) == "" {
					which = len(pictures)
					append(&pictures, pic)
				}
			}
			loaded[src] = which
		}
		if which < 0 do p.shape.lacking += 1
		for i in 0 ..< len(sf.indices) / 3 {
			append(&paint, which)
			for k in sf.indices[i * 3:][:3] {
				pt := sf.points[k]
				// Two angles in 255 steps, as the game packs them.
				a, b := f32(pt.normal >> 8) * math.TAU / 255, f32(pt.normal & 255) * math.TAU / 255
				append(&corners, Corner{
					at     = {f32(pt.xyz.x), f32(pt.xyz.y), f32(pt.xyz.z)} / 64,
					normal = {math.cos(a) * math.sin(b), math.sin(a) * math.sin(b), math.cos(b)},
					uv     = sf.uv[k],
				})
			}
		}
	}
	if len(corners) == 0 do return "There is nothing in it to draw. The game may use it for its places only."
	low, high := corners[0].at, corners[0].at
	for c in corners do for k in 0 ..< 3 do low[k], high[k] = min(low[k], c.at[k]), max(high[k], c.at[k])
	p.shape.middle = (low + high) / 2
	for c in corners {
		d := c.at - p.shape.middle
		p.shape.radius = max(p.shape.radius, math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z))
	}
	p.shape.radius = max(p.shape.radius, 0.001)
	p.shape.points, p.shape.paint, p.shape.pictures = corners[:], paint[:], pictures[:]
	p.shape.surfaces, p.shape.frames = len(m.surfaces), len(m.frames)
	return ""
}

// Draws the first frame of it, lit from the viewer's upper left.
draw_shape :: proc(c: ^ui.Context, r: ui.Rect, s: ^Shape, look: Look_At) {
	clip := ui.intersect(r, ui.viewport(c))
	if clip.w <= 0 || clip.h <= 0 do return
	depth := make([]f32, clip.w * clip.h, context.temp_allocator)   // one over the distance: 0 is far away
	cy, sy, cp, sp := math.cos(look.yaw), math.sin(look.yaw), math.cos(look.pitch), math.sin(look.pitch)
	// The model looks along x and stands on z. Here x goes right, y down and z away.
	turn :: proc(v: [3]f32, cy, sy, cp, sp: f32) -> [3]f32 {
		x, y := v.x * cy - v.y * sy, v.x * sy + v.y * cy
		return {y, -(v.z * cp - x * sp), -(x * cp + v.z * sp)}
	}
	away := 3 / look.near
	zoom := f32(min(r.w, r.h)) * 0.46 * math.sqrt(f32(8))
	Spot :: struct { x, y, w, light: f32, uv: [2]f32 }   // w: one over the distance
	tri: for t in 0 ..< len(s.paint) {
		p: [3]Spot
		for k in 0 ..< 3 {
			q := s.points[t * 3 + k]
			v := turn((q.at - s.middle) / s.radius, cy, sy, cp, sp)
			z := v.z + away
			if z < 0.05 do continue tri
			n := turn(q.normal, cy, sy, cp, sp)
			// Both sides are drawn, so a side seen from behind is lit like its front.
			light := 0.35 + 0.65 * abs(n.x * -0.4 + n.y * -0.5 + n.z * -0.77)
			p[k] = {f32(r.x) + f32(r.w) / 2 + v.x * zoom / z, f32(r.y) + f32(r.h) / 2 + v.y * zoom / z, 1 / z, light, q.uv / z}
		}
		area := (p[1].x - p[0].x) * (p[2].y - p[0].y) - (p[2].x - p[0].x) * (p[1].y - p[0].y)
		if abs(area) < 1e-6 do continue
		// Cut to the clip before turning into whole numbers: near ones are huge.
		x0 := int(clamp(min(p[0].x, p[1].x, p[2].x), f32(clip.x), f32(clip.x + clip.w)))
		x1 := int(clamp(max(p[0].x, p[1].x, p[2].x) + 1, f32(clip.x), f32(clip.x + clip.w)))
		y0 := int(clamp(min(p[0].y, p[1].y, p[2].y), f32(clip.y), f32(clip.y + clip.h)))
		y1 := int(clamp(max(p[0].y, p[1].y, p[2].y) + 1, f32(clip.y), f32(clip.y + clip.h)))
		pic := &s.pictures[s.paint[t]] if s.paint[t] >= 0 else nil
		for y in y0 ..< y1 do for x in x0 ..< x1 {
			fx, fy := f32(x) + 0.5, f32(y) + 0.5
			a := ((p[1].x - fx) * (p[2].y - fy) - (p[2].x - fx) * (p[1].y - fy)) / area
			b := ((p[2].x - fx) * (p[0].y - fy) - (p[0].x - fx) * (p[2].y - fy)) / area
			g := 1 - a - b
			if a < 0 || b < 0 || g < 0 do continue
			w := a * p[0].w + b * p[1].w + g * p[2].w
			at := (y - clip.y) * clip.w + x - clip.x
			if w <= depth[at] do continue
			color: u32 = 0xffb0b0b8
			if pic != nil {
				uv := (a * p[0].uv + b * p[1].uv + g * p[2].uv) / w
				u, v := uv.x - math.floor(uv.x), uv.y - math.floor(uv.y)
				if !(u >= 0 && u <= 1 && v >= 0 && v <= 1) do u, v = 0, 0   // a damaged file has numbers that are none
				color = pic.pixels[min(int(v * f32(pic.ph)), pic.ph - 1) * pic.pw + min(int(u * f32(pic.pw)), pic.pw - 1)]
				if color >> 24 < 128 do continue
			}
			depth[at] = w
			light := clamp(a * p[0].light + b * p[1].light + g * p[2].light, 0, 1)
			out: u32
			for shift in ([3]uint{16, 8, 0}) do out |= u32(f32(color >> shift & 255) * light) << shift
			c.framebuffer[y * c.w + x] = out
		}
	}
}

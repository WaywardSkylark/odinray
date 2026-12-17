// SPDX-License-Identifier: GPL-2.0-or-later
// Read id Tech .map text (Quake 1/2/3 entities and convex brush faces) into plain parse data.
package quake

import "core:fmt"
import "core:math"
import "core:strings"
import "src:levels"
import "src:maths"
import "src:scene"

@(private)
Map_Source_Face :: struct {
	normal, point:   scene.Vec3,
	u_axis, v_axis:  scene.Vec3,
	u_offset, v_offset, scale_u, scale_v: f32,
	texture:         string,
}

@(private)
Map_Source_Brush :: struct {
	faces: [dynamic]Map_Source_Face,
}

@(private)
Map_Source_Entity :: struct {
	classname: string,
	brushes:   [dynamic]Map_Source_Brush,
}

@(private)
Map_Point_Entity :: struct {
	classname: string,
	origin:    scene.Vec3,
}

@(private)
Map_Document :: struct {
	entities:                 [dynamic]Map_Source_Entity,
	spawns:                   [dynamic]levels.Imported_Spawn,
	items:                    [dynamic]levels.Imported_Item,
	lights:                   [dynamic]levels.Imported_Light,
	ignored:                  [dynamic]string,
	points:                   [dynamic]Map_Point_Entity,
	wad_libs:                 [dynamic]string,
	skipped_patches:          int,
	skipped_brush_primitives: int,
	have_worldspawn:          bool,
	have_wad_key:             bool,
	have_sky_key:             bool,
}

@(private)
Map_Text_Parser :: struct {
	text: []u8,
	pos:  int,
	line: int,
}

@(private)
map_p_advance :: proc(p: ^Map_Text_Parser, n: int) {
	end := min(p.pos + n, len(p.text))
	for p.pos < end {
		if p.text[p.pos] == '\n' do p.line += 1
		p.pos += 1
	}
}

@(private)
map_p_skip :: proc(p: ^Map_Text_Parser) {
	for p.pos < len(p.text) {
		c := p.text[p.pos]
		if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
			map_p_advance(p, 1)
			continue
		}
		if c == '/' && p.pos + 1 < len(p.text) && p.text[p.pos + 1] == '/' {
			for p.pos < len(p.text) && p.text[p.pos] != '\n' do p.pos += 1
			continue
		}
		if c == '/' && p.pos + 1 < len(p.text) && p.text[p.pos + 1] == '*' {
			map_p_advance(p, 2)
			for p.pos + 1 < len(p.text) && !(p.text[p.pos] == '*' && p.text[p.pos + 1] == '/') do map_p_advance(p, 1)
			if p.pos + 1 < len(p.text) do map_p_advance(p, 2)
			continue
		}
		break
	}
}

@(private)
map_p_word :: proc(p: ^Map_Text_Parser) -> string {
	start := p.pos
	for p.pos < len(p.text) {
		c := p.text[p.pos]
		if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' {
			p.pos += 1
		} else {
			break
		}
	}
	return string(p.text[start:p.pos])
}

@(private)
map_p_is_primitive :: proc(word: string) -> bool {
	return word == "brushDef3" || word == "brushDef" || word == "patchDef2" || word == "patchDef3"
}

// Skip brace-balanced text from p.pos with `depth` braces already open. Consumes the closing '}'.
@(private)
map_p_skip_braced :: proc(p: ^Map_Text_Parser, depth: int, start_line: int) -> (line: int, ok: bool) {
	line = start_line
	d := depth
	in_quote := false
	escaped := false
	for p.pos < len(p.text) {
		c := p.text[p.pos]
		if in_quote {
			if escaped {
				escaped = false
			} else if c == '\\' {
				escaped = true
			} else if c == '"' {
				in_quote = false
			}
		} else if c == '"' {
			in_quote = true
		} else if c == '/' && p.pos + 1 < len(p.text) && p.text[p.pos + 1] == '/' {
			for p.pos < len(p.text) && p.text[p.pos] != '\n' do p.pos += 1
			continue
		} else if c == '/' && p.pos + 1 < len(p.text) && p.text[p.pos + 1] == '*' {
			p.pos += 2
			for p.pos + 1 < len(p.text) && !(p.text[p.pos] == '*' && p.text[p.pos + 1] == '/') {
				if p.text[p.pos] == '\n' do p.line += 1
				p.pos += 1
			}
			if p.pos + 1 < len(p.text) {
				p.pos += 2
			} else {
				p.pos = len(p.text)
			}
			continue
		} else if c == '{' {
			d += 1
		} else if c == '}' {
			d -= 1
			if d == 0 {
				p.pos += 1
				return line, true
			}
		}
		if c == '\n' do p.line += 1
		p.pos += 1
	}
	return line, false
}

@(private)
map_p_skip_block :: proc(p: ^Map_Text_Parser) -> (line: int, ok: bool) {
	line = p.line
	if p.pos >= len(p.text) || p.text[p.pos] != '{' do return line, false
	p.pos += 1
	return map_p_skip_braced(p, 1, line)
}

@(private)
map_p_skip_outer :: proc(p: ^Map_Text_Parser, start_line: int) -> bool {
	_, ok := map_p_skip_braced(p, 1, start_line)
	return ok
}

@(private)
map_read_quake_axis_to_scene :: proc(q: scene.Vec3) -> scene.Vec3 {
	return {q.x, q.z, -q.y} * Q1_SCALE
}

@(private)
map_face_from_read :: proc(rf: Map_Face_Read) -> (face: Map_Source_Face, ok: bool) {
	p1s := from_quake(rf.p1)
	p2s := from_quake(rf.p2)
	p3s := from_quake(rf.p3)
	nvec := maths.cross(p3s - p1s, p2s - p1s)
	nl := maths.length(nvec)
	if nl < 1e-9 do return {}, false
	face.normal = nvec / nl
	face.point = p1s
	face.texture = rf.texture
	face.u_offset, face.v_offset = rf.u_offset, rf.v_offset
	face.scale_u, face.scale_v = rf.scale_u, rf.scale_v
	if rf.valve {
		face.u_axis = map_read_quake_axis_to_scene(rf.u_axis)
		face.v_axis = map_read_quake_axis_to_scene(rf.v_axis)
		return face, true
	}
	nqv := maths.cross(rf.p3 - rf.p1, rf.p2 - rf.p1)
	nql := maths.length(nqv)
	if nql < 1e-9 do return {}, false
	nq := nqv / nql
	Base_Axis :: struct { normal, u, v: scene.Vec3 }
	base := [6]Base_Axis{
		{{0, 0, 1}, {1, 0, 0}, {0, -1, 0}},
		{{0, 0, -1}, {1, 0, 0}, {0, -1, 0}},
		{{1, 0, 0}, {0, 1, 0}, {0, 0, -1}},
		{{-1, 0, 0}, {0, 1, 0}, {0, 0, -1}},
		{{0, 1, 0}, {1, 0, 0}, {0, 0, -1}},
		{{0, -1, 0}, {1, 0, 0}, {0, 0, -1}},
	}
	best := 0
	best_dot := maths.dot(nq, base[0].normal)
	for i in 1 ..< len(base) {
		if d := maths.dot(nq, base[i].normal); d > best_dot {
			best_dot, best = d, i
		}
	}
	u, v := base[best].u, base[best].v
	ang := math.to_radians(rf.rotation)
	c, s := math.cos(ang), math.sin(ang)
	face.u_axis = map_read_quake_axis_to_scene(u * c + v * s)
	face.v_axis = map_read_quake_axis_to_scene(v * c - u * s)
	return face, true
}

@(private)
map_p_parse_brush :: proc(p: ^Map_Text_Parser, open_line: int) -> (brush: Map_Source_Brush, ok: bool, message: string) {
	brush.faces.allocator = context.temp_allocator
	for {
		map_p_skip(p)
		if p.pos >= len(p.text) do return {}, false, fmt.aprintf("line %d: unclosed brush", open_line)
		if p.text[p.pos] == '}' {
			map_p_advance(p, 1)
			return brush, true, ""
		}
		if p.text[p.pos] != '(' do return {}, false, fmt.aprintf("line %d: bad brush face", p.line)
		face_line := p.line
		start := p.pos
		for p.pos < len(p.text) && p.text[p.pos] != '\n' && p.text[p.pos] != '\r' do p.pos += 1
		raw := string(p.text[start:p.pos])
		if ci := strings.index(raw, "//"); ci >= 0 do raw = raw[:ci]
		if p.pos < len(p.text) && p.text[p.pos] == '\r' do p.pos += 1
		if p.pos < len(p.text) && p.text[p.pos] == '\n' {
			p.line += 1
			p.pos += 1
		}
		rf, rok := read_map_face(strings.trim_space(raw))
		if !rok do return {}, false, fmt.aprintf("line %d: bad brush face", face_line)
		if mf, fok := map_face_from_read(rf); fok do append(&brush.faces, mf)
	}
}

@(private)
map_p_parse_entity :: proc(p: ^Map_Text_Parser, doc: ^Map_Document) -> (ok: bool, message: string) {
	map_p_advance(p, 1)   // '{'
	open_line := p.line
	kvs := make(map[string]string, context.temp_allocator)
	brushes: [dynamic]Map_Source_Brush
	brushes.allocator = context.temp_allocator
	for {
		map_p_skip(p)
		if p.pos >= len(p.text) do return false, fmt.aprintf("line %d: unclosed entity", open_line)
		c := p.text[p.pos]
		if c == '}' {
			map_p_advance(p, 1)
			break
		}
		if c == '"' {
			key, next, kok := entity_read_quoted(p.text, p.pos)
			if !kok do return false, fmt.aprintf("line %d: bad entity key", p.line)
			map_p_advance(p, max(next - p.pos, 1))
			val, next2, vok := entity_read_quoted(p.text, next)
			if !vok do return false, fmt.aprintf("line %d: bad entity value", p.line)
			map_p_advance(p, next2 - p.pos)
			kvs[strings.to_lower(key, context.temp_allocator)] = val
			continue
		}
		if c == '{' {
			br_start_line := p.line
			map_p_advance(p, 1)
			map_p_skip(p)
			kw := map_p_word(p)
			if map_p_is_primitive(kw) {
				if strings.has_prefix(kw, "patch") {
					doc.skipped_patches += 1
				} else {
					doc.skipped_brush_primitives += 1
				}
				if !map_p_skip_outer(p, br_start_line) do return false, fmt.aprintf("line %d: unclosed primitive block", br_start_line)
				continue
			}
			brush, bok, bmsg := map_p_parse_brush(p, br_start_line)
			if !bok do return false, bmsg
			append(&brushes, brush)
			continue
		}
		word_line := p.line
		word := map_p_word(p)
		if map_p_is_primitive(word) {
			map_p_skip(p)
			if p.pos >= len(p.text) || p.text[p.pos] != '{' {
				return false, fmt.aprintf("line %d: expected '{' after %s", word_line, word)
			}
			if strings.has_prefix(word, "patch") {
				doc.skipped_patches += 1
			} else {
				doc.skipped_brush_primitives += 1
			}
			_, sok := map_p_skip_block(p)
			if !sok do return false, fmt.aprintf("line %d: unclosed primitive block", word_line)
			continue
		}
		return false, fmt.aprintf("line %d: expected entity key, brush or '}'", word_line)
	}

	classname := bsp_entity_get(kvs, "classname")
	is_world := strings.equal_fold(classname, "worldspawn")
	is_player := strings.equal_fold(classname, "info_player_start") || strings.equal_fold(classname, "info_player_deathmatch")
	is_light := len(classname) >= 5 && strings.equal_fold(classname[:5], "light")
	if is_world && !doc.have_worldspawn {
		doc.have_worldspawn = true
		if wad := bsp_entity_get(kvs, "wad"); wad != "" do append(&doc.wad_libs, wad)
		if _, has := kvs["wad"]; has do doc.have_wad_key = true
		if _, has := kvs["sky"]; has do doc.have_sky_key = true
	}
	if is_player do append(&doc.spawns, bsp_entity_spawn(kvs))
	if is_light {
		origin_q: scene.Vec3
		if o, ook := entity_parse_vec3(bsp_entity_get(kvs, "origin")); ook do origin_q = o
		light_value := f32(300)
		if s := bsp_entity_get(kvs, "light"); s != "" {
			if v, vok := entity_parse_first_f32(s); vok do light_value = v
		}
		color := scene.Vec3{1, 1, 1}
		color_str := bsp_entity_get(kvs, "_color")
		if color_str == "" do color_str = bsp_entity_get(kvs, "color")
		if c, cok := entity_parse_vec3(color_str); cok {
			mx := max(c.x, max(c.y, c.z))
			if mx > 0 {
				if mx > 1 do c /= 255
				mx = max(c.x, max(c.y, c.z))
				if mx > 0 {
					c /= mx
				} else {
					c = {1, 1, 1}
				}
				color = c
			}
		}
		append(&doc.lights, levels.Imported_Light{
			position = from_quake(origin_q),
			color = color,
			brightness = clamp(light_value, 0, 10000) / 300,
		})
	}
	if len(brushes) > 0 {
		append(&doc.entities, Map_Source_Entity{classname = classname, brushes = brushes})
	} else if !is_world && !is_player && !is_light && classname != "" {
		// Resolve point entities after the whole file is read: worldspawn's wad/sky keys pick
		// which game's item table to try first.
		origin_q: scene.Vec3
		if o, ook := entity_parse_vec3(bsp_entity_get(kvs, "origin")); ook do origin_q = o
		append(&doc.points, Map_Point_Entity{classname = classname, origin = from_quake(origin_q)})
	}
	return true, ""
}

// Parse .map text into game-agnostic source data. Intermediate strings and arrays live in temp memory.
map_parse_text :: proc(text: string) -> (doc: Map_Document, ok: bool, message: string) {
	doc.entities.allocator = context.temp_allocator
	doc.spawns.allocator = context.temp_allocator
	doc.items.allocator = context.temp_allocator
	doc.lights.allocator = context.temp_allocator
	doc.ignored.allocator = context.temp_allocator
	doc.points.allocator = context.temp_allocator
	doc.wad_libs.allocator = context.temp_allocator
	p := Map_Text_Parser{text = transmute([]u8)text, line = 1}
	for {
		map_p_skip(&p)
		if p.pos >= len(p.text) do break
		if p.text[p.pos] != '{' do return doc, false, fmt.aprintf("line %d: expected '{' to start an entity", p.line)
		if eok, emsg := map_p_parse_entity(&p, &doc); !eok do return doc, false, emsg
	}
	preferred := Item_Game.Quake3
	if doc.have_wad_key {
		preferred = .Quake1
	} else if doc.have_sky_key {
		preferred = .Quake2
	}
	order: [3]Item_Game
	switch preferred {
	case .Quake1: order = {.Quake1, .Quake2, .Quake3}
	case .Quake2: order = {.Quake2, .Quake3, .Quake1}
	case .Quake3: order = {.Quake3, .Quake2, .Quake1}
	}
	for pt in doc.points {
		resolved := false
		for game in order {
			if kind, ok := item_kind_for_game_classname(game, pt.classname); ok {
				append(&doc.items, levels.Imported_Item{kind = kind, position = pt.origin})
				resolved = true
				break
			}
		}
		if !resolved && pt.classname != "" do append(&doc.ignored, pt.classname)
	}
	if len(doc.entities) == 0 && len(doc.spawns) == 0 && len(doc.items) == 0 && len(doc.lights) == 0 &&
	   len(doc.ignored) == 0 && doc.skipped_patches == 0 && doc.skipped_brush_primitives == 0 {
		return doc, false, fmt.aprintf("line 1: the file has no map geometry")
	}
	return doc, true, ""
}

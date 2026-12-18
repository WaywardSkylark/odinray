// SPDX-License-Identifier: GPL-2.0-or-later
// Shared Quake-family BSP entity parsing and model/spawn lookup helpers for the readers.
package quake

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strconv"
import "core:strings"
import "src:levels"
import "src:scene"

@(private)
entity_skip_ws :: proc(text: []u8, start: int) -> int {
	i := start
	for i < len(text) {
		c := text[i]
		if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
			i += 1
		} else {
			break
		}
	}
	return i
}

@(private)
entity_read_quoted :: proc(text: []u8, start: int) -> (s: string, next: int, ok: bool) {
	i := entity_skip_ws(text, start)
	if i >= len(text) || text[i] != '"' do return "", i, false
	i += 1
	begin := i
	has_escape := false
	for i < len(text) {
		c := text[i]
		if c == '\\' && i + 1 < len(text) {
			has_escape = true
			i += 2
			continue
		}
		if c == '"' {
			if !has_escape do return string(text[begin:i]), i + 1, true
			out: [dynamic]u8
			out.allocator = context.temp_allocator
			j := begin
			for j < i {
				if text[j] == '\\' && j + 2 <= i {
					nc := text[j + 1]
					if nc == '"' || nc == '\\' {
						append(&out, nc)
						j += 2
						continue
					}
				}
				append(&out, text[j])
				j += 1
			}
			return string(out[:]), i + 1, true
		}
		i += 1
	}
	return "", i, false
}

// Parse the braced `"key" "value"` entity blocks shared by BSP29, IBSP38 and IBSP46. Keys are
// lower-cased; returned maps and decoded strings live in temp memory. Caller looks values up
// with bsp_entity_get.
bsp_parse_entities :: proc(text: []u8) -> [dynamic]map[string]string {
	entities: [dynamic]map[string]string
	entities.allocator = context.temp_allocator
	current: map[string]string
	in_entity := false
	i := 0
	for i < len(text) {
		i = entity_skip_ws(text, i)
		if i >= len(text) do break
		c := text[i]
		if c == 0 do break
		if c == '/' && i + 1 < len(text) && text[i + 1] == '/' {
			for i < len(text) && text[i] != '\n' && text[i] != 0 do i += 1
			continue
		}
		if c == '/' && i + 1 < len(text) && text[i + 1] == '*' {
			i += 2
			for i + 1 < len(text) && !(text[i] == '*' && text[i + 1] == '/') do i += 1
			if i + 1 < len(text) {
				i += 2
			} else {
				i = len(text)
			}
			continue
		}
		if c == '{' {
			if in_entity && len(current) > 0 do append(&entities, current)
			current = make(map[string]string, context.temp_allocator)
			in_entity = true
			i += 1
			continue
		}
		if c == '}' {
			if in_entity && len(current) > 0 do append(&entities, current)
			in_entity = false
			i += 1
			continue
		}
		key, next1, kok := entity_read_quoted(text, i)
		if !kok {
			i += 1
			continue
		}
		val, next2, vok := entity_read_quoted(text, next1)
		if !vok {
			i = next1
			continue
		}
		i = next2
		if !in_entity {
			current = make(map[string]string, context.temp_allocator)
			in_entity = true
		}
		lkey := strings.to_lower(key, context.temp_allocator)
		current[lkey] = val
	}
	if in_entity && len(current) > 0 do append(&entities, current)
	return entities
}

bsp_entity_get :: proc(e: map[string]string, key: string) -> string {
	if v, ok := e[key]; ok do return v
	return ""
}

// Parse a BSP entity model reference such as "*3".
bsp_parse_model_ref :: proc(s: string) -> (index: int, ok: bool) {
	v := strings.trim_space(s)
	if len(v) < 2 || v[0] != '*' do return 0, false
	index = 0
	for i in 1 ..< len(v) {
		c := v[i]
		if c < '0' || c > '9' do return 0, false
		if index > (max(int) - 9) / 10 do return 0, false
		index = index * 10 + int(c - '0')
	}
	return index, true
}

// Index of the entity owning a BSP model: worldspawn for model 0, or the entity whose `model`
// key is "*N" for inline brush models. -1 when none owns it.
bsp_model_owner :: proc(ents: []map[string]string, model_index: int) -> int {
	if model_index == 0 {
		for e, i in ents {
			if strings.equal_fold(bsp_entity_get(e, "classname"), "worldspawn") do return i
		}
		return 0 if len(ents) > 0 else -1
	}
	for e, i in ents {
		if ref, ok := bsp_parse_model_ref(bsp_entity_get(e, "model")); ok && ref == model_index do return i
	}
	return -1
}

// A model the games never draw: a trigger_* brush entity's (jump pads, teleporters, hurt and
// push volumes are invisible in play, whatever their brushes are textured with).
bsp_model_is_trigger :: proc(ents: []map[string]string, entity_index: int) -> bool {
	if entity_index < 0 || entity_index >= len(ents) do return false
	return strings.has_prefix(strings.to_lower(bsp_entity_get(ents[entity_index], "classname"), context.temp_allocator), "trigger_")
}

// Name a model node after its owning entity: targetname, then classname, then model number.
// Caller owns the returned string.
bsp_model_name :: proc(ents: []map[string]string, model_index, entity_index: int) -> string {
	if entity_index >= 0 && entity_index < len(ents) {
		e := ents[entity_index]
		if t := bsp_entity_get(e, "targetname"); t != "" do return strings.clone(t)
		if c := bsp_entity_get(e, "classname"); c != "" do return strings.clone(c)
	}
	if model_index == 0 do return strings.clone("worldspawn")
	return fmt.aprintf("model %d", model_index)
}

@(private)
entity_parse_vec3 :: proc(s: string) -> (v: scene.Vec3, ok: bool) {
	fields := strings.fields(s, context.temp_allocator)
	if len(fields) < 3 do return
	x, xok := strconv.parse_f32(fields[0])
	y, yok := strconv.parse_f32(fields[1])
	z, zok := strconv.parse_f32(fields[2])
	if !xok || !yok || !zok do return
	return scene.Vec3{x, y, z}, true
}

@(private)
entity_parse_first_f32 :: proc(s: string) -> (f: f32, ok: bool) {
	fields := strings.fields(strings.trim_space(s), context.temp_allocator)
	if len(fields) < 1 do return
	return strconv.parse_f32(fields[0])
}

// Read an entity's origin and convert it from Quake units into odinray space.
bsp_entity_origin :: proc(e: map[string]string) -> scene.Vec3 {
	origin: scene.Vec3
	if s := bsp_entity_get(e, "origin"); s != "" {
		if o, ok := entity_parse_vec3(s); ok do origin = o
	}
	return from_quake(origin)
}

// Read an entity's origin and yaw (angle, or the first angles value) and convert it into an
// odinray spawn with its horizontal facing.
bsp_entity_spawn :: proc(e: map[string]string) -> levels.Imported_Spawn {
	origin: scene.Vec3
	if s := bsp_entity_get(e, "origin"); s != "" {
		if o, ok := entity_parse_vec3(s); ok do origin = o
	}
	yaw := f32(0)
	have_angle := false
	if a := bsp_entity_get(e, "angle"); a != "" {
		if v, ok := strconv.parse_f32(strings.trim_space(a)); ok {
			yaw = v
			have_angle = true
		}
	}
	if !have_angle {
		if a := bsp_entity_get(e, "angles"); a != "" {
			if v, ok := entity_parse_first_f32(a); ok do yaw = v
		}
	}
	if math.is_nan(yaw) || math.is_inf(yaw, 0) do yaw = 0
	rad := math.to_radians_f32(yaw)
	return levels.Imported_Spawn{
		position = from_quake(origin),
		forward = {math.cos(rad), 0, -math.sin(rad)},
	}
}

// A light entity ("light", "light_fluoro", Quake's torches...) as an imported light: its origin,
// its "light" (or "_light") value, 300 when unset, and its _color. One that targets another
// entity is a spot aimed there, its cone "radius" units across at the target (64 when unset, as
// in the games' light compilers). `all` holds every entity, to find the target.
bsp_entity_light :: proc(e: map[string]string, all: []map[string]string) -> (light: levels.Imported_Light, ok: bool) {
	classname := bsp_entity_get(e, "classname")
	if len(classname) < 5 || !strings.equal_fold(classname[:5], "light") do return {}, false
	origin_q: scene.Vec3
	if o, ook := entity_parse_vec3(bsp_entity_get(e, "origin")); ook do origin_q = o
	value := f32(300)
	s := bsp_entity_get(e, "light")
	if s == "" do s = bsp_entity_get(e, "_light")
	if s != "" {
		if v, vok := entity_parse_first_f32(s); vok do value = v
	}
	color := scene.Vec3{1, 1, 1}
	color_str := bsp_entity_get(e, "_color")
	if color_str == "" do color_str = bsp_entity_get(e, "color")
	if c, cok := entity_parse_vec3(color_str); cok {
		if mx := max(c.x, c.y, c.z); mx > 0 do color = c / mx   // 0..1 or 0..255 alike
	}
	light = levels.Imported_Light{position = from_quake(origin_q), color = color, brightness = clamp(value, 0, 10000) / 300}
	if target := bsp_entity_get(e, "target"); target != "" {
		for other in all {
			if bsp_entity_get(other, "targetname") != target do continue
			to_q, tok := entity_parse_vec3(bsp_entity_get(other, "origin"))
			if !tok do break
			dist := linalg.length(to_q - origin_q)
			if dist < 1e-3 do break
			radius := f32(64)
			if r, rok := entity_parse_first_f32(bsp_entity_get(e, "radius")); rok && r > 0 do radius = r
			light.aim = linalg.normalize(from_quake(to_q) - light.position)
			light.spot = math.atan(radius / dist)
			break
		}
	}
	return light, true
}

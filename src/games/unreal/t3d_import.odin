// SPDX-License-Identifier: GPL-2.0-or-later
// Read a T3D map (UnrealEd's text export, UT99 or UT2004) into a plain imported level: brushes
// as meshes, lights, player starts and pickups. A T3D holds no compiled level, so brushes are not
// carved into each other: a subtract brush shows as a room seen from inside, an add brush as a
// solid, and where they overlap both show. The builder brush and volumes are left out.
package unreal

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import "src:games/quake"
import "src:levels"
import "src:scene"

@(private)
T3D_Poly :: struct {
	texture:         string,
	origin, u, v:    scene.Vec3,
	verts:           [dynamic]scene.Vec3,
}

@(private)
T3D_Actor :: struct {
	class, name:       string,
	csg:               string,   // CsgOper's value, "" when not given
	location, pivot:   scene.Vec3,
	rotation:          scene.Vec3,   // Pitch, Yaw, Roll
	main_scale, post_scale: scene.Vec3,
	props:             map[string]string,
	polys:             [dynamic]T3D_Poly,
}

// UT2004 names textures Package.Texture and has its own pickup classes; UT99 has neither.
t3d_game_guess :: proc(text: string) -> quake.Item_Game {
	rest := text
	for raw in strings.split_lines_iterator(&rest) {
		line := strings.trim_space(raw)
		if at := strings.index(line, "Texture="); at >= 0 && strings.has_prefix(line, "Begin Polygon") {
			tex := line[at + len("Texture="):]
			if sp := strings.index_byte(tex, ' '); sp >= 0 do tex = tex[:sp]
			if strings.contains_rune(tex, '.') do return .UT2004
		}
		if strings.has_prefix(line, "Begin Actor") {
			class := t3d_attr(line, "Class")
			class = class[strings.last_index_byte(class, '.') + 1:]
			_, ut99 := quake.item_kind_for_game_classname(.UT99, class)
			_, ut2004 := quake.item_kind_for_game_classname(.UT2004, class)
			if ut2004 && !ut99 do return .UT2004
		}
	}
	return .UT99
}

// Read T3D text. On success summary says how brushes are shown and what was left out (owned by
// the caller); on failure message is an owned plain error.
read_t3d_level :: proc(text: string, game: quake.Item_Game) -> (out: levels.Imported_Level, summary: string, ok: bool, message: string) {
	actors: [dynamic]T3D_Actor
	actors.allocator = context.temp_allocator
	stack: [dynamic]string   // the open Begin blocks
	stack.allocator = context.temp_allocator
	actor: ^T3D_Actor
	poly: ^T3D_Poly
	rest := text
	line_no := 0
	for raw in strings.split_lines_iterator(&rest) {
		line_no += 1
		line := strings.trim_space(raw)
		if line == "" do continue
		if strings.has_prefix(line, "Begin ") {
			kind := strings.fields(line[len("Begin "):], context.temp_allocator)[0]
			append(&stack, kind)
			switch {
			case kind == "Actor" && actor == nil:
				append(&actors, T3D_Actor{class = t3d_attr(line, "Class"), name = t3d_attr(line, "Name"), main_scale = 1, post_scale = 1})
				actor = &actors[len(actors) - 1]
				actor.props.allocator = context.temp_allocator
				actor.polys.allocator = context.temp_allocator
			case kind == "Polygon" && actor != nil:
				append(&actor.polys, T3D_Poly{texture = t3d_attr(line, "Texture")})
				poly = &actor.polys[len(actor.polys) - 1]
				poly.verts.allocator = context.temp_allocator
			}
			continue
		}
		if strings.has_prefix(line, "End ") {
			if len(stack) == 0 do return out, "", false, fmt.aprintf("line %d: %s with nothing open", line_no, line)
			kind := pop(&stack)
			if kind == "Actor" && len(stack) <= 1 do actor = nil
			if kind == "Polygon" do poly = nil
			continue
		}
		if poly != nil && len(stack) > 0 && stack[len(stack) - 1] == "Polygon" {
			key, value := t3d_split_word(line)
			p, vok := t3d_vector(value)
			if !vok do continue
			switch key {
			case "Vertex":   append(&poly.verts, p)
			case "Origin":   poly.origin = p
			case "TextureU": poly.u = p
			case "TextureV": poly.v = p
			}
			continue
		}
		if actor != nil && len(stack) > 0 && stack[len(stack) - 1] == "Actor" {
			eq := strings.index_byte(line, '=')
			if eq <= 0 do continue
			key, value := line[:eq], line[eq + 1:]
			switch key {
			case "CsgOper":   actor.csg = value
			case "Location":  actor.location = t3d_struct_vector(value, {"X", "Y", "Z"}, 0)
			case "PrePivot":  actor.pivot = t3d_struct_vector(value, {"X", "Y", "Z"}, 0)
			case "Rotation":  actor.rotation = t3d_struct_vector(value, {"Pitch", "Yaw", "Roll"}, 0)
			case "MainScale": actor.main_scale = t3d_scale(value)
			case "PostScale": actor.post_scale = t3d_scale(value)
			case:             actor.props[key] = value
			}
		}
	}
	if len(actors) == 0 do return out, "", false, fmt.aprintf("the file has no Unreal actors (Begin Actor ... End Actor)")

	ignored: [dynamic]string
	ignored.allocator = context.temp_allocator
	subtracts, adds := 0, 0
	for &a in actors {
		class := a.class[strings.last_index_byte(a.class, '.') + 1:]
		switch {
		case strings.equal_fold(class, "Brush") || strings.equal_fold(class, "Mover"):
			subtract := a.csg == "CSG_Subtract"
			// The builder brush (no CSG, or CSG_Active) is UnrealEd's tool, not part of the level.
			if !subtract && a.csg != "CSG_Add" && !strings.equal_fold(class, "Mover") do continue
			if t3d_add_brush(&out, &a, subtract, game) {
				if subtract do subtracts += 1
				else do adds += 1
			}
		case strings.equal_fold(class, "PlayerStart"):
			append(&out.spawns, levels.Imported_Spawn{
				position = from_unreal(a.location - start_lift(game), game),
				forward = forward_from_yaw(a.rotation.y),
			})
		case strings.has_suffix(strings.to_lower(class, context.temp_allocator), "light"):
			append(&out.lights, t3d_light(&a, class, game))
		case strings.has_suffix(strings.to_lower(class, context.temp_allocator), "kicker"),
		     strings.has_suffix(strings.to_lower(class, context.temp_allocator), "jumppad"):
			append(&out.jumps, t3d_jump(&a, actors[:], game))
		case strings.equal_fold(class, "JumpSpot"):   // read with the jump pad that aims at it
		case strings.has_suffix(strings.to_lower(class, context.temp_allocator), "teleporter"):
			if dest := t3d_find(actors[:], t3d_unquote(a.props["URL"] or_else ""), by_tag = true); dest != nil {
				append(&out.teleports, levels.Imported_Teleport{
					position = from_unreal(a.location - {0, 0, t3d_num(&a, "CollisionHeight", player_half_height(game))}, game),
					destination = from_unreal(dest.location - start_lift(game), game),
					forward = forward_from_yaw(dest.rotation.y),
				})
			}   // one with no URL, or one to another level, is only a way in
		case:
			if kind, ok := item_kind_for_class(class, game); ok {
				append(&out.items, levels.Imported_Item{kind = kind, position = from_unreal(a.location, game)})
			} else if !slice_has(ignored[:], class) {
				append(&ignored, class)
			}
		}
	}
	if len(out.models) == 0 && len(out.spawns) == 0 && len(out.items) == 0 && len(out.lights) == 0 && len(out.jumps) == 0 && len(out.teleports) == 0 {
		levels.destroy_imported_level(&out)
		return {}, "", false, fmt.aprintf("the map has no brushes, player starts, pickups or lights")
	}
	parts: [dynamic]string
	parts.allocator = context.temp_allocator
	if subtracts > 0 {
		append(&parts, "brushes are not carved: subtract brushes show as rooms seen from inside, add brushes as solids")
	}
	if len(ignored) > 0 {
		shown := ignored[:min(len(ignored), 6)]
		more := "" if len(ignored) <= 6 else fmt.tprintf(" and %d more", len(ignored) - 6)
		append(&parts, fmt.tprintf("ignored actors: %s%s", strings.join(shown, ", ", context.temp_allocator), more))
	}
	return out, strings.join(parts[:], "; "), true, ""
}

// Read a .t3d file and add it to the scene (one undo step with a history). The game is guessed
// from the file. Returns the first new node and an owned summary, or an owned error.
import_t3d_scene :: proc(s: ^scene.Scene, history: ^scene.History, path: string) -> (node: scene.Node_ID, ok: bool, message: string) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return 0, false, fmt.aprintf("could not read the map file %s", path)
	text := string(data)
	imp, summary, rok, rmsg := read_t3d_level(text, t3d_game_guess(text))
	if !rok do return 0, false, rmsg
	defer levels.destroy_imported_level(&imp)
	res, aok, amsg := levels.add_imported_level(s, history, &imp)
	defer levels.destroy_import_result(&res)
	if !aok {
		delete(summary)
		return 0, false, amsg if amsg != "" else fmt.aprintf("could not import the map")
	}
	if len(res.nodes) > 0 do return res.nodes[0], true, summary
	if len(res.spawns) > 0 do return res.spawns[0], true, summary
	delete(summary)
	return 0, false, fmt.aprintf("the map has no brushes or player starts to show")
}

// A brush's polygons, placed in the world as UnrealEd places them:
// Location + PostScale * Rotation(MainScale * (vertex - PrePivot)).
@(private)
t3d_add_brush :: proc(out: ^levels.Imported_Level, a: ^T3D_Actor, subtract: bool, game: quake.Item_Game) -> bool {
	m := levels.Imported_Model{name = strings.clone(a.name if a.name != "" else "brush"), model_index = len(out.models), entity_index = -1}
	x, y, z := t3d_axes(a.rotation)
	for p in a.polys {
		if len(p.verts) < 3 do continue
		face := levels.Imported_Face{first = u32(len(m.corners)), count = u32(len(p.verts)), texture = levels.imported_add_texture(out, p.texture if p.texture != "" else "default")}
		for i in 0 ..< len(p.verts) {
			// Unreal space is mirrored from odinray's: the order turns round for an add brush,
			// and stays for a subtract brush so its faces look inward.
			v := p.verts[i if subtract else len(p.verts) - 1 - i]
			local := (v - a.pivot) * a.main_scale
			world := a.location + (x * local.x + y * local.y + z * local.z) * a.post_scale
			append(&m.corners, levels.Imported_Corner{
				vertex = u32(len(m.positions)),
				uv = {scene_dot(v - p.origin, p.u) / f32(levels.MATERIAL_TILE_SIZE), scene_dot(v - p.origin, p.v) / f32(levels.MATERIAL_TILE_SIZE)},
			})
			append(&m.positions, from_unreal(world, game))
		}
		append(&m.faces, face)
	}
	if len(m.faces) == 0 {
		delete(m.name)
		delete(m.positions)
		delete(m.corners)
		delete(m.faces)
		return false
	}
	append(&out.models, m)
	return true
}

// A Kicker or a UT2004 jump pad. It lands at its JumpTarget, or at what a Kicker's Event names
// (odinray's pads name a JumpSpot), else where its throw comes back down.
@(private)
t3d_jump :: proc(a: ^T3D_Actor, actors: []T3D_Actor, game: quake.Item_Game) -> levels.Imported_Jump {
	floor := a.location - {0, 0, t3d_num(a, "CollisionHeight", player_half_height(game))}
	landing: scene.Vec3
	target := a.props["JumpTarget"] or_else ""
	if q := strings.index_byte(target, '\''); q >= 0 do target = strings.trim(target[q:], "'")   // Class'Package.Name'
	target = target[strings.last_index_byte(target, '.') + 1:]
	spot := t3d_find(actors, target)
	if spot == nil do spot = t3d_find(actors, t3d_unquote(a.props["Event"] or_else ""), by_tag = true)   // a Kicker's
	if spot != nil {
		landing = spot.location
	} else {
		key := "KickVelocity" if "KickVelocity" in a.props else "JumpVelocity"
		landing = kick_landing(a.location, t3d_struct_vector(a.props[key] or_else "", {"X", "Y", "Z"}, 0), game)
	}
	return {position = from_unreal(floor, game), landing = from_unreal(landing, game)}
}

// The actor of that Name (or with by_tag, that Tag), or nil.
@(private)
t3d_find :: proc(actors: []T3D_Actor, name: string, by_tag := false) -> ^T3D_Actor {
	if name == "" do return nil
	for &x in actors {
		key := t3d_unquote(x.props["Tag"] or_else "") if by_tag else x.name
		if strings.equal_fold(key, name) do return &x
	}
	return nil
}

@(private)
t3d_unquote :: proc(text: string) -> string { return strings.trim(strings.trim_space(text), "\"") }

@(private)
t3d_num :: proc(a: ^T3D_Actor, key: string, default: f32) -> f32 {
	v, ok := strconv.parse_f32(a.props[key] or_else "")
	return v if ok else default
}

// The world axes of an Unreal rotation (Pitch, Yaw, Roll), as Unreal's rotation matrix has them.
@(private)
t3d_axes :: proc(r: scene.Vec3) -> (x, y, z: scene.Vec3) {
	k := f32(math.TAU) / TURN
	sp, cp := math.sin(r.x * k), math.cos(r.x * k)
	sy, cy := math.sin(r.y * k), math.cos(r.y * k)
	sr, cr := math.sin(r.z * k), math.cos(r.z * k)
	x = {cp * cy, cp * sy, sp}
	y = {sr * sp * cy - cr * sy, sr * sp * sy + cr * cy, -sr * cp}
	z = {-(cr * sp * cy + sr * sy), cy * sr - cr * sp * sy, cr * cp}
	return
}

@(private)
t3d_light :: proc(a: ^T3D_Actor, class: string, game: quake.Item_Game) -> levels.Imported_Light {
	num :: proc(a: ^T3D_Actor, key: string, default: f32) -> f32 {
		v, ok := strconv.parse_f32(a.props[key] or_else "")
		return v if ok else default
	}
	bright := num(a, "LightBrightness", 64)
	hue := num(a, "LightHue", 0) / 255
	sat := 1 - num(a, "LightSaturation", 255) / 255   // Unreal's 255 is white
	l := levels.Imported_Light{position = from_unreal(a.location, game), color = hue_color(hue, sat), brightness = bright / 128}
	if strings.equal_fold(class, "Spotlight") || (a.props["LightEffect"] or_else "") == "LE_Spotlight" {
		x, _, _ := t3d_axes(a.rotation)
		l.aim = from_unreal_dir(x)
		l.spot = math.acos(clamp(1 - num(a, "LightCone", 128) / 256, -1, 1))
	}
	return l
}

// A colour of the given hue and saturation (0..1) with its largest part at 1.
@(private)
hue_color :: proc(hue, sat: f32) -> scene.Vec3 {
	h := (hue - math.floor(hue)) * 6
	f := h - math.floor(h)
	p, q, t := 1 - sat, 1 - sat * f, 1 - sat * (1 - f)
	switch int(h) % 6 {
	case 0: return {1, t, p}
	case 1: return {q, 1, p}
	case 2: return {p, 1, t}
	case 3: return {p, q, 1}
	case 4: return {t, p, 1}
	}
	return {1, p, q}
}

@(private)
scene_dot :: proc(a, b: scene.Vec3) -> f32 { return a.x * b.x + a.y * b.y + a.z * b.z }

@(private)
slice_has :: proc(list: []string, s: string) -> bool {
	for x in list do if strings.equal_fold(x, s) do return true
	return false
}

// The value of Key=value on a Begin line ("" when absent).
@(private)
t3d_attr :: proc(line, key: string) -> string {
	for f in strings.fields(line, context.temp_allocator) {
		if len(f) > len(key) && f[len(key)] == '=' && strings.equal_fold(f[:len(key)], key) do return f[len(key) + 1:]
	}
	return ""
}

@(private)
t3d_split_word :: proc(line: string) -> (word, rest: string) {
	sp := strings.index_any(line, " \t")
	if sp < 0 do return line, ""
	return line[:sp], strings.trim_space(line[sp:])
}

// "x,y,z" as written after Vertex, Origin and the like.
@(private)
t3d_vector :: proc(text: string) -> (p: scene.Vec3, ok: bool) {
	rest := text
	for i in 0 ..< 3 {
		part := rest
		if comma := strings.index_byte(rest, ','); comma >= 0 {
			part, rest = rest[:comma], rest[comma + 1:]
		} else {
			if i < 2 do return {}, false
			rest = ""
		}
		p[i] = strconv.parse_f32(strings.trim_space(part)) or_return
	}
	return p, true
}

// A struct value such as (X=1,Y=2) or (Pitch=0,Yaw=16384); missing fields are `missing`.
@(private)
t3d_struct_vector :: proc(text: string, keys: [3]string, missing: f32) -> scene.Vec3 {
	out := scene.Vec3{missing, missing, missing}
	for key, i in keys {
		at := 0
		for at < len(text) {
			j := strings.index(text[at:], key)
			if j < 0 do break
			j += at
			before := text[j - 1] if j > 0 else '('
			end := j + len(key)
			if (before == '(' || before == ',') && end < len(text) && text[end] == '=' {
				num := text[end + 1:]
				if stop := strings.index_any(num, ",)"); stop >= 0 do num = num[:stop]
				if v, ok := strconv.parse_f32(strings.trim_space(num)); ok do out[i] = v
				break
			}
			at = end
		}
	}
	return out
}

// MainScale / PostScale: (Scale=(X=..,Y=..,Z=..),SheerAxis=..); a missing part is 1.
@(private)
t3d_scale :: proc(text: string) -> scene.Vec3 {
	at := strings.index(text, "Scale=(")
	if at < 0 do return 1
	inner := text[at + len("Scale="):]
	if close := strings.index_byte(inner, ')'); close >= 0 do inner = inner[:close + 1]
	return t3d_struct_vector(inner, {"X", "Y", "Z"}, 1)
}

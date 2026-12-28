// SPDX-License-Identifier: GPL-2.0-or-later
// Export one rigged, keyed model as a Quake III player: models/players/NAME/ with lower, upper and
// head .md3, animation.cfg, the three default skins, a picture per surface and the icon, packed
// as NAME.pk3.
//
// Bone names mark the parts: "waist" (or spine, torso, chest) starts the upper body and "head"
// (or neck) the head; each takes its bone and the bones under it, the rest is the legs. The weapon
// hand is a bone named hand or wrist. Moves named on the Rig tab (rig_moves.odin) fill the game's
// 25 animation sequences; a missing move takes the nearest one there is (see PLAYER_ANIMS).
package quake3

import "core:fmt"
import "core:math/linalg"
import "core:path/filepath"
import "core:strings"
import "src:games/quake"
import "src:scene"
import "src:texture"

PLAYER_HEIGHT :: 56   // the standing player box is 56 units, feet at -24; the size when none is chosen
PLAYER_FEET :: -24
PLAYER_FPS :: 10      // the rig's Frame slider counts 10 a second

Player_Part :: enum { Legs, Upper, Head }

// The way the model looks in the scene; it is turned to look forward in the game.
Player_Front :: enum { Plus_Z, Plus_X, Minus_Z, Minus_X }
PLAYER_FRONT_NAMES := [Player_Front]string{.Plus_Z = "+Z", .Plus_X = "+X", .Minus_Z = "-Z", .Minus_X = "-X"}

// A sequence of animation.cfg, in the game's order: which file it plays from, the moves it takes
// (the first one marked wins), whether it loops, and whether it is the last frame of the one before.
Player_Anim :: struct {
	name:  string,
	part:  Player_Part,   // Legs: lower.md3; Upper: upper.md3; Head here means "both"
	moves: [4]Maybe(scene.Player_Move),
	loop:  bool,
	dead:  bool,
}

PLAYER_ANIMS := [25]Player_Anim {
	{name = "BOTH_DEATH1", part = .Head, moves = {.Death, .Stand, nil, nil}},
	{name = "BOTH_DEAD1", part = .Head, dead = true},
	{name = "BOTH_DEATH2", part = .Head, moves = {.Death, .Stand, nil, nil}},
	{name = "BOTH_DEAD2", part = .Head, dead = true},
	{name = "BOTH_DEATH3", part = .Head, moves = {.Death, .Stand, nil, nil}},
	{name = "BOTH_DEAD3", part = .Head, dead = true},
	{name = "TORSO_GESTURE", part = .Upper, moves = {.Gesture, .Stand, nil, nil}},
	{name = "TORSO_ATTACK", part = .Upper, moves = {.Attack, .Stand, nil, nil}},
	{name = "TORSO_ATTACK2", part = .Upper, moves = {.Attack, .Stand, nil, nil}},
	{name = "TORSO_DROP", part = .Upper, moves = {.Drop, .Stand, nil, nil}},
	{name = "TORSO_RAISE", part = .Upper, moves = {.Raise, .Stand, nil, nil}},
	{name = "TORSO_STAND", part = .Upper, moves = {.Stand, nil, nil, nil}, loop = true},
	{name = "TORSO_STAND2", part = .Upper, moves = {.Stand, nil, nil, nil}, loop = true},
	{name = "LEGS_WALKCR", part = .Legs, moves = {.Crouch_Walk, .Walk, .Stand, nil}, loop = true},
	{name = "LEGS_WALK", part = .Legs, moves = {.Walk, .Stand, nil, nil}, loop = true},
	{name = "LEGS_RUN", part = .Legs, moves = {.Run, .Walk, .Stand, nil}, loop = true},
	{name = "LEGS_BACK", part = .Legs, moves = {.Back, .Run, .Walk, .Stand}, loop = true},
	{name = "LEGS_SWIM", part = .Legs, moves = {.Swim, .Stand, nil, nil}, loop = true},
	{name = "LEGS_JUMP", part = .Legs, moves = {.Jump, .Stand, nil, nil}},
	{name = "LEGS_LAND", part = .Legs, moves = {.Land, .Stand, nil, nil}},
	{name = "LEGS_JUMPB", part = .Legs, moves = {.Jump, .Stand, nil, nil}},
	{name = "LEGS_LANDB", part = .Legs, moves = {.Land, .Stand, nil, nil}},
	{name = "LEGS_IDLE", part = .Legs, moves = {.Stand, nil, nil, nil}, loop = true},
	{name = "LEGS_IDLECR", part = .Legs, moves = {.Crouch, .Stand, nil, nil}, loop = true},
	{name = "LEGS_TURN", part = .Legs, moves = {.Turn, .Stand, nil, nil}, loop = true},
}

Player_Bones :: struct { waist, head, hand: int }

@(private = "file")
name_has :: proc(name: string, words: ..string) -> bool {
	low := strings.to_lower(name, context.temp_allocator)
	for w in words do if strings.contains(low, w) do return true
	return false
}

@(private = "file")
name_is_right :: proc(name: string) -> bool {
	low := strings.to_lower(name, context.temp_allocator)
	if strings.contains(low, "right") do return true
	for sep in ([4]string{".r", "_r", "-r", " r"}) do if strings.has_suffix(low, sep) do return true
	return strings.has_prefix(low, "r_") || strings.has_prefix(low, "r.")
}

@(private = "file")
bone_under :: proc(m: scene.Mesh, bone, top: int) -> bool {
	b := bone
	for _ in 0 ..= len(m.bones) {
		if b == top do return true
		if b < 0 || b >= len(m.bones) do return false
		b = m.bones[b].parent
	}
	return false
}

@(private = "file")
first_named :: proc(m: scene.Mesh, words: ..string) -> int {
	for w in words do for b, i in m.bones do if name_has(b.name, w) do return i
	return -1
}

// The waist, head and weapon-hand bones, or a message saying what to name.
player_bones :: proc(m: scene.Mesh) -> (pb: Player_Bones, message: string) {
	pb.waist = first_named(m, "waist", "spine", "torso", "chest")
	pb.head = first_named(m, "head", "neck")
	if pb.waist < 0 || pb.head < 0 || pb.head == pb.waist || !bone_under(m, pb.head, pb.waist) {
		return pb, "Name a bone \"waist\" and a bone \"head\" above it"
	}
	pb.hand = -1
	for b, i in m.bones do if name_has(b.name, "hand", "wrist") && bone_under(m, i, pb.waist) && !bone_under(m, i, pb.head) {
		if pb.hand < 0 || (name_is_right(b.name) && !name_is_right(m.bones[pb.hand].name)) do pb.hand = i
	}
	if pb.hand < 0 {
		// The arm end on the model's right: it faces +Z, so its right is -X.
		for _, i in m.bones do if scene.bone_is_ik_end(m, i) && bone_under(m, i, pb.waist) && !bone_under(m, i, pb.head) {
			if pb.hand < 0 || scene.bone_joint_rest(m, i).x < scene.bone_joint_rest(m, pb.hand).x do pb.hand = i
		}
	}
	if pb.hand < 0 do pb.hand = pb.waist
	return pb, ""
}

// Lowercase letters, digits and _ only: Quake's skin files split on commas and spaces.
player_clean_name :: proc(name: string, fallback: string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	for r in strings.to_lower(name, context.temp_allocator) {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') || r == '_' do strings.write_rune(&b, r)
		else if strings.builder_len(b) > 0 do strings.write_byte(&b, '_')
	}
	out := strings.trim_right(strings.to_string(b), "_")
	if len(out) > 40 do out = out[:40]
	return out if out != "" else strings.clone(fallback, allocator)
}

// Quake III cuts a surface name's last two letters when the first of them is "_" (so the smaller
// copies head_1.md3 and head_2.md3 share a skin): "body_2" would lose its skin. Such a name gets an x.
player_surface_name :: proc(name: string) -> string {
	if len(name) > 2 && name[len(name) - 2] == '_' do return fmt.tprintf("%sx", name)
	return name
}

// Where a sequence's frames come from on the key timeline.
Anim_Source :: struct { first, count: int, reverse: bool }

@(private = "file")
anim_sources :: proc(m: scene.Mesh) -> (src: [25]Anim_Source) {
	for a, i in PLAYER_ANIMS {
		if a.dead {
			d := src[i - 1]
			src[i] = {first = d.first + d.count - 1, count = 1}
			continue
		}
		src[i] = {first = 0, count = 1}   // no move marked at all: frame 0, still
		for mv, k in a.moves {
			move, has := mv.?
			if !has do break
			if first, count, ok := scene.mesh_move_range(m, move); ok {
				// Walking backwards without its own move: the run or walk played the other way.
				src[i] = {first = first, count = count, reverse = a.name == "LEGS_BACK" && k > 0 && move != .Stand}
				break
			}
		}
	}
	return
}

// The model at one frame: every point in export space and the three bones' places.
@(private = "file")
Pose_Sample :: struct {
	points: []scene.Vec3,
	origin: [3]scene.Vec3,             // waist, head, hand joints
	turn:   [3]matrix[3, 3]f32,
}

@(private = "file")
Export_Space :: struct { center: scene.Vec3, size: f32, turn: matrix[3, 3]f32 }

// Turn the model so its front looks down Quake's +X, at the chosen height, feet at -24.
@(private = "file")
to_export :: proc(e: Export_Space, p: scene.Vec3) -> scene.Vec3 {
	return e.turn * ((p - e.center) * e.size) + {0, PLAYER_FEET, 0}
}

@(private = "file")
front_turn :: proc(front: Player_Front) -> matrix[3, 3]f32 {
	switch front {
	case .Plus_Z:  return {0, 0, 1, 0, 1, 0, -1, 0, 0}
	case .Plus_X:  return 1
	case .Minus_Z: return {0, 0, -1, 0, 1, 0, 1, 0, 0}
	case .Minus_X: return {-1, 0, 0, 0, 1, 0, 0, 0, -1}
	}
	return 1
}

@(private = "file")
sample_pose :: proc(work: ^scene.Mesh, e: Export_Space, pb: Player_Bones, frame: int) -> (out: Pose_Sample) {
	scene.mesh_pose_at(work, f32(frame))
	pts := scene.mesh_points(work^)
	out.points = make([]scene.Vec3, len(pts), context.temp_allocator)
	for p, i in pts do out.points[i] = to_export(e, p)
	world := scene.bone_posed_world(work^)
	for bone, k in ([3]int{pb.waist, pb.head, pb.hand}) {
		move := world[bone] * linalg.inverse(work.bones[bone].rest)
		r := linalg.matrix3_from_matrix4(move)
		for c in 0 ..< 3 {   // keep it a pure turn
			col := linalg.normalize0(scene.Vec3{r[0, c], r[1, c], r[2, c]})
			r[0, c], r[1, c], r[2, c] = col.x, col.y, col.z
		}
		out.turn[k] = e.turn * r * linalg.transpose(e.turn)
		out.origin[k] = to_export(e, world[bone][3].xyz)
	}
	return
}

@(private = "file")
tag_frame :: proc(origin: scene.Vec3, r: matrix[3, 3]f32) -> scene.Mesh_Tag_Frame {
	return {origin = origin, axis = {{r[0, 0], r[1, 0], r[2, 0]}, {r[0, 1], r[1, 1], r[2, 1]}, {r[0, 2], r[1, 2], r[2, 2]}}}
}

@(private = "file")
PART_TAGS := [Player_Part][]string{.Legs = {"tag_torso"}, .Upper = {"tag_torso", "tag_head", "tag_weapon"}, .Head = {"tag_head"}}
@(private = "file")
PART_FILES := [Player_Part]string{.Legs = "lower", .Upper = "upper", .Head = "head"}

@(private = "file")
IDENTITY_TAG :: scene.Mesh_Tag_Frame{axis = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}}

// Which of the player's three models each face goes in. In temp memory.
@(private = "file")
player_face_parts :: proc(m: scene.Mesh, pb: Player_Bones) -> []Player_Part {
	// Each point's part from its heaviest bone; each face's from most of its corners.
	bone_part := make([]Player_Part, len(m.bones), context.temp_allocator)
	for _, i in m.bones {
		if bone_under(m, i, pb.head) do bone_part[i] = .Head
		else if bone_under(m, i, pb.waist) do bone_part[i] = .Upper
	}
	point_part := make([]Player_Part, len(m.positions), context.temp_allocator)
	for sk, i in m.skin {
		if i >= len(point_part) do break
		best := -1
		for k in 0 ..< 4 do if sk.weight[k] > 0 && int(sk.bone[k]) < len(m.bones) && (best < 0 || sk.weight[k] > sk.weight[best]) do best = k
		if best >= 0 do point_part[i] = bone_part[sk.bone[best]]
	}
	face_part := make([]Player_Part, len(m.faces), context.temp_allocator)
	for f, i in m.faces {
		votes: [Player_Part]int
		for c in f.first ..< f.first + f.count do votes[point_part[m.corners[c].vertex]] += 1
		for part in Player_Part do if votes[part] > votes[face_part[i]] do face_part[i] = part
	}
	return face_part
}

// The parts of a player that are too big for the game, which would refuse to load it.
Player_Over :: struct {
	count:     int,           // groups past what the game takes in one surface; 0 is a player that loads
	model:     Player_Part,   // the biggest one: where it is
	points:    int,
	triangles: int,
	splits:    bool,          // build_player's optimize makes it fit
}

player_over :: proc(m: scene.Mesh, limits := quake.GAME_LIMITS) -> (over: Player_Over) {
	pb, why := player_bones(m)
	if why != "" do return
	face_part := player_face_parts(m, pb)
	over.splits = true
	for model in Player_Part {
		some := m   // shares all but its faces
		some.faces = make([dynamic]scene.Mesh_Face, 0, len(m.faces), context.temp_allocator)
		for f, i in m.faces do if face_part[i] == model do append(&some.faces, f)
		parts_over(some, model, &over, limits)
	}
	return
}

// Counts the parts of one file.
@(private)
parts_over :: proc(m: scene.Mesh, model: Player_Part, over: ^Player_Over, limits: quake.MD3_Limits) {
	for p in quake.md3_parts(m, .Format) {
		if len(p.points) <= limits.points && len(p.tris) <= limits.triangles do continue
		over.count += 1
		if len(p.tris) > over.triangles do over.model, over.points, over.triangles = model, len(p.points), len(p.tris)
	}
	if len(quake.md3_parts(m, .Game, limits)) > quake.MD3_MAX_SURFACES do over.splits = false
}

// The bytes of every file of the player, named as they go in the pk3. Each entry's name and data
// are the caller's: free them with player_entries_free. On failure message says why. optimize splits
// parts that are too big for the game, which player_over finds; far adds the far versions of each part (see add_far),
// and what message says of them may come with ok.
build_player :: proc(m: scene.Mesh, color: scene.Vec3, name: string, height: f32 = PLAYER_HEIGHT, front := Player_Front.Plus_Z, optimize := false, limits := quake.GAME_LIMITS, far := false) -> (entries: [dynamic]Zip_Entry, ok: bool, message: string) {
	if len(m.bones) == 0 do return nil, false, "Add bones on the Rig tab first"
	pb, why := player_bones(m)
	if why != "" do return nil, false, why
	if len(m.faces) == 0 do return nil, false, "The model has no faces"
	dir := fmt.tprintf("models/players/%s/", name)

	// Export space from the rest shape.
	lo, hi := scene.Vec3{1e30, 1e30, 1e30}, scene.Vec3{-1e30, -1e30, -1e30}
	for p in m.positions do lo, hi = linalg.min(lo, p), linalg.max(hi, p)
	if hi.y - lo.y < 1e-6 do return nil, false, "The model is flat: it needs some height"
	// The player stands on its waist's line: an arm held out does not push the body off centre.
	waist := scene.bone_joint_rest(m, pb.waist)
	e := Export_Space{center = {waist.x, lo.y, waist.z}, size = height / (hi.y - lo.y), turn = front_turn(front)}

	face_part := player_face_parts(m, pb)

	// Surface names: one per group, lowercase and different from each other.
	surf := make([]string, max(len(m.groups), 1), context.temp_allocator)
	for g in 0 ..< len(surf) {
		base := player_surface_name(player_clean_name(m.groups[g] if g < len(m.groups) else "", "skin"))
		name_try := base
		for n := 2; ; n += 1 {
			taken := false
			for other in surf[:g] do if other == name_try do taken = true
			if !taken do break
			name_try = fmt.tprintf("%s_part%d", base, n)
		}
		surf[g] = name_try
	}

	// The frames each file holds, in the game's order: BOTH first in both, then TORSO or LEGS.
	src := anim_sources(m)
	lower_frames, upper_frames: [dynamic]int
	lower_frames.allocator = context.temp_allocator
	upper_frames.allocator = context.temp_allocator
	for a, i in PLAYER_ANIMS {
		s := src[i]
		for k in 0 ..< s.count {
			f := s.first + (s.count - 1 - k if s.reverse else k)
			if a.part != .Legs do append(&upper_frames, f)
			if a.part != .Upper do append(&lower_frames, f)
		}
	}
	if len(lower_frames) > quake.MD3_MAX_FRAMES || len(upper_frames) > quake.MD3_MAX_FRAMES {
		return nil, false, "Too many frames for Quake III (1024 a file): shorten the moves"
	}

	// Sample each timeline frame once.
	work := scene.mesh_clone(m)
	defer scene.mesh_destroy(&work)
	samples := make(map[int]Pose_Sample, allocator = context.temp_allocator)
	for f in lower_frames do if f not_in samples do samples[f] = sample_pose(&work, e, pb, f)
	for f in upper_frames do if f not_in samples do samples[f] = sample_pose(&work, e, pb, f)

	entries = make([dynamic]Zip_Entry)
	add :: proc(entries: ^[dynamic]Zip_Entry, name: string, data: []u8) {
		append(entries, Zip_Entry{name = strings.clone(name), data = data})
	}
	fail :: proc(entries: ^[dynamic]Zip_Entry, why: string) -> ([dynamic]Zip_Entry, bool, string) {
		player_entries_free(entries)
		return nil, false, why
	}

	// The three models.
	for part in Player_Part {
		frames := lower_frames[:] if part == .Legs else upper_frames[:]
		pm: scene.Mesh
		defer scene.mesh_destroy(&pm)
		for g in 0 ..< len(surf) {
			append(&pm.groups, strings.clone(surf[g]))
			append(&pm.group_images, strings.clone(fmt.tprintf("%s%s.tga", dir, surf[g])))
		}
		for fi in 0 ..< len(frames) {
			s := samples[frames[fi]]
			pos: ^[dynamic]scene.Vec3
			if fi == 0 {
				pos = &pm.positions
			} else {
				append(&pm.frames, make([dynamic]scene.Vec3, 0, len(s.points)))
				pos = &pm.frames[len(pm.frames) - 1]
			}
			anchor, turn := scene.Vec3{}, linalg.identity(matrix[3, 3]f32)
			if part == .Upper do anchor, turn = s.origin[0], s.turn[0]
			if part == .Head do anchor, turn = s.origin[1], s.turn[1]
			back := linalg.transpose(turn)
			for p in s.points do append(pos, back * (p - anchor))
		}
		// Tags, in every frame.
		tag_names := PART_TAGS[part]
		for tn in tag_names {
			tag := scene.Mesh_Tag{name = strings.clone(tn)}
			for f in frames {
				s := samples[f]
				back := linalg.transpose(s.turn[0])
				switch {
				case part == .Legs:
					append(&tag.frames, tag_frame(s.origin[0], s.turn[0]))
				case part == .Upper && tn == "tag_head":
					append(&tag.frames, tag_frame(back * (s.origin[1] - s.origin[0]), back * s.turn[1]))
				case part == .Upper && tn == "tag_weapon":
					append(&tag.frames, tag_frame(back * (s.origin[2] - s.origin[0]), back * s.turn[2]))
				case:
					append(&tag.frames, IDENTITY_TAG)
				}
			}
			append(&pm.tags, tag)
		}
		for f, i in m.faces {
			if face_part[i] != part do continue
			vs := make([]u32, f.count, context.temp_allocator)
			uvs := make([][2]f32, f.count, context.temp_allocator)
			for c, k in m.corners[f.first:f.first + f.count] do vs[k], uvs[k] = c.vertex, c.uv
			scene.mesh_add_face(&pm, vs, uvs, f.group, f.smooth)
		}
		file_name := PART_FILES[part]
		fit := quake.MD3_Fit.Game if optimize else .Format
		bytes, wok, wmsg := quake.write_md3(pm, fmt.tprintf("%s%s.md3", dir, file_name), fit, limits)
		if !wok do return fail(&entries, fmt.tprintf("%s.md3: %s", file_name, wmsg))
		add(&entries, fmt.tprintf("%s%s.md3", dir, file_name), bytes)
		// The parts go on meeting where they were cut, so their open edges stay.
		if far do if note := add_far(&entries, pm, fmt.tprintf("%s%s", dir, file_name), fit, limits, keep_rims = true); note != "" {
			message = fmt.tprintf("%s%s%s", message, "; " if message != "" else "", note)
		}

		// Its skin: the tags, then every surface of this part.
		sb := strings.builder_make(context.temp_allocator)
		for tn in tag_names do fmt.sbprintf(&sb, "%s,\n", tn)
		for p in quake.md3_parts(pm, fit, limits) do fmt.sbprintf(&sb, "%s,%s%s.tga\n", p.name, dir, surf[p.group])
		add(&entries, fmt.tprintf("%s%s_default.skin", dir, file_name), transmute([]u8)strings.clone(strings.to_string(sb)))
	}

	// A picture per surface that has faces: the group's own picture, or the material's colour.
	mm := m
	used := make([]bool, len(surf), context.temp_allocator)
	pictures := make([]^texture.Texture, len(surf), context.temp_allocator)
	for f in m.faces do if int(f.group) < len(used) do used[f.group] = true
	for u, g in used {
		if !u do continue
		data: []u8
		if g < len(m.group_images) && m.group_images[g] != "" || g < len(m.group_texture_paths) && m.group_texture_paths[g] != "" {
			if tex, tok, _ := texture.load_mesh_group(&mm, g); tok && tex.width > 0 && tex.height > 0 {
				pictures[g] = tex
				data = texture_tga(tex)
			}
		}
		if data == nil do data = build_solid_tga(color, 8, 8)
		add(&entries, fmt.tprintf("%s%s.tga", dir, surf[g]), data)
	}
	add(&entries, fmt.tprintf("%sicon_default.tga", dir), player_icon(m, e, face_part, pictures, color))
	add(&entries, fmt.tprintf("%sanimation.cfg", dir), transmute([]u8)player_animation_cfg(src))
	return entries, true, message
}

player_entries_free :: proc(entries: ^[dynamic]Zip_Entry) {
	for en in entries {
		delete(en.name)
		delete(en.data)
	}
	delete(entries^)
	entries^ = nil
}

// animation.cfg: first frame, frames, looping frames and frames a second for all 25 sequences.
// The game numbers the legs after the torso and takes the torso count off again when it loads.
player_animation_cfg :: proc(src: [25]Anim_Source) -> string {
	sb := strings.builder_make()
	strings.write_string(&sb, "// animation config file, written by odinray\n\nsex m\n\nfootsteps normal\n\nheadoffset 0 0 0\n\n")
	strings.write_string(&sb, "// first frame, num frames, looping frames, frames per second\n\n")
	both, torso := 0, 0
	for a, i in PLAYER_ANIMS do switch a.part {
	case .Head:  both += src[i].count
	case .Upper: torso += src[i].count
	case .Legs:
	}
	at := [Player_Part]int{.Head = 0, .Upper = both, .Legs = both + torso}
	for a, i in PLAYER_ANIMS {
		s := src[i]
		fmt.sbprintf(&sb, "%d\t%d\t%d\t%d\t\t// %s\n", at[a.part], s.count, s.count if a.loop else 0, PLAYER_FPS, a.name)
		at[a.part] += s.count
	}
	return strings.to_string(sb)
}

// A texture as a 24-bit TGA, rows top first as the texture holds them.
@(private = "file")
texture_tga :: proc(tex: ^texture.Texture) -> []u8 {
	w, h := min(tex.width, tga_max_size), min(tex.height, tga_max_size)
	if len(tex.pixels) < tex.width * tex.height * 4 do return nil
	rgb := make([dynamic]u8, 0, w * h * 3)
	for y in 0 ..< h do for x in 0 ..< w {
		i := (y * tex.width + x) * 4
		append(&rgb, tex.pixels[i], tex.pixels[i + 1], tex.pixels[i + 2])
	}
	return encode_tga(rgb, w, h)
}

PLAYER_ICON :: 64

// The scoreboard icon: the head seen from the front, flat shaded, on dark grey.
@(private = "file")
player_icon :: proc(m: scene.Mesh, e: Export_Space, face_part: []Player_Part, pictures: []^texture.Texture, color: scene.Vec3) -> []u8 {
	N :: PLAYER_ICON
	pts := make([]scene.Vec3, len(m.positions), context.temp_allocator)
	for p, i in m.positions do pts[i] = to_export(e, p)
	// Fit the head (from the front: right is -Z, up is +Y) into the picture with a small margin.
	lo, hi := [2]f32{1e30, 1e30}, [2]f32{-1e30, -1e30}
	for f, i in m.faces do if face_part[i] == .Head {
		for c in f.first ..< f.first + f.count {
			p := pts[m.corners[c].vertex]
			lo, hi = linalg.min(lo, [2]f32{-p.z, p.y}), linalg.max(hi, [2]f32{-p.z, p.y})
		}
	}
	color_buf := make([]scene.Vec3, N * N, context.temp_allocator)
	depth := make([]f32, N * N, context.temp_allocator)
	for &c in color_buf do c = {0.05, 0.05, 0.05}
	for &d in depth do d = -1e30
	if hi.x > lo.x {
		scale := f32(N - 8) / max(hi.x - lo.x, hi.y - lo.y)
		mid := (lo + hi) / 2
		screen :: proc(p: scene.Vec3, mid: [2]f32, scale: f32) -> [2]f32 {
			return {f32(N) / 2 + (-p.z - mid.x) * scale, f32(N) / 2 - (p.y - mid.y) * scale}
		}
		light := linalg.normalize(scene.Vec3{1, 0.6, -0.4})
		tri := make([]u32, 3 * 64, context.temp_allocator)
		for f, i in m.faces {
			if face_part[i] != .Head || f.count < 3 || f.count > 66 do continue
			base := color
			if int(f.group) < len(pictures) && pictures[f.group] != nil {
				tex := pictures[f.group]
				uv: [2]f32
				for c in f.first ..< f.first + f.count do uv += m.corners[c].uv
				base = texture.sample(tex, uv / f32(f.count)).rgb
			}
			n := scene.mesh_face_triangles(m, pts, f, tri)
			for t in 0 ..< n {
				a, b, c := pts[m.corners[tri[t * 3]].vertex], pts[m.corners[tri[t * 3 + 1]].vertex], pts[m.corners[tri[t * 3 + 2]].vertex]
				normal := linalg.normalize0(linalg.cross(b - a, c - a))
				if normal.x <= 0 do continue   // facing away from the viewer at +X
				shade := base * (0.35 + 0.65 * max(linalg.dot(normal, light), 0))
				sa, sb, sc := screen(a, mid, scale), screen(b, mid, scale), screen(c, mid, scale)
				area := (sb.x - sa.x) * (sc.y - sa.y) - (sb.y - sa.y) * (sc.x - sa.x)
				if abs(area) < 1e-9 do continue
				x0, x1 := max(int(min(sa.x, sb.x, sc.x)), 0), min(int(max(sa.x, sb.x, sc.x)) + 1, N - 1)
				y0, y1 := max(int(min(sa.y, sb.y, sc.y)), 0), min(int(max(sa.y, sb.y, sc.y)) + 1, N - 1)
				for y in y0 ..= y1 do for x in x0 ..= x1 {
					p := [2]f32{f32(x) + 0.5, f32(y) + 0.5}
					w0 := ((sb.x - p.x) * (sc.y - p.y) - (sb.y - p.y) * (sc.x - p.x)) / area
					w1 := ((sc.x - p.x) * (sa.y - p.y) - (sc.y - p.y) * (sa.x - p.x)) / area
					w2 := 1 - w0 - w1
					if w0 < 0 || w1 < 0 || w2 < 0 do continue
					d := w0 * a.x + w1 * b.x + w2 * c.x
					if d <= depth[y * N + x] do continue
					depth[y * N + x] = d
					color_buf[y * N + x] = shade
				}
			}
		}
	}
	rgb := make([dynamic]u8, 0, N * N * 3)
	for c in color_buf {
		px := srgb_bytes(c)
		append(&rgb, px[0], px[1], px[2])
	}
	return encode_tga(rgb, N, N)
}

// Write NAME.pk3 into out_dir. Returns the path written, or ok false and why.
export_player :: proc(m: scene.Mesh, color: scene.Vec3, name, out_dir: string, height: f32 = PLAYER_HEIGHT, front := Player_Front.Plus_Z, optimize := false, limits := quake.GAME_LIMITS, far := false) -> (path: string, ok: bool, message: string) {
	entries, bok, why := build_player(m, color, name, height, front, optimize, limits, far)
	if !bok do return "", false, why
	defer player_entries_free(&entries)
	path, _ = filepath.join({out_dir, fmt.tprintf("%s.pk3", name)}, context.temp_allocator)
	wok, wmsg := write_pk3(path, entries[:])
	if !wok {
		defer delete(wmsg)
		return "", false, strings.clone(wmsg, context.temp_allocator)
	}
	return path, true, why
}

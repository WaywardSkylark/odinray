// SPDX-License-Identifier: GPL-2.0-or-later
// A rigged, keyed model as a Quake III player: the files are read back and checked against the
// format the game loads (tags in every frame, animation.cfg's frames inside the models, skins
// naming the surfaces), plus the named moves through undo and the scene file.
package tests

import "core:math"
import "core:math/linalg"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games/quake"
import "src:games/quake3"
import "src:scene"
import "src:scenefile"

// A box from lo to hi added to m in group g.
@(private = "file")
add_box :: proc(m: ^scene.Mesh, lo, hi: scene.Vec3, g: u16) {
	b := scene.mesh_box(hi - lo)
	defer scene.mesh_destroy(&b)
	base := u32(len(m.positions))
	for p in b.positions do append(&m.positions, p + (lo + hi) / 2)
	for f in b.faces {
		vs := make([]u32, f.count, context.temp_allocator)
		uvs := make([][2]f32, f.count, context.temp_allocator)
		for c, k in b.corners[f.first:f.first + f.count] do vs[k], uvs[k] = c.vertex + base, c.uv
		scene.mesh_add_face(m, vs, uvs, g)
	}
}

// A blocky person 1.9 tall: legs to 1, body to 1.6, head to 1.9, an arm on the right (-X).
// Bones: Hips, Leg, Spine (the waist), Head, Arm, Hand_R. Every point follows one bone.
@(private = "file")
person_scene :: proc(s: ^scene.Scene, waist_name := "Spine") -> scene.Mesh_ID {
	m: scene.Mesh
	append(&m.groups, strings.clone("Body Skin"), strings.clone("Face"))
	add_box(&m, {-0.2, 0, -0.1}, {0.2, 1, 0.1}, 0)
	add_box(&m, {-0.25, 1, -0.12}, {0.25, 1.6, 0.12}, 0)
	add_box(&m, {-0.6, 1.4, -0.05}, {-0.25, 1.5, 0.05}, 0)
	add_box(&m, {-0.12, 1.6, -0.12}, {0.12, 1.9, 0.12}, 1)
	append(&m.bones,
		rig_bone("Hips", -1, {0, 1, 0}), rig_bone("Leg", 0, {0, 0.9, 0}), rig_bone(waist_name, 0, {0, 1.1, 0}),
		rig_bone("Head", 2, {0, 1.6, 0}), rig_bone("Arm", 2, {-0.25, 1.45, 0}), rig_bone("Hand_R", 4, {-0.55, 1.45, 0}))
	for p in m.positions {
		bone := u16(1)
		if p.y > 1.61 do bone = 3
		else if p.x < -0.26 do bone = 5
		else if p.y > 1.01 || abs(p.x) > 0.21 do bone = 2
		append(&m.skin, scene.Mesh_Skin{bone = {bone, 0, 0, 0}, weight = {1, 0, 0, 0}})
	}
	return rig_add_test_mesh(s, m, "Blocky Bob")
}

@(private = "file")
entry :: proc(entries: []quake3.Zip_Entry, name: string) -> []u8 {
	for e in entries do if e.name == name do return e.data
	return nil
}

@(private = "file")
Cfg_Line :: struct { first, count, loop, fps: int }

// The 25 sequences of an animation.cfg, with the legs offset the game takes off.
@(private = "file")
read_cfg :: proc(t: ^testing.T, text: string) -> (lines: [dynamic]Cfg_Line) {
	lines.allocator = context.temp_allocator
	for raw in strings.split_lines(text, context.temp_allocator) {
		line := strings.trim_space(raw)
		if line == "" || !strings.contains_any(line[:1], "0123456789") do continue
		if i := strings.index(line, "//"); i >= 0 do line = line[:i]
		f := strings.fields(line, context.temp_allocator)
		testing.expectf(t, len(f) == 4, "a sequence line has four numbers: %q", line)
		if len(f) != 4 do continue
		n: [4]int
		for k in 0 ..< 4 do n[k], _ = strconv.parse_int(f[k])
		append(&lines, Cfg_Line{n[0], n[1], n[2], n[3]})
	}
	return
}

@(private = "file")
tag_of :: proc(m: scene.Mesh, name: string) -> ^scene.Mesh_Tag {
	for &tag in m.tags do if tag.name == name do return &tag
	return nil
}

@(test)
a_keyed_model_becomes_a_quake3_player :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := person_scene(&s)
	m := scene.find_mesh(&s, id)

	// Stand at frames 0-4 (a key at 0), Walk at 5-10 (keys at 5 and 10, the spine and leg turned).
	scene.mesh_set_key(&s, &h, id, 0)
	scene.mesh_set_key(&s, &h, id, 5)
	m = scene.find_mesh(&s, id)
	m.bones[1].turn = linalg.quaternion_angle_axis_f32(0.5, {1, 0, 0})
	m.bones[2].turn = linalg.quaternion_angle_axis_f32(0.3, {0, 1, 0})
	scene.mesh_set_key(&s, &h, id, 10)
	testing.expect(t, scene.mesh_cycle_move(&s, &h, id, 0), "name frame 0")
	testing.expect(t, scene.mesh_cycle_move(&s, &h, id, 5) && scene.mesh_cycle_move(&s, &h, id, 5), "name frame 5, twice")
	m = scene.find_mesh(&s, id)
	mv, ok := scene.mesh_move_of(m^, 7)
	testing.expect(t, ok && mv == .Walk, "frame 7 is in the walk")
	first, count, _ := scene.mesh_move_range(m^, .Stand)
	testing.expect(t, first == 0 && count == 5, "Stand runs to the frame before Walk")
	first, count, _ = scene.mesh_move_range(m^, .Walk)
	testing.expect(t, first == 5 && count == 6, "Walk runs to the last key")

	pb, why := quake3.player_bones(m^)
	testing.expectf(t, why == "" && pb.waist == 2 && pb.head == 3 && pb.hand == 5, "the bones are found by name: %v %s", pb, why)

	entries, built, message := quake3.build_player(m^, {0.8, 0.2, 0.2}, "bob")
	defer quake3.player_entries_free(&entries)
	testing.expectf(t, built, "the player builds: %s", message)
	if !built do return
	dir := "models/players/bob/"
	for name in ([?]string{"lower.md3", "upper.md3", "head.md3", "animation.cfg", "lower_default.skin",
		"upper_default.skin", "head_default.skin", "icon_default.tga", "body_skin.tga", "face.tga"}) {
		testing.expectf(t, entry(entries[:], strings.concatenate({dir, name}, context.temp_allocator)) != nil, "the pk3 holds %s", name)
	}
	testing.expect(t, len(entries) == 10, "and nothing else")

	read :: proc(t: ^testing.T, entries: []quake3.Zip_Entry, name: string) -> scene.Mesh {
		m, ok, msg := quake.read_md3(entry(entries, strings.concatenate({"models/players/bob/", name}, context.temp_allocator)))
		testing.expectf(t, ok, "%s reads back: %s", name, msg)
		return m
	}
	lower := read(t, entries[:], "lower.md3")
	defer scene.mesh_destroy(&lower)
	upper := read(t, entries[:], "upper.md3")
	defer scene.mesh_destroy(&upper)
	head := read(t, entries[:], "head.md3")
	defer scene.mesh_destroy(&head)
	lower_n, upper_n, head_n := 1 + len(lower.frames), 1 + len(upper.frames), 1 + len(head.frames)

	// Tags present, in every frame.
	for want in ([?]struct { m: ^scene.Mesh, tags: []string, n: int }{
		{&lower, {"tag_torso"}, lower_n}, {&upper, {"tag_torso", "tag_head", "tag_weapon"}, upper_n}, {&head, {"tag_head"}, head_n}}) {
		testing.expect(t, len(want.m.tags) == len(want.tags), "each model has just its tags")
		for name in want.tags {
			tag := tag_of(want.m^, name)
			testing.expectf(t, tag != nil && len(tag.frames) == want.n, "%s is in all %d frames", name, want.n)
		}
	}

	// animation.cfg: 25 sequences that fit the models exactly, legs offset as the game expects.
	cfg := read_cfg(t, string(entry(entries[:], "models/players/bob/animation.cfg")))
	testing.expect(t, len(cfg) == 25, "all 25 sequences")
	if len(cfg) != 25 do return
	skip := cfg[13].first - cfg[6].first   // LEGS_WALKCR minus TORSO_GESTURE, as cgame works it out
	both, torso, legs := 0, 0, 0
	for c, i in cfg {
		testing.expectf(t, c.count >= 1 && c.fps == 10, "sequence %d has frames at 10 a second", i)
		testing.expectf(t, c.loop == 0 || c.loop == c.count, "sequence %d loops all or none", i)
		switch {
		case i < 6:
			both += c.count
			testing.expectf(t, c.first + c.count <= min(lower_n, upper_n), "sequence %d is in both models", i)
		case i < 13:
			torso += c.count
			testing.expectf(t, c.first + c.count <= upper_n, "torso sequence %d is in upper.md3", i)
		case:
			legs += c.count
			testing.expectf(t, c.first - skip >= both && c.first - skip + c.count <= lower_n, "legs sequence %d is in lower.md3", i)
		}
	}
	testing.expectf(t, both + torso == upper_n && both + legs == lower_n, "the frame counts match: %d+%d=%d, %d+%d=%d", both, torso, upper_n, both, legs, lower_n)
	testing.expect(t, head_n == upper_n, "the head moves with the upper body's frames")
	testing.expect(t, cfg[11].count == 5 && cfg[11].loop == 5, "TORSO_STAND is the five Stand frames, looping")
	testing.expect(t, cfg[14].count == 6 && cfg[15].count == 6 && cfg[16].count == 6, "LEGS_WALK, and RUN and BACK filled from it")
	testing.expect(t, cfg[0].count == 5 && cfg[1].count == 1 && cfg[0].loop == 0, "no Death: DEATH1 takes Stand, DEAD1 one frame")
	testing.expect(t, cfg[18].loop == 0, "a jump plays once")

	// The waist sits where the Spine joint is, in Quake units: 56 tall, feet at -24.
	size := f32(56) / 1.9
	t0 := tag_of(lower, "tag_torso").frames[0]
	testing.expectf(t, abs(t0.origin.y - (1.1 * size - 24)) < 0.05 && abs(t0.origin.x) < 0.05, "tag_torso at the waist: %v", t0.origin)
	testing.expectf(t, linalg.length(t0.axis[0] - {1, 0, 0}) < 1e-3, "and upright at rest: %v", t0.axis)
	// In the walk the spine turns, and the torso tag turns with it.
	walk := cfg[14].first - skip
	tw := tag_of(lower, "tag_torso").frames[walk + 5]
	testing.expectf(t, abs(linalg.dot(tw.axis[0], {1, 0, 0}) - math.cos(f32(0.3))) < 0.02, "the torso turns 0.3 at the walk's last frame: %v", tw.axis)
	// Placed on tag_torso, the upper body starts where the legs end (y 1 in the model).
	ulo, _ := scene.mesh_bounds(upper)
	testing.expectf(t, abs(ulo.y + t0.origin.y - (1 * size - 24)) < 0.05, "the body meets the legs: %v", ulo.y + t0.origin.y)
	// The head is above its tag, the weapon tag out at the hand on the right.
	lo, _ := scene.mesh_bounds(head)
	testing.expectf(t, lo.y > -0.5, "the head is above the neck: lowest %v", lo.y)
	tag_weapon := tag_of(upper, "tag_weapon").frames[0]
	testing.expectf(t, tag_weapon.origin.z > 0.5 * size, "the weapon is at the right hand: %v", tag_weapon.origin)

	// Skins name exactly the surfaces each model has, and pictures that are in the pk3.
	for part in ([?]struct { m: ^scene.Mesh, skin: string }{{&lower, "lower"}, {&upper, "upper"}, {&head, "head"}}) {
		text := string(entry(entries[:], strings.concatenate({dir, part.skin, "_default.skin"}, context.temp_allocator)))
		named := 0
		for line in strings.split_lines(text, context.temp_allocator) {
			if line == "" || strings.has_prefix(line, "tag_") do continue
			comma := strings.index_byte(line, ',')
			testing.expectf(t, comma > 0, "a skin line is surface,picture: %q", line)
			if comma <= 0 do continue
			found := false
			for g in part.m.groups do if g == line[:comma] do found = true
			testing.expectf(t, found, "%s names surface %s of its model", part.skin, line[:comma])
			testing.expectf(t, entry(entries[:], line[comma + 1:]) != nil, "the picture %s is in the pk3", line[comma + 1:])
			named += 1
		}
		testing.expectf(t, named == len(part.m.groups), "%s names all %d surfaces", part.skin, len(part.m.groups))
	}
	testing.expect(t, len(head.groups) == 1 && head.groups[0] == "face", "the head is the Face group")

	// The icon shows something besides the background.
	icon := entry(entries[:], "models/players/bob/icon_default.tga")
	lit := 0
	for i := 18; i + 2 < len(icon); i += 3 do if icon[i] > 40 do lit += 1
	testing.expectf(t, len(icon) == 18 + 64 * 64 * 3 && lit > 200, "the icon is 64x64 with the head on it (%d lit)", lit)

	// Written to disk, the pk3 opens and holds the files.
	out := test_temp_path(t)
	path, wrote, wmsg := quake3.export_player(m^, {0.8, 0.2, 0.2}, "bob", out)
	testing.expectf(t, wrote, "the pk3 is written: %s", wmsg)
	cfg_back, found := quake3.read_pk3_entry(path, "models/players/bob/animation.cfg")
	defer delete(cfg_back)
	testing.expect(t, found && string(cfg_back) == string(entry(entries[:], "models/players/bob/animation.cfg")), "and animation.cfg reads back from it")
}

// The same person at another size and turned another way comes out the same player.
@(test)
a_player_takes_the_height_and_front_asked_for :: proc(t: ^testing.T) {
	bounds_of :: proc(t: ^testing.T, m: scene.Mesh, height: f32, front: quake3.Player_Front) -> (lo, hi, hand: scene.Vec3) {
		entries, ok, why := quake3.build_player(m, {1, 1, 1}, "bob", height, front)
		defer quake3.player_entries_free(&entries)
		if !testing.expectf(t, ok, "it builds: %s", why) do return
		lower, _, _ := quake.read_md3(entry(entries[:], "models/players/bob/lower.md3"))
		defer scene.mesh_destroy(&lower)
		upper, _, _ := quake.read_md3(entry(entries[:], "models/players/bob/upper.md3"))
		defer scene.mesh_destroy(&upper)
		lo, _ = scene.mesh_bounds(lower)
		_, hi = scene.mesh_bounds(upper)
		tag := tag_of(upper, "tag_weapon")
		if testing.expect(t, tag != nil, "there is a weapon tag") do hand = tag.frames[0].origin
		return
	}
	s: scene.Scene
	defer scene.destroy(&s)
	m := scene.find_mesh(&s, person_scene(&s))
	lo, _, hand := bounds_of(t, m^, 56, .Plus_Z)
	tall_lo, _, tall_hand := bounds_of(t, m^, 84, .Plus_Z)
	testing.expectf(t, abs(lo.y + 24) < 0.05 && abs(tall_lo.y + 24) < 0.05, "the feet stay at -24: %v %v", lo.y, tall_lo.y)
	testing.expectf(t, linalg.length(tall_hand - hand * 1.5) < 0.1, "84 is half as big again: %v %v", hand, tall_hand)

	// Turn the person a quarter round at a time, +Z to +X to -Z to -X: the front asked for undoes it.
	for front in quake3.Player_Front {
		_, _, turned := bounds_of(t, m^, 56, front)
		testing.expectf(t, linalg.length(turned - hand) < 0.05, "looking %v, the hand is in the same place: %v %v", front, turned, hand)
		for &p in m.positions do p = {p.z, p.y, -p.x}
		for &b in m.bones do b.rest = linalg.matrix4_rotate_f32(math.PI / 2, {0, 1, 0}) * b.rest
	}
}

@(test)
a_player_needs_a_waist_and_a_head :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := person_scene(&s, "Belly")
	m := scene.find_mesh(&s, id)
	entries, ok, message := quake3.build_player(m^, {1, 1, 1}, "bob")
	defer quake3.player_entries_free(&entries)
	testing.expect(t, !ok && strings.contains(message, "waist"), "without a waist bone it says what to name")
	// Unkeyed but named: every sequence is one still frame.
	rename_ok := scene.mesh_rename_bone(&s, &h, id, 2, "waist")
	testing.expect(t, rename_ok, "rename the waist")
	m = scene.find_mesh(&s, id)
	entries2, ok2, msg2 := quake3.build_player(m^, {1, 1, 1}, "bob")
	defer quake3.player_entries_free(&entries2)
	testing.expectf(t, ok2, "then it builds: %s", msg2)
	lower, lok, _ := quake.read_md3(entry(entries2[:], "models/players/bob/lower.md3"))
	defer scene.mesh_destroy(&lower)
	testing.expect(t, lok && 1 + len(lower.frames) == 6 + 12, "six BOTH and twelve LEGS sequences of one frame")
}

@(test)
moves_go_through_undo_and_the_scene_file :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := person_scene(&s)
	m := scene.find_mesh(&s, id)
	m.source = strings.clone("bob.glb")
	scene.mesh_cycle_move(&s, &h, id, 3)
	scene.mesh_cycle_move(&s, &h, id, 3)
	m = scene.find_mesh(&s, id)
	testing.expect(t, len(m.moves) == 1 && m.moves[0] == scene.Move_Mark{frame = 3, move = .Walk}, "two clicks: Walk at 3")
	testing.expect(t, scene.undo(&s, &h), "undo")
	m = scene.find_mesh(&s, id)
	testing.expect(t, len(m.moves) == 1 && m.moves[0].move == .Stand, "back to Stand")
	scene.redo(&s, &h)
	// Round the names to the end: after Death the mark goes away.
	for _ in 0 ..< len(scene.Player_Move) - 1 do scene.mesh_cycle_move(&s, &h, id, 3)
	testing.expect(t, len(scene.find_mesh(&s, id).moves) == 0, "after the last name the mark is gone")
	scene.undo(&s, &h)
	m = scene.find_mesh(&s, id)
	testing.expect(t, len(m.moves) == 1 && m.moves[0].move == .Death, "undo brings Death back")

	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "  move 3 death"), "a move line is written")
	fresh: scene.Scene
	defer scene.destroy(&fresh)
	fid := person_scene(&fresh)
	for _ in 0 ..< 2 {   // read twice, as for two nodes showing the model
		ok, msg := scenefile.apply_pose_line("move 3 death", &fresh, 0)
		if msg != "" do delete(msg)
		testing.expect(t, ok, "the move line reads back")
	}
	fm := scene.find_mesh(&fresh, fid)
	testing.expect(t, len(fm.moves) == 1 && fm.moves[0] == scene.Move_Mark{frame = 3, move = .Death}, "one mark, Death at 3")
	ok, msg := scenefile.apply_pose_line("move 3 dance", &fresh, 0)
	if msg != "" do delete(msg)
	testing.expect(t, !ok, "an unknown move is skipped")
}

// Quake III drops "_1", "_2" and the like from the end of a surface name, so no surface may end so.
@(test)
player_surface_names_survive_quake3 :: proc(t: ^testing.T) {
	testing.expect_value(t, quake3.player_surface_name("body"), "body")
	testing.expect_value(t, quake3.player_surface_name("body_2"), "body_2x")
	testing.expect_value(t, quake3.player_surface_name("a_b"), "a_bx")
	testing.expect_value(t, quake3.player_surface_name("skin_part2"), "skin_part2")
}

// A sheet of n by n quads bulging in y, in group g, every point on one bone.
@(private = "file")
add_sheet :: proc(m: ^scene.Mesh, n: int, y, size: f32, g, bone: u16) {
	base := u32(len(m.positions))
	for j in 0 ..= n do for i in 0 ..= n {
		x, z := f32(i) / f32(n) - 0.5, f32(j) / f32(n) - 0.5
		append(&m.positions, scene.Vec3{x * size, y - (x * x + z * z) * size, z * size})
		append(&m.skin, scene.Mesh_Skin{bone = {bone, 0, 0, 0}, weight = {1, 0, 0, 0}})
	}
	w := u32(n + 1)
	for j in 0 ..< u32(n) do for i in 0 ..< u32(n) {
		a := base + j * w + i
		scene.mesh_add_face(m, {a, a + w, a + w + 1, a + 1}, {{0, 0}, {0, 0}, {0, 0}, {0, 0}}, g)
	}
}

@(test)
a_player_too_big_for_the_game_is_found_and_optimized :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	id := person_scene(&s)
	m := scene.find_mesh(&s, id)
	testing.expect(t, quake3.player_over(m^).count == 0, "a small player loads as it is")
	add_sheet(m, 40, 1.9, 0.3, 1, 3)   // 3200 triangles, and two of the head itself
	over := quake3.player_over(m^)
	testing.expectf(t, over.count == 1 && over.model == .Head && over.triangles == 3202 && over.splits, "the head is too big, and can be split: %v", over)

	plain, pok, _ := quake3.build_player(m^, {1, 1, 1}, "bob")
	defer quake3.player_entries_free(&plain)
	split, sok, why := quake3.build_player(m^, {1, 1, 1}, "bob", optimize = true)
	defer quake3.player_entries_free(&split)
	if !testing.expectf(t, pok && sok, "both build: %s", why) do return
	dir := "models/players/bob/"
	whole, wok, _ := quake.read_md3(entry(plain[:], "models/players/bob/head.md3"))
	defer scene.mesh_destroy(&whole)
	head, hok, _ := quake.read_md3(entry(split[:], "models/players/bob/head.md3"))
	defer scene.mesh_destroy(&head)
	if !testing.expect(t, wok && hok, "both heads read back") do return
	testing.expectf(t, len(whole.groups) == 1 && len(head.groups) >= 2 && len(head.faces) == len(whole.faces), "the same triangles in %d parts", len(head.groups))
	testing.expect(t, string(entry(plain[:], "models/players/bob/lower.md3")) == string(entry(split[:], "models/players/bob/lower.md3")), "a part that fits is left alone")

	// Every piece is one the game takes, the triangles are the same ones in the same order, and
	// each point has the normal it had whole: no seam in the light.
	bytes := entry(split[:], "models/players/bob/head.md3")
	i32_at :: proc(b: []u8, at: int) -> int { return int(i32(b[at]) | i32(b[at + 1]) << 8 | i32(b[at + 2]) << 16 | i32(b[at + 3]) << 24) }
	Point :: struct { x, y, z, normal: [2]u8 }
	surface_points :: proc(b: []u8, at: int) -> []Point {
		return (cast([^]Point)raw_data(b[at + i32_at(b, at + 100):]))[:i32_at(b, at + 80)]
	}
	was := make(map[Point]bool, context.temp_allocator)
	whole_bytes := entry(plain[:], "models/players/bob/head.md3")
	for p in surface_points(whole_bytes, i32_at(whole_bytes, 100)) do was[p] = true
	at := i32_at(bytes, 100)
	for _ in 0 ..< i32_at(bytes, 84) {
		testing.expectf(t, i32_at(bytes, at + 80) < 1000 && i32_at(bytes, at + 84) < 2000, "a piece has %d points and %d triangles", i32_at(bytes, at + 80), i32_at(bytes, at + 84))
		for p in surface_points(bytes, at) do if !testing.expect(t, p in was, "a point has the place and normal it had") do break
		at += i32_at(bytes, at + 104)
	}
	for f, i in head.faces do for k in 0 ..< 3 {
		if !testing.expect(t, head.positions[head.corners[int(f.first) + k].vertex] == whole.positions[whole.corners[int(whole.faces[i].first) + k].vertex], "the same triangles") do return
	}

	// The skin names every piece, each by a name of its own, all with the one picture.
	skin := string(entry(split[:], "models/players/bob/head_default.skin"))
	for g, i in head.groups {
		testing.expectf(t, strings.contains(skin, strings.concatenate({"\n", g, ",", dir, "face.tga\n"}, context.temp_allocator)), "the skin names %s", g)
		for other in head.groups[:i] do testing.expect(t, other != g, "no two pieces share a name")
	}

	// The export waits, Optimize answers for it, and the box goes away.
	app.check_box, app.check_left, app.check_passed = {}, {}, {}
	defer app.check_box, app.check_left, app.check_passed = {}, {}, {}
	node := scene.add_node(&s, "Bob", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 0, 0}, 0)
	app.check_left_for(id, add = true).problems = ~{}
	testing.expect(t, !app.export_held(&s, .Model_OBJ, node), "an OBJ has no such limit")
	testing.expect(t, app.export_held(&s, .Player, node) && app.check_box.open && app.check_box.exporting, "a player waits")
	app.check_passed = {scene_number = app.game_scene_number, mesh = id, version = scene.find_mesh(&s, id).version, row = .Model_OBJ}
	testing.expect(t, app.export_held(&s, .Player, node), "an OBJ exported anyway answers nothing for a player")
	app.check_passed.row = .Player
	testing.expect(t, !app.export_held(&s, .Player, node), "exporting the player anyway does")
	app.check_passed = {}
	app.check_left_for(id).optimize = true
	testing.expect(t, !app.export_held(&s, .Player, node), "and so does Optimize")
}

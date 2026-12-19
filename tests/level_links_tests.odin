// SPDX-License-Identifier: GPL-2.0-or-later
// Jump pads and teleporters: placing them with their arrivals, undo, the scene file, and the
// entities each game's .map gets.
package tests

import "core:math"
import "core:strings"
import "core:testing"
import "src:levels"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:scene"
import "src:scenefile"

// A scene with a floor box, a player start, a jump pad and a teleporter, each with its arrival.
@(private = "file")
links_scene :: proc(s: ^scene.Scene, h: ^scene.History) -> (pad, tele: scene.Node_ID) {
	s.camera = scene.Camera{target = {0, 1, 0}, pitch = 0.3, distance = 12, fov_y = 0.8}
	mat := scene.add_material(s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 1})
	scene.add_node(s, "Floor", scene.Shape(scene.Box{size = {20, 0.5, 20}}), {0, -0.25, 0}, mat)
	scene.add_node(s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 0}, mat)
	pad = scene.add_link_pair(s, h, false, {-4, 0, 0}, {0, 0, 1}, mat)
	tele = scene.add_link_pair(s, h, true, {4, 0, 0}, {0, 0, -1}, mat)
	return
}

@(test)
link_pairs_are_placed_together_and_undone_together :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	pad, tele := links_scene(&s, &h)
	jp, is_pad := scene.find_node(&s, pad).kind.(scene.Jump_Pad)
	testing.expect(t, is_pad, "the first button makes a jump pad")
	landing := scene.find_node(&s, jp.landing)
	testing.expect(t, landing != nil, "the pad points at its landing")
	if landing == nil do return
	_, is_arrival := landing.kind.(scene.Arrival)
	testing.expect(t, is_arrival && landing.name == "Landing", "the landing is an arrival named Landing")
	testing.expectf(t, abs(landing.xform.position.z - scene.LINK_REACH) < 1e-4 && abs(landing.xform.position.y - scene.ARRIVAL_HEIGHT) < 1e-4,
		"the landing is ahead at standing height: %v", landing.xform.position)
	tp := scene.find_node(&s, tele).kind.(scene.Teleporter)
	testing.expect_value(t, scene.find_node(&s, tp.destination).name, "Destination")

	// One undo takes the teleporter and its destination away together.
	count := len(s.nodes)
	scene.undo(&s, &h)
	testing.expect(t, scene.find_node(&s, tele).hidden && scene.find_node(&s, tp.destination).hidden, "undo removes both")
	scene.redo(&s, &h)
	testing.expect(t, !scene.find_node(&s, tele).hidden && !scene.find_node(&s, tp.destination).hidden, "redo brings both back")
	testing.expect_value(t, len(s.nodes), count)

	// Deleting a pad deletes its landing too, as one step.
	scene.remove_node(&s, &h, pad)
	testing.expect(t, scene.find_node(&s, jp.landing).hidden, "the landing goes with its pad")
	scene.undo(&s, &h)
	testing.expect(t, !scene.find_node(&s, pad).hidden && !scene.find_node(&s, jp.landing).hidden, "one undo brings both back")
}

@(test)
link_pairs_round_trip_through_the_scene_file :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	pad, tele := links_scene(&s, &h)
	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "jump_pad") && strings.contains(text, "teleporter") && strings.contains(text, "arrival"), "the kinds are written")
	testing.expect(t, strings.contains(text, "  target "), "the links are written")

	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.read(text, &back)
	testing.expectf(t, ok, "reads back: %s", msg)
	if !ok do return
	testing.expect_value(t, len(back.nodes), len(s.nodes))
	jp, is_pad := scene.find_node(&back, pad).kind.(scene.Jump_Pad)
	testing.expect(t, is_pad, "the jump pad comes back")
	if l := scene.find_node(&back, jp.landing); l != nil {
		testing.expect_value(t, l.name, "Landing")
		testing.expectf(t, abs(l.xform.position.z - (scene.LINK_REACH)) < 1e-3, "its landing keeps its place: %v", l.xform.position)
	} else {
		testing.expect(t, false, "the pad still points at its landing")
	}
	tp, is_tele := scene.find_node(&back, tele).kind.(scene.Teleporter)
	testing.expect(t, is_tele && scene.find_node(&back, tp.destination) != nil, "the teleporter comes back linked")

	// A target that is not an arrival is relinked, with a warning; the file still opens.
	bad, _ := strings.replace(text, "arrival", "player_start", 1, context.temp_allocator)
	wrong: scene.Scene
	defer scene.destroy(&wrong)
	ok, msg = scenefile.read(bad, &wrong)
	testing.expectf(t, ok && strings.contains(msg, "not an arrival"), "a bad target is reported, not refused: %v %s", ok, msg)
	if msg != "" do delete(msg)
}

@(test)
jump_arc_lands_where_it_aims :: proc(t: ^testing.T) {
	cases := [?][2]scene.Vec3{
		{{0, 0, 24}, {512, 0, 24}},
		{{0, 0, 24}, {300, 200, 152}},     // up onto a ledge
		{{100, 100, 200}, {-200, 50, 24}}, // down and back
		{{0, 0, 24}, {0, 0, 24}},          // straight up and down
	}
	for c in cases {
		from, to := c[0], c[1]
		v, apex := quake.jump_arc(from, to)
		testing.expectf(t, apex.z > max(from.z, to.z), "the arc peaks above both ends: %v", apex)
		// Fly it: rise until the vertical speed is gone, then fall to the landing height.
		t_up := v.z / quake.GRAVITY
		t_down := math.sqrt(2 * (apex.z - to.z) / quake.GRAVITY)
		total := t_up + t_down
		land := from + scene.Vec3{v.x, v.y, 0} * total
		testing.expectf(t, abs(land.x - to.x) < 0.5 && abs(land.y - to.y) < 0.5, "lands on target: %v vs %v", land, to)
		top := from.z + v.z * t_up - 0.5 * quake.GRAVITY * t_up * t_up
		testing.expectf(t, abs(top - apex.z) < 0.5, "peaks at the apex height: %v vs %v", top, apex.z)
	}
}

@(private = "file")
entity_with :: proc(text, class: string) -> string {
	key := strings.concatenate({"\"classname\" \"", class, "\""}, context.temp_allocator)
	at := strings.index(text, key)
	if at < 0 do return ""
	start := strings.last_index(text[:at], "{\n")
	end := strings.index(text[at:], "\n}\n")
	if start < 0 || end < 0 do return text[at:]
	return text[start:at + end]
}

@(test)
link_pairs_become_game_entities :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	links_scene(&s, &h)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expect_value(t, len(lvl.jumps), 1)
	testing.expect_value(t, len(lvl.teleports), 1)

	q1 := quake.build_map(&lvl, "level.wad")
	defer delete(q1.text)
	testing.expect(t, q1.jump_pads == 1 && q1.teleporters == 1, "Quake counts one of each")
	push := entity_with(q1.text, "trigger_push")
	testing.expectf(t, strings.contains(push, "\"angles\" \"-") && strings.contains(push, "\"speed\""), "Quake aims the push upward with a speed:\n%s", push)
	testing.expect(t, strings.contains(push, "( "), "the push is a brush")
	tele := entity_with(q1.text, "trigger_teleport")
	testing.expect(t, strings.contains(tele, "\"target\" \"teleport1\"") && strings.contains(tele, "( "), "Quake's teleporter is a brush aimed at its destination")
	dest := entity_with(q1.text, "info_teleport_destination")
	testing.expect(t, strings.contains(dest, "\"targetname\" \"teleport1\"") && strings.contains(dest, "\"angle\""), "Quake's destination is named and faces a way")

	q2 := quake2.build_map(&lvl)
	defer delete(q2.text)
	push = entity_with(q2.text, "trigger_push")
	testing.expect(t, strings.contains(push, "\"speed\"") && strings.contains(push, "\"angles\""), "Quake II aims the push with angles and speed")
	tele = entity_with(q2.text, "misc_teleporter")
	testing.expectf(t, strings.contains(tele, "\"target\" \"teleport1\"") && strings.contains(tele, "\"origin\"") && !strings.contains(tele, "( "),
		"Quake II's teleporter is a point entity:\n%s", tele)
	testing.expect(t, strings.contains(entity_with(q2.text, "misc_teleporter_dest"), "\"targetname\" \"teleport1\""), "Quake II's destination is named")

	q3 := quake3.build_map(&lvl)
	defer delete(q3.text)
	push = entity_with(q3.text, "trigger_push")
	testing.expect(t, strings.contains(push, "\"target\" \"jump1\"") && !strings.contains(push, "\"speed\""), "Quake III's push names its target")
	testing.expect(t, strings.contains(entity_with(q3.text, "target_position"), "\"targetname\" \"jump1\""), "Quake III gets the top of the arc")
	testing.expect(t, strings.contains(entity_with(q3.text, "trigger_teleport"), "\"target\" \"teleport1\""), "Quake III's teleporter is a trigger")
	testing.expect(t, strings.contains(entity_with(q3.text, "misc_teleporter_dest"), "\"targetname\" \"teleport1\""), "Quake III's destination is named")
}

@(test)
a_pad_without_its_arrival_is_left_out_and_reported :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	pad, _ := links_scene(&s, &h)
	jp := scene.find_node(&s, pad).kind.(scene.Jump_Pad)
	scene.find_node(&s, jp.landing).hidden = true   // as if only the landing were deleted
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expect_value(t, len(lvl.jumps), 0)
	testing.expectf(t, strings.contains(lvl.skipped_message, "no arrival"), "the message says so: %q", lvl.skipped_message)
}

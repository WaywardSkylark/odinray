// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:os"
import "core:strings"
import "core:testing"
import "src:levels"
import "src:games/quake"
import "src:scene"

@(private)
level_starter_room_box :: proc(s: ^scene.Scene, parent: scene.Node_ID, name: string) -> (lo, hi: scene.Vec3, ok: bool) {
	for &n in s.nodes {
		if n.hidden || n.parent != parent || n.name != name do continue
		shape, is_shape := n.kind.(scene.Shape)
		if !is_shape do continue
		b, is_box := shape.(scene.Box)
		if !is_box do continue
		xf := scene.node_world_xform(s, &n)
		half := b.size * 0.5
		return xf.position - half, xf.position + half, true
	}
	return
}

@(test)
level_starter_room_scene_and_undo :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.55, 0.56, 0.6}, roughness = 0.85})
	h: scene.History
	defer scene.history_destroy(&h)
	at := scene.Vec3{1, 0, -2}
	room := scene.add_room_node(&s, &h, at, mat)
	steps := h.at
	testing.expectf(t, room != 0, "room node created")
	testing.expectf(t, steps > 0, "room creation records undo steps, got %d", steps)

	group := scene.find_node(&s, room)
	_, is_group := group.kind.(scene.Group)
	testing.expectf(t, is_group, "room is a Group node")
	testing.expectf(t, group.xform.position == at, "group sits at the floor centre")

	boxes, children := 0, 0
	light_id, start_id: scene.Node_ID
	for &n in s.nodes {
		if n.hidden || n.parent != room do continue
		children += 1
		if shape, ok := n.kind.(scene.Shape); ok {
			if _, is_box := shape.(scene.Box); is_box do boxes += 1
			if _, is_sphere := shape.(scene.Sphere); is_sphere {
				light_id = n.id
				mi := int(n.material)
				testing.expectf(t, mi >= 0 && mi < len(s.materials), "light has a material")
				if mi >= 0 && mi < len(s.materials) {
					em := s.materials[mi].emission
					testing.expectf(t, max(em.x, max(em.y, em.z)) > 0.1, "light material emits warm light: %v", em)
				}
			}
		}
		if _, is_start := n.kind.(scene.Player_Start); is_start do start_id = n.id
	}
	testing.expectf(t, boxes == 6, "room group has 6 Box children, got %d", boxes)
	testing.expectf(t, children == 8, "room group has 6 boxes, light and player start, got %d", children)
	testing.expectf(t, light_id != 0, "one emissive light node inside the room")
	testing.expectf(t, start_id != 0, "one Player_Start node inside the room")
	if light_id == 0 || start_id == 0 do return

	floor_lo, floor_hi, floor_ok := level_starter_room_box(&s, room, "Floor")
	ceil_lo, ceil_hi, ceil_ok := level_starter_room_box(&s, room, "Ceiling")
	wx_lo, wx_hi, wx_ok := level_starter_room_box(&s, room, "Wall -X")
	ex_lo, ex_hi, ex_ok := level_starter_room_box(&s, room, "Wall +X")
	wz_lo, wz_hi, wz_ok := level_starter_room_box(&s, room, "Wall -Z")
	ez_lo, ez_hi, ez_ok := level_starter_room_box(&s, room, "Wall +Z")
	testing.expect(t, floor_ok && ceil_ok && wx_ok && ex_ok && wz_ok && ez_ok, "all six room boxes found")
	if !(floor_ok && ceil_ok && wx_ok && ex_ok && wz_ok && ez_ok) do return

	interior_w := ex_lo.x - wx_hi.x
	interior_d := ez_lo.z - wz_hi.z
	interior_h := ceil_lo.y - floor_hi.y
	testing.expectf(t, abs(floor_hi.y - at.y) < 1e-4, "floor top is at the room origin plane, got %f", floor_hi.y)
	testing.expectf(t, abs(ceil_hi.y - (at.y + scene.ROOM_INTERIOR.y + scene.ROOM_WALL)) < 1e-4 && ceil_hi.y > ceil_lo.y, "ceiling is above the room")
	testing.expectf(t, interior_w >= 1 && interior_h >= 1.75 && interior_d >= 1,
		"interior %.2f x %.2f x %.2f clears the player", interior_w, interior_h, interior_d)
	r := scene.ROOM_INTERIOR
	testing.expectf(t, abs(interior_w - r.x) < 0.01 && abs(interior_h - r.y) < 0.01 && abs(interior_d - r.z) < 0.01,
		"interior matches ROOM_INTERIOR, got %.2f x %.2f x %.2f", interior_w, interior_h, interior_d)

	start_xf := scene.node_world_xform(&s, scene.find_node(&s, start_id))
	testing.expectf(t, abs(start_xf.position.y - (floor_hi.y + 0.75)) < 1e-4,
		"player start is floor + 0.75, got y=%f", start_xf.position.y)
	testing.expect(t, start_xf.position.x > wx_hi.x && start_xf.position.x < ex_lo.x &&
		start_xf.position.z > wz_hi.z && start_xf.position.z < ez_lo.z &&
		start_xf.position.y > floor_hi.y && start_xf.position.y < ceil_lo.y,
		"player start is inside the room bounds")
	light_xf := scene.node_world_xform(&s, scene.find_node(&s, light_id))
	testing.expect(t, light_xf.position.x > wx_hi.x && light_xf.position.x < ex_lo.x &&
		light_xf.position.z > wz_hi.z && light_xf.position.z < ez_lo.z &&
		light_xf.position.y > floor_hi.y && light_xf.position.y < ceil_lo.y,
		"light is inside the room bounds")

	testing.expect(t, scene.undo(&s, &h), "undo succeeds")
	for n in s.nodes do testing.expectf(t, n.hidden, "undo hides room node %s", n.name)
	testing.expectf(t, h.at == 0, "one undo covers the whole room, at=%d", h.at)
	testing.expect(t, scene.redo(&s, &h), "redo succeeds")
	for n in s.nodes do testing.expectf(t, !n.hidden, "redo shows room node %s", n.name)
	testing.expectf(t, h.at == steps, "one redo covers the whole room, at=%d", h.at)
	for n in s.nodes {
		if n.id == room {
			_, ok := n.kind.(scene.Group)
			testing.expect(t, ok, "group is back after redo")
		} else {
			testing.expectf(t, n.parent == room, "%s stays parented to the room after redo", n.name)
		}
	}
}

@(test)
level_starter_room_exports_and_compiles :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.55, 0.56, 0.6}, roughness = 0.85})
	scene.add_room_node(&s, &h, {0, 0, 0}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.solids) == 6, "room exports six solids, got %d", len(lvl.solids))
	testing.expectf(t, len(lvl.lights) == 1, "room exports one point light, got %d", len(lvl.lights))
	testing.expectf(t, len(lvl.spawns) == 1, "room exports one player start, got %d", len(lvl.spawns))
	if len(lvl.lights) > 0 {
		l := lvl.lights[0]
		testing.expectf(t, abs(l.brightness - 40 * math.PI * levels.LIGHT_PER_AREA) < 0.01 && l.color.x >= l.color.y && l.color.y >= l.color.z,
			"room light is about 348 in Quake units and warm: %v", l)
	}

	res := quake.build_map(&lvl, "room.wad")
	defer delete(res.text)
	testing.expectf(t, res.brushes >= 6, "map text has room brushes, got %d", res.brushes)
	testing.expectf(t, res.brushes == len(lvl.solids) + res.seal_brushes,
		"brush count %d is solids %d plus seal %d", res.brushes, len(lvl.solids), res.seal_brushes)
	testing.expect(t, strings.contains(res.text, "("), "map text has brush face lines")
	testing.expect(t, strings.contains(res.text, "\"classname\" \"info_player_start\""),
		"map text has the player start entity")
	testing.expect(t, strings.contains(res.text, "\"classname\" \"light\""),
		"map text has the light entity")

	cwd, cwd_err := os.get_working_directory(context.temp_allocator)
	if cwd_err != nil do return
	bin_dir := strings.concatenate({cwd, "/tools/bin/"}, context.temp_allocator)
	qbsp := strings.concatenate({bin_dir, "qbsp"}, context.temp_allocator)
	vis := strings.concatenate({bin_dir, "vis"}, context.temp_allocator)
	light := strings.concatenate({bin_dir, "light"}, context.temp_allocator)
	if !os.exists(qbsp) || !os.exists(vis) || !os.exists(light) do return

	root := strings.concatenate({test_temp_path(t), "/odinray-level-starter"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/room.bsp"}, context.temp_allocator)
	ok, msg := quake.export_level(&lvl, out_bsp, "")
	testing.expectf(t, ok, "room exports and compiles: %s", msg)
	leaked := strings.contains(msg, "leak") || strings.contains(msg, "Leak") || strings.contains(msg, "Reached occupant")
	testing.expectf(t, !leaked, "room export reports no leak: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	testing.expect(t, os.exists(out_bsp), "compiled room.bsp exists")
	if os.exists(out_bsp) {
		data, derr := os.read_entire_file(out_bsp, context.temp_allocator)
		testing.expect(t, derr == nil && len(data) >= 512, "compiled BSP has content")
		if derr == nil && len(data) >= 4 {
			version, lumps, vok := quake.read_bsp_header(data)
			testing.expectf(t, vok && version == quake.BSP_VERSION, "compiled BSP is version %d, got %d", quake.BSP_VERSION, version)
			testing.expect(t, lumps[0].length > 0 && lumps[0].offset > 0, "compiled BSP has an entity lump")
		}
	}
}

// SPDX-License-Identifier: GPL-2.0-or-later
// Brush-map import: parsing, convex solids, entities, texture lookup and round trips.
package tests

import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games/quake"
import "src:levels"
import "src:scene"
import "src:texture"

@(private="file")
MAP_TEST_CUBE :: `( 0 48 32 ) ( 32 48 32 ) ( 0 48 64 ) TEX
( 0 -48 32 ) ( -32 -48 32 ) ( 0 -48 64 ) TEX
( 0 0 8 ) ( 0 -32 8 ) ( 32 0 8 ) TEX
( 0 0 56 ) ( 0 32 56 ) ( 32 0 56 ) TEX
( -32 0 32 ) ( -32 32 32 ) ( -32 0 64 ) TEX
( 32 0 32 ) ( 32 -32 32 ) ( 32 0 64 ) TEX`

@(private="file")
map_test_brush :: proc(tex: string, extras: string = "") -> string {
	b := strings.builder_make(context.temp_allocator)
	lines := strings.split_lines(MAP_TEST_CUBE, context.temp_allocator)
	for line, i in lines {
		if i > 0 do strings.write_byte(&b, '\n')
		replaced, _ := strings.replace_all(line, "TEX", tex, context.temp_allocator)
		strings.write_string(&b, replaced)
		strings.write_string(&b, " 0 0 0 1 1")
		if extras != "" {
			strings.write_byte(&b, ' ')
			strings.write_string(&b, extras)
		}
	}
	return strings.to_string(b)
}

@(private="file")
map_test_write :: proc(path, text: string) -> bool {
	return os.write_entire_file(path, transmute([]u8)text) == nil
}

@(private="file")
map_test_find_mesh :: proc(s: ^scene.Scene, name: string) -> ^scene.Mesh {
	for &n in s.nodes {
		if n.name != name do continue
		if shape, ok := n.kind.(scene.Shape); ok {
			if ref, is_mesh := shape.(scene.Mesh_Ref); is_mesh do return scene.find_mesh(s, ref.mesh)
		}
	}
	return nil
}

@(private="file")
map_test_group_bounds :: proc(m: ^scene.Mesh, group_name: string) -> (lo, hi: scene.Vec3, faces: int, ok: bool) {
	gi := -1
	for g, i in m.groups do if g == group_name do gi = i
	if gi < 0 do return
	lo = {1e30, 1e30, 1e30}
	hi = {-1e30, -1e30, -1e30}
	for f in m.faces {
		if int(f.group) != gi do continue
		faces += 1
		for k in 0 ..< int(f.count) {
			p := m.positions[m.corners[int(f.first) + k].vertex]
			lo = {min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)}
			hi = {max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)}
		}
	}
	return lo, hi, faces, faces > 0
}

@(test)
map_export_import_roundtrip_gives_same_boxes_and_items :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root := test_temp_path(t, "odinray-map-roundtrip")
	_ = os.remove_all(root)
	_ = os.make_directory(root)
	defer os.remove_all(root)
	path := strings.concatenate({root, "/room.map"}, context.temp_allocator)

	src: scene.Scene
	defer scene.destroy(&src)
	src.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.5, pitch = 0.3, distance = 8, fov_y = 0.785}
	src.sky = scene.Sky{top = {0.2, 0.4, 0.8}, horizon = {0.8, 0.85, 0.9}}
	append(&src.lights, scene.Light{dir = {0.5, 0.8, 0.3}, color = {1, 0.95, 0.85}})
	mat := scene.add_material(&src, scene.Material{color = {0.7, 0.35, 0.25}, roughness = 1})
	_ = scene.add_node(&src, "Box", scene.Shape(scene.Box{size = {2, 1.5, 3}}), {1, 2, -1}, mat)
	_ = scene.add_node(&src, "Start", scene.Node_Kind(scene.Player_Start{}), {0.75, 0.5, 3}, mat)
	lmat := scene.add_material(&src, scene.Material{color = {1, 1, 1}, roughness = 1, emission = {1, 0.8, 0.4}})
	_ = scene.add_node(&src, "Lamp", scene.Shape(scene.Sphere{radius = 0.1}), {2, 2, 0}, lmat)
	lvl := levels.describe_scene(&src)
	defer levels.destroy_level(&lvl)
	res := quake.build_map(&lvl, "")
	defer delete(res.text)
	testing.expect(t, map_test_write(path, res.text), "map written")

	dst: scene.Scene
	h: scene.History
	defer scene.destroy(&dst)
	defer scene.history_destroy(&h)
	node, ok, msg := quake.import_map_scene(&dst, &h, path, "")
	defer if msg != "" do delete(msg)
	testing.expectf(t, ok && node != 0, "map imports: %s", msg)
	if !ok do return
	m := map_test_find_mesh(&dst, "World")
	testing.expect(t, m != nil, "worldspawn mesh is in the scene")
	if m != nil {
		lo, hi, faces, gok := map_test_group_bounds(m, "mat0")
		testing.expect(t, gok && faces == 6, "the original box keeps six faces")
		testing.expectf(t, abs(lo.x) < 1e-3 && abs(lo.y - 1.25) < 1e-3 && abs(lo.z + 2.5) < 1e-3 &&
			abs(hi.x - 2) < 1e-3 && abs(hi.y - 2.75) < 1e-3 && abs(hi.z - 0.5) < 1e-3,
			"imported box bounds match the exported box: %v %v", lo, hi)
		_, _, sky_faces, sky_ok := map_test_group_bounds(m, "sky")
		testing.expect(t, sky_ok && sky_faces == 36, "the seal sky brushes import too")
	}
	starts, lights := 0, 0
	for &n in dst.nodes {
		if _, is_start := n.kind.(scene.Player_Start); is_start {
			starts += 1
			testing.expectf(t, abs(n.xform.position.x - 0.75) < 1e-3 && abs(n.xform.position.y - 0.5) < 1e-3 && abs(n.xform.position.z - 3) < 1e-3,
				"player start round trips: %v", n.xform.position)
		}
		if lamp, is_lamp := n.kind.(scene.Lamp); is_lamp && lamp.brightness > 0 do lights += 1
	}
	testing.expectf(t, starts == 1 && lights == 1, "player start and light round trip: starts %d lights %d", starts, lights)
	testing.expect(t, h.at > 0 && scene.undo(&dst, &h), "map import is undoable")
	for &n in dst.nodes do testing.expect(t, n.hidden, "one undo hides the whole map")
}

@(test)
map_texture_projection_offset_scale_and_read_formats :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	q1, ok1 := quake.read_map_face("( 0 0 0 ) ( 0 1 0 ) ( 0 0 1 ) wall 8 16 90 2 4")
	testing.expect(t, ok1 && !q1.valve && q1.u_offset == 8 && q1.v_offset == 16 && q1.rotation == 90 && q1.scale_u == 2 && q1.scale_v == 4 && !q1.has_extras, "Q1 face fields")
	q3, ok3 := quake.read_map_face("( 0 0 0 ) ( 0 1 0 ) ( 0 0 1 ) wall 0 0 0 1 1 1 2 -1")
	testing.expect(t, ok3 && q3.has_extras && q3.contents == 1 && q3.surface == 2 && q3.value == -1, "Q3 face extras")
	valve, vok := quake.read_map_face("( 0 0 0 ) ( 0 1 0 ) ( 0 0 1 ) wall [ 1 0 0 8 ] [ 0 -1 0 16 ] 0 2 4")
	testing.expect(t, vok && valve.valve && valve.u_axis == {1, 0, 0} && valve.v_axis == {0, -1, 0} &&
		valve.u_offset == 8 && valve.v_offset == 16 && valve.scale_u == 2 && valve.scale_v == 4, "Valve 220 face")

	root := test_temp_path(t, "odinray-map-uv")
	_ = os.remove_all(root)
	_ = os.make_directory(root)
	defer os.remove_all(root)
	path := strings.concatenate({root, "/uv.map"}, context.temp_allocator)
	text := strings.concatenate({`{"classname" "worldspawn"` + "\n{\n", map_test_brush("wall"), "\n}\n}\n"}, context.temp_allocator)
	replaced, _ := strings.replace_all(text, " 0 0 0 1 1", " 8 16 0 2 4", context.temp_allocator)
	testing.expect(t, map_test_write(path, replaced), "UV map written")
	imp, summary, lok, lmsg := quake.load_map_level(path, "")
	defer levels.destroy_imported_level(&imp)
	defer if summary != "" do delete(summary)
	defer if lmsg != "" do delete(lmsg)
	testing.expectf(t, lok, "UV map loads: %s", lmsg)
	if !lok do return
	s: scene.Scene
	defer scene.destroy(&s)
	res, aok, amsg := levels.add_imported_level(&s, nil, &imp)
	defer levels.destroy_import_result(&res)
	defer if amsg != "" do delete(amsg)
	testing.expectf(t, aok, "UV level adds to scene: %s", amsg)
	if !aok do return
	m := map_test_find_mesh(&s, "World")
	testing.expect(t, m != nil, "UV mesh found")
	if m == nil do return
	gi := -1
	for g, i in m.groups do if g == "wall" do gi = i
	testing.expect(t, gi >= 0, "wall group")
	top_uvs: [dynamic][2]f32
	defer delete(top_uvs)
	for f in m.faces {
		if int(f.group) != gi do continue
		top := true
		for k in 0 ..< int(f.count) {
			if abs(m.positions[m.corners[int(f.first) + k].vertex].y - 1.75) > 1e-3 do top = false
		}
		if !top do continue
		for k in 0 ..< int(f.count) do append(&top_uvs, m.corners[int(f.first) + k].uv)
	}
	testing.expect(t, len(top_uvs) == 4, "top face found")
	found := 0
	for uv in top_uvs {
		if ((abs(uv.x - 0.375) < 1e-4 || abs(uv.x + 0.125) < 1e-4) &&
		    (abs(uv.y - 0.4375) < 1e-4 || abs(uv.y - 0.0625) < 1e-4)) {
			found += 1
		}
	}
	testing.expectf(t, found == 4, "offset and scale reach the top face UVs: %v", top_uvs)
}

@(test)
map_entities_lights_and_q3_skips :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root := test_temp_path(t, "odinray-map-entities")
	_ = os.remove_all(root)
	_ = os.make_directory(root)
	defer os.remove_all(root)
	path := strings.concatenate({root, "/ents.map"}, context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "{\n\"classname\" \"worldspawn\"\n{\n")
	strings.write_string(&b, map_test_brush("wall", "0 0 0"))
	strings.write_string(&b, "\n}\n{\nbrushDef3\n{\n( 1 0 0 0 ) ( ( 0 0 1 ) ( 0 1 0 ) ) \"skip\" 0 0 0\n}\n}\n{\npatchDef2\n{\n\"tex\"\n( 3 3 0 0 0 )\n(\n)\n}\n}\n}\n")
	strings.write_string(&b, "{\n\"classname\" \"func_door\"\n{\n")
	strings.write_string(&b, map_test_brush("door"))
	strings.write_string(&b, "\n}\n}\n")
	strings.write_string(&b, "{\n\"classname\" \"info_player_start\"\n\"origin\" \"32 64 24\"\n\"angle\" \"90\"\n}\n")
	strings.write_string(&b, "{\n\"classname\" \"info_player_deathmatch\"\n\"origin\" \"0 0 0\"\n}\n")
	strings.write_string(&b, "{\n\"classname\" \"light\"\n\"origin\" \"64 0 48\"\n\"light\" \"600\"\n\"_color\" \"255 128 0\"\n}\n")
	strings.write_string(&b, "{\n\"classname\" \"info_null\"\n}\n")
	strings.write_string(&b, "{\n\"classname\" \"trigger_once\"\n}\n")
	testing.expect(t, map_test_write(path, strings.to_string(b)), "entity map written")
	s: scene.Scene
	h: scene.History
	defer scene.destroy(&s)
	defer scene.history_destroy(&h)
	node, ok, msg := quake.import_map_scene(&s, &h, path, "")
	defer if msg != "" do delete(msg)
	testing.expectf(t, ok && node != 0, "entity map imports: %s", msg)
	if !ok do return
	testing.expectf(t, strings.contains(msg, "1 patch") && strings.contains(msg, "1 brush primitive") &&
		strings.contains(msg, "info_null") && strings.contains(msg, "trigger_once"),
		"plain summary lists skipped pieces and ignored entities: %s", msg)
	testing.expect(t, map_test_find_mesh(&s, "World") != nil && map_test_find_mesh(&s, "func_door") != nil, "one mesh per brush entity")
	starts: [dynamic]scene.Vec3
	defer delete(starts)
	light_found := false
	for &n in s.nodes {
		if _, is_start := n.kind.(scene.Player_Start); is_start {
			append(&starts, n.xform.position)
			if abs(n.xform.position.x - 1) < 1e-3 && abs(n.xform.position.z + 2) < 1e-3 {
				fwd := linalg.quaternion_mul_vector3(n.xform.rotation, scene.Vec3{1, 0, 0})
				testing.expectf(t, abs(fwd.x) < 1e-3 && abs(fwd.z + 1) < 1e-3, "player start angle 90 faces -Z: %v", fwd)
			}
		}
		if n.name == "Light" {
			light_found = true
			lamp, is_lamp := n.kind.(scene.Lamp)
			testing.expect(t, is_lamp, "light is a Lamp")
			// "light" 600 comes in as the Lamp that exports back to 600
			testing.expectf(t, lamp.color.x > lamp.color.y && lamp.color.y > lamp.color.z && abs(lamp.brightness * levels.LAMP_LIGHT * 300 - 600) < 1,
				"light colour and brightness stored: %v", lamp)
			testing.expectf(t, abs(n.xform.position.x - 2) < 1e-3 && abs(n.xform.position.y - 1.5) < 1e-3 && abs(n.xform.position.z) < 1e-3,
				"light origin converted: %v", n.xform.position)
		}
	}
	testing.expectf(t, len(starts) == 2 && light_found, "two player starts and one light: starts %d light %v", len(starts), light_found)
	if len(starts) == 2 {
		has_start := false
		for p in starts do if abs(p.x - 1) < 1e-3 && abs(p.y - 0.75) < 1e-3 && abs(p.z + 2) < 1e-3 do has_start = true
		testing.expect(t, has_start, "player origin converts from 32-quake-unit blocks")
	}

	direct := strings.concatenate({`{"classname" "worldspawn"` + "\n",
		"patchDef2\n{\n\"tex\"\n( 1 1 0 0 0 )\n(\n)\n}\n",
		"brushDef3\n{\n( 1 0 0 0 ) ( ( 0 0 1 ) ( 0 1 0 ) ) \"skip\" 0 0 0\n}\n", "}\n"}, context.temp_allocator)
	dimp, dsum, dok, dmsg := quake.read_map_level(transmute([]u8)direct, root, "")
	defer levels.destroy_imported_level(&dimp)
	defer if dsum != "" do delete(dsum)
	defer if dmsg != "" do delete(dmsg)
	testing.expectf(t, dok && strings.contains(dsum, "1 patch") && strings.contains(dsum, "1 brush primitive"),
		"direct patchDef2 and brushDef3 counted: %s", dmsg if dmsg != "" else dsum)
}

@(test)
map_textures_fallback_tga_wal_and_wad :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root := test_temp_path(t, "odinray-map-textures")
	_ = os.remove_all(root)
	_ = os.make_directory(root)
	defer os.remove_all(root)
	map_path := strings.concatenate({root, "/tex.map"}, context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "{\n\"classname\" \"worldspawn\"\n\"wad\" \"test.wad\"\n{\n")
	strings.write_string(&b, map_test_brush("textures/test/red"))
	strings.write_string(&b, "\n}\n{\n")
	strings.write_string(&b, map_test_brush("textures/test/blue"))
	strings.write_string(&b, "\n}\n}\n")
	testing.expect(t, map_test_write(map_path, strings.to_string(b)), "texture map written")

	s: scene.Scene
	defer scene.destroy(&s)
	node, ok, msg := quake.import_map_scene(&s, nil, map_path, "")
	defer if msg != "" do delete(msg)
	testing.expectf(t, ok && node != 0, "fallback map imports: %s", msg)
	m := map_test_find_mesh(&s, "World")
	testing.expect(t, m != nil, "fallback mesh found")
	if m != nil {
		testing.expect(t, len(m.groups) == 2 && m.groups[0] == "textures/test/red" && m.groups[1] == "textures/test/blue", "one group per texture in order")
		if len(m.groups) == 2 {
			t0, ok0, _ := texture.load_mesh_group(m, 0)
			t1, ok1, _ := texture.load_mesh_group(m, 1)
			testing.expect(t, ok0 && ok1 && t0 != nil && t1 != nil, "flat fallback textures load")
			if ok0 && ok1 {
				c0 := texture.sample(t0, {0.5, 0.5})
				c1 := texture.sample(t1, {0.5, 0.5})
				testing.expectf(t, c0 != c1, "different texture names get different flat colours: %v %v", c0, c1)
			}
		}
	}

	// Synthetic game folder: a 2x2 red TGA, a 64x64 white WAL and a WAD2 lump.
	game := strings.concatenate({root, "/game"}, context.temp_allocator)
	tex_dir := strings.concatenate({game, "/textures/test"}, context.temp_allocator)
	q2tex_dir := strings.concatenate({game, "/baseq2/textures/test"}, context.temp_allocator)
	_ = os.make_directory(game)
	_ = os.make_directory(strings.concatenate({game, "/textures"}, context.temp_allocator))
	_ = os.make_directory(tex_dir)
	_ = os.make_directory(strings.concatenate({game, "/baseq2"}, context.temp_allocator))
	_ = os.make_directory(strings.concatenate({game, "/baseq2/textures"}, context.temp_allocator))
	_ = os.make_directory(q2tex_dir)
	tga: [18 + 12]u8
	tga[2] = 2; tga[12] = 2; tga[13] = 0; tga[14] = 2; tga[15] = 0; tga[16] = 24; tga[17] = 0x20
	for i in 0 ..< 4 {
		tga[18 + i * 3 + 0] = 0
		tga[18 + i * 3 + 1] = 0
		tga[18 + i * 3 + 2] = 255
	}
	_ = os.write_entire_file(strings.concatenate({tex_dir, "/red.tga"}, context.temp_allocator), tga[:])
	wal := make([]u8, 100 + 64 * 64 + 64 * 64 / 4 + 64 * 64 / 16 + 64 * 64 / 64)
	defer delete(wal)
	copy(wal[:4], "flag")
	wal[32] = 64; wal[33] = 0; wal[34] = 0; wal[35] = 0
	wal[36] = 64; wal[37] = 0; wal[38] = 0; wal[39] = 0
	offs := [4]int{100, 100 + 4096, 100 + 4096 + 1024, 100 + 4096 + 1024 + 256}
	for o, i in offs {
		wal[40 + i * 4 + 0] = u8(o)
		wal[40 + i * 4 + 1] = u8(o >> 8)
		wal[40 + i * 4 + 2] = u8(o >> 16)
		wal[40 + i * 4 + 3] = u8(o >> 24)
	}
	for i in 100 ..< len(wal) do wal[i] = 255
	_ = os.write_entire_file(strings.concatenate({q2tex_dir, "/flag.wal"}, context.temp_allocator), wal)
	lump_size := 40 + 64 * 64
	wad := make([]u8, 12 + 32 + lump_size)
	defer delete(wad)
	copy(wad[:4], "WAD2")
	wad[4] = 1; wad[8] = 12
	ls := 12 + 32
	wad[12] = u8(ls); wad[13] = u8(ls >> 8)
	wad[16] = u8(lump_size); wad[17] = u8(lump_size >> 8)
	wad[20] = u8(lump_size); wad[21] = u8(lump_size >> 8)
	wad[24] = 0x43
	copy(wad[28:28 + 16], "wadtex")
	copy(wad[ls:ls + 16], "wadtex")
	wad[ls + 16] = 64; wad[ls + 20] = 64
	wad[ls + 24] = 40
	for i in ls + 40 ..< len(wad) do wad[i] = 255
	_ = os.write_entire_file(strings.concatenate({root, "/test.wad"}, context.temp_allocator), wad)

	b2 := strings.builder_make(context.temp_allocator)
	strings.write_string(&b2, "{\n\"classname\" \"worldspawn\"\n\"wad\" \"test.wad\"\n{\n")
	strings.write_string(&b2, map_test_brush("textures/test/red"))
	strings.write_string(&b2, "\n}\n{\n")
	strings.write_string(&b2, map_test_brush("test/flag"))
	strings.write_string(&b2, "\n}\n{\n")
	strings.write_string(&b2, map_test_brush("wadtex"))
	strings.write_string(&b2, "\n}\n}\n")
	_ = map_test_write(map_path, strings.to_string(b2))
	imp, summary, lok, lmsg := quake.load_map_level(map_path, game)
	defer levels.destroy_imported_level(&imp)
	defer if summary != "" do delete(summary)
	defer if lmsg != "" do delete(lmsg)
	testing.expectf(t, lok, "textured map loads: %s", lmsg)
	if !lok do return
	testing.expectf(t, len(imp.textures) == 3, "three textures resolved, got %d", len(imp.textures))
	if len(imp.textures) == 3 {
		testing.expectf(t, strings.has_suffix(strings.to_lower(imp.textures[0].image_path, context.temp_allocator), "red.tga"), "TGA path resolved: %s", imp.textures[0].image_path)
		testing.expect(t, strings.has_prefix(imp.textures[1].image_path, "data:image/png;base64,"), "WAL decoded to a data URI")
		testing.expect(t, strings.has_prefix(imp.textures[2].image_path, "data:image/png;base64,"), "WAD decoded to a data URI")
	}
	s2: scene.Scene
	defer scene.destroy(&s2)
	res, aok, amsg := levels.add_imported_level(&s2, nil, &imp)
	defer levels.destroy_import_result(&res)
	defer if amsg != "" do delete(amsg)
	testing.expectf(t, aok, "textured map adds to scene: %s", amsg)
	if !aok do return
	m2 := map_test_find_mesh(&s2, "World")
	testing.expect(t, m2 != nil, "textured mesh found")
	if m2 == nil do return
	testing.expectf(t, len(m2.groups) == 3, "three texture groups, got %d", len(m2.groups))
	if len(m2.groups) != 3 do return
	testing.expectf(t, strings.has_suffix(strings.to_lower(m2.group_texture_paths[0], context.temp_allocator), "red.tga"), "TGA path resolved: %s", m2.group_texture_paths[0])
	tred, redok, _ := texture.load_mesh_group(m2, 0)
	testing.expect(t, redok && tred != nil && tred.width == 2 && tred.height == 2, "TGA loaded with its own size")
	if redok {
		c := texture.sample(tred, {0.5, 0.5})
		testing.expectf(t, c[0] > 0.9 && c[1] < 0.1 && c[2] < 0.1, "TGA red pixel: %v", c)
	}
	twal, walok, _ := texture.load_mesh_group(m2, 1)
	testing.expect(t, walok && twal != nil && twal.width == 64 && twal.height == 64, "WAL loaded 64x64")
	if walok {
		c := texture.sample(twal, {0.5, 0.5})
		testing.expectf(t, c[0] > 0.9 && c[1] > 0.9 && c[2] > 0.9, "WAL white pixel: %v", c)
	}
	twad, wadok, _ := texture.load_mesh_group(m2, 2)
	testing.expect(t, wadok && twad != nil && twad.width == 64 && twad.height == 64, "WAD lump loaded 64x64")
	if wadok {
		c := texture.sample(twad, {0.5, 0.5})
		testing.expectf(t, c[0] > 0.9 && c[1] > 0.9 && c[2] > 0.9, "WAD white pixel: %v", c)
	}
}

@(test)
map_bad_text_is_refused_plainly :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	bad_text := "{\n\"classname\" \"worldspawn\"\n{\nnot a face\n}\n}\n"
	bad, bsum, ok, msg := quake.read_map_level(transmute([]u8)bad_text)
	defer levels.destroy_imported_level(&bad)
	defer if bsum != "" do delete(bsum)
	defer if msg != "" do delete(msg)
	testing.expect(t, !ok && msg != "" && strings.contains(msg, "line"), "bad face gives a plain line error")
	empty_text := "// only a comment\n"
	empty, esum, eok, emsg := quake.read_map_level(transmute([]u8)empty_text)
	defer levels.destroy_imported_level(&empty)
	defer if esum != "" do delete(esum)
	defer if emsg != "" do delete(emsg)
	testing.expect(t, !eok && emsg != "", "empty map refused")
}

@(test)
importing_a_level_replaces_the_untouched_starter :: proc(t: ^testing.T) {
	root := test_temp_path(t, "odinray-map-starter")
	_ = os.remove_all(root)
	_ = os.make_directory(root)
	defer os.remove_all(root)
	path := strings.concatenate({root, "/room.map"}, context.temp_allocator)
	text := strings.concatenate({`{"classname" "worldspawn"` + "\n{\n", map_test_brush("wall"), "\n}\n}\n"}, context.temp_allocator)
	testing.expect(t, map_test_write(path, text), "map written")

	shown :: proc(s: ^scene.Scene, name: string) -> bool {
		for n in s.nodes do if n.name == name && !n.hidden do return true
		return false
	}
	// Untouched starter: its ground and ball go, in the same undo step as the import.
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	node, msg := app.import_model(&s, &h, path, "")
	testing.expectf(t, node != 0, "the level imports: %s", msg)
	testing.expect(t, !shown(&s, "Ground") && !shown(&s, "Sphere"), "the starter ground and ball are gone")
	scene.undo(&s, &h)
	testing.expect(t, shown(&s, "Ground") && shown(&s, "Sphere"), "one undo brings the starter back")

	// A scene with work in it keeps everything.
	s2 := scene.default_scene()
	defer scene.destroy(&s2)
	h2: scene.History
	defer scene.history_destroy(&h2)
	scene.add_node_step(&s2, &h2, "Box", scene.Node_Kind(scene.Shape(scene.Box{size = {1, 1, 1}})), {3, 0.5, 0}, 0)
	node2, msg2 := app.import_model(&s2, &h2, path, "")
	testing.expectf(t, node2 != 0, "the level imports: %s", msg2)
	testing.expect(t, shown(&s2, "Ground") && shown(&s2, "Sphere") && shown(&s2, "Box"), "a worked-on scene keeps its things")
}

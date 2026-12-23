// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"
import "src:levels"
import "src:games/quake"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:terrain"

@(private)
level_le32 :: proc(b: []u8, at: int) -> u32 {
	return u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24
}

@(private)
level_put_u32 :: proc(buf: ^[dynamic]u8, v: u32) {
	append(buf, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))
}

@(private)
level_near3 :: proc(a, b: scene.Vec3, eps: f32 = 1e-3) -> bool {
	return abs(a.x - b.x) <= eps && abs(a.y - b.y) <= eps && abs(a.z - b.z) <= eps
}

@(test)
quake_coordinate_conversion :: proc(t: ^testing.T) {
	q := quake.to_quake({1, 2, 3})
	testing.expectf(t, level_near3(q, {32, -96, 64}), "odinray (1,2,3) is Quake (32,-96,64), got %v", q)
	back := quake.from_quake(q)
	testing.expectf(t, level_near3(back, {1, 2, 3}), "conversion round trips, got %v", back)
	d := quake.to_quake_dir({1, 2, 3})
	testing.expectf(t, level_near3(d, {1, -3, 2}, 1e-5), "direction conversion got %v", d)
}

@(private)
level_box_faces_check :: proc(text: string, q: quaternion128, pos: scene.Vec3, scale, size: scene.Vec3) -> (box_faces: int, normals_ok, offsets_ok: bool) {
	normals := [6]scene.Vec3{
		quake.to_quake_dir(linalg.quaternion_mul_vector3(q, scene.Vec3{1, 0, 0})),
		quake.to_quake_dir(linalg.quaternion_mul_vector3(q, scene.Vec3{-1, 0, 0})),
		quake.to_quake_dir(linalg.quaternion_mul_vector3(q, scene.Vec3{0, 1, 0})),
		quake.to_quake_dir(linalg.quaternion_mul_vector3(q, scene.Vec3{0, -1, 0})),
		quake.to_quake_dir(linalg.quaternion_mul_vector3(q, scene.Vec3{0, 0, 1})),
		quake.to_quake_dir(linalg.quaternion_mul_vector3(q, scene.Vec3{0, 0, -1})),
	}
	offsets := [6]f32{
		maths.dot(normals[0], pos) + (size.x * 0.5) * scale.x * 32,
		maths.dot(normals[1], pos) + (size.x * 0.5) * scale.x * 32,
		maths.dot(normals[2], pos) + (size.y * 0.5) * scale.y * 32,
		maths.dot(normals[3], pos) + (size.y * 0.5) * scale.y * 32,
		maths.dot(normals[4], pos) + (size.z * 0.5) * scale.z * 32,
		maths.dot(normals[5], pos) + (size.z * 0.5) * scale.z * 32,
	}
	seen := [6]bool{}
	normals_ok, offsets_ok = true, true
	for line in strings.split_lines(text, context.temp_allocator) {
		trimmed := strings.trim_space(line)
		if !strings.has_prefix(trimmed, "(") do continue
		face, ok := quake.read_map_face(trimmed)
		if !ok || face.texture != "mat0" do continue
		nrm := maths.normalize(maths.cross(face.p3 - face.p1, face.p2 - face.p1))
		matched := -1
		for e, ei in normals {
			if !seen[ei] && maths.dot(nrm, e) > 0.9999 {
				matched = ei
				break
			}
		}
		if matched < 0 {
			normals_ok = false
			continue
		}
		seen[matched] = true
		box_faces += 1
		if abs(maths.dot(nrm, face.p1) - offsets[matched]) > 0.02 do offsets_ok = false
	}
	return
}

@(test)
levels_terrain_prism_counts :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.4, 0.5, 0.3}, roughness = 1})
	hf := scene.Heightfield{res = {3, 3}, size = {2, 1, 2}, roughness = 0.5}
	hf.samples = make([]f32, 9)
	for i in 0 ..< 9 do hf.samples[i] = f32(i % 3) * 0.25
	scene.add_node(&s, "Terrain", scene.Shape(hf), {0, 0, 0}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, lvl.terrain_prisms == 8 && len(lvl.solids) == 8, "3x3 grid has 4 cells and 8 prisms, got %d", lvl.terrain_prisms)
	res := quake.build_map(&lvl, "room.wad")
	defer delete(res.text)
	testing.expectf(t, res.brushes == 8 + 6, "terrain + seal brush count: %d", res.brushes)

	// A default 129x129 terrain is reduced to at most 8x8 cells: 128 prisms.
	s2: scene.Scene
	defer scene.destroy(&s2)
	mat2 := scene.add_material(&s2, scene.Material{color = {0.4, 0.5, 0.3}, roughness = 1})
	big := scene.Heightfield{res = {129, 129}, size = {24, 4, 24}, roughness = 0.5}
	big.samples = make([]f32, 129 * 129)
	for i in 0 ..< len(big.samples) do big.samples[i] = 0.5
	scene.add_node(&s2, "BigTerrain", scene.Shape(big), {8, 0, 0}, mat2)
	lvl2 := levels.describe_scene(&s2)
	defer levels.destroy_level(&lvl2)
	testing.expectf(t, lvl2.terrain_prisms == 128 && len(lvl2.solids) == 128, "129 grid reduced to 8x8 cells = 128 prisms, got %d", lvl2.terrain_prisms)
	res2 := quake.build_map(&lvl2, "room.wad")
	defer delete(res2.text)
	testing.expectf(t, res2.brushes <= quake.Q1_MAX_BRUSHES, "brush count %d is under the 4096 limit", res2.brushes)
}

@(test)
levels_seal_and_skipped_entities :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	// A 0.4 box glowing 130.9 exports a light near 348: emission * area (0.96) * levels.LIGHT_PER_AREA * 300.
	em := scene.add_material(&s, scene.Material{color = {1, 0.5, 0.2}, roughness = 0.5, emission = {130.9, 65.45, 0}})
	s.camera = scene.Camera{target = {4, 2, -3}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	s.sky.top = {0.2, 0.4, 0.8}
	append(&s.lights, scene.Light{dir = {0, 1, 0}, color = {1, 0.5, 0}})
	scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 1, 0}, mat)
	scene.add_node(&s, "Lamp", scene.Shape(scene.Box{size = {0.4, 0.4, 0.4}}), {1, 2, 0}, em)
	scene.add_node(&s, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {3, 1, 0}, mat)
	scene.add_node(&s, "Torus", scene.Shape(scene.Torus{major = 1, minor = 0.2}), {4, 1, 0}, mat)
	scene.add_node(&s, "Plane", scene.Shape(scene.Plane{}), {0, 0, 0}, mat)
	mesh_id := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
	scene.add_node(&s, "Mesh", scene.Shape(scene.Mesh_Ref{mesh = mesh_id}), {-3, 1, 0}, mat)
	op := scene.add_node(&s, "Union", scene.Node_Kind(scene.CSG_Op.Union), {0, 1, 0}, mat)
	child := scene.add_node(&s, "CutChild", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 1, 0}, mat)
	scene.find_node(&s, child).parent = op
	start := scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {2, 0, 3}, mat)
	scene.find_node(&s, start).xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(90))
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	res := quake.build_map(&lvl, "room.wad")
	defer delete(res.text)
	testing.expectf(t, res.seal_brushes == 6 && res.brushes == 6 + len(lvl.solids), "every solid and the six seal brushes are exported: %d", res.brushes)
	testing.expectf(t, lvl.skipped.spheres == 0 && lvl.skipped.tori == 1 && lvl.skipped.booleans == 1 && lvl.skipped.meshes == 0 && lvl.skipped.planes == 0, "skip counts: %v", lvl.skipped)
	for word in ([2]string{"torus", "boolean"}) {
		testing.expectf(t, strings.contains(lvl.skipped_message, word), "skip message names %s: %s", word, lvl.skipped_message)
	}
	testing.expect(t, !strings.contains(lvl.skipped_message, "sphere"), "skip message no longer names spheres: %s", lvl.skipped_message)
	testing.expect(t, !strings.contains(lvl.skipped_message, "plane"), "skip message no longer names planes: %s", lvl.skipped_message)
	testing.expect(t, lvl.have_sun && level_near3(lvl.sun.dir, {0, 1, 0}), "sun direction is stored in the plain level")
	testing.expect(t, len(lvl.lights) == 1 && abs(lvl.lights[0].brightness - 130.9 * 0.96 * levels.LIGHT_PER_AREA) < 1e-3, "emissive object becomes a plain light")
	testing.expect(t, strings.contains(res.text, "\"wad\" \"room.wad\""), "worldspawn names the WAD")
	testing.expect(t, strings.contains(res.text, "\"_sunlight\" \"200\""), "worldspawn has _sunlight")
	testing.expect(t, strings.contains(res.text, "\"_sunlight_mangle\" \"0 -90 0\""), "sun direction maps to Quake mangle")
	testing.expect(t, strings.contains(res.text, "\"_sunlight_color\" \"255 128 0\""), "sun colour maps to 0..255")
	testing.expect(t, strings.contains(res.text, "\"classname\" \"light\""), "emissive object makes a light")
	testing.expect(t, strings.contains(res.text, "\"light\" \"348\""), "light brightness comes from emission")
	testing.expect(t, strings.contains(res.text, "\"_color\" \"255 128 0\""), "light colour preserves the emission hue")
	testing.expect(t, strings.contains(res.text, "\"classname\" \"info_player_start\""), "player start entity exists")
	// Player start at odinray (2,0,3) is Quake (64,-96,0), Turn 90 is Quake angle 90.
	testing.expect(t, strings.contains(res.text, "\"origin\" \"64 -96 0\""), "player start origin is converted")
	testing.expect(t, strings.contains(res.text, "\"angle\" \"90\""), "player start Turn is its facing")
	// Seal faces are sky brushes.
	sky_faces := 0
	for line in strings.split_lines(res.text, context.temp_allocator) {
		if strings.has_prefix(strings.trim_space(line), "(") && strings.contains(line, " sky ") do sky_faces += 1
	}
	testing.expectf(t, sky_faces == 36, "six sky brushes have 36 faces, got %d", sky_faces)
}

@(test)
levels_cylinder_and_cone_use_16_sides :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.6}, roughness = 1})
	scene.add_node(&s, "Cyl", scene.Shape(scene.Cylinder{radius = 1, height = 2}), {0, 1, 0}, mat)
	scene.add_node(&s, "Cone", scene.Shape(scene.Cone{radius = 1, height = 2}), {3, 1, 0}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.solids) == 2 && lvl.solids[0].face_count == 18 && lvl.solids[1].face_count == 17,
		"cylinder has 18 planes and cone has 17: %d solids", len(lvl.solids))
	res := quake.build_map(&lvl, "room.wad")
	defer delete(res.text)
	testing.expectf(t, res.brushes == 6 + 2 && res.seal_brushes == 6, "one cylinder, one cone and the seal: %d", res.brushes)
	faces := 0
	for line in strings.split_lines(res.text, context.temp_allocator) {
		tr := strings.trim_space(line)
		if strings.has_prefix(tr, "(") && strings.contains(tr, " mat0 ") do faces += 1
	}
	testing.expectf(t, faces == 18 + 17, "cylinder has 18 faces and cone has 17, got %d", faces)
}

@(test)
levels_faceted_brushes_follow_shape_detail :: proc(t: ^testing.T) {
	check :: proc(t: ^testing.T, segments: int, want: [3]int, label: string) {
		s: scene.Scene
		defer scene.destroy(&s)
		h: scene.History
		defer scene.history_destroy(&h)
		mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.6}, roughness = 1})
		ids := [3]scene.Node_ID{
			scene.add_node(&s, "Cyl", scene.Shape(scene.Cylinder{radius = 1, height = 2}), {-3, 1, 0}, mat),
			scene.add_node(&s, "Cone", scene.Shape(scene.Cone{radius = 1, height = 2}), {0, 1, 0}, mat),
			scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {3, 1, 0}, mat),
		}
		if segments != 0 {
			for id in ids do _ = scene.set_shape_segments(&s, &h, id, segments)
		}
		lvl := levels.describe_scene(&s)
		defer levels.destroy_level(&lvl)
		if len(lvl.solids) != 3 {
			testing.expectf(t, false, "%s: expected 3 solids, got %d", label, len(lvl.solids))
			return
		}
		for want_faces, i in want {
			testing.expectf(t, lvl.solids[i].face_count == want_faces, "%s: solid %d has %d faces, want %d", label, i, lvl.solids[i].face_count, want_faces)
		}
	}
	sphere_seg, sphere_rings := scene.shape_detail_counts(scene.Shape(scene.Sphere{radius = 1}), 8)
	check(t, 8, {8 + 2, 8 + 1, 2 + sphere_seg * (sphere_rings - 1)}, "sides 8")
	check(t, 0, {18, 17, levels.SPHERE_FACE_COUNT}, "default sides keep 16 and 12 x 6")
	check(t, 512, {levels.MAX_SOLID_FACES, levels.MAX_SOLID_FACES, levels.MAX_SOLID_FACES}, "max sides clamped")
}

@(test)
levels_default_spawn_uses_camera_target :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	s.camera = scene.Camera{target = {4, 2, -3}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 1, 0}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.spawns) == 1, "one fallback spawn, got %d", len(lvl.spawns))
	if len(lvl.spawns) == 1 {
		testing.expect(t, level_near3(lvl.spawns[0].position, {4, 2, -3}), "fallback spawn is at the camera target")
	}
	res := quake.build_map(&lvl, "room.wad")
	defer delete(res.text)
	testing.expectf(t, res.player_starts == 1, "one fallback player start entity, got %d", res.player_starts)
	// camera target (4,2,-3) -> Quake (128, 96, 64)
	testing.expect(t, strings.contains(res.text, "\"classname\" \"info_player_start\""), "fallback player start entity")
	testing.expect(t, strings.contains(res.text, "\"origin\" \"128 96 64\""), "fallback player start is at the camera target")
}

@(test)
quake_box_planes_are_rotated_and_scaled :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.4, 0.2}, roughness = 1})
	box := scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {2, 1, 1}}), {1, 2, 3}, mat)
	n := scene.find_node(&s, box)
	n.xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(30))
	n.xform.scale = {2, 1, 1.5}
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expect(t, len(lvl.solids) == 1 && lvl.solids[0].face_count == 6, "one box has six face planes")
	res := quake.build_map(&lvl, "room.wad")
	defer delete(res.text)
	shape := n.kind.(scene.Shape)
	box_shape := shape.(scene.Box)
	faces, normals_ok, offsets_ok := level_box_faces_check(res.text, n.xform.rotation,
		quake.to_quake(n.xform.position), n.xform.scale, box_shape.size)
	testing.expectf(t, faces == 6, "box has six planes, got %d", faces)
	testing.expect(t, normals_ok, "rotated box normals are right")
	testing.expect(t, offsets_ok, "rotated and scaled box plane offsets are right")
}

@(test)
quake_fallback_and_pak_wad :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	append(&s.materials, scene.Material{color = {1, 0, 0}, roughness = 1})
	append(&s.materials, scene.Material{color = {0, 0, 1}, roughness = 1})
	s.sky.top = {0.3, 0.5, 0.9}
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	pal := quake.fallback_palette()
	testing.expect(t, pal[0] == {0, 0, 0} && pal[255] == {255, 255, 255} && pal[85] == {85, 85, 85}, "fallback palette is a greyscale ramp")
	wad := quake.build_wad(&lvl, pal)
	defer delete(wad)
	testing.expect(t, string(wad[:4]) == "WAD2", "WAD2 magic")
	header, hok := quake.read_wad2_header(wad)
	testing.expect(t, hok && header.lumps == 3, "WAD2 header reads back three lumps")
	testing.expectf(t, level_le32(wad, 4) == 3, "two material miptexes plus sky: %d lumps", level_le32(wad, 4))
	dir_ofs := int(level_le32(wad, 8))
	testing.expect(t, dir_ofs + 3 * 32 == len(wad), "directory sits at the end")
	expected_names := [3]string{"mat0", "mat1", "sky"}
	expected_sizes := [3]u32{5480, 5480, 5480}
	for i in 0 ..< 3 {
		lump, lok := quake.read_wad2_lump(wad, i)
		testing.expectf(t, lok && lump.name == expected_names[i] && lump.disksize == int(expected_sizes[i]) && lump.size == int(expected_sizes[i]),
			"lump %d name %s size %d", i, lump.name, lump.size)
		testing.expectf(t, lump.kind == 0x43 && lump.compression == 0, "lump %d is uncompressed miptex", i)
		entry := wad[dir_ofs + i * 32 : dir_ofs + i * 32 + 32]
		pos := int(level_le32(entry, 0))
		testing.expectf(t, pos == lump.offset, "lump %d offset agrees with directory", i)
		testing.expectf(t, wad[pos + 16] == 64 && wad[pos + 17] == 0 && wad[pos + 20] == 64 && wad[pos + 21] == 0, "miptex is 64x64")
		testing.expectf(t, level_le32(wad, pos + 24) == 40 && level_le32(wad, pos + 28) == 4136 && level_le32(wad, pos + 32) == 5160 && level_le32(wad, pos + 36) == 5416, "miptex offsets")
		pixel := wad[pos + 40]
		for k in 0 ..< 5440 do testing.expectf(t, wad[pos + 40 + k] == pixel, "miptex %d is solid", i)
		if i < 2 {
			expected := quake.palette_index(lvl.materials[i].color, pal)
			testing.expectf(t, pixel == expected, "material %d uses nearest palette index %d, got %d", i, expected, pixel)
		}
	}
	// A tiny synthetic pak with gfx/palette.lmp uses a custom palette (no game data).
	dir := strings.concatenate({test_temp_path(t), "/odinray-levels-pak"}, context.temp_allocator)
	_ = os.remove_all(dir)
	_ = os.make_directory_all(strings.concatenate({dir, "/id1"}, context.temp_allocator))
	defer os.remove_all(dir)
	pak: [dynamic]u8
	pak.allocator = context.allocator
	defer delete(pak)
	append(&pak, ..transmute([]u8)string("PACK"))
	level_put_u32(&pak, 12)
	level_put_u32(&pak, 64)
	name_buf: [56]u8
	copy(name_buf[:], "gfx/palette.lmp")
	append(&pak, ..name_buf[:])
	level_put_u32(&pak, 76)
	level_put_u32(&pak, 768)
	for i in 0 ..< 256 {
		append(&pak, u8(i), u8(255 - i), u8((i * 3) & 0xFF))
	}
	testing.expect(t, len(pak) == 12 + 64 + 768, "synthetic pak size")
	pak_path := strings.concatenate({dir, "/id1/PAK0.PAK"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(pak_path, pak[:]) == nil, "synthetic pak written")
	back, found := quake.read_quake_palette(dir)
	testing.expectf(t, found, "palette read from pak")
	testing.expect(t, back[0] == {0, 255, 0} && back[10] == {10, 245, 30} && back[255] == {255, 0, 253}, "palette bytes match")
}

@(test)
level_player_start_scene_file_and_viewport_marker :: proc(t: ^testing.T) {
	// Scene file round trip.
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	id := scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {1, 0, 2}, mat)
	n := scene.find_node(&s, id)
	n.xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(90))
	text := scenefile_write_scene(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "player_start"), "scene file names player_start")
	back: scene.Scene
	ok, msg := scenefile_read_scene(text, &back)
	defer scene.destroy(&back)
	if msg != "" do delete(msg)
	testing.expectf(t, ok && len(back.nodes) == 1, "player start reads back: %s", msg)
	if ok && len(back.nodes) == 1 {
		_, is_player := back.nodes[0].kind.(scene.Player_Start)
		testing.expect(t, is_player, "node kind is Player_Start")
		testing.expect(t, level_near3(back.nodes[0].xform.position, {1, 0, 2}), "position kept")
	}

	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expect(t, len(lvl.spawns) == 1 && level_near3(lvl.spawns[0].position, {1, 0, 2}), "scene spawn point becomes a plain spawn")
	if len(lvl.spawns) == 1 do testing.expect(t, level_near3(lvl.spawns[0].forward, {0, 0, -1}), "spawn Turn 90 faces odinray -Z")

	// Viewport draws the marker; the raytracer ignores it because it only flattens Shape nodes.
	view_a := raster.target_make(80, 45)
	defer raster.target_destroy(&view_a)
	view_b := raster.target_make(80, 45)
	defer raster.target_destroy(&view_b)
	s.camera = scene.Camera{target = {1, 0.4, 2}, yaw = 0, pitch = 0, distance = 4, fov_y = math.to_radians_f32(45)}
	raster.draw(&view_b, &s)
	other: scene.Scene
	defer scene.destroy(&other)
	append(&other.materials, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	other.camera = s.camera
	raster.draw(&view_a, &other)
	diff := 0
	for p, i in view_a.color do if p != view_b.color[i] do diff += 1
	testing.expectf(t, diff > 4, "player start marker draws pixels in the viewport (%d)", diff)
}

@(private)
scenefile_write_scene :: proc(s: ^scene.Scene) -> string {
	return scenefile.write(s)
}

@(private)
scenefile_read_scene :: proc(text: string, s: ^scene.Scene) -> (bool, string) {
	return scenefile.read(text, s)
}

@(test)
quake_compile_room_skips_without_tools :: proc(t: ^testing.T) {
	qbsp := quake.find_tool_bin("qbsp")
	vis := quake.find_tool_bin("vis")
	light := quake.find_tool_bin("light")
	if qbsp == "" || vis == "" || light == "" do return

	s: scene.Scene
	defer scene.destroy(&s)
	ground := scene.add_material(&s, scene.Material{color = {0.45, 0.5, 0.35}, roughness = 1})
	lamp := scene.add_material(&s, scene.Material{color = {1, 0.8, 0.5}, roughness = 0.5, emission = {1.5, 1.0, 0.5}})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {8, 1, 8}}), {0, -0.5, 0}, ground)
	scene.add_node(&s, "Cyl", scene.Shape(scene.Cylinder{radius = 0.5, height = 2}), {-2, 1, 0}, ground)
	scene.add_node(&s, "Cone", scene.Shape(scene.Cone{radius = 0.5, height = 2}), {2, 1, 0}, ground)
	scene.add_node(&s, "Lamp", scene.Shape(scene.Box{size = {0.4, 0.4, 0.4}}), {3, 2, 0}, lamp)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0, 0}, ground)
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 0.97, 0.9}})

	root := strings.concatenate({test_temp_path(t), "/odinray-levels-compile"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	lvl := levels.describe_scene(&s)
	ok, msg := quake.export_level(&lvl, out_bsp, "")
	levels.destroy_level(&lvl)
	testing.expectf(t, ok, "level export succeeds with tools/bin: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	testing.expect(t, os.exists(out_bsp), "BSP written")
	testing.expect(t, os.exists(strings.concatenate({root, "/level.map"}, context.temp_allocator)), "map written")
	testing.expect(t, os.exists(strings.concatenate({root, "/level.wad"}, context.temp_allocator)), "WAD written")
	testing.expect(t, !os.exists(strings.concatenate({root, "/level.lit"}, context.temp_allocator)), "light side file cleaned up")
	testing.expect(t, !os.exists(strings.concatenate({root, "/level.log"}, context.temp_allocator)), "qbsp log cleaned up")
	data, rerr := os.read_entire_file(out_bsp, context.temp_allocator)
	testing.expect(t, rerr == nil && len(data) > 512, "BSP has content")
	if rerr == nil && len(data) >= 128 {
		version, lumps, vok := quake.read_bsp_header(data)
		testing.expectf(t, vok && version == quake.BSP_VERSION, "compiled BSP is version %d, got %d", quake.BSP_VERSION, version)
		testing.expect(t, lumps[0].length > 0 && lumps[0].offset > 0, "entity lump is in the header")
	}
}

@(test)
quake_compile_terrain_stays_under_limits :: proc(t: ^testing.T) {
	qbsp := quake.find_tool_bin("qbsp")
	vis := quake.find_tool_bin("vis")
	light := quake.find_tool_bin("light")
	if qbsp == "" || vis == "" || light == "" do return

	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.45, 0.55, 0.35}, roughness = 1})
	hf := scene.Heightfield{res = {129, 129}, size = {24, 4, 24}, seed = 7, roughness = 0.5}
	hf.samples = terrain.generate(hf.res[0], hf.seed, hf.roughness)
	scene.add_node(&s, "Terrain", scene.Shape(hf), {0, 0, 0}, mat)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 2, 0}, mat)
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 0.97, 0.9}})

	root := strings.concatenate({test_temp_path(t), "/odinray-levels-terrain"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/terrain.bsp"}, context.temp_allocator)
	lvl := levels.describe_scene(&s)
	ok, msg := quake.export_level(&lvl, out_bsp, "")
	levels.destroy_level(&lvl)
	testing.expectf(t, ok, "129 terrain exports and compiles: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	data, rerr := os.read_entire_file(out_bsp, context.temp_allocator)
	testing.expect(t, rerr == nil && len(data) > 128, "terrain BSP written")
	if rerr != nil || len(data) < 128 do return
	version, lumps, vok := quake.read_bsp_header(data)
	testing.expect(t, vok && version == quake.BSP_VERSION, "terrain BSP is version 29")
	if !vok do return
	// BSP29 lumps: 1 planes, 3 vertexes, 5 nodes, 6 texinfo, 7 faces, 8 lighting,
	// 9 clipnodes, 10 leafs. Sizes: plane 20, vertex 12, node 24, texinfo 40, face 20, clipnode 8, leaf 28.
	testing.expectf(t, lumps[1].length / 20 <= 32767, "planes %d", lumps[1].length / 20)
	testing.expectf(t, lumps[3].length / 12 <= 65535, "vertexes %d", lumps[3].length / 12)
	testing.expectf(t, lumps[5].length / 24 <= 32767, "nodes %d", lumps[5].length / 24)
	testing.expectf(t, lumps[6].length / 40 <= 4096, "texinfo %d", lumps[6].length / 40)
	testing.expectf(t, lumps[7].length / 20 <= 65535, "faces %d", lumps[7].length / 20)
	testing.expectf(t, lumps[8].length <= 1024 * 1024, "lighting bytes %d", lumps[8].length)
	testing.expectf(t, lumps[9].length / 8 <= 32767, "clipnodes %d", lumps[9].length / 8)
	testing.expectf(t, lumps[10].length / 28 <= 8192, "leafs %d", lumps[10].length / 28)
	testing.expect(t, !os.exists(strings.concatenate({root, "/terrain.lit"}, context.temp_allocator)), "terrain lit side file cleaned up")
}

@(test)
tool_error_line_skips_progress_counters :: proc(t: ^testing.T) {
	text := "depth first bsp building\n     0 splits     0     1     2  8658ERROR: Tried parent\nClosed log\n"
	testing.expect_value(t, quake.find_error_line(text), "ERROR: Tried parent")
}

@(test)
levels_default_spawn_leaves_a_sphere :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	s.camera = scene.Camera{target = {0.6, 0.9, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {1.1, 1, 0}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.spawns) == 1, "one fallback spawn, got %d", len(lvl.spawns))
	if len(lvl.spawns) == 1 {
		p := lvl.spawns[0].position
		ball := scene.Vec3{1.1, 1, 0}
		near := linalg.clamp(ball, p - {0.5, 0.75, 0.5}, p + {0.5, 1, 0.5})
		testing.expectf(t, linalg.length(near - ball) > 0.97, "a player's box is clear of the ball it was inside, got %v", p)
	}
}

// Without a player start the player stands where the camera looks, or on the floor nearest to it: in a
// closed room not on the ceiling, whatever stands in the middle.
@(test)
levels_start_on_a_floor_of_the_room :: proc(t: ^testing.T) {
	Middle :: enum { Empty, Crate, Sphere, Model, Low, Full }
	for middle in Middle {
		s: scene.Scene
		defer scene.destroy(&s)
		mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
		s.camera = scene.Camera{target = {0, 1, 0}, distance = 5, fov_y = math.to_radians_f32(45)}
		// 8 x 4 x 8 inside, on a floor plane that goes on outside
		scene.add_node(&s, "Floor", scene.Shape(scene.Plane{}), {}, mat)
		scene.add_node(&s, "Ceiling", scene.Shape(scene.Box{size = {8.4, 0.2, 8.4}}), {0, 4.1, 0}, mat)
		for d in ([]f32{-4.1, 4.1}) {
			scene.add_node(&s, "Wall", scene.Shape(scene.Box{size = {0.2, 4, 8.4}}), {d, 2, 0}, mat)
			scene.add_node(&s, "Wall", scene.Shape(scene.Box{size = {8.4, 4, 0.2}}), {0, 2, d}, mat)
		}
		switch middle {
		case .Empty:
		case .Crate: scene.add_node(&s, "Crate", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 1, 0}, mat)
		case .Sphere: scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, mat)
		case .Model:
			open := scene.mesh_box({2, 2, 2})
			ordered_remove(&open.faces, 2)
			scene.add_node(&s, "Open", scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(&s, open)}), {0, 1, 0}, mat)
		case .Low: s.camera.target.y = 0
		case .Full: scene.add_node(&s, "Rock", scene.Shape(scene.Box{size = {7.5, 3, 7.5}}), {0, 1.5, 0}, mat)
		}
		l := levels.describe_scene(&s)
		defer levels.destroy_level(&l)
		if !testing.expect_value(t, len(l.spawns), 1) do return
		p := l.spawns[0].position
		says := strings.contains(l.skipped_message, "above everything")
		if middle == .Full {
			testing.expectf(t, says && p.y > 4.2, "nowhere fits: over everything, and it says so: %v %s", p, l.skipped_message)
			continue
		}
		testing.expectf(t, !says, "%v: %s", middle, l.skipped_message)
		testing.expectf(t, abs(p.x) <= 3.5 && abs(p.z) <= 3.5, "%v: inside the room, clear of its walls: %v", middle, p)
		if middle == .Empty do testing.expect(t, level_near3(p, {0, 1, 0}), "where the camera looks")
		else do testing.expectf(t, abs(p.y - 0.75) < 1e-3, "%v: standing on the floor: %v", middle, p)
		if middle != .Empty && middle != .Low do testing.expectf(t, max(abs(p.x), abs(p.z)) >= 1.5 - 1e-3 && max(abs(p.x), abs(p.z)) < 2.5, "%v: beside what is in the middle: %v", middle, p)
	}
}

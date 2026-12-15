// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:testing"
import "src:levelio"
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
level_parse_face :: proc(line: string) -> (p1, p2, p3: scene.Vec3, texture: string, ok: bool) {
	fields := strings.fields(line, context.temp_allocator)
	if len(fields) < 21 do return
	x1, a := strconv.parse_f32(fields[1]); y1, b := strconv.parse_f32(fields[2]); z1, c := strconv.parse_f32(fields[3])
	x2, d := strconv.parse_f32(fields[6]); y2, e := strconv.parse_f32(fields[7]); z2, f := strconv.parse_f32(fields[8])
	x3, g := strconv.parse_f32(fields[11]); y3, h := strconv.parse_f32(fields[12]); z3, i := strconv.parse_f32(fields[13])
	if !(a && b && c && d && e && f && g && h && i) do return
	p1, p2, p3 = {x1, y1, z1}, {x2, y2, z2}, {x3, y3, z3}
	return p1, p2, p3, fields[15], true
}

@(private)
level_near3 :: proc(a, b: scene.Vec3, eps: f32 = 1e-3) -> bool {
	return abs(a.x - b.x) <= eps && abs(a.y - b.y) <= eps && abs(a.z - b.z) <= eps
}

@(test)
levelio_coordinate_conversion :: proc(t: ^testing.T) {
	q := levelio.to_quake({1, 2, 3})
	testing.expectf(t, level_near3(q, {32, -96, 64}), "odinray (1,2,3) is Quake (32,-96,64), got %v", q)
	back := levelio.from_quake(q)
	testing.expectf(t, level_near3(back, {1, 2, 3}), "conversion round trips, got %v", back)
	d := levelio.to_quake_dir({1, 2, 3})
	testing.expectf(t, level_near3(d, {1, -3, 2}, 1e-5), "direction conversion got %v", d)
}

@(private)
level_box_faces_check :: proc(text: string, q: quaternion128, pos: scene.Vec3, scale, size: scene.Vec3) -> (box_faces: int, normals_ok, offsets_ok: bool) {
	normals := [6]scene.Vec3{
		levelio.to_quake_dir(linalg.quaternion_mul_vector3(q, scene.Vec3{1, 0, 0})),
		levelio.to_quake_dir(linalg.quaternion_mul_vector3(q, scene.Vec3{-1, 0, 0})),
		levelio.to_quake_dir(linalg.quaternion_mul_vector3(q, scene.Vec3{0, 1, 0})),
		levelio.to_quake_dir(linalg.quaternion_mul_vector3(q, scene.Vec3{0, -1, 0})),
		levelio.to_quake_dir(linalg.quaternion_mul_vector3(q, scene.Vec3{0, 0, 1})),
		levelio.to_quake_dir(linalg.quaternion_mul_vector3(q, scene.Vec3{0, 0, -1})),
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
		p1, p2, p3, tex, ok := level_parse_face(trimmed)
		if !ok || tex != "mat0" do continue
		nrm := maths.normalize(maths.cross(p3 - p1, p2 - p1))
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
		if abs(maths.dot(nrm, p1) - offsets[matched]) > 0.02 do offsets_ok = false
	}
	return
}

@(test)
levelio_terrain_prism_counts :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.4, 0.5, 0.3}, roughness = 1})
	hf := scene.Heightfield{res = {3, 3}, size = {2, 1, 2}, roughness = 0.5}
	hf.samples = make([]f32, 9)
	for i in 0 ..< 9 do hf.samples[i] = f32(i % 3) * 0.25
	scene.add_node(&s, "Terrain", scene.Shape(hf), {0, 0, 0}, mat)
	res := levelio.build_map(&s, "room.wad")
	defer { delete(res.text); delete(res.skipped_message) }
	testing.expectf(t, res.terrain_prisms == 8, "3x3 grid has 4 cells and 8 prisms, got %d", res.terrain_prisms)
	testing.expectf(t, res.brushes == 8 + 6, "terrain + seal brush count: %d", res.brushes)

	// A default 129x129 terrain is reduced to at most 8x8 cells: 128 prisms.
	s2: scene.Scene
	defer scene.destroy(&s2)
	mat2 := scene.add_material(&s2, scene.Material{color = {0.4, 0.5, 0.3}, roughness = 1})
	big := scene.Heightfield{res = {129, 129}, size = {24, 4, 24}, roughness = 0.5}
	big.samples = make([]f32, 129 * 129)
	for i in 0 ..< len(big.samples) do big.samples[i] = 0.5
	scene.add_node(&s2, "BigTerrain", scene.Shape(big), {8, 0, 0}, mat2)
	res2 := levelio.build_map(&s2, "room.wad")
	defer { delete(res2.text); delete(res2.skipped_message) }
	testing.expectf(t, res2.terrain_prisms == 128, "129 grid reduced to 8x8 cells = 128 prisms, got %d", res2.terrain_prisms)
	testing.expectf(t, res2.brushes <= levelio.Q1_MAX_BRUSHES, "brush count %d is under Quake's 4096", res2.brushes)
}

@(test)
levelio_seal_and_skipped_entities :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	em := scene.add_material(&s, scene.Material{color = {1, 0.5, 0.2}, roughness = 0.5, emission = {2, 1, 0}})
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
	res := levelio.build_map(&s, "room.wad")
	defer { delete(res.text); delete(res.skipped_message) }
	testing.expectf(t, res.seal_brushes == 6 && res.brushes == 6 + 2, "only the two boxes and the six seal brushes are exported: %d", res.brushes)
	testing.expectf(t, res.skipped.spheres == 1 && res.skipped.tori == 1 && res.skipped.booleans == 1 && res.skipped.meshes == 1 && res.skipped.planes == 1, "skip counts: %v", res.skipped)
	for word in ([5]string{"sphere", "torus", "boolean", "mesh", "plane"}) {
		testing.expectf(t, strings.contains(res.skipped_message, word), "skip message names %s: %s", word, res.skipped_message)
	}
	testing.expect(t, strings.contains(res.text, "\"wad\" \"room.wad\""), "worldspawn names the WAD")
	testing.expect(t, strings.contains(res.text, "\"_sunlight\" \"200\""), "worldspawn has _sunlight")
	testing.expect(t, strings.contains(res.text, "\"_sunlight_mangle\" \"0 -90 0\""), "sun direction maps to Quake mangle")
	testing.expect(t, strings.contains(res.text, "\"_sunlight_color\" \"255 128 0\""), "sun colour maps to 0..255")
	testing.expect(t, strings.contains(res.text, "\"classname\" \"light\""), "emissive object makes a light")
	testing.expect(t, strings.contains(res.text, "\"light\" \"600\""), "light brightness comes from emission")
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
levelio_cylinder_and_cone_use_16_sides :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.6}, roughness = 1})
	scene.add_node(&s, "Cyl", scene.Shape(scene.Cylinder{radius = 1, height = 2}), {0, 1, 0}, mat)
	scene.add_node(&s, "Cone", scene.Shape(scene.Cone{radius = 1, height = 2}), {3, 1, 0}, mat)
	res := levelio.build_map(&s, "room.wad")
	defer { delete(res.text); delete(res.skipped_message) }
	testing.expectf(t, res.brushes == 6 + 2 && res.seal_brushes == 6, "one cylinder, one cone and the seal: %d", res.brushes)
	faces := 0
	for line in strings.split_lines(res.text, context.temp_allocator) {
		tr := strings.trim_space(line)
		if strings.has_prefix(tr, "(") && strings.contains(tr, " mat0 ") do faces += 1
	}
	testing.expectf(t, faces == 18 + 17, "cylinder has 18 planes and cone has 17, got %d", faces)
}

@(test)
levelio_default_player_start_uses_camera_target :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	s.camera = scene.Camera{target = {4, 2, -3}, yaw = 0, pitch = 0, distance = 5, fov_y = math.to_radians_f32(45)}
	scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 1, 0}, mat)
	res := levelio.build_map(&s, "room.wad")
	defer { delete(res.text); delete(res.skipped_message) }
	testing.expectf(t, res.player_starts == 1, "one fallback player start, got %d", res.player_starts)
	// camera target (4,2,-3) -> Quake (128, 96, 64)
	testing.expect(t, strings.contains(res.text, "\"classname\" \"info_player_start\""), "fallback player start entity")
	testing.expect(t, strings.contains(res.text, "\"origin\" \"128 96 64\""), "fallback player start is at the camera target")
}

@(test)
levelio_box_planes_are_rotated_and_scaled :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.4, 0.2}, roughness = 1})
	box := scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {2, 1, 1}}), {1, 2, 3}, mat)
	n := scene.find_node(&s, box)
	n.xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(30))
	n.xform.scale = {2, 1, 1.5}
	res := levelio.build_map(&s, "room.wad")
	defer { delete(res.text); delete(res.skipped_message) }
	shape := n.kind.(scene.Shape)
	box_shape := shape.(scene.Box)
	faces, normals_ok, offsets_ok := level_box_faces_check(res.text, n.xform.rotation,
		levelio.to_quake(n.xform.position), n.xform.scale, box_shape.size)
	testing.expectf(t, faces == 6, "box has six planes, got %d", faces)
	testing.expect(t, normals_ok, "rotated box normals are right")
	testing.expect(t, offsets_ok, "rotated and scaled box plane offsets are right")
}

@(test)
levelio_fallback_and_pak_wad :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	append(&s.materials, scene.Material{color = {1, 0, 0}, roughness = 1})
	append(&s.materials, scene.Material{color = {0, 0, 1}, roughness = 1})
	s.sky.top = {0.3, 0.5, 0.9}
	pal := levelio.fallback_palette()
	testing.expect(t, pal[0] == {0, 0, 0} && pal[255] == {255, 255, 255} && pal[85] == {85, 85, 85}, "fallback palette is a greyscale ramp")
	wad := levelio.build_wad(&s, pal)
	defer delete(wad)
	testing.expect(t, string(wad[:4]) == "WAD2", "WAD2 magic")
	testing.expectf(t, level_le32(wad, 4) == 3, "two material miptexes plus sky: %d lumps", level_le32(wad, 4))
	dir_ofs := int(level_le32(wad, 8))
	testing.expect(t, dir_ofs + 3 * 32 == len(wad), "directory sits at the end")
	expected_names := [3]string{"mat0", "mat1", "sky"}
	expected_sizes := [3]u32{5480, 5480, 5480}
	for i in 0 ..< 3 {
		entry := wad[dir_ofs + i * 32 : dir_ofs + i * 32 + 32]
		name_buf := entry[16:32]
		name_len := 0
		for name_len < len(name_buf) && name_buf[name_len] != 0 do name_len += 1
		name := string(name_buf[:name_len])
		testing.expectf(t, name == expected_names[i], "lump %d name %s", i, name)
		pos := int(level_le32(entry, 0))
		disksize := level_le32(entry, 4)
		size := level_le32(entry, 8)
		testing.expectf(t, disksize == size && size == expected_sizes[i], "lump %d size %d", i, size)
		testing.expectf(t, entry[12] == 0x43 && entry[13] == 0, "lump %d is uncompressed miptex", i)
		testing.expectf(t, wad[pos + 16] == 64 && wad[pos + 17] == 0 && wad[pos + 20] == 64 && wad[pos + 21] == 0, "miptex is 64x64")
		testing.expectf(t, level_le32(wad, pos + 24) == 40 && level_le32(wad, pos + 28) == 4136 && level_le32(wad, pos + 32) == 5160 && level_le32(wad, pos + 36) == 5416, "miptex offsets")
		pixel := wad[pos + 40]
		for k in 0 ..< 5440 do testing.expectf(t, wad[pos + 40 + k] == pixel, "miptex %d is solid", i)
		if i < 2 {
			expected := levelio.palette_index(s.materials[i].color, pal)
			testing.expectf(t, pixel == expected, "material %d uses nearest palette index %d, got %d", i, expected, pixel)
		}
	}
	// A tiny synthetic pak with gfx/palette.lmp uses a custom palette (no game data).
	dir := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-levelio-pak"}, context.temp_allocator)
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
	back, found := levelio.read_quake_palette(dir)
	testing.expectf(t, found, "palette read from pak")
	testing.expect(t, back[0] == {0, 255, 0} && back[10] == {10, 245, 30} && back[255] == {255, 0, 253}, "palette bytes match")
}

@(test)
levelio_player_start_scene_file_and_viewport_marker :: proc(t: ^testing.T) {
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
levelio_compile_room_skips_without_tools :: proc(t: ^testing.T) {
	cwd, err := os.get_working_directory(context.temp_allocator)
	if err != nil do return
	qbsp := strings.concatenate({cwd, "/tools/bin/qbsp"}, context.temp_allocator)
	vis := strings.concatenate({cwd, "/tools/bin/vis"}, context.temp_allocator)
	light := strings.concatenate({cwd, "/tools/bin/light"}, context.temp_allocator)
	if !os.exists(qbsp) || !os.exists(vis) || !os.exists(light) do return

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

	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-levelio-compile"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	ok, msg := levelio.export_q1(&s, out_bsp, "")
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
	if rerr == nil && len(data) >= 4 {
		testing.expectf(t, level_le32(data, 0) == 29, "compiled BSP is Quake version 29, got %d", level_le32(data, 0))
	}
}


@(test)
levelio_compile_terrain_stays_under_quake_limits :: proc(t: ^testing.T) {
	cwd, err := os.get_working_directory(context.temp_allocator)
	if err != nil do return
	qbsp := strings.concatenate({cwd, "/tools/bin/qbsp"}, context.temp_allocator)
	if !os.exists(qbsp) do return

	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.45, 0.55, 0.35}, roughness = 1})
	hf := scene.Heightfield{res = {129, 129}, size = {24, 4, 24}, seed = 7, roughness = 0.5}
	hf.samples = terrain.generate(hf.res[0], hf.seed, hf.roughness)
	scene.add_node(&s, "Terrain", scene.Shape(hf), {0, 0, 0}, mat)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 2, 0}, mat)
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 0.97, 0.9}})

	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-levelio-terrain"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/terrain.bsp"}, context.temp_allocator)
	ok, msg := levelio.export_q1(&s, out_bsp, "")
	testing.expectf(t, ok, "129 terrain exports and compiles: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	data, rerr := os.read_entire_file(out_bsp, context.temp_allocator)
	testing.expect(t, rerr == nil && len(data) > 128, "terrain BSP written")
	if rerr != nil || len(data) < 128 do return
	testing.expect(t, level_le32(data, 0) == 29, "terrain BSP is version 29")
	lump_len :: proc(d: []u8, lump: int) -> int {
		return int(level_le32(d, 8 + lump * 8))
	}
	// BSP29 lumps: 1 planes, 3 vertexes, 5 nodes, 6 texinfo, 7 faces, 8 lighting,
	// 9 clipnodes, 10 leafs. Sizes: plane 20, vertex 12, node 24, texinfo 40, face 20, clipnode 8, leaf 28.
	testing.expectf(t, lump_len(data, 1) / 20 <= 32767, "planes %d", lump_len(data, 1) / 20)
	testing.expectf(t, lump_len(data, 3) / 12 <= 65535, "vertexes %d", lump_len(data, 3) / 12)
	testing.expectf(t, lump_len(data, 5) / 24 <= 32767, "nodes %d", lump_len(data, 5) / 24)
	testing.expectf(t, lump_len(data, 6) / 40 <= 4096, "texinfo %d", lump_len(data, 6) / 40)
	testing.expectf(t, lump_len(data, 7) / 20 <= 65535, "faces %d", lump_len(data, 7) / 20)
	testing.expectf(t, lump_len(data, 8) <= 1024 * 1024, "lighting bytes %d", lump_len(data, 8))
	testing.expectf(t, lump_len(data, 9) / 8 <= 32767, "clipnodes %d", lump_len(data, 9) / 8)
	testing.expectf(t, lump_len(data, 10) / 28 <= 8192, "leafs %d", lump_len(data, 10) / 28)
	testing.expect(t, !os.exists(strings.concatenate({root, "/terrain.lit"}, context.temp_allocator)), "terrain lit side file cleaned up")
}

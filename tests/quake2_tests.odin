// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake2"
import "src:levels"
import "src:maths"
import "src:scene"

@(private)
q2_le32 :: proc(b: []u8, at: int) -> u32 {
	return u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24
}

@(private)
q2_put_u32 :: proc(buf: ^[dynamic]u8, v: u32) {
	append(buf, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))
}

@(private)
q2_near3 :: proc(a, b: scene.Vec3, eps: f32 = 1e-3) -> bool {
	return abs(a.x - b.x) <= eps && abs(a.y - b.y) <= eps && abs(a.z - b.z) <= eps
}

@(private)
q2_make_pcx :: proc(palette: []u8) -> []u8 {
	pcx: [dynamic]u8
	pcx.allocator = context.allocator
	hdr: [128]u8
	hdr[0] = 0x0A
	hdr[1] = 5
	hdr[2] = 1
	hdr[3] = 8
	hdr[8] = 0x3F
	hdr[9] = 0x01   // width 320
	hdr[10] = 0x3F
	hdr[11] = 0x01   // height 200
	hdr[65] = 1
	hdr[66] = 0x40
	hdr[67] = 0x01
	hdr[68] = 1
	append(&pcx, ..hdr[:])
	append(&pcx, 0)
	append(&pcx, 0x0C)
	append(&pcx, ..palette[:768])
	return pcx[:]
}

@(private)
q2_make_pak :: proc(name: string, contents: []u8) -> []u8 {
	pak: [dynamic]u8
	pak.allocator = context.allocator
	append(&pak, ..transmute([]u8)string("PACK"))
	q2_put_u32(&pak, 12)
	q2_put_u32(&pak, 64)
	entry: [56]u8
	copy(entry[:], name)
	append(&pak, ..entry[:])
	q2_put_u32(&pak, 76)
	q2_put_u32(&pak, u32(len(contents)))
	append(&pak, ..contents)
	return pak[:]
}

@(test)
quake2_coordinate_conversion :: proc(t: ^testing.T) {
	q := quake.to_quake({1, 2, 3})
	testing.expectf(t, q2_near3(q, {32, -96, 64}), "odinray (1,2,3) is Quake II (32,-96,64), got %v", q)
	back := quake.from_quake(q)
	testing.expectf(t, q2_near3(back, {1, 2, 3}), "conversion round trips, got %v", back)
	d := quake.to_quake_dir({1, 2, 3})
	testing.expectf(t, q2_near3(d, {1, -3, 2}, 1e-5), "direction conversion got %v", d)
}

@(test)
quake2_map_entities_and_brushes :: proc(t: ^testing.T) {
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
	scene.add_node(&s, "Plane", scene.Shape(scene.Plane{}), {0, 0, 0}, mat)
	start := scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {2, 0, 3}, mat)
	scene.find_node(&s, start).xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(90))
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	res := quake2.build_map(&lvl)
	defer delete(res.text)
	testing.expectf(t, res.seal_brushes == 6 && res.brushes == 6 + 3, "two boxes, the plane slab and six seal brushes, got %d", res.brushes)
	testing.expectf(t, res.player_starts == 1 && res.lights == 1, "one spawn and one light entity")
	testing.expect(t, strings.contains(res.text, "\"classname\" \"worldspawn\""), "worldspawn class")
	testing.expect(t, strings.contains(res.text, "\"sky\" \"unit1_\""), "worldspawn has a sky key")
	testing.expect(t, !strings.contains(res.text, "\"wad\""), "Quake II map has no wad key")
	testing.expect(t, strings.contains(res.text, "\"_sunlight\" \"200\""), "worldspawn has _sunlight")
	testing.expect(t, strings.contains(res.text, "\"_sunlight_mangle\" \"0 -90 0\""), "sun direction maps to Quake mangle")
	testing.expect(t, strings.contains(res.text, "\"_sunlight_color\" \"255 128 0\""), "sun colour maps to 0..255")
	testing.expect(t, strings.contains(res.text, "\"classname\" \"info_player_start\""), "player start entity")
	testing.expect(t, strings.contains(res.text, "\"origin\" \"64 -96 0\""), "player start origin converted")
	testing.expect(t, strings.contains(res.text, "\"angle\" \"90\""), "player start Turn is its facing")
	testing.expect(t, strings.contains(res.text, "\"classname\" \"light\""), "emissive object makes a light")
	testing.expect(t, strings.contains(res.text, "\"light\" \"600\""), "light brightness comes from emission")
	testing.expect(t, strings.contains(res.text, "\"_color\" \"255 128 0\""), "light colour preserves the emission hue")
	mat_faces := 0
	lamp_faces := 0
	sky_faces := 0
	for line in strings.split_lines(res.text, context.temp_allocator) {
		trimmed := strings.trim_space(line)
		if !strings.has_prefix(trimmed, "(") do continue
		face, ok := quake.read_map_face(trimmed)
		if !ok do continue
		testing.expect(t, !strings.contains(face.texture, ".wal") && !strings.has_prefix(face.texture, "textures/"), "map texture is a relative path without extension")
		testing.expectf(t, face.has_extras, "Quake II face line has contents/surface/value fields: %s", trimmed)
		if face.has_extras {
			want_surface := 4 if face.texture == "odinray/sky" else 0
			testing.expectf(t, face.contents == 0 && face.surface == want_surface && face.value == 0,
				"face extras are 0 %d 0 for %s, got %d %d %d", want_surface, face.texture, face.contents, face.surface, face.value)
		}
		if face.texture == "odinray/mat0" do mat_faces += 1
		if face.texture == "odinray/mat1" do lamp_faces += 1
		if face.texture == "odinray/sky" do sky_faces += 1
	}
	testing.expectf(t, mat_faces == 12 && lamp_faces == 6, "box and plane slab material faces plus lamp, got %d and %d", mat_faces, lamp_faces)
	testing.expectf(t, sky_faces == 36, "six seal brushes have 36 sky faces, got %d", sky_faces)
}

@(test)
quake2_wal_layout_and_palette :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	append(&s.materials, scene.Material{color = {1, 0, 0}, roughness = 1})
	append(&s.materials, scene.Material{color = {0, 0.5, 1}, roughness = 1})
	s.sky.top = {0.3, 0.5, 0.9}
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)

	pal := quake.fallback_palette()
	testing.expect(t, pal[0] == {0, 0, 0} && pal[255] == {255, 255, 255} && pal[85] == {85, 85, 85}, "fallback palette is a greyscale ramp")
	dir := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-quake2-wal"}, context.temp_allocator)
	_ = os.remove_all(dir)
	_ = os.make_directory_all(dir)
	defer os.remove_all(dir)
	ok, wmsg := quake2.write_level_wals(&lvl, dir, pal)
	testing.expectf(t, ok, "WAL files written: %s", wmsg)
	if wmsg != "" do delete(wmsg)
	if !ok do return
	names := [3]string{"mat0.wal", "mat1.wal", "sky.wal"}
	for name, i in names {
		path := strings.concatenate({dir, "/textures/odinray/", name}, context.temp_allocator)
		testing.expectf(t, os.exists(path), "texture file %s exists", name)
		data, err := os.read_entire_file(path, context.temp_allocator)
		testing.expectf(t, err == nil && len(data) == 5540, "WAL %s is 5540 bytes, got %d", name, len(data))
		if err != nil || len(data) < 100 do continue
		hdr, hok := quake2.read_wal_header(data)
		want_name := "odinray/mat0" if i == 0 else ("odinray/mat1" if i == 1 else quake2.SKY_NAME)
		testing.expectf(t, hok && hdr.name == want_name, "WAL name %s, got %s", want_name, hdr.name)
		testing.expect(t, hdr.width == 64 && hdr.height == 64, "WAL is 64x64")
		testing.expect(t, hdr.offsets == [4]int{100, 4196, 5220, 5476}, "WAL mip offsets")
		testing.expectf(t, hdr.flags == (quake2.Q2_SURF_SKY if i == 2 else 0), "WAL flags %d", hdr.flags)
		testing.expect(t, hdr.contents == 0 && hdr.value == 0, "WAL contents and value are zero")
		expected := quake.palette_index(lvl.background_color if i == 2 else lvl.materials[i].color, pal)
		for level in 0 ..< 4 {
			mip, mok := quake2.read_wal_mip(data, level)
			size := 64 >> uint(level)
			testing.expectf(t, mok && len(mip) == size * size, "mip %d has %d bytes", level, len(mip))
			for b in mip do if b != expected {
				testing.expectf(t, false, "mip %d is solid palette index %d, got %d", level, expected, b)
				break
			}
		}
	}
	testing.expect(t, !os.exists(strings.concatenate({dir, "/demo.wad"}, context.temp_allocator)), "no WAD is written for Quake II")

	// A synthetic pak with pics/colormap.pcx uses a custom palette (no game data).
	pak_dir := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-quake2-pak"}, context.temp_allocator)
	_ = os.remove_all(pak_dir)
	_ = os.make_directory_all(strings.concatenate({pak_dir, "/baseq2"}, context.temp_allocator))
	defer os.remove_all(pak_dir)
	custom: [768]u8
	for i in 0 ..< 256 {
		custom[i * 3 + 0] = u8(i)
		custom[i * 3 + 1] = u8(255 - i)
		custom[i * 3 + 2] = u8((i * 3) & 0xFF)
	}
	pcx := q2_make_pcx(custom[:])
	defer delete(pcx)
	pak := q2_make_pak("PICS/COLORMAP.PCX", pcx)
	defer delete(pak)
	pak_path := strings.concatenate({pak_dir, "/baseq2/PAK0.PAK"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(pak_path, pak) == nil, "synthetic pak written")
	read_pal, found := quake2.read_quake2_palette(pak_dir)
	testing.expectf(t, found, "palette read from Quake II pak")
	testing.expect(t, read_pal[0] == {0, 255, 0} && read_pal[10] == {10, 245, 30} && read_pal[255] == {255, 0, 253}, "palette bytes match the PCX")
}

@(test)
quake2_compile_room_skips_without_tools :: proc(t: ^testing.T) {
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

	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-quake2-compile"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	lvl := levels.describe_scene(&s)
	ok, msg := quake2.export_level(&lvl, out_bsp, "")
	levels.destroy_level(&lvl)
	testing.expectf(t, ok, "Quake II export succeeds with tools/bin: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	testing.expect(t, os.exists(out_bsp), "BSP written")
	testing.expect(t, os.exists(strings.concatenate({root, "/level.map"}, context.temp_allocator)), "map written")
	testing.expect(t, os.exists(strings.concatenate({root, "/textures/odinray/mat0.wal"}, context.temp_allocator)), "mat0 WAL written")
	testing.expect(t, os.exists(strings.concatenate({root, "/textures/odinray/mat1.wal"}, context.temp_allocator)), "mat1 WAL written")
	testing.expect(t, os.exists(strings.concatenate({root, "/textures/odinray/sky.wal"}, context.temp_allocator)), "sky WAL written")
	testing.expect(t, !os.exists(strings.concatenate({root, "/level.wad"}, context.temp_allocator)), "no WAD written for Quake II")
	testing.expect(t, !os.exists(strings.concatenate({root, "/level.log"}, context.temp_allocator)), "qbsp log cleaned up")
	testing.expect(t, !os.exists(strings.concatenate({root, "/level-light.log"}, context.temp_allocator)), "light log cleaned up")
	testing.expect(t, !os.exists(strings.concatenate({root, "/level-vis.log"}, context.temp_allocator)), "vis log cleaned up")
	testing.expect(t, !os.exists(strings.concatenate({root, "/level.prt"}, context.temp_allocator)), "portal file cleaned up")
	data, rerr := os.read_entire_file(out_bsp, context.temp_allocator)
	testing.expect(t, rerr == nil && len(data) > 160, "BSP has content")
	if rerr == nil && len(data) >= 160 {
		version, lumps, vok := quake2.read_bsp_header(data)
		testing.expectf(t, vok && version == quake2.BSP_VERSION, "compiled BSP is IBSP version %d, got %d", quake2.BSP_VERSION, version)
		testing.expectf(t, string(data[:4]) == quake2.BSP_MAGIC, "BSP magic is IBSP")
		if vok && lumps[0].offset >= 0 && lumps[0].length > 0 && lumps[0].offset + lumps[0].length <= len(data) {
			ents := string(data[lumps[0].offset : lumps[0].offset + lumps[0].length])
			testing.expect(t, strings.contains(ents, "\"classname\" \"worldspawn\""), "BSP entity lump has worldspawn")
			testing.expect(t, strings.contains(ents, "\"sky\""), "BSP entity lump has a sky key")
			testing.expect(t, strings.contains(ents, "\"classname\" \"info_player_start\""), "BSP entity lump has info_player_start")
			testing.expect(t, strings.contains(ents, "\"classname\" \"light\""), "BSP entity lump has a light")
		}
	}
}

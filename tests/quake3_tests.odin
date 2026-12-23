// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:hash"
import "core:testing"
import "src:games/quake"
import "src:games/quake3"
import "src:levels"
import "src:maths"
import "src:scene"

@(private)
q3_le32 :: proc(b: []u8, at: int) -> u32 {
	return u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24
}

@(test)
quake3_map_entities_and_brushes :: proc(t: ^testing.T) {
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
	scene.add_node(&s, "Plane", scene.Shape(scene.Plane{}), {0, 0, 0}, mat)
	start := scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {2, 0, 3}, mat)
	scene.find_node(&s, start).xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(90))
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	res := quake3.build_map(&lvl)
	defer delete(res.text)
	testing.expectf(t, res.seal_brushes == 6 && res.brushes == 6 + 3 + 1, "two boxes, a plane slab, one sphere clip and six seal brushes, got %d", res.brushes)
	testing.expectf(t, res.patches == 1 && res.clip_brushes == 1, "one sphere patch and one clip brush, got %d / %d", res.patches, res.clip_brushes)
	testing.expect(t, strings.contains(res.text, "patchDef2"), "Q3 map writes a patchDef2 block for the sphere")
	testing.expect(t, strings.contains(res.text, "odinray/clip"), "Q3 map writes the sphere clip brush")
	testing.expectf(t, res.player_starts == 1 && res.lights == 1, "one spawn and one light")
	testing.expect(t, strings.contains(res.text, "\"classname\" \"worldspawn\""), "worldspawn class")
	testing.expect(t, !strings.contains(res.text, "\"wad\""), "Q3 map has no wad key")
	testing.expect(t, !strings.contains(res.text, "\"_sunlight\""), "Q3 map leaves the sun to the sky shader")
	testing.expect(t, strings.contains(res.text, "\"classname\" \"info_player_deathmatch\""), "deathmatch spawn entity")
	testing.expect(t, strings.contains(res.text, "\"classname\" \"info_player_start\""), "single-player spawn entity")
	testing.expect(t, strings.contains(res.text, "\"origin\" \"64 -96 0\""), "spawn origin converted")
	testing.expect(t, strings.contains(res.text, "\"angle\" \"90\""), "spawn Turn is its facing")
	testing.expect(t, strings.contains(res.text, "\"classname\" \"light\""), "emissive object makes a light")
	testing.expect(t, strings.contains(res.text, "\"light\" \"348\""), "light brightness from emission")
	testing.expect(t, strings.contains(res.text, "\"_color\" \"1 0.5 0\""), "Q3 light colour uses 0..1 components")
	mat0_faces, mat1_faces, sky_faces := 0, 0, 0
	for line in strings.split_lines(res.text, context.temp_allocator) {
		trimmed := strings.trim_space(line)
		if !strings.has_prefix(trimmed, "(") do continue
		face, ok := quake.read_map_face(trimmed)
		if !ok do continue
		testing.expect(t, face.has_extras && face.contents == 0 && face.surface == 0 && face.value == 0, "Q3 face has standard trailing content/surface/value fields")
		testing.expect(t, !strings.contains(face.texture, ".tga") && !strings.has_prefix(face.texture, "textures/"), "Q3 map face uses a relative texture token")
		switch face.texture {
		case "odinray/mat0": mat0_faces += 1
		case "odinray/mat1": mat1_faces += 1
		case "odinray/sky":  sky_faces += 1
		}
	}
	testing.expectf(t, mat0_faces == 12 && mat1_faces == 6, "material faces: %d and %d", mat0_faces, mat1_faces)
	testing.expectf(t, sky_faces == 36, "six seal brushes have 36 sky faces, got %d", sky_faces)

	shader := quake3.build_shader(&lvl)
	defer delete(shader)
	testing.expect(t, strings.contains(shader, "textures/odinray/mat0") && strings.contains(shader, "map textures/odinray/mat0.tga"), "material shader entry")
	testing.expect(t, strings.contains(shader, "textures/odinray/sky"), "sky shader entry")
	testing.expect(t, strings.contains(shader, "surfaceparm sky"), "sky shader has surfaceparm sky")
	testing.expect(t, strings.contains(shader, "skyParms env/odinray - -"), "sky shader has skyParms")
	testing.expect(t, strings.contains(shader, "q3map_sun 1 0.5 0 200 0 90"), "sky shader has q3map_sun for a vertical sun")
	testing.expect(t, strings.contains(shader, "textures/odinray/clip") && strings.contains(shader, "surfaceparm playerclip"), "shader has the self-contained clip shader")
}

@(test)
quake3_texture_assets_and_shader :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.25, 1}, roughness = 1})
	scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 0, 0}, mat)
	s.sky.top = {0.2, 0.4, 0.8}
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := strings.concatenate({test_temp_path(t), "/odinray-quake3-assets"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	ok, msg := quake3.write_level_assets(&lvl, root)
	testing.expectf(t, ok, "assets written: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	path := strings.concatenate({root, "/textures/odinray/mat0.tga"}, context.temp_allocator)
	testing.expect(t, os.exists(path), "material TGA written")
	data, err := os.read_entire_file(path, context.temp_allocator)
	testing.expectf(t, err == nil && len(data) == 18 + 64 * 64 * 3, "TGA is 18 + 64x64x3 bytes, got %d", len(data))
	if err == nil && len(data) >= 18 + 3 {
		testing.expect(t, data[2] == 2 && data[16] == 24 && data[1] == 0 && data[17] == 0, "TGA is uncompressed true-colour with no palette, rows bottom first")
		testing.expect(t, data[12] == 64 && data[13] == 0 && data[14] == 64 && data[15] == 0, "TGA is 64x64")
		r := u8(maths.to_srgb8(lvl.materials[0].color.x))
		g := u8(maths.to_srgb8(lvl.materials[0].color.y))
		b := u8(maths.to_srgb8(lvl.materials[0].color.z))
		testing.expect(t, data[18] == b && data[19] == g && data[20] == r, "TGA pixel is the material colour in BGR order")
		for i in 18 ..< len(data) {
			if data[i] != data[18 + (i - 18) % 3] {
				testing.expect(t, false, "TGA pixels are solid")
				break
			}
		}
	}
	for suffix in quake3.SKYBOX_SUFFIXES {
		ep := strings.concatenate({root, "/env/odinray_", suffix, ".tga"}, context.temp_allocator)
		testing.expectf(t, os.exists(ep), "skybox face %s written", suffix)
	}
	shader_path := strings.concatenate({root, "/scripts/odinray.shader"}, context.temp_allocator)
	testing.expect(t, os.exists(shader_path), "shader written")
	shader_data, serr := os.read_entire_file(shader_path, context.temp_allocator)
	testing.expect(t, serr == nil && strings.contains(string(shader_data), "surfaceparm sky") && strings.contains(string(shader_data), "skyParms env/odinray - -"), "shader file content")
}

@(private)
q3_pk3_names :: proc(data: []u8) -> ([]string, bool) {
	names: [dynamic]string
	names.allocator = context.temp_allocator
	i := 0
	for i + 30 <= len(data) {
		if q3_le32(data, i) != 0x04034b50 do break
		flags := int(data[i + 6]) | int(data[i + 7]) << 8
		method := int(data[i + 8]) | int(data[i + 9]) << 8
		if flags != 0 || method != 0 do return nil, false
		comp := int(q3_le32(data, i + 18))
		un := int(q3_le32(data, i + 22))
		nlen := int(data[i + 26]) | int(data[i + 27]) << 8
		elen := int(data[i + 28]) | int(data[i + 29]) << 8
		if comp != un || i + 30 + nlen + elen + comp > len(data) do return nil, false
		append(&names, string(data[i + 30 : i + 30 + nlen]))
		i += 30 + nlen + elen + comp
	}
	if len(names) == 0 do return nil, false
	return names[:], true
}

@(test)
quake3_pk3_zip_layout :: proc(t: ^testing.T) {
		a := transmute([]u8)string("hello pk3")
	b := make([]u8, 1234)
	defer delete(b)
	for i in 0 ..< len(b) do b[i] = u8(i * 7)
	entries := [2]quake3.Zip_Entry{{name = "textures/odinray/mat0.tga", data = a}, {name = "maps/room.bsp", data = b}}
	pk3 := quake3.build_pk3(entries[:])
	defer delete(pk3)
	testing.expect(t, len(pk3) > 22 && q3_le32(pk3, 0) == 0x04034b50, "PK3 starts with a local file header")
	names, nok := q3_pk3_names(pk3)
	testing.expect(t, nok && len(names) == 2 && names[0] == "textures/odinray/mat0.tga" && names[1] == "maps/room.bsp", "stored entries have the expected names")
	eocd := len(pk3) - 22
	testing.expect(t, eocd >= 0 && q3_le32(pk3, eocd) == 0x06054b50, "PK3 ends with EOCD")
	if eocd >= 0 {
		testing.expect(t, int(pk3[eocd + 10]) | int(pk3[eocd + 11]) << 8 == 2, "EOCD lists two entries")
	}
	// CRC and data are in the first local header.
	crc := q3_le32(pk3, 14)
	testing.expect(t, crc == hash.crc32(a), "first entry CRC matches its data")
	namelen := int(pk3[26]) | int(pk3[27]) << 8
	testing.expect(t, string(pk3[30 + namelen : 30 + namelen + len(a)]) == "hello pk3", "first entry data is stored unchanged")
}

@(private)
q3_make_room_scene :: proc(s: ^scene.Scene) {
	ground := scene.add_material(s, scene.Material{color = {0.45, 0.5, 0.35}, roughness = 1})
	lamp := scene.add_material(s, scene.Material{color = {1, 0.8, 0.5}, roughness = 0.5, emission = {1.5, 1.0, 0.5}})
	scene.add_node(s, "Floor", scene.Shape(scene.Box{size = {8, 1, 8}}), {0, -0.5, 0}, ground)
	scene.add_node(s, "Cyl", scene.Shape(scene.Cylinder{radius = 0.5, height = 2}), {-2, 1, 0}, ground)
	scene.add_node(s, "Cone", scene.Shape(scene.Cone{radius = 0.5, height = 2}), {2, 1, 0}, ground)
	scene.add_node(s, "Lamp", scene.Shape(scene.Box{size = {0.4, 0.4, 0.4}}), {3, 2, 0}, lamp)
	scene.add_node(s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 0}, ground)
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	s.sky.top = {0.3, 0.5, 0.9}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 0.97, 0.9}})
}

@(test)
quake3_compile_room_skips_without_tools :: proc(t: ^testing.T) {
	q3map2 := quake.find_q3map2_bin()
	if q3map2 == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	q3_make_room_scene(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := strings.concatenate({test_temp_path(t), "/odinray-quake3-compile"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	ok, msg := quake3.export_level(&lvl, out_bsp, "", .Quake3)
	testing.expectf(t, ok, "Quake III export succeeds with q3map2: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	testing.expect(t, os.exists(out_bsp), "Q3 BSP written")
	testing.expect(t, os.exists(strings.concatenate({root, "/level.map"}, context.temp_allocator)), "map written")
	testing.expect(t, os.exists(strings.concatenate({root, "/level.pk3"}, context.temp_allocator)), "PK3 written")
	testing.expect(t, os.exists(strings.concatenate({root, "/textures/odinray_level/mat0.tga"}, context.temp_allocator)), "mat0 TGA written")
	testing.expect(t, os.exists(strings.concatenate({root, "/scripts/odinray_level.shader"}, context.temp_allocator)), "shader written")
	testing.expect(t, os.exists(strings.concatenate({root, "/env/odinray_level_rt.tga"}, context.temp_allocator)), "skybox TGA written")
	testing.expect(t, !os.exists(strings.concatenate({root, "/level.wad"}, context.temp_allocator)), "no WAD for Q3")
	testing.expect(t, !os.exists(strings.concatenate({root, "/.odinray-q3-stage-level"}, context.temp_allocator)), "build staging removed")
	testing.expect(t, !os.exists(strings.concatenate({root, "/maps/level.prt"}, context.temp_allocator)), "no portal file left")
	data, rerr := os.read_entire_file(out_bsp, context.temp_allocator)
	testing.expect(t, rerr == nil && len(data) > 144, "BSP has content")
	if rerr == nil && len(data) >= 144 {
		version, lumps, vok := quake3.read_bsp_header(data)
		testing.expectf(t, vok && version == quake3.BSP_VERSION, "compiled BSP is IBSP version %d, got %d", quake3.BSP_VERSION, version)
		if vok {
			eo, el := lumps[0].offset, lumps[0].length
			testing.expect(t, eo >= 0 && el > 0 && eo + el <= len(data), "entity lump is in range")
			if eo >= 0 && el > 0 && eo + el <= len(data) {
				ents := string(data[eo : eo + el])
				testing.expect(t, strings.contains(ents, "\"classname\" \"worldspawn\""), "BSP entity lump has worldspawn")
				testing.expect(t, strings.contains(ents, "\"classname\" \"info_player_deathmatch\""), "BSP entity lump has info_player_deathmatch")
				testing.expect(t, strings.contains(ents, "\"classname\" \"info_player_start\""), "BSP entity lump has info_player_start")
				testing.expect(t, strings.contains(ents, "\"classname\" \"light\""), "BSP entity lump has a light")
			}
		}
	}
	pk3_data, perr := os.read_entire_file(strings.concatenate({root, "/level.pk3"}, context.temp_allocator), context.temp_allocator)
	testing.expect(t, perr == nil && len(pk3_data) > 22, "PK3 has content")
	if perr == nil {
		names, nok := q3_pk3_names(pk3_data)
		testing.expect(t, nok, "PK3 has stored entries")
		if nok {
			for need in ([6]string{"maps/level.bsp", "scripts/odinray_level.shader", "textures/odinray_level/mat0.tga", "textures/odinray_level/mat1.tga", "env/odinray_level_rt.tga", "env/odinray_level_up.tga"}) {
				found := false
				for n in names do if n == need do found = true
				testing.expectf(t, found, "PK3 contains %s", need)
			}
		}
	}
}

@(test)
quake3_compile_openarena_skips_without_tools :: proc(t: ^testing.T) {
	q3map2 := quake.find_q3map2_bin()
	if q3map2 == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	q3_make_room_scene(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := strings.concatenate({test_temp_path(t), "/odinray-openarena-compile"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	ok, msg := quake3.export_level(&lvl, out_bsp, "", .OpenArena)
	testing.expectf(t, ok, "OpenArena export succeeds with q3map2: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	testing.expect(t, os.exists(out_bsp), "OpenArena BSP written")
	testing.expect(t, os.exists(strings.concatenate({root, "/level.pk3"}, context.temp_allocator)), "OpenArena PK3 written")
	data, rerr := os.read_entire_file(out_bsp, context.temp_allocator)
	if rerr == nil && len(data) >= 144 {
		version, lumps, vok := quake3.read_bsp_header(data)
		testing.expectf(t, vok && version == quake3.BSP_VERSION, "OpenArena BSP is IBSP version %d, got %d", quake3.BSP_VERSION, version)
		if vok {
			eo, el := lumps[0].offset, lumps[0].length
			if eo >= 0 && el > 0 && eo + el <= len(data) {
				ents := string(data[eo : eo + el])
				testing.expect(t, strings.contains(ents, "\"classname\" \"info_player_deathmatch\""), "OpenArena BSP has a deathmatch spawn")
				testing.expect(t, strings.contains(ents, "\"classname\" \"light\""), "OpenArena BSP has a light")
			}
		}
	} else {
		testing.expect(t, false, "OpenArena BSP has content")
	}
	pk3_data, perr := os.read_entire_file(strings.concatenate({root, "/level.pk3"}, context.temp_allocator), context.temp_allocator)
	if perr == nil {
		names, nok := q3_pk3_names(pk3_data)
		testing.expect(t, nok, "OpenArena PK3 has stored entries")
		if nok {
			for need in ([3]string{"maps/level.bsp", "scripts/odinray_level.shader", "textures/odinray_level/mat0.tga"}) {
				found := false
				for n in names do if n == need do found = true
				testing.expectf(t, found, "OpenArena PK3 contains %s", need)
			}
		}
	} else {
		testing.expect(t, false, "OpenArena PK3 has content")
	}
}

// With a model kept whole too: neither it nor, after q3map2 -meta, any wall has a drawn side bspc finds.
@(test)
quake3_bspc_aas_is_made_and_packed :: proc(t: ^testing.T) {
	bspc_path := quake.find_bspc_bin()
	q3map2 := quake.find_q3map2_bin()
	if bspc_path == "" || q3map2 == "" do return
	for with_model in ([]bool{false, true}) {
		s: scene.Scene
		defer scene.destroy(&s)
		q3_make_room_scene(&s)
		if with_model {   // one kept whole: an open box
			m := scene.mesh_box({0.6, 1, 0.6})
			ordered_remove(&m.faces, 2)
			scene.add_node(&s, "Open", scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(&s, m)}), {1.2, 0.55, 0.4}, 0)
		}
		lvl := levels.describe_scene(&s)
		defer levels.destroy_level(&lvl)
		root := strings.concatenate({test_temp_path(t), "/odinray-quake3-aas"}, context.temp_allocator)
		_ = os.remove_all(root)
		_ = os.make_directory_all(root)
		defer os.remove_all(root)
		out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
		ok, msg := quake3.export_level(&lvl, out_bsp, "", .Quake3)
		testing.expectf(t, ok, "export with bspc succeeds: %s", msg)
		if msg != "" {
			testing.expect(t, !strings.contains(msg, "bspc"), "bspc did not report a problem")
			delete(msg)
		}
		testing.expect_value(t, len(lvl.props), int(with_model))
		if !ok do return
		aas_path := strings.concatenate({root, "/level.aas"}, context.temp_allocator)
		testing.expect(t, os.exists(aas_path), "AAS file written beside the BSP")
		aas_data, aerr := os.read_entire_file(aas_path, context.temp_allocator)
		testing.expect(t, aerr == nil && len(aas_data) > 16, "AAS has content")
		if aerr == nil && len(aas_data) >= 4 {
			testing.expect(t, string(aas_data[:4]) == "EAAS", "AAS starts with the EAAS magic")
		}
		pk3_data, perr := os.read_entire_file(strings.concatenate({root, "/level.pk3"}, context.temp_allocator), context.temp_allocator)
		testing.expect(t, perr == nil && len(pk3_data) > 22, "PK3 has content with AAS")
		if perr == nil {
			names, nok := q3_pk3_names(pk3_data)
			testing.expect(t, nok, "PK3 has stored entries with AAS")
			if nok {
				found := false
				for n in names do if n == "maps/level.aas" do found = true
				testing.expect(t, found, "PK3 contains maps/level.aas")
			}
		}
	}
}

// A sphere becomes curved patches; bspc must still build bot navigation from them. The camera
// target is inside the sphere and there is no Player start, so the fallback spawn is moved too.
@(test)
quake3_sphere_level_gets_aas :: proc(t: ^testing.T) {
	bspc_path := quake.find_bspc_bin()
	q3map2 := quake.find_q3map2_bin()
	if bspc_path == "" || q3map2 == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	ground := scene.add_material(&s, scene.Material{color = {0.5, 0.52, 0.5}, roughness = 1})
	brass := scene.add_material(&s, scene.Material{color = {0.95, 0.7, 0.3}, roughness = 0.35, metal = 1})
	scene.add_node(&s, "Ground", scene.Shape(scene.Plane{}), {0, 0, 0}, ground)
	scene.add_node(&s, "Brass", scene.Shape(scene.Sphere{radius = 1}), {1.1, 1, 0}, brass)
	s.camera = scene.Camera{target = {0.6, 0.9, 0}, yaw = 0.35, pitch = 0.3, distance = 9.5, fov_y = math.to_radians_f32(45)}
	append(&s.lights, scene.Light{dir = maths.normalize({0.45, 0.7, 0.5}), color = {1, 0.96, 0.88}})
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := strings.concatenate({test_temp_path(t), "/odinray-quake3-sphere-aas"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	ok, msg := quake3.export_level(&lvl, out_bsp, "", .OpenArena)
	testing.expectf(t, ok, "sphere level export succeeds: %s", msg)
	if msg != "" {
		testing.expectf(t, !strings.contains(msg, "bspc"), "bspc did not report a problem: %s", msg)
		delete(msg)
	}
	if !ok do return
	aas_data, aerr := os.read_entire_file(strings.concatenate({root, "/level.aas"}, context.temp_allocator), context.temp_allocator)
	testing.expect(t, aerr == nil && len(aas_data) >= 4 && string(aas_data[:4]) == "EAAS", "sphere level has an AAS file")
}

// ioquake3 ignores a TGA's top-down flag, so level textures are stored bottom row first.
@(test)
q3_tga_rows_are_stored_bottom_first :: proc(t: ^testing.T) {
	data := quake3.build_gradient_tga({1, 1, 1}, {0, 0, 0}, 4, 4)
	defer delete(data)
	testing.expect(t, len(data) == 18 + 4 * 4 * 3, "an uncompressed 4x4 picture")
	if len(data) != 18 + 4 * 4 * 3 do return
	testing.expect(t, data[17] & 0x20 == 0, "the header does not claim top-down rows")
	testing.expect(t, data[18] == 0 && data[len(data) - 1] == 255, "the black bottom row comes first, the white top row last")
}

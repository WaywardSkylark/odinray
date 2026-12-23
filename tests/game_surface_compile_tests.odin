// SPDX-License-Identifier: GPL-2.0-or-later
// Compile small sealed rooms with each game's real tools and read the exported surfaces back
// from the compiled BSP.
package tests

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:scene"

// A sealed room with interior x/z [-4, 4] and y [0, 4], a player start, a light and a camera.
// Returns material 0, which the room and the tagged test boxes share.
@(private = "file")
gsc_make_room :: proc(s: ^scene.Scene) -> scene.Material_ID {
	mat := scene.add_material(s, scene.Material{color = {0.5, 0.52, 0.5}, roughness = 1})
	lamp := scene.add_material(s, scene.Material{color = {1, 0.9, 0.7}, roughness = 0.5, emission = {2, 1.5, 0.8}})
	scene.add_node(s, "Floor", scene.Shape(scene.Box{size = {8, 0.5, 8}}), {0, -0.25, 0}, mat)
	scene.add_node(s, "Ceiling", scene.Shape(scene.Box{size = {8, 0.5, 8}}), {0, 4.25, 0}, mat)
	scene.add_node(s, "Wall -X", scene.Shape(scene.Box{size = {0.5, 4, 8}}), {-4.25, 2, 0}, mat)
	scene.add_node(s, "Wall +X", scene.Shape(scene.Box{size = {0.5, 4, 8}}), {4.25, 2, 0}, mat)
	scene.add_node(s, "Wall -Z", scene.Shape(scene.Box{size = {8, 4, 0.5}}), {0, 2, -4.25}, mat)
	scene.add_node(s, "Wall +Z", scene.Shape(scene.Box{size = {8, 4, 0.5}}), {0, 2, 4.25}, mat)
	scene.add_node(s, "Lamp", scene.Shape(scene.Box{size = {0.4, 0.4, 0.4}}), {0, 3.7, 0}, lamp)
	scene.add_node(s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 0}, mat)
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	s.sky.top = {0.25, 0.4, 0.65}
	append(&s.lights, scene.Light{dir = {0.5, 0.8, 0.3}, color = {1, 0.97, 0.9}})
	return mat
}

@(private = "file")
gsc_add_surface_box :: proc(s: ^scene.Scene, name: string, position: scene.Vec3, mat: scene.Material_ID, surface: scene.Game_Surface) {
	id := scene.add_node(s, name, scene.Shape(scene.Box{size = {1, 1, 1}}), position, mat)
	scene.find_node(s, id).game_surface = surface
}

@(private = "file")
gsc_have_q12_tools :: proc(what: string) -> bool {
	qbsp := quake.find_tool_bin("qbsp")
	vis := quake.find_tool_bin("vis")
	light := quake.find_tool_bin("light")
	if qbsp == "" || vis == "" || light == "" {
		fmt.printf("note: qbsp, vis or light not found in tools/bin; skipping %s\n", what)
		return false
	}
	return true
}

@(test)
game_surface_compile_q1_water_leaf :: proc(t: ^testing.T) {
	if !gsc_have_q12_tools("Quake 1 surface compile test") do return
	s: scene.Scene
	defer scene.destroy(&s)
	mat := gsc_make_room(&s)
	gsc_add_surface_box(&s, "Water", {-2, 1, -2}, mat, scene.Game_Surface.Water)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)

	root := strings.concatenate({test_temp_path(t), "/odinray-q1-surfaces"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	ok, msg := quake.export_level(&lvl, out_bsp, "")
	testing.expectf(t, ok, "Quake 1 water level compiles with qbsp/vis/light: %s", msg)
	defer if msg != "" do delete(msg)
	if !ok do return
	testing.expectf(t, msg == "", "Quake 1 water-only level has no export note: %q", msg)

	data, rerr := os.read_entire_file(out_bsp, context.temp_allocator)
	testing.expect(t, rerr == nil && len(data) >= 4 + quake.BSP_LUMP_COUNT * 8, "Quake 1 BSP has a header")
	if rerr != nil || len(data) < 4 + quake.BSP_LUMP_COUNT * 8 do return
	version, lumps, hok := quake.read_bsp_header(data)
	testing.expectf(t, hok && version == quake.BSP_VERSION, "compiled BSP is version 29, got %d", version)
	if !hok || version != quake.BSP_VERSION do return

	// BSP29 lump 10 is leaves; each dleaf_t is 28 bytes with int32 contents at offset 0.
	leaf_lump := lumps[10]
	leaf_ok := testing.expect(t, leaf_lump.offset >= 0 && leaf_lump.length >= 0 && leaf_lump.offset + leaf_lump.length <= len(data) && leaf_lump.length % 28 == 0,
		"Quake 1 leaf lump is in range and made of 28-byte leaves")
	if !leaf_ok do return
	water_leaves, other_leaves := 0, 0
	for at := leaf_lump.offset; at + 28 <= leaf_lump.offset + leaf_lump.length; at += 28 {
		contents := i32(quake.read_le32(data, at))
		if contents == -3 do water_leaves += 1
		else do other_leaves += 1
	}
	testing.expectf(t, water_leaves > 0, "Quake 1 BSP has water leaves (contents -3), got %d", water_leaves)
	testing.expectf(t, other_leaves > 0, "Quake 1 BSP has non-water leaves, got %d", other_leaves)
}

@(test)
game_surface_compile_q2_brushes_and_texinfo :: proc(t: ^testing.T) {
	if !gsc_have_q12_tools("Quake II surface compile test") do return
	s: scene.Scene
	defer scene.destroy(&s)
	mat := gsc_make_room(&s)
	gsc_add_surface_box(&s, "Ladder", {0, 1, -2}, mat, scene.Game_Surface.Ladder)
	gsc_add_surface_box(&s, "Water", {-2, 1, -2}, mat, scene.Game_Surface.Water)
	gsc_add_surface_box(&s, "Slick", {2, 1, -2}, mat, scene.Game_Surface.Slick)
	gsc_add_surface_box(&s, "NoCollision", {0, 1, 2}, mat, scene.Game_Surface.No_Collision)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)

	root := strings.concatenate({test_temp_path(t), "/odinray-q2-surfaces"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	ok, msg := quake2.export_level(&lvl, out_bsp, "")
	testing.expectf(t, ok, "Quake II surface level compiles with qbsp/vis/light: %s", msg)
	defer if msg != "" do delete(msg)
	if !ok do return
	testing.expectf(t, !strings.contains(msg, "surfaces skipped"), "Quake II takes every surface: %q", msg)

	data, rerr := os.read_entire_file(out_bsp, context.temp_allocator)
	testing.expect(t, rerr == nil && len(data) >= 8 + quake2.BSP_LUMP_COUNT * 8, "Quake II BSP has a header")
	if rerr != nil || len(data) < 8 + quake2.BSP_LUMP_COUNT * 8 do return
	version, lumps, hok := quake2.read_bsp_header(data)
	testing.expectf(t, hok && version == quake2.BSP_VERSION, "compiled BSP is IBSP version 38, got %d", version)
	if !hok || version != quake2.BSP_VERSION do return

	// Quake II lump 5 is texinfo (76 bytes): flags int32 at 32, texture name at 40.
	texinfo_lump := lumps[5]
	tex_ok := testing.expect(t, texinfo_lump.offset >= 0 && texinfo_lump.length >= 0 && texinfo_lump.offset + texinfo_lump.length <= len(data) && texinfo_lump.length % 76 == 0,
		"Quake II texinfo lump is in range and made of 76-byte entries")
	if !tex_ok do return
	warp_flags, slick_flags := false, false
	for at := texinfo_lump.offset; at + 76 <= texinfo_lump.offset + texinfo_lump.length; at += 76 {
		flags := quake.read_le32(data, at + 32)
		if flags & u32(8) != 0 do warp_flags = true
		if flags & u32(2) != 0 do slick_flags = true
	}
	testing.expect(t, warp_flags, "Quake II texinfo has SURF_WARP (8) for water")
	testing.expect(t, slick_flags, "Quake II texinfo has SURF_SLICK (2) for slick")

	// Quake II lump 14 is brushes (12 bytes): firstside, numsides, contents int32 at 8.
	brush_lump := lumps[14]
	brush_ok := testing.expect(t, brush_lump.offset >= 0 && brush_lump.length >= 0 && brush_lump.offset + brush_lump.length <= len(data) && brush_lump.length % 12 == 0,
		"Quake II brush lump is in range and made of 12-byte entries")
	if !brush_ok do return
	ladder_brush, water_brush, mist_brush := false, false, false
	for at := brush_lump.offset; at + 12 <= brush_lump.offset + brush_lump.length; at += 12 {
		contents := quake.read_le32(data, at + 8)
		if contents & u32(0x20000000) != 0 do ladder_brush = true
		if contents & u32(32) != 0 do water_brush = true
		if contents & u32(64) != 0 && contents & 1 == 0 do mist_brush = true
	}
	testing.expect(t, mist_brush, "Quake II brush has CONTENTS_MIST (64) and isn't solid")
	testing.expect(t, ladder_brush, "Quake II brush has CONTENTS_LADDER (0x20000000)")
	testing.expect(t, water_brush, "Quake II brush has CONTENTS_WATER (32)")
}

@(test)
game_surface_compile_q3_shader_flags :: proc(t: ^testing.T) {
	if quake.find_q3map2_bin() == "" {
		fmt.printf("note: q3map2 not found in tools/bin; skipping Quake III surface compile test\n")
		return
	}
	s: scene.Scene
	defer scene.destroy(&s)
	mat := gsc_make_room(&s)
	gsc_add_surface_box(&s, "NoCollision", {0, 1, 2}, mat, scene.Game_Surface.No_Collision)
	gsc_add_surface_box(&s, "Water", {-2, 1, -2}, mat, scene.Game_Surface.Water)
	gsc_add_surface_box(&s, "Slick", {2, 1, -2}, mat, scene.Game_Surface.Slick)
	gsc_add_surface_box(&s, "Ladder", {0, 1, -2}, mat, scene.Game_Surface.Ladder)
	tube := scene.add_node(&s, "Tube", scene.Shape(scene.Cylinder{radius = 0.5, height = 1.5}), {0, 2, 0}, mat)
	scene.find_node(&s, tube).game_surface = scene.Game_Surface.No_Collision
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)

	root := strings.concatenate({test_temp_path(t), "/odinray-q3-surfaces"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	ok, msg := quake3.export_level(&lvl, out_bsp, "", .Quake3)
	testing.expectf(t, ok, "Quake III surface level compiles with q3map2: %s", msg)
	defer if msg != "" do delete(msg)
	if !ok do return
	testing.expectf(t, strings.contains(msg, "surfaces skipped: ladder"),
		"Quake III export note names skipped ladder: %q", msg)
	testing.expectf(t, !strings.contains(msg, "water") && !strings.contains(msg, "slick") && !strings.contains(msg, "nonsolid"),
		"Quake III export note mentions only ladder, not water/slick/nonsolid: %q", msg)

	// The tube is a patchDef2 using the nonsolid material variant, and a no-collision curve needs
	// no inset odinray/clip brush.
	map_path := strings.concatenate({root, "/level.map"}, context.temp_allocator)
	map_data, map_err := os.read_entire_file(map_path, context.temp_allocator)
	testing.expectf(t, map_err == nil, "Quake III export writes level.map")
	if map_err == nil {
		map_text := string(map_data)
		patch_count, nonsolid_patches := 0, 0
		expect_brace, expect_texture := false, false
		for line in strings.split_lines(map_text, context.temp_allocator) {
			trimmed := strings.trim_space(line)
			if expect_texture {
				if trimmed != "" {
					if strings.has_suffix(trimmed, "mat0_nonsolid") do nonsolid_patches += 1
					expect_texture = false
				}
				continue
			}
			if expect_brace {
				if trimmed == "{" {
					expect_brace = false
					expect_texture = true
				}
				continue
			}
			if trimmed == "patchDef2" {
				patch_count += 1
				expect_brace = true
			}
		}
		testing.expectf(t, patch_count > 0, "Quake III map has patchDef2 patches for the no-collision tube, got %d", patch_count)
		testing.expectf(t, nonsolid_patches == patch_count,
			"all tube patches use mat0_nonsolid, got %d of %d", nonsolid_patches, patch_count)
		testing.expectf(t, !strings.contains(map_text, "/clip"), "Quake III map writes no clip brush for the no-collision tube")
	}

	data, rerr := os.read_entire_file(out_bsp, context.temp_allocator)
	testing.expect(t, rerr == nil && len(data) >= 8 + quake3.BSP_LUMP_COUNT * 8, "Quake III BSP has a header")
	if rerr != nil || len(data) < 8 + quake3.BSP_LUMP_COUNT * 8 do return
	version, lumps, hok := quake3.read_bsp_header(data)
	testing.expectf(t, hok && version == quake3.BSP_VERSION, "compiled BSP is IBSP version 46, got %d", version)
	if !hok || version != quake3.BSP_VERSION do return

	// Quake III lump 1 is shaders (72 bytes): 64-byte NUL-terminated name, surface flags at 64,
	// content flags at 68.
	shader_lump := lumps[1]
	shader_ok := testing.expect(t, shader_lump.offset >= 0 && shader_lump.length >= 0 && shader_lump.offset + shader_lump.length <= len(data) && shader_lump.length % 72 == 0,
		"Quake III shader lump is in range and made of 72-byte entries")
	if !shader_ok do return
	water_shader, slick_shader, nonsolid_shader, ladder_shader := false, false, false, false
	for at := shader_lump.offset; at + 72 <= shader_lump.offset + shader_lump.length; at += 72 {
		raw_name := data[at : at + 64]
		n := 0
		for n < 64 && raw_name[n] != 0 do n += 1
		name := string(raw_name[:n])
		surface_flags := quake.read_le32(data, at + 64)
		content_flags := quake.read_le32(data, at + 68)
		if strings.has_suffix(name, "_water") && content_flags & u32(0x20) != 0 do water_shader = true
		if strings.has_suffix(name, "_slick") && surface_flags & u32(0x2) != 0 do slick_shader = true
		if strings.has_suffix(name, "_nonsolid") && surface_flags & u32(0x4000) != 0 do nonsolid_shader = true
		if strings.has_suffix(name, "_ladder") do ladder_shader = true
	}
	testing.expect(t, water_shader, "Quake III water shader has CONTENTS_WATER (0x20) in its content flags")
	testing.expect(t, slick_shader, "Quake III slick shader has SURF_SLICK (0x2) in its surface flags")
	testing.expect(t, nonsolid_shader, "Quake III nonsolid shader has SURF_NONSOLID (0x4000) in its surface flags")
	testing.expect(t, !ladder_shader, "Quake III BSP has no _ladder shader variant (ladders are skipped)")

	// Game! preview lookup: variant shaders resolve through the compiled loose shader script to
	// mat0.tga, and the water shader is see-through by its alphaGen const.
	imp, imp_ok, imp_msg := quake3.read_bsp_level(data, root)
	testing.expectf(t, imp_ok, "Quake III compiled level imports with its assets, giving preview images: %s", imp_msg)
	if imp_msg != "" do delete(imp_msg)
	if !imp_ok do return
	defer levels.destroy_imported_level(&imp)
	found_water, found_slick, found_nonsolid := false, false, false
	for tex in imp.textures {
		lname := strings.to_lower(tex.name, context.temp_allocator)
		is_water := strings.contains(lname, "_water")
		is_slick := strings.contains(lname, "_slick")
		is_nonsolid := strings.contains(lname, "_nonsolid")
		if !is_water && !is_slick && !is_nonsolid do continue
		if is_water do found_water = true
		if is_slick do found_slick = true
		if is_nonsolid do found_nonsolid = true
		on_disk := tex.image_path != "" && !strings.has_prefix(tex.image_path, "data:") && os.exists(tex.image_path) && !os.is_dir(tex.image_path)
		testing.expectf(t, on_disk, "%s resolves to a loose material image on disk, got %q", tex.name, tex.image_path)
		if on_disk {
			low_path := strings.to_lower(tex.image_path, context.temp_allocator)
			testing.expectf(t, strings.has_suffix(low_path, "mat0.tga"), "%s resolves to mat0.tga, got %q", tex.name, tex.image_path)
		}
		if is_water {
			testing.expectf(t, tex.opacity > 0 && tex.opacity <= 1, "water preview opacity is see-through: %v", tex.opacity)
			testing.expectf(t, abs(tex.opacity - 0.5) < 0.01, "water preview opacity follows alphaGen const 0.5: %v", tex.opacity)
		}
	}
	testing.expect(t, found_water && found_slick && found_nonsolid, "imported textures include _water, _slick and _nonsolid variants")
}

// A box without its floor can't be a brush: Quake III takes it as a model, which stops players
// unless it has No collision. In Quake it is left out and named.
@(test)
open_model_compiles_as_q3_misc_model :: proc(t: ^testing.T) {
	if quake.find_q3map2_bin() == "" {
		fmt.println("note: q3map2 not found in tools/bin; skipping the misc_model compile test")
		return
	}
	drawn, brushes: [3]int
	for surface, i in ([]scene.Game_Surface{.Left_Out, .No_Collision, .Solid}) {
		s: scene.Scene
		defer scene.destroy(&s)
		mat := gsc_make_room(&s)
		crate := scene.mesh_box({1, 1, 1})
		ordered_remove(&crate.faces, 2)
		id := scene.add_node(&s, "Crate", scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(&s, crate)}), {2, 1, 2}, mat)
		scene.find_node(&s, id).game_surface = surface
		lvl := levels.describe_scene(&s)
		defer levels.destroy_level(&lvl)
		testing.expect(t, strings.contains(lvl.skipped_message, "Crate") == (surface != .Left_Out), "the other games name it")

		root := fmt.tprintf("%s/odinray-q3-prop%d", test_temp_path(t), i)
		_ = os.remove_all(root)
		_ = os.make_directory_all(root)
		defer os.remove_all(root)
		out_bsp := fmt.tprintf("%s/level.bsp", root)
		ok, msg := quake3.export_level(&lvl, out_bsp)
		defer if msg != "" do delete(msg)
		testing.expectf(t, ok && !strings.contains(msg, "Crate"), "Quake III takes the model: %s", msg)
		if !ok do return
		data, rerr := os.read_entire_file(out_bsp, context.temp_allocator)
		version, lumps, hok := quake3.read_bsp_header(data)
		testing.expect(t, rerr == nil && hok && version == quake3.BSP_VERSION, "a level")
		drawn[i], brushes[i] = lumps[11].length / 4, lumps[8].length / 12   // triangle corners, brushes
		// a surface without a lightmap shows at full light in the game, as the shaders ask for one
		for at := lumps[13].offset; at < lumps[13].offset + lumps[13].length; at += 104 {
			testing.expectf(t, i32(quake.read_le32(data, at + 28)) >= 0, "%v: every surface has a lightmap", surface)
		}
	}
	testing.expectf(t, drawn[1] > drawn[0] && drawn[2] > drawn[0], "it is drawn: %v", drawn)
	testing.expectf(t, brushes[2] > brushes[1] && brushes[1] == brushes[0], "and stops players only when solid: %v", brushes)
}

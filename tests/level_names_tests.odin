// SPDX-License-Identifier: GPL-2.0-or-later
// Each exported level names its textures, shader script and sky after its own file, so two
// odinray levels installed in one game folder never use each other's files.
package tests

import "core:strings"
import "core:testing"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:scene"

@(test)
level_asset_folders_come_from_the_file_name_and_fit_the_games :: proc(t: ^testing.T) {
	testing.expect_value(t, levels.asset_dir_for_stem("hall"), "odinray_hall")
	testing.expect_value(t, levels.asset_dir_for_stem("Red Room-2!"), "odinray_red_room_2_")
	testing.expect_value(t, levels.asset_dir_for_stem(""), "odinray_level")

	long_a := levels.asset_dir_for_stem("a_very_long_level_name_for_the_big_tournament_final")
	long_b := levels.asset_dir_for_stem("a_very_long_level_name_for_the_big_tournament_semi")
	testing.expectf(t, long_a != long_b, "long names that start alike still differ: %s", long_a)
	for dir in ([2]string{long_a, long_b}) {
		for c in transmute([]u8)dir {
			testing.expectf(t, (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_', "%s uses only [a-z0-9_]", dir)
		}
		// Quake II texture names hold 31 characters; Quake III shader paths 63.
		testing.expectf(t, len(quake2.material_name(dir, 9999)) <= 31, "%s fits Quake II", quake2.material_name(dir, 9999))
		testing.expectf(t, len(quake2.sky_name(dir)) <= 31, "the Quake II sky name fits")
		testing.expectf(t, len(quake3.material_image_name(dir, 9999)) <= 63, "%s fits Quake III", quake3.material_image_name(dir, 9999))
		testing.expectf(t, len(quake3.skybox_name(dir, "bk")) <= 63, "the sky picture name fits")
		testing.expectf(t, len(quake3.metal_env_name(dir)) <= 63, "the metal environment map name fits")
		testing.expectf(t, len(quake3.shader_file_name(dir)) <= 63, "the shader file name fits")
	}
}

@(test)
two_levels_share_no_texture_shader_or_sky_names :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 1})
	glass := scene.add_material(&s, scene.Material{color = {0.8, 0.9, 1}, transmission = 1, ior = 1.5})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {8, 0.5, 8}}), {0, -0.25, 0}, mat)
	scene.add_node(&s, "Pane", scene.Shape(scene.Box{size = {2, 2, 0.1}}), {0, 1, 0}, glass)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 2}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)

	names := [2]string{"arena", "castle"}
	q2_maps, q3_maps, shaders: [2]string
	for stem, i in names {
		lvl.asset_dir = levels.asset_dir_for_stem(stem)
		r2 := quake2.build_map(&lvl)
		q2_maps[i] = strings.clone(r2.text, context.temp_allocator)
		delete(r2.text)
		r3 := quake3.build_map(&lvl)
		q3_maps[i] = strings.clone(r3.text, context.temp_allocator)
		delete(r3.text)
		sh := quake3.build_shader(&lvl)
		shaders[i] = strings.clone(sh, context.temp_allocator)
		delete(sh)
	}
	lvl.asset_dir = ""
	for i in 0 ..< 2 {
		own := levels.asset_dir_for_stem(names[i])
		other := levels.asset_dir_for_stem(names[1 - i])
		for text in ([3]string{q2_maps[i], q3_maps[i], shaders[i]}) {
			testing.expectf(t, strings.contains(text, own) && !strings.contains(text, other), "%s names only its own %s assets", names[i], own)
			testing.expect(t, !strings.contains(text, "odinray/"), "nothing is left under the shared odinray/ folder")
		}
		testing.expectf(t, strings.contains(shaders[i], strings.concatenate({"skyParms env/", own, " - -"}, context.temp_allocator)), "%s has its own sky pictures", names[i])
	}
	testing.expect(t, quake3.shader_file_name(levels.asset_dir_for_stem("arena")) != quake3.shader_file_name(levels.asset_dir_for_stem("castle")), "the shader files differ")
	testing.expect(t, quake3.skybox_name(levels.asset_dir_for_stem("arena"), "bk") != quake3.skybox_name(levels.asset_dir_for_stem("castle"), "bk"), "the sky pictures differ")
}

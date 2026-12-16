// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:os"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:scene"

@(private="file")
quake_i32_le :: proc(b: []u8, at: int) -> int {
	return int(i32(u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24))
}

@(private="file")
md3_shader_name :: proc(data: []u8) -> string {
	if len(data) < 108 do return ""
	surface := quake_i32_le(data, 100)
	if surface < 0 || surface + 108 > len(data) do return ""
	shader_at := surface + quake_i32_le(data, surface + 92)
	if shader_at < 0 || shader_at + 64 > len(data) do return ""
	n := 0
	for n < 64 && data[shader_at + n] != 0 do n += 1
	return string(data[shader_at:shader_at + n])
}

@(test)
md3_load_keeps_original_shader_name_for_export :: proc(t: ^testing.T) {
	tmp := os.temp_directory(context.temp_allocator) or_else ""
	root := strings.concatenate({tmp, "/odinray-quake-md3-shader"}, context.temp_allocator)
	models := strings.concatenate({root, "/models"}, context.temp_allocator)
	test_dir := strings.concatenate({models, "/test"}, context.temp_allocator)
	_ = os.make_directory(root); _ = os.make_directory(models); _ = os.make_directory(test_dir)
	defer os.remove(root); defer os.remove(models); defer os.remove(test_dir)
	model_path := strings.concatenate({test_dir, "/box.md3"}, context.temp_allocator)
	again_path := strings.concatenate({test_dir, "/box_again.md3"}, context.temp_allocator)
	image_path := strings.concatenate({test_dir, "/box.tga"}, context.temp_allocator)
	defer os.remove(model_path); defer os.remove(again_path); defer os.remove(image_path)
	_ = os.write_entire_file(image_path, transmute([]u8)string(""))

	m := scene.mesh_box({8, 8, 8})
	defer scene.mesh_destroy(&m)
	original := strings.clone("models/test/box.tga")
	defer delete(original)
	append(&m.group_images, strings.clone(original))
	ok, message := quake.save_md3(model_path, m)
	testing.expectf(t, ok, "writes MD3: %s", message)
	if !ok do return
	raw_orig, err := os.read_entire_file(model_path, context.temp_allocator)
	testing.expect(t, err == nil, "reads saved MD3")
	if err != nil do return
	testing.expectf(t, md3_shader_name(raw_orig) == original, "exported shader name is the original name: %q", md3_shader_name(raw_orig))

	loaded, lok, lmessage := quake.load_md3(model_path)
	defer scene.mesh_destroy(&loaded)
	testing.expectf(t, lok, "loads MD3: %s", lmessage)
	if !lok do return
	testing.expectf(t, len(loaded.group_images) == 1 && loaded.group_images[0] == original, "load keeps the original shader name: %v", loaded.group_images)
	testing.expectf(t, len(loaded.group_texture_paths) == 1 && loaded.group_texture_paths[0] != "" && os.exists(loaded.group_texture_paths[0]) && strings.has_suffix(loaded.group_texture_paths[0], "box.tga"),
		"load resolves the shader under the game root: %v", loaded.group_texture_paths)
	f32_size: f32 = 1.0 / 32.0
	testing.expectf(t, abs(loaded.import_scale - f32_size) < 1e-6, "MD3 load sets import_scale 1/32, got %v", loaded.import_scale)

	ok2, message2 := quake.save_md3(again_path, loaded)
	testing.expectf(t, ok2, "re-exports loaded MD3: %s", message2)
	if !ok2 do return
	raw_again, err2 := os.read_entire_file(again_path, context.temp_allocator)
	testing.expect(t, err2 == nil, "reads re-exported MD3")
	if err2 != nil do return
	testing.expectf(t, md3_shader_name(raw_again) == original, "re-exported shader name is unchanged: %q", md3_shader_name(raw_again))
	testing.expectf(t, len(raw_again) == len(raw_orig), "re-export keeps the file size")
}

@(test)
mdl_and_md2_load_set_import_scale_and_resolve_under_game_root :: proc(t: ^testing.T) {
	tmp := os.temp_directory(context.temp_allocator) or_else ""
	root := strings.concatenate({tmp, "/odinray-quake-mdl-md2-load"}, context.temp_allocator)
	models := strings.concatenate({root, "/models"}, context.temp_allocator)
	test_dir := strings.concatenate({models, "/test"}, context.temp_allocator)
	_ = os.make_directory(root); _ = os.make_directory(models); _ = os.make_directory(test_dir)
	defer os.remove(root); defer os.remove(models); defer os.remove(test_dir)
	md2_path := strings.concatenate({test_dir, "/box.md2"}, context.temp_allocator)
	mdl_path := strings.concatenate({test_dir, "/box.mdl"}, context.temp_allocator)
	image_path := strings.concatenate({test_dir, "/box.tga"}, context.temp_allocator)
	defer os.remove(md2_path); defer os.remove(mdl_path); defer os.remove(image_path)
	_ = os.write_entire_file(image_path, transmute([]u8)string(""))

	m := scene.mesh_box({8, 8, 8})
	defer scene.mesh_destroy(&m)
	append(&m.group_images, strings.clone("models/test/box.tga"))
	md2_ok, md2_message := quake.save_md2(md2_path, m)
	testing.expectf(t, md2_ok, "writes MD2: %s", md2_message)
	if !md2_ok do return
	mdl_ok, mdl_message := quake.save_mdl(mdl_path, m)
	testing.expectf(t, mdl_ok, "writes MDL: %s", mdl_message)
	if !mdl_ok do return
	f32_size: f32 = 1.0 / 32.0

	md2, ok2, message2 := quake.load_md2(md2_path)
	defer scene.mesh_destroy(&md2)
	testing.expectf(t, ok2, "loads MD2: %s", message2)
	if ok2 {
		testing.expectf(t, abs(md2.import_scale - f32_size) < 1e-6, "MD2 load sets import_scale 1/32, got %v", md2.import_scale)
		testing.expectf(t, len(md2.group_images) == 1 && md2.group_images[0] == "models/test/box.tga", "MD2 load keeps the skin name: %v", md2.group_images)
		testing.expectf(t, len(md2.group_texture_paths) == 1 && md2.group_texture_paths[0] != "" && os.exists(md2.group_texture_paths[0]) && strings.has_suffix(md2.group_texture_paths[0], "box.tga"),
			"MD2 skin resolves under the game root: %v", md2.group_texture_paths)
	}

	mdl, ok1, message1 := quake.load_mdl(mdl_path)
	defer scene.mesh_destroy(&mdl)
	testing.expectf(t, ok1, "loads MDL: %s", message1)
	if ok1 {
		testing.expectf(t, abs(mdl.import_scale - f32_size) < 1e-6, "MDL load sets import_scale 1/32, got %v", mdl.import_scale)
		testing.expectf(t, len(mdl.group_texture_paths) == 1, "MDL load fills one resolved skin slot: %v", mdl.group_texture_paths)
	}
}

// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import app "src:."
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "src:meshio"
import "core:strings"
import "core:testing"
import "core:sync"
import "src:paint"
import "src:texture"
import "src:games"
import "src:games/quake"
import "src:games/quake3"
import "src:levels"
import "src:scene"

@(test)
boxer_target :: proc(t: ^testing.T) {
	for code, i in scene.LEVEL_GAME_KEYS {
		testing.expect(t, games.index_of(code) == i)
		testing.expect(t, app.game_code_for_index(i) == code)
	}
	for windows in ([2]bool{false, true}) {
		dir, _ := filepath.join({"home", ".local", "share", "boxer"}, context.temp_allocator)
		if windows do dir, _ = filepath.join({"appdata", "boxer"}, context.temp_allocator)
		testing.expect(t, quake.q3_home("boxer", {windows=windows, appdata="appdata", home="home"}) == dir)
	}
	target := quake3.BOXER
	testing.expect(t, app.GAME_NAMES[app.GAME_BOXER] == target.name)
	testing.expect(t, app.GAME_TEXTURES[app.GAME_BOXER].tiles == target.tiles)
	testing.expect(t, levels.picture_tile_size(9000, 4096, target.tiles, 1) == [2]int{8192,4096})
	testing.expect(t, levels.picture_tile_size(9000, 4096, quake3.Q3_TILES, 1) == [2]int{1024,1024})
}

@(test)
boxer_md3_limits :: proc(t: ^testing.T) {
	// Many UVs at a shared position count as separate MD3 points.
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	append(&m.positions, scene.Vec3{0,0,0}, scene.Vec3{1,0,0}, scene.Vec3{0,1,0})
	for i in 0 ..< 8193 {
		v := [3]u32{0,1,2}
		_ = scene.mesh_add_face(&m, v[:])
		m.corners[i*3].uv.x = f32(i % 4094) / 4096
	}
	l := quake3.BOXER.limits
	testing.expect(t, len(quake.md3_parts(m, .Game, l)) == 2)
	testing.expect(t, quake3.model_over(m, l).triangles == 8193)
	resize(&m.faces, 8192)
	m.corners[8191*3].uv.x = 1
	testing.expect(t, quake3.model_over(m, l).points == 4097)
	testing.expect(t, len(quake.md3_parts(m, .Game, l)) == 2)
	m.corners[8191*3].uv.x = 0
	testing.expect(t, quake3.model_over(m, l).count == 0)
	testing.expect(t, quake3.model_over(m).count == 1)
	data, ok, why := quake.write_md3(m, "full", .Game, l)
	defer delete(data)
	testing.expectf(t, ok, "%s", why)
	back, read, _ := quake.read_md3(data)
	defer scene.mesh_destroy(&back)
	testing.expect(t, read && len(back.groups) == 1 && len(back.positions) == 4096 && len(back.faces) == 8192)
}

@(test)
boxer_shader_without_preview :: proc(t: ^testing.T) {
	m := boxer_triangle()
	defer scene.mesh_destroy(&m)
	append(&m.groups, strings.clone("visor"))
	append(&m.group_images, strings.clone("models/helmet/glass"))
	bytes, made, _ := quake.write_md3(m, "original")
	defer delete(bytes)
	a, loaded, _ := quake.read_md3(bytes)
	defer scene.mesh_destroy(&a)
	testing.expect(t, made && loaded)
	path := fmt.tprintf("%s/missing.pk3", test_temp_path(t))
	script := "models/helmet/glass\n{\n {\n map textures/helmet/missing.tga\n }\n}\n"
	if wrote, why := quake3.write_pk3(path, {{"a.md3",bytes},{"scripts/test.shader",transmute([]byte)script}}); !testing.expect(t, wrote, why) do return
	packed, unpacked, note := quake3.read_pk3_model(path, "a.md3")
	defer scene.mesh_destroy(&packed)
	for token in ([]string{"visor","models/helmet/glass","scripts/","textures/helmet/missing.tga"}) {
		testing.expectf(t, unpacked && strings.contains(note, token), "%s", note)
	}
	clone := scene.mesh_clone(a)
	defer scene.mesh_destroy(&clone)
	files, ok, warning := quake3.build_model(clone, []levels.Material{{}}, "other", false, .Boxer)
	defer quake3.player_entries_free(&files)
	testing.expect(t, ok && len(files) == 1)
	for token in ([]string{"visor","models/helmet/glass","scripts/","tried"}) {
		testing.expectf(t, strings.contains(strings.to_lower(warning, context.temp_allocator), token), "%s", warning)
	}
	if !ok do return
	back, read, _ := quake.read_md3(files[0].data)
	defer scene.mesh_destroy(&back)
	testing.expect(t, read && back.group_images[0] == "models/helmet/glass")
}

@(test)
boxer_new_materials :: proc(t: ^testing.T) {
	lvl: levels.Level
	defer delete(lvl.materials)
	append(&lvl.materials, levels.Material{roughness=0.32}, levels.Material{metal=1}, levels.Material{glows=true}, levels.Material{transmission=1})
	plain := quake3.build_shader(&lvl)
	defer delete(plain)
	testing.expect(t, !strings.contains(plain, "q3map_material"))
	lit := quake3.build_shader(&lvl, .Boxer)
	defer delete(lit)
	for tag in ([]string{"paint 0.32","metal", "glow", "glass"}) do testing.expect(t, strings.contains(lit, strings.concatenate({"q3map_material ", tag}, context.temp_allocator)))
	testing.expect(t, !strings.contains(lit, "lightingDiffuse") && strings.contains(lit, "rgbGen exactVertex"))
	testing.expect(t, strings.index(lit, "q3map_material") < strings.index(lit, "map $lightmap"))
	m := boxer_triangle()
	defer scene.mesh_destroy(&m)
	files, ok, _ := quake3.build_model(m, lvl.materials[3:], "window", false, .Boxer)
	defer quake3.player_entries_free(&files)
	testing.expect(t, ok && len(files) == 3 && files[0].data[16] == 32 && files[0].data[21] == 77)
	testing.expect(t, ok && strings.contains(string(files[1].data), "q3map_material glass"))
	testing.expect(t, ok && strings.contains(string(files[1].data), "rgbGen lightingDiffuse"))
}

@(private = "file")
boxer_triangle :: proc() -> (m: scene.Mesh) {
	append(&m.positions, scene.Vec3{0,0,0}, scene.Vec3{1,0,0}, scene.Vec3{0,1,0})
	v := [3]u32{0,1,2}
	_ = scene.mesh_add_face(&m, v[:])
	return
}

// A scene's side file can put the groups in a different order.
// Boxer shows a level's stored light four times as strong, and a glow 1.7 times as bright as its picture.
@(test)
boxer_light_strength :: proc(t: ^testing.T) {
	testing.expect(t, quake3.target(.Boxer).light == 0.25 && quake3.target(.Quake3).light == 0.5 && quake3.target(.OpenArena).light == 0.5)
	testing.expect(t, levels.lightmap_rgb(1) == {127, 127, 127} && levels.lightmap_rgb(1, 0.25) == {64, 64, 64} && levels.lightmap_rgb(1, 1) == {255, 255, 255})
	testing.expect(t, levels.lightmap_rgb({100, 1, 0}, 1).r == 255 && levels.lightmap_rgb({100, 1, 0}, 1).g < 60, "too bright keeps its colour")

	lvl: levels.Level
	defer delete(lvl.materials)
	append(&lvl.materials, levels.Material{color = {1, 0.5, 0}, glows = true})
	lit := quake3.build_shader(&lvl, .Boxer)
	defer delete(lit)
	testing.expect(t, !strings.contains(lit, "$lightmap") && strings.contains(lit, "surfaceparm nolightmap\n\tq3map_material glow"))
	plain := quake3.build_shader(&lvl)
	defer delete(plain)
	testing.expect(t, strings.contains(plain, "$lightmap"))
	for game, i in ([]quake3.Game{.Quake3, .Boxer}) {
		dir, _ := os.make_directory_temp("", "glow-*", context.temp_allocator)
		defer os.remove_all(dir)
		ok, why := quake3.write_level_assets(&lvl, dir, game)
		testing.expect(t, ok, why)
		data, err := os.read_entire_file(fmt.tprintf("%s/textures/%s/mat0.tga", dir, levels.asset_dir(&lvl)), context.temp_allocator)
		if !testing.expect(t, err == nil && len(data) > 20) do return
		testing.expect_value(t, [3]u8{data[18], data[19], data[20]}, [3]u8{0, 188, 255} if i == 0 else {0, 111, 150})
	}
}

@(test)
md3_only_edited_look_is_replaced :: proc(t: ^testing.T) {
	m := scene.mesh_box({1,1,1})
	defer scene.mesh_destroy(&m)
	for name in m.groups do delete(name)
	clear(&m.groups)
	for name in ([]string{"paint", "brass", "glass"}) {
		append(&m.groups, strings.clone(name))
		append(&m.group_shaders, strings.concatenate({"models/test/",name}))
	}
	for &f, i in m.faces do f.group = u16(i % 3)
	path := fmt.tprintf("%s/changed.glb", test_temp_path(t))
	ok, why := meshio.save_glb(path, m)
	if !testing.expect(t, ok, why) do return
	model, read, message := meshio.load_mesh(path)
	defer scene.mesh_destroy(&model)
	if !testing.expect(t, read && len(model.group_shaders) == 3, message) do return
	looks: [3]levels.Material
	for name, g in model.group_shaders do looks[g].changed_look = name == "models/test/paint"
	for game in ([]quake3.Game{.Quake3,.OpenArena,.Boxer}) {
		files, wrote, note := quake3.build_model(model, looks[:], "out", true, game)
		defer quake3.player_entries_free(&files)
		if !testing.expect(t, wrote && strings.contains(note, "Replaced shader models/test/paint with out.tga"), note) do continue
		back, loaded, _ := quake.read_md3(files[len(files)-1].data)
		defer scene.mesh_destroy(&back)
		if !testing.expect(t, loaded && len(back.group_images)==3) do continue
		for name, g in model.group_shaders {
			want := name
			if looks[g].changed_look do want = "out" if game == .Boxer else "out.tga"
			testing.expectf(t, back.group_images[g] == want, "%s, got %s", want, back.group_images[g])
		}
	}
}

@(test)
paint_changes_one_shader :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	model: scene.Mesh
	HELMET :: #config(HELMET, "")
	when HELMET != "" {
		loaded: bool
		reason: string
		model, loaded, reason = quake3.read_pk3_model(HELMET, "models/helmet/helmet.md3")
		if !testing.expect(t, loaded, reason) do return
	} else {
		mesh := scene.mesh_box({1,1,1})
		defer scene.mesh_destroy(&mesh)
		for g in mesh.groups do delete(g)
		clear(&mesh.groups)
		for name in ([]string{"paint","metal","glass","glow"}) {
			append(&mesh.groups, strings.clone(name))
			append(&mesh.group_images, strings.concatenate({"models/helmet/",name}))
		}
		for &f,i in mesh.faces do f.group = u16(i%4)
		data, _, _ := quake.write_md3(mesh,"helmet")
		defer delete(data)
		model, _, _ = quake.read_md3(data)
		for g in 0..<len(model.groups) do quake.model_picture(&model, g, strings.clone(""))
	}
	id := scene.add_mesh(&s, model)
	m := scene.find_mesh(&s, id)
	before := scene.mesh_clone(m^)
	defer scene.mesh_destroy(&before)
	g := -1
	for name,i in m.group_shaders do if name == "models/helmet/paint" do g = i
	if !testing.expect(t, g >= 0 && len(m.groups) == 4) do return
	tex, ok, why := paint.paint_prepare(&s,&h,id,g)
	if !testing.expect(t, ok, why) do return
	testing.expect(t, paint.paint_stroke_begin(&s,&h,id,g))
	paint.paint_stamp(tex,{0.5,0.5},0.04,{1,0,0},1,1)
	testing.expect(t, paint.paint_stroke_end(&s,&h,id,g))
	files, wrote, note := quake3.build_model(m^, []levels.Material{{color={1,1,1}}}, "stroke", true, .Boxer)
	defer quake3.player_entries_free(&files)
	if !testing.expect(t, wrote && len(files)==3 && strings.contains(note, "paint") && strings.contains(note,"stroke.tga"), note) do return
	tga := files[0].data
	centre := 18 + (tex.height/2*tex.width+tex.width/2)*int(tga[16]/8)
	testing.expect(t, tga[centre]==0 && tga[centre+1]==0 && tga[centre+2]==255, "red stroke in the exported TGA")
	back, read, _ := quake.read_md3(files[2].data)
	defer scene.mesh_destroy(&back)
	if !testing.expect(t, read && len(back.group_images)==4) do return
	for name,i in before.group_shaders do testing.expect(t, back.group_images[i] == ("stroke" if i==g else name))
	for h.at > 0 do scene.undo(&s,&h)
	testing.expect(t, scene.find_mesh(&s,id).group_shaders[g] == "models/helmet/paint")
}

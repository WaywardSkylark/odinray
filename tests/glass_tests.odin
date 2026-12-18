// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for glass: the viewport's bending glass, the scene file's render mode, and what each
// game export makes of a see-through material.
package tests

import "core:math"
import "core:os"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:scenefile"

@(test)
glass_offset_bends_toward_the_edge :: proc(t: ^testing.T) {
	head_on := raster.glass_offset({0, 0, 1}, 1.5, 360)
	testing.expect(t, head_on == {0, 0}, "a surface facing the camera bends nothing")
	right := raster.glass_offset({1, 0, 0}, 1.5, 360)
	testing.expectf(t, right.x < 0 && right.y == 0, "a surface leaning right looks back across: %v", right)
	up := raster.glass_offset({0, 1, 0}, 1.5, 360)
	testing.expectf(t, up.y > 0 && up.x == 0, "a surface leaning up looks lower on screen: %v", up)
	testing.expect(t, raster.glass_offset({1, 0, 0}, 1, 360) == {0, 0}, "ior 1 does not bend")
	strong := raster.glass_offset({1, 0, 0}, 2.4, 360)
	testing.expect(t, strong.x < right.x, "a higher ior bends further")
}

@(test)
glass_fresnel_ends :: proc(t: ^testing.T) {
	testing.expectf(t, math.abs(raster.glass_fresnel(1, 1.5) - 0.04) < 1e-4, "head on, glass reflects 4%%: %v", raster.glass_fresnel(1, 1.5))
	testing.expectf(t, math.abs(raster.glass_fresnel(0, 1.5) - 1) < 1e-4, "at grazing angles it reflects all: %v", raster.glass_fresnel(0, 1.5))
	testing.expect(t, raster.glass_fresnel(0.3, 1.5) > raster.glass_fresnel(0.8, 1.5), "edges are brighter than the middle")
}

@(test)
glass_color_tints_and_reflects :: proc(t: ^testing.T) {
	surface := maths.Vec3{0.5, 0.5, 0.5}
	behind := maths.Vec3{0.8, 0.6, 0.4}
	tint := maths.Vec3{0.5, 1, 1}
	sky := maths.Vec3{0.2, 0.3, 0.9}
	testing.expect(t, raster.glass_color(surface, behind, tint, sky, 0, 0) == surface, "a solid material shows itself")
	testing.expect(t, raster.glass_color(surface, behind, tint, sky, 1, 0) == behind * tint, "clear glass shows what is behind, tinted")
	testing.expect(t, raster.glass_color(surface, behind, tint, sky, 1, 1) == sky, "full reflection shows the sky")
	// The viewport splits it into per-triangle parts: it must be linear in surface, behind and sky.
	whole := raster.glass_color(surface, behind, tint, sky, 0.7, 0.2)
	parts := raster.glass_color(1, 0, tint, 0, 0.7, 0.2) * surface + raster.glass_color(0, 1, tint, 0, 0.7, 0.2) * behind + raster.glass_color(0, 0, tint, sky, 0.7, 0.2)
	testing.expectf(t, maths.length(whole - parts) < 1e-5, "the parts add up: %v and %v", whole, parts)
}

@(test)
render_mode_round_trips :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	artistic := scenefile.write(&s, context.temp_allocator)
	testing.expect(t, !strings.contains(artistic, "render"), "the artistic default writes no line")
	s.render_mode = .Game
	text := scenefile.write(&s, context.temp_allocator)
	testing.expect(t, strings.contains(text, "\nrender game\n"), "the game look is saved")
	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.read(text, &back)
	testing.expectf(t, ok, "reads back: %s", msg)
	if msg != "" do delete(msg)
	testing.expect_value(t, back.render_mode, scene.Render_Mode.Game)
	s.render_mode = .Game_Light
	lit_text := scenefile.write(&s, context.temp_allocator)
	testing.expect(t, strings.contains(lit_text, "\nrender game-light\n"), "game light is saved")
	lit_back: scene.Scene
	defer scene.destroy(&lit_back)
	lit_ok, lit_msg := scenefile.read(lit_text, &lit_back)
	if lit_msg != "" do delete(lit_msg)
	testing.expect(t, lit_ok && lit_back.render_mode == .Game_Light, "game light reads back")
	bad: scene.Scene
	defer scene.destroy(&bad)
	bad_ok, bad_msg := scenefile.read("odinray scene 1\nrender shiny\n", &bad)
	testing.expect(t, !bad_ok, "an unknown render mode is an error")
	if bad_msg != "" do delete(bad_msg)
}

@(test)
render_mode_undoes :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	scene.set_render_mode(&s, &h, .Game)
	testing.expect_value(t, s.render_mode, scene.Render_Mode.Game)
	scene.undo(&s, &h)
	testing.expect_value(t, s.render_mode, scene.Render_Mode.Artistic)
	scene.redo(&s, &h)
	testing.expect_value(t, s.render_mode, scene.Render_Mode.Game)
}

// A floor and a glass box, as a level.
@(private = "file")
glass_level :: proc(transmission: f32) -> levels.Level {
	s: scene.Scene
	defer scene.destroy(&s)
	floor := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	glass := scene.add_material(&s, scene.Material{color = {0.6, 0.8, 1}, ior = 1.5, transmission = transmission})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {4, 0.5, 4}}), {0, -0.25, 0}, floor)
	scene.add_node(&s, "Pane", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 1, 0}, glass)
	s.camera = scene.Camera{target = {0, 3, 0}, distance = 6, fov_y = math.to_radians_f32(45)}
	return levels.describe_scene(&s)
}

@(test)
quake3_glass_gets_a_translucent_shader :: proc(t: ^testing.T) {
	l := glass_level(1)
	defer levels.destroy_level(&l)
	text := quake3.build_shader(&l)
	defer delete(text)
	solid_at := strings.index(text, "textures/odinray/mat0\n")
	glass_at := strings.index(text, "textures/odinray/mat1\n")
	testing.expect(t, solid_at >= 0 && glass_at > solid_at, "both materials have shaders")
	if glass_at < 0 do return
	glass := text[glass_at:]
	glass = glass[:strings.index(glass, "\n}\n") + 3]
	for want in ([]string{"surfaceparm trans", "surfaceparm nolightmap", "cull none", "blendFunc blend", "alphaGen const 0.3", "map textures/odinray/mat1.tga"}) {
		testing.expectf(t, strings.contains(glass, want), "glass shader has %q:\n%s", want, glass)
	}
	testing.expect(t, !strings.contains(glass, "$lightmap"), "glass has no lightmap stage")
	solid := text[solid_at:glass_at]
	testing.expect(t, strings.contains(solid, "$lightmap") && !strings.contains(solid, "trans"), "a solid material keeps its lightmapped shader")
	testing.expect_value(t, quake3.q3_glass_opacity(0), f32(1))
}

@(test)
quake2_glass_faces_are_translucent :: proc(t: ^testing.T) {
	for c in ([]struct{ transmission: f32, tail: string }{{1, " 2 16 0\n"}, {0.3, " 2 32 0\n"}}) {
		l := glass_level(c.transmission)
		res := quake2.build_map(&l)
		levels.destroy_level(&l)
		lines := strings.split_lines(res.text, context.temp_allocator)
		glass_faces, other_faces := 0, 0
		for line in lines {
			if !strings.has_prefix(line, "(") do continue
			if strings.contains(line, "odinray/mat1 ") {
				glass_faces += 1
				testing.expectf(t, strings.has_suffix(line, strings.trim_right(c.tail, "\n")), "glass face ends %q: %s", c.tail, line)
			} else if strings.contains(line, "odinray/mat0 ") {
				other_faces += 1
				testing.expectf(t, strings.has_suffix(line, " 0 0 0"), "solid face stays plain: %s", line)
			}
		}
		testing.expect(t, glass_faces == 6 && other_faces == 6, "both boxes written")
		delete(res.text)
	}
	testing.expect_value(t, quake2.q2_glass_opacity(1), f32(0.33))
	testing.expect_value(t, quake2.q2_glass_opacity(0), f32(1))
}

@(test)
quake1_glass_map_is_unchanged :: proc(t: ^testing.T) {
	plain := glass_level(0)
	glass := glass_level(1)
	defer levels.destroy_level(&plain)
	defer levels.destroy_level(&glass)
	a := quake.build_map(&plain, "")
	b := quake.build_map(&glass, "")
	defer delete(a.text)
	defer delete(b.text)
	testing.expect(t, a.text == b.text, "Quake keeps glass as a solid brush, byte for byte")
	testing.expect_value(t, quake.q1_glass_opacity(1), f32(1))
}

// With the tools in tools/bin: the compiled levels really carry the glass.
@(private = "file")
glass_scene :: proc(s: ^scene.Scene) {
	ground := scene.add_material(s, scene.Material{color = {0.5, 0.52, 0.5}, roughness = 1})
	glass := scene.add_material(s, scene.Material{color = {0.95, 0.98, 1}, ior = 1.5, transmission = 1})
	scene.add_node(s, "Floor", scene.Shape(scene.Box{size = {8, 1, 8}}), {0, -0.5, 0}, ground)
	scene.add_node(s, "Pane", scene.Shape(scene.Box{size = {2, 2, 0.2}}), {0, 1, 1}, glass)
	scene.add_node(s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0, -2}, ground)
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	append(&s.lights, scene.Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 0.97, 0.9}})
}

@(test)
quake2_glass_compiles_translucent :: proc(t: ^testing.T) {
	if quake.find_tool_bin("qbsp") == "" || quake.find_tool_bin("vis") == "" || quake.find_tool_bin("light") == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	glass_scene(&s)
	root := strings.concatenate({test_temp_path(t), "/odinray-quake2-glass"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	lvl := levels.describe_scene(&s)
	ok, msg := quake2.export_level(&lvl, out_bsp, "")
	levels.destroy_level(&lvl)
	testing.expectf(t, ok, "Quake II glass level compiles: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	data, err := os.read_entire_file(out_bsp, context.temp_allocator)
	if !testing.expect(t, err == nil) do return
	_, lumps, hok := quake2.read_bsp_header(data)
	if !testing.expect(t, hok) do return
	ti := lumps[5]   // the texinfo lump: 76 bytes each, flags at 32 and the texture name at 40
	if !testing.expect(t, ti.offset >= 0 && ti.length >= 0 && ti.offset + ti.length <= len(data)) do return
	texinfo := data[ti.offset:ti.offset + ti.length]
	translucent := false
	for at := 0; at + 76 <= len(texinfo); at += 76 {
		flags := quake.read_le32(texinfo, at + 32)
		name := string(texinfo[at + 40:at + 72])
		if strings.has_prefix(name, "odinray_level/mat1") && flags & u32(quake2.Q2_SURF_TRANS33) != 0 do translucent = true
	}
	testing.expect(t, translucent, "the compiled glass faces keep the 33 percent flag")
}

@(test)
quake3_glass_compiles_translucent :: proc(t: ^testing.T) {
	if quake.find_q3map2_bin() == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	glass_scene(&s)
	root := strings.concatenate({test_temp_path(t), "/odinray-quake3-glass"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out_bsp := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
	lvl := levels.describe_scene(&s)
	ok, msg := quake3.export_level(&lvl, out_bsp, "", .OpenArena)
	levels.destroy_level(&lvl)
	testing.expectf(t, ok, "OpenArena glass level compiles: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	data, err := os.read_entire_file(out_bsp, context.temp_allocator)
	if !testing.expect(t, err == nil) do return
	_, lumps, hok := quake3.read_bsp_header(data)
	if !testing.expect(t, hok) do return
	shaders := data[lumps[1].offset:lumps[1].offset + lumps[1].length]
	Q3_CONTENTS_TRANSLUCENT :: u32(0x20000000)
	Q3_SURF_NOLIGHTMAP :: u32(0x400)
	found := false
	for at := 0; at + 72 <= len(shaders); at += 72 {
		name := string(shaders[at:at + 64])
		if !strings.has_prefix(name, "textures/odinray_level/mat1\x00") do continue
		found = true
		surface := quake.read_le32(shaders, at + 64)
		contents := quake.read_le32(shaders, at + 68)
		testing.expectf(t, contents & Q3_CONTENTS_TRANSLUCENT != 0, "glass is translucent to q3map2: contents %x", contents)
		testing.expectf(t, surface & Q3_SURF_NOLIGHTMAP != 0, "glass has no lightmap: surface flags %x", surface)
	}
	testing.expect(t, found, "the BSP names the glass shader")
}

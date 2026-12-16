// SPDX-License-Identifier: GPL-2.0-or-later
// Material patterns in level export: RGBA tiles, map texture scale, palette/true-colour writers.
package tests

import "core:os"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:maths"
import "src:scene"

@(private)
level_pattern_pixel_is :: proc(tile: []u8, x: int, y: int, r: u8, g: u8, b: u8) -> bool {
	at := (y * 64 + x) * 4
	return at + 3 < len(tile) && tile[at] == r && tile[at + 1] == g && tile[at + 2] == b && tile[at + 3] == 255
}

@(private)
level_pattern_count_rgb :: proc(tile: []u8, r: u8, g: u8, b: u8) -> int {
	n := 0
	for at := 0; at + 3 < len(tile); at += 4 {
		if tile[at] == r && tile[at + 1] == g && tile[at + 2] == b do n += 1
	}
	return n
}

@(test)
level_pattern_tile_checker_and_flat_colours :: proc(t: ^testing.T) {
	flat := levels.Material{color = {0.8, 0.2, 0.2}}
	tile := levels.render_material_tile(flat, 64)
	defer delete(tile)
	testing.expect(t, len(tile) == 64 * 64 * 4, "tile is RGBA 64x64")
	fr := u8(maths.to_srgb8(flat.color.x))
	fg := u8(maths.to_srgb8(flat.color.y))
	fb := u8(maths.to_srgb8(flat.color.z))
	testing.expectf(t, level_pattern_count_rgb(tile, fr, fg, fb) == 64 * 64, "flat tile is one colour")
	for at := 0; at + 3 < len(tile); at += 4 do if tile[at + 3] != 255 {
		testing.expect(t, false, "flat tile alpha is 255")
		break
	}

	checker := levels.Material{
		color = {0.8, 0.2, 0.2},
		pattern = scene.Pattern{kind = .Checker, color_b = {0.2, 0.3, 0.8}, scale = 1},
	}
	ct := levels.render_material_tile(checker, 64)
	defer delete(ct)
	br := u8(maths.to_srgb8(checker.pattern.color_b.x))
	bg := u8(maths.to_srgb8(checker.pattern.color_b.y))
	bb := u8(maths.to_srgb8(checker.pattern.color_b.z))
	base_n := level_pattern_count_rgb(ct, fr, fg, fb)
	other_n := level_pattern_count_rgb(ct, br, bg, bb)
	testing.expectf(t, base_n == 2048 && other_n == 2048, "one-unit checker tile has both colours in equal halves: %d / %d", base_n, other_n)
	testing.expect(t, level_pattern_pixel_is(ct, 8, 8, fr, fg, fb) && level_pattern_pixel_is(ct, 40, 8, br, bg, bb), "checker quadrants alternate")
	testing.expect(t, level_pattern_pixel_is(ct, 40, 40, fr, fg, fb) && level_pattern_pixel_is(ct, 8, 40, br, bg, bb), "checker diagonals repeat")

	strokes := levels.Material{
		color = {0.8, 0.2, 0.2},
		pattern = scene.Pattern{kind = .Stripes, color_b = {0.2, 0.3, 0.8}, scale = 0.5},
	}
	st := levels.render_material_tile(strokes, 64)
	defer delete(st)
	testing.expectf(t, level_pattern_count_rgb(st, fr, fg, fb) > 0 && level_pattern_count_rgb(st, br, bg, bb) > 0, "stripes tile has both colours")

	zig := levels.Material{
		color = {0.8, 0.2, 0.2},
		pattern = scene.Pattern{kind = .Zigzag, color_b = {0.2, 0.3, 0.8}, scale = 1},
	}
	zt := levels.render_material_tile(zig, 64)
	defer delete(zt)
	testing.expectf(t, level_pattern_count_rgb(zt, fr, fg, fb) > 0 && level_pattern_count_rgb(zt, br, bg, bb) > 0, "zigzag tile has both colours")

	noise := levels.Material{
		color = {0.8, 0.2, 0.2},
		pattern = scene.Pattern{kind = .Noise, color_b = {0.2, 0.3, 0.8}, scale = 1},
	}
	nt := levels.render_material_tile(noise, 64)
	defer delete(nt)
	first := [4]u8{nt[0], nt[1], nt[2], nt[3]}
	different := 0
	for at := 0; at + 3 < len(nt); at += 4 {
		if nt[at] != first[0] || nt[at + 1] != first[1] || nt[at + 2] != first[2] do different += 1
	}
	testing.expectf(t, different > 100, "noise tile varies across pixels, got %d", different)

	terrain := levels.Material{
		color = {0.2, 0.65, 0.25},
		pattern = scene.Pattern{kind = .Terrain, color_b = {0.4, 0.4, 0.4}, color_c = {0.95, 0.95, 0.95}, low = 0, high = 4, slope = 0.2},
	}
	tt := levels.render_material_tile(terrain, 64)
	defer delete(tt)
	top := [4]u8{tt[0], tt[1], tt[2], tt[3]}
	bottom_at := (63 * 64) * 4
	testing.expectf(t, tt[bottom_at] != top[0] || tt[bottom_at + 1] != top[1] || tt[bottom_at + 2] != top[2], "terrain slice shows height colours")
}

@(test)
level_pattern_map_faces_carry_scale_and_offset :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{
		color = {0.8, 0.2, 0.2},
		pattern = scene.Pattern{kind = .Checker, color_b = {0.2, 0.3, 0.8}, scale = 2},
	})
	scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 1, 0}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	for game in 0 ..< 3 {
		res: quake.Map_Result
		tag: string
		switch game {
		case 0:
			res = quake.build_map(&lvl, "pattern.wad")
			tag = "Quake"
		case 1:
			res = quake2.build_map(&lvl)
			tag = "Quake II"
		case 2:
			res = quake3.build_map(&lvl)
			tag = "Quake III"
		}
		defer delete(res.text)
		faces := 0
		for line in strings.split_lines(res.text, context.temp_allocator) {
			tr := strings.trim_space(line)
			if !strings.has_prefix(tr, "(") do continue
			face, ok := quake.read_map_face(tr)
			if !ok || !strings.has_suffix(face.texture, "mat0") do continue
			faces += 1
			testing.expectf(t, abs(face.scale_u - 2) < 1e-4 && abs(face.scale_v - 2) < 1e-4, "%s face carries pattern scale 2, got %.3f %.3f", tag, face.scale_u, face.scale_v)
			testing.expectf(t, abs(face.u_offset - 32) < 1e-4 && abs(face.v_offset - 32) < 1e-4, "%s face centers tile with offset 32, got %.3f %.3f", tag, face.u_offset, face.v_offset)
			testing.expectf(t, face.rotation == 0, "%s face rotation is zero", tag)
		}
		testing.expectf(t, faces == 6, "%s box has six patterned faces, got %d", tag, faces)
	}

	// Flat materials keep the old default face fields byte for byte.
	flat: scene.Scene
	defer scene.destroy(&flat)
	fmat := scene.add_material(&flat, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	scene.add_node(&flat, "Box", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 1, 0}, fmat)
	flvl := levels.describe_scene(&flat)
	defer levels.destroy_level(&flvl)
	flat_maps := [3]quake.Map_Result{
		quake.build_map(&flvl, "flat.wad"),
		quake2.build_map(&flvl),
		quake3.build_map(&flvl),
	}
	defer for &r in flat_maps do delete(r.text)
	for r, gi in flat_maps {
		has_default := false
		for line in strings.split_lines(r.text, context.temp_allocator) {
			tr := strings.trim_space(line)
			if !strings.has_prefix(tr, "(") do continue
			face, ok := quake.read_map_face(tr)
			if !ok || !strings.has_suffix(face.texture, "mat0") do continue
			if face.scale_u == 1 && face.scale_v == 1 && face.u_offset == 0 && face.v_offset == 0 && face.rotation == 0 do has_default = true
		}
		testing.expectf(t, has_default, "game %d flat material face keeps default texture fields", gi)
	}
}

@(test)
level_pattern_textures_quantize_and_encode :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{
		color = {1, 0, 0},
		pattern = scene.Pattern{kind = .Checker, color_b = {0, 0, 1}, scale = 1},
	})
	scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 1, 0}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	// Custom palette with exact red and blue entries so quantized checker pixels are distinct.
	pal: quake.Palette
	pal[1] = {255, 0, 0}
	pal[2] = {0, 0, 255}

	// Quake WAD: first mip contains both palette indices.
	wad := quake.build_wad(&lvl, pal)
	defer delete(wad)
	lump, lok := quake.read_wad2_lump(wad, 0)
	testing.expectf(t, lok && lump.name == "mat0" && lump.size == 5480, "pattern miptex lump is the usual size")
	if lok {
		for level in 0 ..< 4 {
			size := 64 >> uint(level)
			mip_off := int(quake.read_le32(wad, lump.offset + 24 + level * 4))
			red_n, blue_n := 0, 0
			for k in 0 ..< size * size {
				b := wad[lump.offset + mip_off + k]
				if b == 1 do red_n += 1
				if b == 2 do blue_n += 1
			}
			testing.expectf(t, red_n == size * size / 2 && blue_n == size * size / 2, "Quake WAD checker mip %d has both palette colours: %d / %d", level, red_n, blue_n)
		}
	}

	// Quake II WAL: first mip contains both palette indices.
	dir := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-level-patterns"}, context.temp_allocator)
	_ = os.remove_all(dir)
	_ = os.make_directory_all(dir)
	defer os.remove_all(dir)
	wok, wmsg := quake2.write_level_wals(&lvl, dir, pal)
	testing.expectf(t, wok, "pattern WALs written: %s", wmsg)
	if wmsg != "" do delete(wmsg)
	if wok {
		data, derr := os.read_entire_file(strings.concatenate({dir, "/textures/odinray/mat0.wal"}, context.temp_allocator), context.temp_allocator)
		testing.expect(t, derr == nil && len(data) == 5540, "pattern WAL is 5540 bytes")
		if derr == nil {
			for level in 0 ..< 4 {
				size := 64 >> uint(level)
				mip, mok := quake2.read_wal_mip(data, level)
				red_n, blue_n := 0, 0
				for b in mip {
					if b == 1 do red_n += 1
					if b == 2 do blue_n += 1
				}
				testing.expectf(t, mok && red_n == size * size / 2 && blue_n == size * size / 2, "Quake II WAL checker mip %d has both palette indices: %d / %d", level, red_n, blue_n)
			}
		}
	}

	// Quake III TGA: true-colour checker pixels, not one flat fill.
	tok, tmsg := quake3.write_level_assets(&lvl, dir)
	testing.expectf(t, tok, "pattern TGA assets written: %s", tmsg)
	if tmsg != "" do delete(tmsg)
	if tok {
		data, derr := os.read_entire_file(strings.concatenate({dir, "/textures/odinray/mat0.tga"}, context.temp_allocator), context.temp_allocator)
		testing.expect(t, derr == nil && len(data) == 18 + 64 * 64 * 3, "pattern TGA is 18 + 64x64x3 bytes")
		if derr == nil {
			red_n, blue_n := 0, 0
			for at := 18; at + 2 < len(data); at += 3 {
				if data[at + 2] > 200 && data[at] < 50 do red_n += 1
				if data[at] > 200 && data[at + 2] < 50 do blue_n += 1
			}
			testing.expectf(t, red_n == 2048 && blue_n == 2048, "Quake III TGA checker has red and blue pixels: %d / %d", red_n, blue_n)
		}
	}
}

@(test)
level_patterns_compile_in_each_game :: proc(t: ^testing.T) {
	q1_q2 := quake.find_tools_bin() != ""
	q3 := quake.find_q3map2_bin() != ""
	if !q1_q2 && !q3 do return
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{
		color = {0.9, 0.9, 0.9},
		pattern = scene.Pattern{kind = .Checker, color_b = {0.1, 0.1, 0.1}, scale = 2},
	})
	scene.add_node(&s, "Floor", scene.Shape(scene.Plane{}), {0, 0, 0}, mat)
	scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1.5, 1.5, 1.5}}), {0, 0.75, 0}, mat)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 3}, mat)
	append(&s.lights, scene.Light{dir = {0.5, 0.8, 0.3}, color = {1, 0.97, 0.9}})
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-level-patterns-compile"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)

	if q1_q2 {
		out1 := strings.concatenate({root, "/q1.bsp"}, context.temp_allocator)
		ok1, msg1 := quake.export_level(&lvl, out1, "")
		testing.expectf(t, ok1, "patterned Quake level compiles: %s", msg1)
		if msg1 != "" do delete(msg1)
		if ok1 {
			data, derr := os.read_entire_file(out1, context.temp_allocator)
			testing.expect(t, derr == nil, "patterned Quake BSP written")
			if derr == nil {
				version, _, hok := quake.read_bsp_header(data)
				testing.expectf(t, hok && version == quake.BSP_VERSION, "patterned Quake BSP is version 29, got %d", version)
			}
		}
		out2 := strings.concatenate({root, "/q2.bsp"}, context.temp_allocator)
		ok2, msg2 := quake2.export_level(&lvl, out2, "")
		testing.expectf(t, ok2, "patterned Quake II level compiles: %s", msg2)
		if msg2 != "" do delete(msg2)
		if ok2 {
			data, derr := os.read_entire_file(out2, context.temp_allocator)
			testing.expect(t, derr == nil, "patterned Quake II BSP written")
			if derr == nil {
				version, _, hok := quake2.read_bsp_header(data)
				testing.expectf(t, hok && version == quake2.BSP_VERSION, "patterned Quake II BSP is version 38, got %d", version)
			}
		}
	}
	if q3 {
		for game in ([2]quake3.Game{.Quake3, .OpenArena}) {
			name := "q3" if game == .Quake3 else "oa"
			out3 := strings.concatenate({root, "/", name, ".bsp"}, context.temp_allocator)
			ok3, msg3 := quake3.export_level(&lvl, out3, "", game)
			testing.expectf(t, ok3, "patterned %s level compiles: %s", name, msg3)
			if msg3 != "" do delete(msg3)
			if ok3 {
				data, derr := os.read_entire_file(out3, context.temp_allocator)
				testing.expect(t, derr == nil, "patterned %s BSP written", name)
				if derr == nil {
					version, _, hok := quake3.read_bsp_header(data)
					testing.expectf(t, hok && version == quake3.BSP_VERSION, "patterned %s BSP is version 46, got %d", name, version)
				}
			}
		}
	}
}

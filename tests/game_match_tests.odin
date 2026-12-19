// SPDX-License-Identifier: GPL-2.0-or-later
// Exported levels match odinray's own light brightness, and Q3/OpenArena metals get a shiny
// environment-map shader stage.
package tests

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:raster"
import "src:scene"
import "src:trace"

@(private)
gm_srgb8 :: proc(v: f32) -> u8 {
	c := max(v, 0)
	s := c * 12.92 if c <= 0.0031308 else 1.055 * math.pow(c, 1 / 2.4) - 0.055
	return u8(clamp(s * 255 + 0.5, 0, 255))
}

@(private)
gm_u16 :: proc(b: []u8, at: int) -> u16 {
	return u16(b[at]) | u16(b[at + 1]) << 8
}

@(private)
gm_q12_floor_stats :: proc(data: []u8, q2: bool) -> (mean_r, mean_g, mean_b, clipped: f32, count: int) {
	base := 8 if q2 else 4
	lump :: proc(data: []u8, base, i: int) -> []u8 {
		off, n := int(quake.read_le32(data, base + i * 8)), int(quake.read_le32(data, base + i * 8 + 4))
		return data[off:][:n]
	}
	planes := lump(data, base, 1)
	verts := lump(data, base, 2 if q2 else 3)
	texinfo := lump(data, base, 5 if q2 else 6)
	faces := lump(data, base, 6 if q2 else 7)
	lighting := lump(data, base, 7 if q2 else 8)
	edges := lump(data, base, 11 if q2 else 12)
	surfedges := lump(data, base, 12 if q2 else 13)
	per := 3 if q2 else 1
	sum_r, sum_g, sum_b, sum_clip := 0, 0, 0, 0
	for k in 0 ..< len(faces) / 20 {
		at := k * 20
		plane := int(gm_u16(faces, at))
		side := faces[at + 2]
		ofs := int(i32(quake.read_le32(faces, at + 16)))
		nz, dist := quake.read_f32(planes, plane * 20 + 8), quake.read_f32(planes, plane * 20 + 12)
		if side != 0 do nz, dist = -nz, -dist
		if nz < 0.99 || abs(dist) > 1 || ofs < 0 do continue
		first_edge := int(i32(quake.read_le32(faces, at + 4)))
		num_edge := int(quake.read_i16(faces, at + 8))
		ti := int(quake.read_i16(faces, at + 10))
		if num_edge < 3 || ti < 0 do continue
		tbase := ti * (76 if q2 else 40)
		s0, s1, s2, s3 := quake.read_f32(texinfo, tbase), quake.read_f32(texinfo, tbase + 4), quake.read_f32(texinfo, tbase + 8), quake.read_f32(texinfo, tbase + 12)
		t0, t1, t2, t3 := quake.read_f32(texinfo, tbase + 16), quake.read_f32(texinfo, tbase + 20), quake.read_f32(texinfo, tbase + 24), quake.read_f32(texinfo, tbase + 28)
		bmin := [2]f32{1e30, 1e30}
		bmax := [2]f32{-1e30, -1e30}
		for e in 0 ..< num_edge {
			se := int(i32(quake.read_le32(surfedges, (first_edge + e) * 4)))
			eidx := se if se >= 0 else -se
			vi := int(gm_u16(edges, eidx * 4 + (0 if se >= 0 else 2)))
			p := scene.Vec3{quake.read_f32(verts, vi * 12), quake.read_f32(verts, vi * 12 + 4), quake.read_f32(verts, vi * 12 + 8)}
			s := p.x * s0 + p.y * s1 + p.z * s2 + s3
			t := p.x * t0 + p.y * t1 + p.z * t2 + t3
			bmin = {min(bmin.x, s), min(bmin.y, t)}
			bmax = {max(bmax.x, s), max(bmax.y, t)}
		}
		lo := [2]f32{math.floor(bmin.x / 16), math.floor(bmin.y / 16)}
		w := int(math.ceil(bmax.x / 16) - lo.x) + 1
		h := int(math.ceil(bmax.y / 16) - lo.y) + 1
		block := w * h * per
		if ofs < 0 || ofs + block > len(lighting) do continue
		for i in 0 ..< w * h {
			if q2 {
				r, g, b := lighting[ofs + i * 3], lighting[ofs + i * 3 + 1], lighting[ofs + i * 3 + 2]
				sum_r += int(r); sum_g += int(g); sum_b += int(b)
				if int(max(r, max(g, b))) >= 128 do sum_clip += 1
			} else {
				v := lighting[ofs + i]
				sum_r += int(v); sum_g += int(v); sum_b += int(v)
				if int(v) >= 128 do sum_clip += 1
			}
			count += 1
		}
	}
	if count == 0 do return 0, 0, 0, 0, 0
	return f32(sum_r) / f32(count), f32(sum_g) / f32(count), f32(sum_b) / f32(count), f32(sum_clip) / f32(count), count
}

@(private)
gm_q3_floor_stats :: proc(data: []u8) -> (mean_r, mean_g, mean_b, clipped: f32, count: int) {
	texels, _, ok, _ := quake3.lightmap_texels(data)
	defer delete(texels)
	if !ok do return 0, 0, 0, 0, 0
	_, lumps, hok := quake3.read_bsp_header(data)
	if !hok do return 0, 0, 0, 0, 0
	l := lumps[quake3.LIGHTMAP_LUMP]
	lm := data[l.offset:l.offset + l.length]
	sum_r, sum_g, sum_b, sum_clip := 0, 0, 0, 0
	for tx in texels {
		if !tx.inside || abs(tx.point.y) > 0.05 || tx.normal.y < 0.9 do continue
		p := (tx.page * 128 * 128 + tx.y * 128 + tx.x) * 3
		if p + 2 >= len(lm) do continue
		r, g, b := lm[p], lm[p + 1], lm[p + 2]
		sum_r += int(r); sum_g += int(g); sum_b += int(b)
		if int(max(r, max(g, b))) >= 128 do sum_clip += 1
		count += 1
	}
	if count == 0 do return 0, 0, 0, 0, 0
	return f32(sum_r) / f32(count), f32(sum_g) / f32(count), f32(sum_b) / f32(count), f32(sum_clip) / f32(count), count
}

@(private)
gm_room_scene :: proc() -> scene.Scene {
	s: scene.Scene
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 1})
	h: scene.History
	scene.add_room_node(&s, &h, {0, 0, 0}, mat)
	scene.history_destroy(&h)
	return s
}

@(private)
gm_display_luma :: proc(r, g, b: f32) -> f32 {
	sc := f32(1)
	if max(r, max(g, b)) > 127.5 do sc = 127.5 / max(r, max(g, b))
	lr := raster.srgb_to_linear(r * sc) * raster.LIGHTMAP_GAIN
	lg := raster.srgb_to_linear(g * sc) * raster.LIGHTMAP_GAIN
	lb := raster.srgb_to_linear(b * sc) * raster.LIGHTMAP_GAIN
	return 0.2126 * f32(gm_srgb8(min(lr * 0.6, 1))) + 0.7152 * f32(gm_srgb8(min(lg * 0.6, 1))) + 0.0722 * f32(gm_srgb8(min(lb * 0.6, 1)))
}

@(test)
lit_room_floor_reads_about_as_bright_as_odinray_normal :: proc(t: ^testing.T) {
	if quake.find_tools_bin() == "" || quake.find_q3map2_bin() == "" do return
	root := strings.concatenate({test_temp_path(t, "gm-lit-room"), "/room"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	s := gm_room_scene()
	defer scene.destroy(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)

	target_sum := f32(0)
	pts := 0
	for ix in 0 ..< 5 do for iz in 0 ..< 5 {
		x := (f32(ix) - 2) * 1.4
		z := (f32(iz) - 2) * 1.4
		c := scene.Vec3{}
		for seed in 0 ..< 16 do c += trace.sample_seed(&s, scene.Ray{origin = {x, 0.5, z}, dir = {0, -1, 0}}, u64(seed))
		c /= 16
		target_sum += 0.2126 * f32(gm_srgb8(c.x)) + 0.7152 * f32(gm_srgb8(c.y)) + 0.0722 * f32(gm_srgb8(c.z))
		pts += 1
	}
	target := target_sum / f32(pts)
	for game in 0 ..< 3 {
		out := fmt.tprintf("%s/game-%d.bsp", root, game)
		ok: bool
		msg: string
		switch game {
		case 0: ok, msg = quake.export_level(&lvl, out, "")
		case 1: ok, msg = quake2.export_level(&lvl, out, "")
		case 2: ok, msg = quake3.export_level(&lvl, out, "", .Quake3)
		}
		testing.expectf(t, ok, "game %d export: %s", game, msg)
		if msg != "" do delete(msg)
		if !ok do continue
		data, rerr := os.read_entire_file(out, context.temp_allocator)
		if !testing.expectf(t, rerr == nil, "game %d bsp reads", game) do continue
		r, g, b, clip: f32
		n: int
		switch game {
		case 0: r, g, b, clip, n = gm_q12_floor_stats(data, false)
		case 1: r, g, b, clip, n = gm_q12_floor_stats(data, true)
		case: r, g, b, clip, n = gm_q3_floor_stats(data)
		}
		got := gm_display_luma(r, g, b)
		fmt.printfln("game-match room game=%d floor brightness %.1f (odinray Normal %.1f), RGB %.1f %.1f %.1f, clipped %.0f%%",
			game, got, target, r, g, b, clip * 100)
		testing.expectf(t, n > 0, "game %d has floor lightmap samples", game)
		testing.expectf(t, got > target * 0.70 && got < target * 1.35,
			"game %d floor brightness %.1f differs from odinray Normal %.1f (RGB %.1f %.1f %.1f)", game, got, target, r, g, b)
		testing.expectf(t, clip < 0.30, "game %d floor lightmap is not washed out (%.0f%% clipped)", game, clip * 100)
	}
}


@(private)
gm_shader_block :: proc(shader, head: string) -> (block: string, ok: bool) {
	at := strings.index(shader, head)
	if at < 0 do return "", false
	rest := shader[at:]
	end := strings.index(rest, "\n}\n")
	if end < 0 do return "", false
	return rest[:end + 3], true
}

@(test)
quake3_metal_materials_get_an_environment_stage :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	matte := scene.add_material(&s, scene.Material{color = {0.55, 0.55, 0.55}, roughness = 1})
	gold_color := scene.Vec3{1, 0.72, 0.3}
	gold := scene.add_material(&s, scene.Material{color = gold_color, roughness = 0.25, metal = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {4, 0.4, 4}}), {0, -0.2, 0}, matte)
	scene.add_node(&s, "Gold", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 0.5, 0}, gold)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expect(t, len(lvl.materials) == 2 && lvl.materials[0].metal == 0 && lvl.materials[1].metal == 1,
		"material metal flag reaches the game level description")

	dir := levels.asset_dir(&lvl)
	shader := quake3.build_shader(&lvl)
	defer delete(shader)
	matte_head := strings.concatenate({quake3.material_shader_name(dir, 0), "\n"}, context.temp_allocator)
	gold_head := strings.concatenate({quake3.material_shader_name(dir, 1), "\n"}, context.temp_allocator)
	sky_head := strings.concatenate({quake3.sky_shader_name(dir), "\n"}, context.temp_allocator)
	matte_at := strings.index(shader, matte_head)
	gold_at := strings.index(shader, gold_head)
	sky_at := strings.index(shader, sky_head)
	max_const := f32(0)
	testing.expect(t, matte_at >= 0 && gold_at > matte_at && sky_at > gold_at, "material shader blocks are found")
	if matte_at >= 0 && gold_at > matte_at && sky_at > gold_at {
		matte_block := shader[matte_at:gold_at]
		gold_block := shader[gold_at:sky_at]
		testing.expect(t, !strings.contains(matte_block, "tcGen environment"), "non-metal material has no environment stage")
		testing.expect(t, strings.contains(matte_block, "$lightmap") && strings.contains(matte_block, quake3.material_image_name(dir, 0)),
			"non-metal material keeps its lightmapped base stage")
		testing.expect(t, strings.contains(gold_block, "$lightmap") && strings.contains(gold_block, quake3.material_image_name(dir, 1)),
			"metal material keeps its lit base colour")
		testing.expect(t, strings.contains(gold_block, quake3.metal_env_name(dir)), "metal material names its environment map")
		testing.expect(t, strings.contains(gold_block, "tcGen environment") && strings.contains(gold_block, "blendFunc GL_ONE GL_ONE"),
			"metal material adds an additive environment map stage")
		base_at := strings.index(gold_block, quake3.material_image_name(dir, 1))
		env_at := strings.index(gold_block, "tcGen environment")
		testing.expect(t, base_at >= 0 && env_at > base_at, "environment stage is drawn over the base colour")
		env_block := gold_block[env_at:]
		testing.expect(t, strings.contains(env_block, "rgbGen const ( ") &&
			strings.contains(env_block, " )\n\t\tblendFunc GL_ONE GL_ONE") && !strings.contains(env_block, "rgbGen identity"),
			"metal environment stage uses a parenthesized low constant tint")
		const_at := strings.index(gold_block, "rgbGen const ( ")
		if const_at >= 0 {
			line_end := strings.index(gold_block[const_at:], "\n")
			line := gold_block[const_at:const_at + (line_end if line_end >= 0 else len(gold_block) - const_at)]
			line_fields := strings.fields(line, context.temp_allocator)
			testing.expectf(t, len(line_fields) == 7 && line_fields[0] == "rgbGen" && line_fields[1] == "const" &&
				line_fields[2] == "(" && line_fields[6] == ")", "rgbGen const has the Quake III form: %s", line)
		}
		expect_tint := scene.Vec3{
			gold_color.x * quake3.METAL_ENV_TINT,
			gold_color.y * quake3.METAL_ENV_TINT,
			gold_color.z * quake3.METAL_ENV_TINT,
		}
		testing.expectf(t, const_at >= 0, "metal env stage has rgbGen const")
		if const_at >= 0 {
			start := const_at + len("rgbGen const ( ")
			end_rel := strings.index(gold_block[start:], " )")
			testing.expectf(t, end_rel > 0, "rgbGen const has its closing parenthesis")
			if end_rel > 0 {
				fields := strings.fields(gold_block[start:start + end_rel], context.temp_allocator)
				testing.expectf(t, len(fields) == 3, "rgbGen const has exactly three channels in parentheses")
				if len(fields) == 3 {
					cr, _ := strconv.parse_f32(fields[0])
					cg, _ := strconv.parse_f32(fields[1])
					cb, _ := strconv.parse_f32(fields[2])
					testing.expectf(t, abs(cr - expect_tint.x) < 0.002 && abs(cg - expect_tint.y) < 0.002 && abs(cb - expect_tint.z) < 0.002,
						"metal tint follows the linear material colour: %.3f %.3f %.3f, want %.3f %.3f %.3f", cr, cg, cb, expect_tint.x, expect_tint.y, expect_tint.z)
					max_const = max(cr, max(cg, cb))
				}
			}
		}
	}

	root := strings.concatenate({test_temp_path(t, "gm-metal-assets"), "/assets"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	ok, msg := quake3.write_level_assets(&lvl, root)
	testing.expectf(t, ok, "metal assets write: %s", msg)
	if msg != "" do delete(msg)
	env_path := strings.concatenate({root, "/", quake3.metal_env_name(dir)}, context.temp_allocator)
	testing.expect(t, os.exists(env_path), "metal environment TGA is written")
	if data, err := os.read_entire_file(env_path, context.temp_allocator); err == nil {
		testing.expectf(t, len(data) == 18 + 64 * 64 * 3, "environment TGA is 64x64 RGB, got %d bytes", len(data))
		if len(data) == 18 + 64 * 64 * 3 {
			max_lin := f32(0)
			mean_lin := f32(0)
			pixels := 64 * 64
			for i in 0 ..< pixels {
				b := data[18 + i * 3 + 0]
				g := data[18 + i * 3 + 1]
				r := data[18 + i * 3 + 2]
				rr := raster.srgb_to_linear(f32(r))
				gg := raster.srgb_to_linear(f32(g))
				bb := raster.srgb_to_linear(f32(b))
				m := max(rr, max(gg, bb))
				max_lin = max(max_lin, m)
				mean_lin += m
			}
			mean_lin /= f32(pixels)
			testing.expectf(t, max_lin <= quake3.METAL_ENV_MAX + 0.004,
				"environment map stays at the low level: brightest linear channel %.4f <= %.4f", max_lin, quake3.METAL_ENV_MAX)
			testing.expectf(t, mean_lin <= quake3.METAL_ENV_MAX * 0.85,
				"environment map is mostly dark: mean linear channel %.4f", mean_lin)
			// TGA rows are stored bottom first: the sky top is brighter than the dark ground.
			top_luma := int(data[len(data) - 3]) + int(data[len(data) - 2]) + int(data[len(data) - 1])
			bottom_luma := int(data[18]) + int(data[19]) + int(data[20])
			testing.expectf(t, top_luma > bottom_luma, "environment map has a bright sky and dark ground (%d vs %d)", top_luma, bottom_luma)
			// The env stage's strongest possible addition: env peak times the material tint.
			peak := max_lin * max_const
			testing.expectf(t, max_const > 0, "metal env stage tint was parsed")
			testing.expectf(t, peak <= quake3.METAL_ENV_MAX * quake3.METAL_ENV_TINT + 0.002,
				"metal env stage cannot exceed the low level: %.4f <= %.4f", peak, quake3.METAL_ENV_MAX * quake3.METAL_ENV_TINT)
			testing.expectf(t, peak < 0.15, "metal env addition stays a faint sheen: %.4f", peak)
		}
	} else {
		testing.expect(t, false, "environment TGA reads")
	}
	script_path := strings.concatenate({root, "/", quake3.shader_file_name(dir)}, context.temp_allocator)
	if script, serr := os.read_entire_file(script_path, context.temp_allocator); serr == nil {
		testing.expect(t, strings.contains(string(script), "tcGen environment") && strings.contains(string(script), "rgbGen const ( ") &&
			strings.contains(string(script), " )\n\t\tblendFunc GL_ONE GL_ONE"),
			"written shader script has the low-level environment stage")
	} else {
		testing.expect(t, false, "written shader script reads")
	}
}

@(test)
quake3_and_openarena_compile_metal_environment_stage :: proc(t: ^testing.T) {
	if quake.find_q3map2_bin() == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	matte := scene.add_material(&s, scene.Material{color = {0.55, 0.55, 0.55}, roughness = 1})
	chrome := scene.add_material(&s, scene.Material{color = {0.85, 0.87, 0.9}, roughness = 0.1, metal = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {8, 0.4, 8}}), {0, -0.2, 0}, matte)
	scene.add_node(&s, "Chrome", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 0.5, 0}, chrome)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 2}, matte)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	dir := levels.asset_dir_for_stem("level")
	for game in ([2]quake3.Game{.Quake3, .OpenArena}) {
		root := strings.concatenate({test_temp_path(t, "gm-metal-compile"), "/out"}, context.temp_allocator)
		_ = os.remove_all(root)
		_ = os.make_directory_all(root)
		defer os.remove_all(root)
		out := strings.concatenate({root, "/level.bsp"}, context.temp_allocator)
		ok, msg := quake3.export_level(&lvl, out, "", game)
		testing.expectf(t, ok, "%v metal export: %s", game, msg)
		if msg != "" do delete(msg)
		if !ok do continue
		script_path := strings.concatenate({root, "/", quake3.shader_file_name(dir)}, context.temp_allocator)
		if script, serr := os.read_entire_file(script_path, context.temp_allocator); serr == nil {
			testing.expectf(t, strings.contains(string(script), "tcGen environment") && strings.contains(string(script), "rgbGen const ( ") &&
				strings.contains(string(script), quake3.metal_env_name(dir)),
				"%v level shader has the low-level metal environment stage", game)
		} else {
			testing.expect(t, false, "compiled level shader reads")
		}
		testing.expectf(t, os.exists(strings.concatenate({root, "/", quake3.metal_env_name(dir)}, context.temp_allocator)),
			"%v level writes the metal environment map", game)
		pk3_data, perr := os.read_entire_file(strings.concatenate({root, "/level.pk3"}, context.temp_allocator), context.temp_allocator)
		if testing.expectf(t, perr == nil, "%v level PK3 reads", game) {
			names, nok := q3_pk3_names(pk3_data)
			testing.expectf(t, nok, "%v PK3 entries read", game)
			if nok {
				for need in ([2]string{quake3.shader_file_name(dir), quake3.metal_env_name(dir)}) {
					found := false
					for n in names do if n == need do found = true
					testing.expectf(t, found, "%v PK3 contains %s", game, need)
				}
			}
		}
	}
}

@(test)
quake3_metal_slick_variant_gets_environment_stage :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	matte := scene.add_material(&s, scene.Material{color = {0.55, 0.55, 0.55}, roughness = 1})
	gold_color := scene.Vec3{1, 0.72, 0.3}
	gold := scene.add_material(&s, scene.Material{color = gold_color, roughness = 0.25, metal = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {4, 0.4, 4}}), {0, -0.2, 0}, matte)
	slick_id := scene.add_node(&s, "SlickGold", scene.Shape(scene.Box{size = {1, 1, 1}}), {2, 0.5, 0}, gold)
	scene.find_node(&s, slick_id).game_surface = .Slick
	water_id := scene.add_node(&s, "WaterGold", scene.Shape(scene.Box{size = {1, 1, 1}}), {-2, 0.5, 0}, gold)
	scene.find_node(&s, water_id).game_surface = .Water
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expect(t, len(lvl.solids) == 3 && lvl.solids[1].surface == .Slick && lvl.solids[2].surface == .Water,
		"metal game surfaces reach the level description")

	dir := levels.asset_dir(&lvl)
	shader := quake3.build_shader(&lvl)
	defer delete(shader)
	slick_head := strings.concatenate({quake3.q3_material_surface_shader_name(dir, 1, .Slick), "\n"}, context.temp_allocator)
	water_head := strings.concatenate({quake3.q3_material_surface_shader_name(dir, 1, .Water), "\n"}, context.temp_allocator)
	slick_block, slick_ok := gm_shader_block(shader, slick_head)
	water_block, water_ok := gm_shader_block(shader, water_head)
	testing.expectf(t, slick_ok, "metal slick variant shader block is found")
	testing.expectf(t, water_ok, "metal water variant shader block is found")
	if slick_ok {
		testing.expect(t, strings.contains(slick_block, "surfaceparm slick"), "slick variant has surfaceparm slick")
		testing.expect(t, strings.contains(slick_block, "$lightmap") &&
			strings.contains(slick_block, "blendFunc GL_DST_COLOR GL_ZERO"), "slick variant keeps the base stages")
		testing.expect(t, strings.contains(slick_block, quake3.metal_env_name(dir)) &&
			strings.contains(slick_block, "tcGen environment") &&
			strings.contains(slick_block, "blendFunc GL_ONE GL_ONE"),
			"slick metal variant has the additive environment stage")
		const_at := strings.index(slick_block, "rgbGen const ( ")
		testing.expectf(t, const_at >= 0, "slick metal env stage has parenthesized rgbGen const")
		if const_at >= 0 {
			line_end := strings.index(slick_block[const_at:], "\n")
			line := slick_block[const_at:const_at + (line_end if line_end >= 0 else len(slick_block) - const_at)]
			line_fields := strings.fields(line, context.temp_allocator)
			testing.expectf(t, len(line_fields) == 7 && line_fields[0] == "rgbGen" && line_fields[1] == "const" &&
				line_fields[2] == "(" && line_fields[6] == ")", "slick metal rgbGen const has the Quake III form: %s", line)
			start := const_at + len("rgbGen const ( ")
			end_rel := strings.index(slick_block[start:], " )")
			testing.expectf(t, end_rel > 0, "slick metal rgbGen const has its closing parenthesis")
			if end_rel > 0 {
				fields := strings.fields(slick_block[start:start + end_rel], context.temp_allocator)
				testing.expectf(t, len(fields) == 3, "slick metal tint has three channels")
				if len(fields) == 3 {
					cr, _ := strconv.parse_f32(fields[0])
					cg, _ := strconv.parse_f32(fields[1])
					cb, _ := strconv.parse_f32(fields[2])
					expect := scene.Vec3{
						gold_color.x * quake3.METAL_ENV_TINT,
						gold_color.y * quake3.METAL_ENV_TINT,
						gold_color.z * quake3.METAL_ENV_TINT,
					}
					testing.expectf(t, abs(cr - expect.x) < 0.002 && abs(cg - expect.y) < 0.002 && abs(cb - expect.z) < 0.002,
						"slick metal tint follows the material colour: %.3f %.3f %.3f", cr, cg, cb)
				}
			}
		}
	}
	if water_ok {
		testing.expect(t, strings.contains(water_block, "surfaceparm water"), "water variant has surfaceparm water")
		testing.expect(t, !strings.contains(water_block, quake3.metal_env_name(dir)) &&
			!strings.contains(water_block, "tcGen environment"), "water variant does not get the metal environment stage")
	}
}

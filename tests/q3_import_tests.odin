// SPDX-License-Identifier: GPL-2.0-or-later
// Quake III / OpenArena BSP import: sky filtering, worldspawn sky colour, archive image lookup.
package tests

import "core:os"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake3"
import "src:levels"
import "src:scene"

@(private)
q3_test_lump_bytes :: proc(text: string) -> []u8 {
	return transmute([]u8)text
}

@(private)
q3_test_set_f32 :: proc(b: []u8, at: int, v: f32) {
	quake.write_le32(b, at, transmute(u32)v)
}

@(private)
q3_test_add_lump :: proc(out: ^[dynamic]u8, index: int, bytes: []u8) {
	offset := len(out)
	append(out, ..bytes)
	quake.write_le32(out[:], 8 + index * 8, u32(offset))
	quake.write_le32(out[:], 8 + index * 8 + 4, u32(len(bytes)))
}

// Minimal valid Q3 BSP46: optional worldspawn _color, three shaders (a non-sky name containing
// "sky", a SURF_SKY shader with an arbitrary name, and a missing texture), three triangle
// surfaces over one quad, one player start, and a lightmap lump.
@(private)
q3_test_bsp :: proc(world_color := "") -> []u8 {
	out: [dynamic]u8
	out.allocator = context.allocator
	header := 8 + quake3.BSP_LUMP_COUNT * 8
	for _ in 0 ..< header do append(&out, 0)
	copy(out[:4], "IBSP")
	quake.write_le32(out[:], 4, quake3.BSP_VERSION)

	ents: [dynamic]u8
	ents.allocator = context.temp_allocator
	if world_color != "" {
		append(&ents, ..q3_test_lump_bytes("{\n\"classname\" \"worldspawn\"\n\"_color\" \""))
		append(&ents, ..q3_test_lump_bytes(world_color))
		append(&ents, ..q3_test_lump_bytes("\"\n}\n"))
	} else {
		append(&ents, ..q3_test_lump_bytes("{\n\"classname\" \"worldspawn\"\n}\n"))
	}
	append(&ents, ..q3_test_lump_bytes("{\n\"classname\" \"info_player_deathmatch\"\n\"origin\" \"0 0 0\"\n}\n"))
	q3_test_add_lump(&out, 0, ents[:])

	shader_names := [3]string{"textures/base_floor/skylight_spec", "textures/skies/odd_sky_name", "textures/missing/not_here"}
	shader_buf: [3 * 72]u8
	for name, i in shader_names {
		copy(shader_buf[i * 72 : i * 72 + len(name)], name)
		flags := u32(0x4) if i == 1 else u32(0)
		quake.write_le32(shader_buf[:], i * 72 + 64, flags)
	}
	q3_test_add_lump(&out, 1, shader_buf[:])

	model_buf: [40]u8
	quake.write_le32(model_buf[:], 24, 0)
	quake.write_le32(model_buf[:], 28, 3)
	q3_test_add_lump(&out, 7, model_buf[:])

	drawvert_buf: [4 * 44]u8
	positions := [4][3]f32{{0, 0, 0}, {64, 0, 0}, {64, 0, 64}, {0, 0, 64}}
	uvs := [4][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}}
	for p, i in positions {
		base := i * 44
		q3_test_set_f32(drawvert_buf[:], base + 0, p[0])
		q3_test_set_f32(drawvert_buf[:], base + 4, p[1])
		q3_test_set_f32(drawvert_buf[:], base + 8, p[2])
		q3_test_set_f32(drawvert_buf[:], base + 12, uvs[i][0])
		q3_test_set_f32(drawvert_buf[:], base + 16, uvs[i][1])
	}
	q3_test_add_lump(&out, 10, drawvert_buf[:])

	index_buf: [6 * 4]u8
	for v, i in ([6]u32{0, 2, 1, 0, 3, 2}) do quake.write_le32(index_buf[:], i * 4, v)
	q3_test_add_lump(&out, 11, index_buf[:])

	surface_buf: [3 * 104]u8
	for i in 0 ..< 3 {
		base := i * 104
		quake.write_le32(surface_buf[:], base + 0, u32(i))
		quake.write_le32(surface_buf[:], base + 8, 1)
		quake.write_le32(surface_buf[:], base + 12, 0)
		quake.write_le32(surface_buf[:], base + 16, 4)
		quake.write_le32(surface_buf[:], base + 20, 0)
		quake.write_le32(surface_buf[:], base + 24, 6)
	}
	q3_test_add_lump(&out, 13, surface_buf[:])

	lightmap := [12]u8{'L', 'I', 'G', 'H', 'T', 'M', 'A', 'P', 'D', 'A', 'T', 'A'}
	q3_test_add_lump(&out, 14, lightmap[:])
	return out[:]
}

@(test)
q3_import_skips_sky_and_takes_worldspawn_sky_colour :: proc(t: ^testing.T) {
	data := q3_test_bsp("0.25 0.5 0.75")
	defer delete(data)
	original := make([]u8, len(data), context.temp_allocator)
	copy(original, data)
	imp, ok, msg := quake3.read_bsp_level(data, "")
	testing.expectf(t, ok, "synthetic Q3 BSP imports: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	defer levels.destroy_imported_level(&imp)
	testing.expect(t, len(data) == len(original) && strings.compare(string(data), string(original)) == 0, "import leaves the lightmap and all BSP bytes unchanged")
	testing.expectf(t, len(imp.models) == 1, "one world model, got %d", len(imp.models))
	if len(imp.models) == 1 {
		testing.expectf(t, len(imp.models[0].faces) == 4, "sky surface skipped: 2 plain + 2 missing faces, got %d", len(imp.models[0].faces))
	}
	testing.expectf(t, len(imp.textures) == 2, "sky shader gets no texture entry: %d", len(imp.textures))
	for tex in imp.textures {
		testing.expectf(t, tex.name != "textures/skies/odd_sky_name", "sky texture name is absent")
	}
	testing.expect(t, imp.have_sky_color && abs(imp.sky_color.x - 0.25) < 1e-5 && abs(imp.sky_color.y - 0.5) < 1e-5 && abs(imp.sky_color.z - 0.75) < 1e-5, "worldspawn _color becomes the level sky colour")

	s: scene.Scene
	defer scene.destroy(&s)
	s.sky = scene.Sky{top = {0.1, 0.2, 0.3}, horizon = {0.4, 0.5, 0.6}}
	h: scene.History
	defer scene.history_destroy(&h)
	res, aok, amsg := levels.add_imported_level(&s, &h, &imp)
	defer levels.destroy_import_result(&res)
	testing.expectf(t, aok, "synthetic Q3 level adds to scene: %s", amsg)
	if amsg != "" do delete(amsg)
	testing.expect(t, abs(s.sky.top.x - 0.25) < 1e-5 && abs(s.sky.top.y - 0.5) < 1e-5 && abs(s.sky.top.z - 0.75) < 1e-5, "scene sky top takes the level colour")
	testing.expect(t, abs(s.sky.horizon.x - 0.25) < 1e-5 && abs(s.sky.horizon.y - 0.5) < 1e-5 && abs(s.sky.horizon.z - 0.75) < 1e-5, "scene sky horizon takes the level colour")
	if len(s.meshes) == 1 {
		for name in s.meshes[0].groups {
			testing.expectf(t, name != "textures/skies/odd_sky_name", "sky shader is not a mesh group: %s", name)
		}
	}
	testing.expect(t, scene.undo(&s, &h), "import is one undo step")
	testing.expect(t, abs(s.sky.top.x - 0.1) < 1e-5 && abs(s.sky.horizon.y - 0.5) < 1e-5, "undo restores the previous sky")
}

@(test)
q3_import_without_worldspawn_colour_keeps_existing_sky :: proc(t: ^testing.T) {
	data := q3_test_bsp("")
	defer delete(data)
	imp, ok, msg := quake3.read_bsp_level(data, "")
	testing.expectf(t, ok, "synthetic Q3 BSP without colour imports: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	defer levels.destroy_imported_level(&imp)
	testing.expect(t, !imp.have_sky_color, "no worldspawn _color leaves sky colour unset")
	s: scene.Scene
	defer scene.destroy(&s)
	s.sky = scene.Sky{top = {0.1, 0.2, 0.3}, horizon = {0.4, 0.5, 0.6}}
	res, aok, amsg := levels.add_imported_level(&s, nil, &imp)
	defer levels.destroy_import_result(&res)
	testing.expectf(t, aok, "level adds to scene: %s", amsg)
	if amsg != "" do delete(amsg)
	testing.expect(t, s.sky.top == scene.Vec3{0.1, 0.2, 0.3} && s.sky.horizon == scene.Vec3{0.4, 0.5, 0.6}, "existing sky is left alone")
}

@(test)
q3_import_pk3_lookup_reflects_rewritten_archive :: proc(t: ^testing.T) {
	data := q3_test_bsp("")
	defer delete(data)
	game := test_temp_path(t)
	baseq3 := strings.concatenate({game, "/baseq3"}, context.temp_allocator)
	_ = os.make_directory_all(baseq3)
	pk3_path := strings.concatenate({baseq3, "/textures.pk3"}, context.temp_allocator)
	entry_name := "Textures/Base_Floor/SKYLIGHT_SPEC.TGA"
	first_bytes := []u8{1, 2, 3, 4, 5}
	first := quake3.build_pk3([]quake3.Zip_Entry{{name = entry_name, data = first_bytes}})
	defer delete(first)
	testing.expect(t, os.write_entire_file(pk3_path, first) == nil, "first PK3 written")

	first_imp, fok, fmsg := quake3.read_bsp_level(data, game)
	testing.expectf(t, fok, "first import with PK3: %s", fmsg)
	if fmsg != "" do delete(fmsg)
	if !fok do return
	defer levels.destroy_imported_level(&first_imp)
	first_uri := ""
	for tex in first_imp.textures {
		if strings.equal_fold(tex.name, "textures/base_floor/skylight_spec") do first_uri = tex.image_path
	}
	testing.expect(t, strings.has_prefix(first_uri, "data:image/tga;base64,"), "case-insensitive PK3 image resolves")

	second_bytes := []u8{9, 8, 7, 6, 5, 4}
	second := quake3.build_pk3([]quake3.Zip_Entry{{name = entry_name, data = second_bytes}})
	defer delete(second)
	testing.expect(t, os.write_entire_file(pk3_path, second) == nil, "rewritten PK3 written")
	second_imp, sok, smsg := quake3.read_bsp_level(data, game)
	testing.expectf(t, sok, "second import after archive rewrite: %s", smsg)
	if smsg != "" do delete(smsg)
	if !sok do return
	defer levels.destroy_imported_level(&second_imp)
	second_uri := ""
	for tex in second_imp.textures {
		if strings.equal_fold(tex.name, "textures/base_floor/skylight_spec") do second_uri = tex.image_path
	}
	testing.expect(t, second_uri != "" && second_uri != first_uri, "no stale archive cache after the PK3 changes")
	for tex in second_imp.textures {
		if strings.equal_fold(tex.name, "textures/missing/not_here") do testing.expect(t, tex.image_path == "", "missing shader keeps its flat fallback")
	}
}

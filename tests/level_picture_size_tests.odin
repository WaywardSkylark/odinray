// SPDX-License-Identifier: GPL-2.0-or-later
// A picture on a level's wall keeps its size in each game, up to what the game takes, and covers the
// same place on the wall whatever that size is.
package tests

import "core:math/linalg"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:games/unreal"
import "src:levels"
import "src:scene"
import "src:texture"

@(test)
pictures_get_the_sides_each_game_takes :: proc(t: ^testing.T) {
	Case :: struct { from: [2]int, want: [7][2]int }   // Quake, Quake II, Quake III, OpenArena, UT99, UT2004, Boxer
	for c in ([]Case{
		{{256, 256}, {{256, 256}, {256, 256}, {256, 256}, {256, 256}, {256, 256}, {256, 256}, {256, 256}}},
		{{2048, 512}, {{256, 256}, {256, 256}, {1024, 512}, {1024, 512}, {256, 256}, {1024, 512}, {2048, 512}}},
		{{100, 200}, {{96, 192}, {96, 192}, {64, 128}, {64, 128}, {64, 128}, {64, 128}, {64, 128}}},
		{{255, 65}, {{240, 64}, {240, 64}, {128, 64}, {128, 64}, {128, 64}, {128, 64}, {128, 64}}},
		{{16, 0}, {{64, 64}, {64, 64}, {64, 64}, {64, 64}, {64, 64}, {64, 64}, {64, 64}}},
	}) {
		for g, i in app.GAME_TEXTURES do testing.expectf(t, levels.picture_tile_size(c.from.x, c.from.y, g.tiles, 2) == c.want[i], "%v in %s: %v", c.from, g.name, levels.picture_tile_size(c.from.x, c.from.y, g.tiles, 2))
	}
}

// A picture with a colour of its own in each quarter, red growing to the right, green down.
@(private = "file")
quarters :: proc(name: string, w, h: int) -> u32 {
	pix := make([]u8, w * h * 4)
	for y in 0 ..< h do for x in 0 ..< w do (^[4]u8)(&pix[(y * w + x) * 4])^ = {u8(x * 255 / (w - 1)), u8(y * 255 / (h - 1)), 40, 255}
	texture.texture_register_painted(name, w, h, pix)
	return scene.picture_intern(name)
}

// Quake and Quake II cut faces and lay light by the texel: at most two on a unit of wall.
@(test)
quake_pictures_are_as_fine_as_their_scale_allows :: proc(t: ^testing.T) {
	for want in ([][2]f32{{0.25, 64}, {0.5, 64}, {0.8, 96}, {1, 128}, {1.5, 192}, {2, 256}, {4, 256}}) {
		for g, i in app.GAME_TEXTURES {
			side := int(want[1]) if i == app.GAME_Q1 || i == app.GAME_Q2 else min(1024, g.tiles.max)
			testing.expectf(t, levels.picture_tile_size(1024, 1024, g.tiles, want[0]) == {side, side}, "%s at scale %v: %v", g.name, want[0], levels.picture_tile_size(1024, 1024, g.tiles, want[0]))
		}
	}
}

@(private = "file")
picture_level :: proc(picture: u32) -> levels.Level {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}, pattern = {kind = .Picture, picture = picture, scale = 1.5}})
	scene.add_node(&s, "Wall", scene.Shape(scene.Box{size = {8, 4, 2}}), {1, 2, 3}, mat)
	return levels.describe_scene(&s)
}

@(test)
a_bigger_picture_is_finer_at_the_same_place :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	small, big := picture_level(quarters("small.png", 64, 64)), picture_level(quarters("big.png", 1024, 512))
	defer levels.destroy_level(&small)
	defer levels.destroy_level(&big)
	pal: quake.Palette
	for &c, i in pal do c = {u8(i % 16 * 17), u8(i / 16 * 17), 40}

	// The .map of each Quake: size x scale is what one picture covers, and shift / size where it starts.
	sizes: [3][2][2]int
	for lvl, i in ([2]^levels.Level{&small, &big}) {
		wad := quake.build_wad(lvl, pal)
		defer delete(wad)
		lump, _ := quake.read_wad2_lump(wad, 0)
		sizes[0][i] = {int(quake.read_le32(wad, lump.offset + 16)), int(quake.read_le32(wad, lump.offset + 20))}
		w, h := sizes[0][i].x, sizes[0][i].y
		testing.expectf(t, lump.size == 40 + w * h * 85 / 64, "Quake: four sizes of it, %d bytes", lump.size)
		last := int(quake.read_le32(wad, lump.offset + 36))
		testing.expect(t, wad[lump.offset + 40] % 16 == 0 && wad[lump.offset + 40 + w - 1] % 16 == 15 && last + w * h / 64 == lump.size, "its left and right, and the last size in its place")

		wal := quake2.build_wal_material("mat0", lvl.materials[0], pal)
		defer delete(wal)
		header, ok := quake2.read_wal_header(wal)
		sizes[1][i] = {header.width, header.height}
		mip, mok := quake2.read_wal_mip(wal, 3)
		testing.expect(t, ok && mok && len(mip) == header.width * header.height / 64 && header.offsets[3] + len(mip) == len(wal), "Quake II: four sizes of it")

		tga := quake3.build_material_tga(lvl.materials[0])
		defer delete(tga)
		sizes[2][i] = {int(tga[12]) | int(tga[13]) << 8, int(tga[14]) | int(tga[15]) << 8}
		testing.expect(t, len(tga) == 18 + sizes[2][i].x * sizes[2][i].y * 3, "Quake III: all of it")
	}
	testing.expect_value(t, sizes, [3][2][2]int{{{64, 64}, {192, 192}}, {{64, 64}, {192, 192}}, {{64, 64}, {1024, 512}}})
	maps := [3][2]quake.Map_Result{{quake.build_map(&small, "x.wad"), quake.build_map(&big, "x.wad")}, {quake2.build_map(&small), quake2.build_map(&big)}, {quake3.build_map(&small), quake3.build_map(&big)}}
	defer for pair in maps do for r in pair do delete(r.text)
	for pair, g in maps do for r, i in pair {
		faces := 0
		for line in strings.split_lines(r.text, context.temp_allocator) {
			face, ok := quake.read_map_face(strings.trim_space(line))
			if !ok || !strings.has_suffix(face.texture, "mat0") do continue
			faces += 1
			w, h := f32(sizes[g][i].x), f32(sizes[g][i].y)
			testing.expectf(t, abs(w * face.scale_u - 96) < 1e-3 && abs(h * face.scale_v - 96) < 1e-3 && face.u_offset == w / 2 && face.v_offset == h / 2,
				"map %d covers three odinray units from the middle: %v", g, line)
		}
		testing.expectf(t, faces == 6, "six faces in map %d: %d", g, faces)
	}

	// The Unreal games: the texture inside the map, and where its corners fall on every face.
	for game, g in ([2]quake.Item_Game{.UT99, .UT2004}) {
		want := [2][2]int{{64, 64}, {256, 256} if game == .UT99 else {1024, 512}}
		seen: [2]levels.Imported_Level
		for lvl, i in ([2]^levels.Level{&small, &big}) {
			data := unreal.write_unr(lvl, "DM-Test") if game == .UT99 else unreal.write_ut2(lvl, "DM-Test") or_else nil
			p, ok, why := unreal.read_package(data)
			defer unreal.destroy_package(&p)
			defer delete(why)
			if !testing.expectf(t, ok, "a package: %s", why) do return
			pic, pok := unreal.read_texture(&p, unreal.find_export(&p, "Texture", "odinray_dm_test_m0"))
			testing.expectf(t, pok && {pic.width, pic.height} == want[i], "%v writes %v, got %d x %d", game, want[i], pic.width, pic.height)
			worst := 0
			for y in 0 ..< pic.height do for x in 0 ..< pic.width {
				c := pic.rgba[(y * pic.width + x) * 4:]
				worst = max(worst, abs(int(c[0]) - x * 255 / (pic.width - 1)), abs(int(c[1]) - y * 255 / (pic.height - 1)))
			}
			testing.expectf(t, worst <= 16, "%v: the picture itself, no colour far off: %d", game, worst)
			lok: bool
			lwhy: string
			seen[i], lok, lwhy = unreal.read_map_level(data)
			defer delete(lwhy)
			testing.expectf(t, lok, "opens: %s", lwhy)

			// The .t3d says how many texels go to a unit.
			text := unreal.write_t3d(lvl, game, "x")
			defer delete(text)
			covers := 0
			on := false
			for line in strings.split_lines(text, context.temp_allocator) {
				if strings.contains(line, "Begin Polygon") do on = strings.contains(line, "m0")
				for axis, k in ([2]string{"TextureU", "TextureV"}) do if on && strings.contains(line, axis) {
					v: [3]f32
					words := strings.split(strings.trim_space(strings.trim_space(line)[len(axis):]), ",", context.temp_allocator)
					for word, j in words do v[j], _ = strconv.parse_f32(word)
					units := f32(want[i][k]) / linalg.length(v)
					covers += 1
					testing.expectf(t, abs(units - 3 * (48 if game == .UT99 else 60)) < 0.1, "%v .t3d: one picture covers three odinray units, not %v", game, units)
				}
			}
			testing.expectf(t, covers == 12, "each face says so: %d", covers)
		}
		defer for &l in seen do levels.destroy_imported_level(&l)
		same := len(seen[0].models) == len(seen[1].models) && len(seen[0].models) > 0
		corners := 0
		if same do for m, k in seen[0].models {
			other := seen[1].models[k]
			if len(m.corners) != len(other.corners) { same = false; break }
			for c, j in m.corners {
				corners += 1
				if linalg.length(c.uv - other.corners[j].uv) > 1e-3 do same = false
			}
		}
		testing.expectf(t, same && corners > 0, "%v: each corner has the same place on the picture (%d corners)", game, corners)
	}
}

@(test)
nodes_get_the_size_of_their_finest_picture :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	m: levels.Material
	m.graph.count = 2
	m.graph.nodes[0] = {kind = .Picture, pattern = {kind = .Picture, scale = 1, picture = quarters("nodes.png", 128, 64)}}
	m.graph.nodes[1] = {kind = .Pattern, pattern = {kind = .Checker, scale = 1}}
	m.graph.out[.Colour] = 1
	testing.expect_value(t, levels.tile_size(m, {max = 1024, powers = true}), [2]int{128, 64})
	m.graph.nodes[1].pattern.scale = 2   // now the picture is on the tile twice each way
	testing.expect_value(t, levels.tile_size(m, {max = 1024, powers = true}), [2]int{256, 128})
	m.graph.nodes[0].kind = .Pattern
	testing.expect_value(t, levels.tile_size(m, {max = 1024, powers = true}), [2]int{64, 64})
}

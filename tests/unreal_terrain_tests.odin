// SPDX-License-Identifier: GPL-2.0-or-later
// UT2004 terrain in maps: TerrainInfo actors read into odinray terrains, on packages built here.
package tests

import "core:os"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games/unreal"
import "src:levels"
import "src:paint"
import "src:scene"
import "src:scenefile"
import "src:texture"

// A heightmap texture: Format G16, one picture of side by side 16-bit heights.
@(private)
up_heightmap :: proc(u: ^Up, heights: []u16, side: int) -> int {
	o := make([dynamic]u8, context.temp_allocator)
	up_prop_byte(u, &o, "Format", 10)
	up_prop_end(u, &o)
	up_index(&o, 1)
	up_u32(&o, 0)
	up_index(&o, side * side * 2)
	for h in heights do append(&o, u8(h), u8(h >> 8))
	up_u32(&o, u32(side))
	up_u32(&o, u32(side))
	append(&o, 0, 0)
	return up_export(u, up_import(u, "Class", "Texture"), "Heightmap", o[:])
}

// A TerrainInfo actor. visible, when not nil, is QuadVisibilityBitmap's words; the first layer
// shows texture `layer` repeated every uscale texture widths.
@(private)
up_terrain :: proc(u: ^Up, heightmap: int, scale, location: [3]f32, layer: int, uscale: f32, visible: []u32 = nil) {
	o := make([dynamic]u8, context.temp_allocator)
	up_prop_object(u, &o, "TerrainMap", heightmap)
	sc := make([dynamic]u8, context.temp_allocator)
	up_vec(&sc, scale)
	up_prop(u, &o, "TerrainScale", 10, sc[:], "Vector")
	up_prop_vec(u, &o, "Location", location)
	// a turn the game does not apply to terrain
	up_prop_rot(u, &o, "Rotation", 0, 16384, 0)
	ly := make([dynamic]u8, context.temp_allocator)
	up_prop_object(u, &ly, "Texture", layer)
	fl := make([dynamic]u8, context.temp_allocator)
	up_f32(&fl, uscale)
	up_prop(u, &ly, "UScale", 4, fl[:])
	up_prop_end(u, &ly)
	up_prop(u, &o, "Layers", 10, ly[:], "TerrainLayer")
	if visible != nil {
		bm := make([dynamic]u8, context.temp_allocator)
		up_index(&bm, len(visible))
		for w in visible do up_u32(&bm, w)
		up_prop(u, &o, "QuadVisibilityBitmap", 9, bm[:])
	}
	up_prop_end(u, &o)
	up_export(u, up_import(u, "Class", "TerrainInfo"), "TerrainInfo0", o[:])
}

// A 4 x 4 heightmap rising 60 units (one odinray unit) with each column, from the middle height.
@(private)
up_ramp :: proc() -> []u16 {
	h := make([]u16, 16, context.temp_allocator)
	for y in 0 ..< 4 do for x in 0 ..< 4 do h[y * 4 + x] = u16(32768 + 60 * x + y)
	return h
}

@(test)
unreal_terrain_is_read_placed_and_textured :: proc(t: ^testing.T) {
	u := up_new(UP_UT2004)
	grass := up_texture(&u, "Grass", 5, {{64, 64}}, 200)
	// quads 60 x 120 units = 1 x 2 odinray units; scale.z 256 makes one height step one unit
	up_terrain(&u, up_heightmap(&u, up_ramp(), 4), {60, 120, 256}, {600, 0, 0}, grass, 3)
	imp, ok, message := unreal.read_map_level(up_bytes(&u, wide_names = true))
	defer levels.destroy_imported_level(&imp)
	defer delete(message)
	if !testing.expectf(t, ok && message == "no walls found", "%v %s", ok, message) do return
	if !testing.expect_value(t, len(imp.terrains), 1) do return
	tr := imp.terrains[0]
	testing.expect_value(t, tr.name, "TerrainInfo0")
	testing.expect_value(t, tr.res, 4)
	testing.expect(t, up_near(tr.size, {3, 65535.0 / 60, 6}, 1e-3), "size")
	// the middle of the 4 x 4 samples sits half a quad short of the actor, which stands at sample
	// (2, 2); height 0 is the heightmap's lowest value, 32768 steps below the actor; no turn
	testing.expectf(t, up_near(tr.position, {9.5, -32768.0 / 60, -1}, 1e-3), "placed at %v", tr.position)
	// sample (x, y) = (3, 1) stands 3 units (180 game units) up and 1/60 more, as in the game
	world_y := tr.position.y + tr.heights[1 * 4 + 3] * tr.size.y
	testing.expectf(t, abs(world_y - (181.0 / 60)) < 1e-2, "sample height %v", world_y)
	if testing.expect(t, tr.texture >= 0 && tr.texture < len(imp.textures)) {
		testing.expect_value(t, imp.textures[tr.texture].name, "MyLevel.Grass")
		testing.expect(t, imp.textures[tr.texture].image_path != "", "the layer's picture is read")
	}
	// repeats every 3 x 64 game units: 3.2 odinray units, a picture pattern scale of 1.6
	testing.expectf(t, abs(tr.tile - 1.6) < 1e-4, "tile %v", tr.tile)
}

@(test)
unreal_terrain_holes_and_a_mirrored_scale :: proc(t: ^testing.T) {
	// only quads (1, 1) and (2, 1) drawn: kept as the square of samples 1..3, where quads (1, 2)
	// and (2, 2) are holes the game leaves and odinray fills
	{
		u := up_new(UP_UT2004)
		visible := u32(1 << (1 * 4 + 1) | 1 << (1 * 4 + 2))
		up_terrain(&u, up_heightmap(&u, up_ramp(), 4), {-60, 60, 256}, {0, 0, 0}, 0, 1, {visible})
		imp, ok, message := unreal.read_map_level(up_bytes(&u, wide_names = true))
		defer levels.destroy_imported_level(&imp)
		defer delete(message)
		if !testing.expect(t, ok) do return
		testing.expect_value(t, message, "no walls found; 2 terrain holes shown filled")
		if !testing.expect_value(t, len(imp.terrains), 1) do return
		tr := imp.terrains[0]
		testing.expect_value(t, tr.res, 3)
		testing.expect_value(t, tr.texture, -1)
		// a negative X scale runs the game's columns the other way: odinray's first column is the
		// game's last one kept, x = 3
		ramp := up_ramp()
		testing.expectf(t, abs(tr.heights[0] - f32(ramp[1 * 4 + 3]) / 65535) < 1e-6, "first sample %v", tr.heights[0])
		testing.expectf(t, abs(tr.heights[2] - f32(ramp[1 * 4 + 1]) / 65535) < 1e-6, "third sample %v", tr.heights[2])
		// the kept square's middle is at sample (2, 2), where the actor stands: x = 0, z = 0
		testing.expectf(t, up_near(tr.position, {0, -32768.0 / 60, 0}, 1e-3), "placed at %v", tr.position)
	}
	// a terrain the game draws none of, and one whose heightmap is not 16-bit, are left out
	{
		u := up_new(UP_UT2004)
		up_terrain(&u, up_heightmap(&u, up_ramp(), 4), {60, 60, 256}, {0, 0, 0}, 0, 1, {0})
		up_terrain(&u, up_texture(&u, "NotHeights", 5, {{4, 4}}, 1), {60, 60, 256}, {0, 0, 0}, 0, 1)
		pl := make([dynamic]u8, context.temp_allocator)
		up_prop_vec(&u, &pl, "Location", {0, 0, 100})
		up_prop_end(&u, &pl)
		up_export(&u, up_import(&u, "Class", "PlayerStart"), "PlayerStart0", pl[:])
		imp, ok, message := unreal.read_map_level(up_bytes(&u, wide_names = true))
		defer levels.destroy_imported_level(&imp)
		defer delete(message)
		testing.expect(t, ok)
		testing.expect_value(t, len(imp.terrains), 0)
		testing.expect_value(t, message, "no walls found; 2 terrain left out")
	}
}

@(test)
unreal_terrain_opens_as_a_terrain_that_saves :: proc(t: ^testing.T) {
	// the picture goes through the program-wide texture cache: one such test at a time
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root :: "odinray_test_unreal_terrain"
	_ = os.remove_all(root)
	defer os.remove_all(root)
	_ = os.make_directory_all(root)
	u := up_new(UP_UT2004)
	grass := up_texture(&u, "Grass", 5, {{4, 4}}, 200)
	up_terrain(&u, up_heightmap(&u, up_ramp(), 4), {60, 60, 256}, {0, 0, 0}, grass, 1)
	testing.expect(t, os.write_entire_file(root + "/DM-Hills.ut2", up_bytes(&u, wide_names = true)) == nil)

	s := scene.default_scene()
	defer scene.destroy(&s)
	history: scene.History
	defer scene.history_destroy(&history)
	node, message := app.import_model(&s, &history, root + "/DM-Hills.ut2")
	defer delete(message)
	if !testing.expectf(t, node != 0, "%s", message) do return
	n := scene.find_node(&s, node)
	if !testing.expect(t, n != nil) do return
	testing.expect_value(t, n.name, "TerrainInfo0")
	hf, is_terrain := scene.as_heightfield(n^)
	if !testing.expect(t, is_terrain, "it is an odinray terrain, so it can be sculpted") do return
	testing.expect(t, hf.res == {4, 4} && hf.sculpted)
	// its own material shows the layer's picture, held as a painted picture until saved
	p := s.materials[n.material].pattern
	testing.expect_value(t, p.kind, scene.Pattern_Kind.Picture)
	testing.expect(t, texture.texture_is_painted(scene.picture_name(p.picture)), "the picture is one the scene saves")

	// saved and opened again: the same heights, and the picture as a file beside the scene
	path := root + "/hills.odinray"
	testing.expect(t, paint.paint_save_scene(&s, path))
	testing.expect(t, scenefile.save(path, &s))
	back: scene.Scene
	ok, msg := scenefile.load(path, &back)
	defer delete(msg)
	defer scene.destroy(&back)
	if !testing.expectf(t, ok, "%s", msg) do return
	found := false
	for bn in back.nodes {
		bh, bis := scene.as_heightfield(bn)
		if !bis || bn.name != "TerrainInfo0" do continue
		found = true
		same := bh.res == hf.res && len(bh.samples) == len(hf.samples)
		if same do for v, k in hf.samples do same &&= bh.samples[k] == v
		testing.expect(t, same, "the heights came back")
		bp := back.materials[bn.material].pattern
		testing.expect(t, bp.kind == .Picture && os.exists(scene.picture_name(bp.picture)), "the picture came back as a file")
	}
	testing.expect(t, found, "the terrain came back")
}

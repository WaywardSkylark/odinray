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

// A layer of a terrain: texture, where it shows (0: everywhere), quads to a repeat, turn and pan.
// The game's own placing of it is written too when matrix is not nil: rows for X, Y, Z and 1.
@(private)
Up_Layer :: struct {
	texture, alpha: int,
	uscale, vscale: f32,
	matrix_rows:    [][3]f32,
}

@(private)
up_float :: proc(u: ^Up, o: ^[dynamic]u8, name: string, v: f32) {
	b := make([dynamic]u8, context.temp_allocator)
	up_f32(&b, v)
	up_prop(u, o, name, 4, b[:])
}

@(private)
up_layer :: proc(u: ^Up, o: ^[dynamic]u8, l: Up_Layer, index: int) {
	ly := make([dynamic]u8, context.temp_allocator)
	up_prop_object(u, &ly, "Texture", l.texture)
	if l.alpha != 0 do up_prop_object(u, &ly, "AlphaMap", l.alpha)
	up_float(u, &ly, "UScale", l.uscale)
	up_float(u, &ly, "VScale", l.vscale)
	if l.matrix_rows != nil {
		mx := make([dynamic]u8, context.temp_allocator)
		for name, i in ([4]string{"XPlane", "YPlane", "ZPlane", "WPlane"}) {
			row := make([dynamic]u8, context.temp_allocator)
			for c, k in ([3]string{"X", "Y", "Z"}) do up_float(u, &row, c, l.matrix_rows[i][k])
			up_prop_end(u, &row)
			up_prop(u, &mx, name, 10, row[:], "Plane")
		}
		up_prop_end(u, &mx)
		up_prop(u, &ly, "TerrainMatrix", 10, mx[:], "Matrix")
	}
	up_prop_end(u, &ly)
	up_prop(u, o, "Layers", 10, ly[:], "TerrainLayer", index)
}

// A TerrainInfo actor. visible, when not nil, is QuadVisibilityBitmap's words; the first layer
// shows texture `layer` repeated every uscale quads, more lie over it. density is a DecoLayer's
// map of where grass grows, 0 for none.
@(private)
up_terrain :: proc(u: ^Up, heightmap: int, scale, location: [3]f32, layer: int, uscale: f32, visible: []u32 = nil, more: []Up_Layer = nil, density := 0) {
	o := make([dynamic]u8, context.temp_allocator)
	up_prop_object(u, &o, "TerrainMap", heightmap)
	sc := make([dynamic]u8, context.temp_allocator)
	up_vec(&sc, scale)
	up_prop(u, &o, "TerrainScale", 10, sc[:], "Vector")
	up_prop_vec(u, &o, "Location", location)
	// a turn the game does not apply to terrain
	up_prop_rot(u, &o, "Rotation", 0, 16384, 0)
	up_layer(u, &o, {texture = layer, uscale = uscale, vscale = uscale}, 0)
	for l, i in more do up_layer(u, &o, l, i + 1)
	if density != 0 {
		dl := make([dynamic]u8, context.temp_allocator)
		up_index(&dl, 1)
		up_prop_object(u, &dl, "DensityMap", density)
		up_prop_end(u, &dl)
		up_prop(u, &o, "DecoLayers", 9, dl[:])
	}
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
		testing.expect_value(t, imp.textures[tr.texture].name, "TerrainInfo0 layers")
		testing.expect(t, imp.textures[tr.texture].image_path != "", "the layers' picture is made")
	}
	// one picture over the whole terrain: 6 units, a picture pattern scale of 3
	testing.expectf(t, abs(tr.tile - 3) < 1e-4, "tile %v", tr.tile)
}

// A side x side texture of 32-bit colours (blue first, as stored), one per texel.
@(private = "file")
up_picture :: proc(u: ^Up, name: string, side: int, texel: proc(x, y: int) -> [4]u8) -> int {
	o := make([dynamic]u8, context.temp_allocator)
	up_prop_byte(u, &o, "Format", 5)
	up_prop_end(u, &o)
	up_index(&o, 1)
	up_u32(&o, 0)
	up_index(&o, side * side * 4)
	for y in 0 ..< side do for x in 0 ..< side {
		c := texel(x, y)
		append(&o, ..c[:])
	}
	up_u32(&o, u32(side))
	up_u32(&o, u32(side))
	append(&o, 0, 0)
	return up_export(u, up_import(u, "Class", "Texture"), name, o[:])
}

// Layers lie and blend as in the game: each by its own placing (scales counted in quads; the
// game's TerrainMatrix, with turn, pan and side-on axes, where the map holds one), each over the
// last where its alpha map shows it. A layer that only marks where grass grows is not drawn.
@(test)
unreal_terrain_layers_are_placed_and_blended :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	u := up_new(UP_UT2004)
	red := up_picture(&u, "Red", 8, proc(x, y: int) -> [4]u8 { return {0, 0, 200, 255} })
	// blue on the left half, green on the right
	halves := up_picture(&u, "Halves", 8, proc(x, y: int) -> [4]u8 { return {200, 0, 0, 255} if x < 4 else {0, 200, 0, 255} })
	white := up_picture(&u, "White", 8, proc(x, y: int) -> [4]u8 { return {255, 255, 255, 255} })
	east := up_picture(&u, "East", 8, proc(x, y: int) -> [4]u8 { return {127, 127, 127, 255 if x >= 4 else 0} })
	all := up_picture(&u, "All", 8, proc(x, y: int) -> [4]u8 { return {127, 127, 127, 255} })
	// 8 x 8 samples (7 quads) of 100 units, the actor at sample (4, 4). The second layer's U runs
	// along game Y, one repeat to 400 units, a quarter of a repeat on.
	flat := make([]u16, 64, context.temp_allocator)
	for &h in flat do h = 32768
	turned := [][3]f32{{0, 1.0 / 400, 0}, {1.0 / 400, 0, 0}, {0, 0, 1}, {0.25, 0, 0}}
	up_terrain(&u, up_heightmap(&u, flat, 8), {100, 100, 256}, {0, 0, 0}, red, 2, nil,
		{{texture = halves, alpha = east, uscale = 9, vscale = 9, matrix_rows = turned}, {texture = white, alpha = all, uscale = 1, vscale = 1}}, all)
	imp, ok, message := unreal.read_map_level(up_bytes(&u, wide_names = true))
	defer levels.destroy_imported_level(&imp)
	defer delete(message)
	if !testing.expectf(t, ok && len(imp.terrains) == 1, "%s", message) do return
	tr := imp.terrains[0]
	if !testing.expect(t, tr.texture >= 0) do return
	tex, tok, tmsg := texture.texture_load(imp.textures[tr.texture].image_path)
	defer delete(tmsg)
	if !testing.expectf(t, tok, "%s", tmsg) do return
	testing.expect_value(t, tex.width, 256)
	// the picture's colour at a sample of the heightmap
	at :: proc(tex: ^texture.Texture, gx, gy: f32) -> [3]u8 {
		x, y := int(gx / 7 * f32(tex.width - 1) + 0.5), int(gy / 7 * f32(tex.height - 1) + 0.5)
		c := tex.pixels[(y * tex.width + x) * 4:]
		return {c[0], c[1], c[2]}
	}
	testing.expect_value(t, at(tex, 1, 2), [3]u8{200, 0, 0})   // west: only the first layer
	// east: u = Y / 400 + 0.25, so Y from -100 to 100 is its first half (blue), 100 to 300 green
	testing.expect_value(t, at(tex, 6, 4), [3]u8{0, 0, 200})
	testing.expect_value(t, at(tex, 6, 6), [3]u8{0, 200, 0})
	testing.expect_value(t, at(tex, 6, 2), [3]u8{0, 200, 0})
	testing.expect_value(t, at(tex, 5.5, 4), [3]u8{0, 0, 200})
	// a picture as big as the terrain is laid from above on steep slopes too; a smaller one is not
	hf := scene.Heightfield{size = tr.size}
	testing.expect(t, scene.terrain_pattern({kind = .Picture, scale = tr.tile}, hf).from_above)
	testing.expect(t, !scene.terrain_pattern({kind = .Picture, scale = tr.tile / 2}, hf).from_above)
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

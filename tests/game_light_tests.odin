// SPDX-License-Identifier: GPL-2.0-or-later
// Game light: imported compiled levels keep the light baked into them (Quake III lightmap pages,
// Quake and Quake II face samples), save it with the mesh, and the view can draw it.
package tests

import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:meshio"
import "src:raster"
import "src:scene"
import "src:texture"

// One 64 x 64 square face on the ground (Quake z = 0), its texture axes along x and y, so light
// samples sit every 16 units: 5 x 5 of them. q2: a Quake II BSP38, else a Quake BSP29. light: the
// lighting lump (grey bytes for Quake, RGB for Quake II); style 255 marks a face with no light.
@(private = "file")
square_bsp :: proc(q2: bool, light: []u8, style: u8 = 0, pixel: u8 = 0, trigger := false, surf_flags: u32 = 0) -> []u8 {
	lump_count := 19 if q2 else 15
	head := (8 if q2 else 4) + lump_count * 8
	out: [dynamic]u8
	for _ in 0 ..< head do append(&out, 0)
	if q2 {
		copy(out[:4], "IBSP")
		quake.write_le32(out[:], 4, 38)
	} else {
		quake.write_le32(out[:], 0, 29)
	}
	add :: proc(out: ^[dynamic]u8, q2: bool, index: int, bytes: []u8) {
		for len(out) % 4 != 0 do append(out, 0)
		at := (8 if q2 else 4) + index * 8
		quake.write_le32(out[:], at, u32(len(out)))
		quake.write_le32(out[:], at + 4, u32(len(bytes)))
		append(out, ..bytes)
	}
	le32 :: proc(b: ^[dynamic]u8, v: u32) { for k in 0 ..< 4 do append(b, u8(v >> (8 * uint(k)))) }
	f32le :: proc(b: ^[dynamic]u8, v: f32) { le32(b, transmute(u32)v) }
	le16 :: proc(b: ^[dynamic]u8, v: u16) { append(b, u8(v), u8(v >> 8)) }

	// trigger: a trigger_push brush entity (model 1, the same face) the games never draw
	ents := "{\n\"classname\" \"worldspawn\"\n}\n{\n\"classname\" \"trigger_push\"\n\"model\" \"*1\"\n}\n" if trigger else "{\n\"classname\" \"worldspawn\"\n}\n"
	verts, edges, surfedges, texinfo, faces, models, textures: [dynamic]u8
	defer { delete(verts); delete(edges); delete(surfedges); delete(texinfo); delete(faces); delete(models); delete(textures) }
	// (clockwise seen from above, as BSPs keep a face's front)
	for p in ([4][3]f32{{0, 0, 0}, {0, 64, 0}, {64, 64, 0}, {64, 0, 0}}) do for c in p do f32le(&verts, c)
	for e in ([5][2]u16{{0, 0}, {0, 1}, {1, 2}, {2, 3}, {3, 0}}) do for v in e do le16(&edges, v)
	for k in 1 ..= 4 do le32(&surfedges, u32(k))
	for v in ([8]f32{1, 0, 0, 0, 0, 1, 0, 0}) do f32le(&texinfo, v)
	if q2 {
		le32(&texinfo, surf_flags); le32(&texinfo, 0)   // flags, value
		name := "e1u1/floor"
		for k in 0 ..< 32 do append(&texinfo, name[k] if k < len(name) else 0)
		le32(&texinfo, 0xFFFFFFFF)   // next frame
	} else {
		le32(&texinfo, 0); le32(&texinfo, 0)   // miptex 0, flags
		le32(&textures, 1); le32(&textures, 8)
		name := "floor"
		for k in 0 ..< 16 do append(&textures, name[k] if k < len(name) else 0)
		le32(&textures, 64); le32(&textures, 64)
		le32(&textures, 40)   // full-size pixels right after the header (no smaller mips)
		for _ in 0 ..< 3 do le32(&textures, 0)
		for _ in 0 ..< 64 * 64 do append(&textures, pixel)
	}
	le16(&faces, 0); le16(&faces, 0); le32(&faces, 0); le16(&faces, 4); le16(&faces, 0)
	append(&faces, style, 255, 255, 255)
	le32(&faces, 0)   // lightofs
	for _ in 0 ..< (2 if trigger else 1) {
		if q2 {
			for _ in 0 ..< 9 do f32le(&models, 0)   // mins, maxs, origin
			le32(&models, 0); le32(&models, 0); le32(&models, 1)   // headnode, first face, face count
		} else {
			for _ in 0 ..< 9 do f32le(&models, 0)
			for _ in 0 ..< 4 do le32(&models, 0)   // headnodes
			le32(&models, 0); le32(&models, 0); le32(&models, 1)   // visleafs, first face, face count
		}
	}
	add(&out, q2, 0, transmute([]u8)ents)
	if q2 {
		add(&out, q2, 2, verts[:]); add(&out, q2, 5, texinfo[:]); add(&out, q2, 6, faces[:])
		add(&out, q2, 7, light); add(&out, q2, 11, edges[:]); add(&out, q2, 12, surfedges[:]); add(&out, q2, 13, models[:])
	} else {
		add(&out, q2, 2, textures[:]); add(&out, q2, 3, verts[:]); add(&out, q2, 6, texinfo[:]); add(&out, q2, 7, faces[:])
		add(&out, q2, 8, light); add(&out, q2, 12, edges[:]); add(&out, q2, 13, surfedges[:]); add(&out, q2, 14, models[:])
	}
	return out[:]
}

// The lightmap's RGB at a corner's light UV (the sample it lands in).
@(private = "file")
light_at :: proc(m: ^scene.Mesh, uv: [2]f32) -> [3]u8 {
	tex, ok, _ := texture.texture_load(m.lightmap)
	if !ok do return {}
	x := clamp(int(uv.x * f32(tex.width)), 0, tex.width - 1)
	y := clamp(int(uv.y * f32(tex.height)), 0, tex.height - 1)
	i := (y * tex.width + x) * 4
	return {tex.pixels[i], tex.pixels[i + 1], tex.pixels[i + 2]}
}

// Every corner reads the sample under its Quake position (x / 16, y / 16).
@(private = "file")
check_square :: proc(t: ^testing.T, imp: ^levels.Imported_Level, want: proc(sx, sy: int) -> [3]u8, what: string) {
	meshes, names, ok, msg := levels.build_imported_meshes(imp)
	defer {
		for &m in meshes do scene.mesh_destroy(&m)
		delete(meshes)
		for n in names do delete(n)
		delete(names)
	}
	testing.expectf(t, ok && len(meshes) == 1, "%s: one mesh (%s)", what, msg)
	if !ok || len(meshes) != 1 do return
	m := &meshes[0]
	testing.expectf(t, m.lightmap != "", "%s: the mesh has a lightmap", what)
	testing.expect_value(t, len(m.corners), 4)
	for c in m.corners {
		q := quake.to_quake(m.positions[c.vertex])
		sx, sy := int(q.x + 0.5) / 16, int(q.y + 0.5) / 16
		got := light_at(m, c.light_uv)
		testing.expectf(t, got == want(sx, sy), "%s: the corner at %v reads sample (%d, %d) %v, got %v", what, q, sx, sy, want(sx, sy), got)
	}
}

@(test)
quake_and_quake2_faces_keep_their_light_samples :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	// Quake: a grey byte a sample, each a different value
	grey: [25]u8
	for i in 0 ..< 25 do grey[i] = u8(10 + i * 9)
	q1 := square_bsp(false, grey[:])
	defer delete(q1)
	imp, ok, msg := quake.read_bsp_level(q1, "")
	testing.expectf(t, ok, "Quake BSP imports: %s", msg)
	if ok {
		check_square(t, &imp, proc(sx, sy: int) -> [3]u8 { v := u8(10 + (sy * 5 + sx) * 9); return {v, v, v} }, "Quake")
		levels.destroy_imported_level(&imp)
	}

	// Quake II: three bytes a sample
	rgb: [75]u8
	for i in 0 ..< 25 do rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2] = u8(i * 10), 200, u8(250 - i * 10)
	q2 := square_bsp(true, rgb[:])
	defer delete(q2)
	imp2, ok2, msg2 := quake2.read_bsp_level(q2, "")
	testing.expectf(t, ok2, "Quake II BSP imports: %s", msg2)
	if ok2 {
		check_square(t, &imp2, proc(sx, sy: int) -> [3]u8 { i := sy * 5 + sx; return {u8(i * 10), 200, u8(250 - i * 10)} }, "Quake II")
		levels.destroy_imported_level(&imp2)
	}

	// A face the light compiler gave nothing (style 255) is drawn at full light: 128 under x2
	dark := square_bsp(false, grey[:], 255)
	defer delete(dark)
	imp3, ok3, _ := quake.read_bsp_level(dark, "")
	if ok3 {
		check_square(t, &imp3, proc(sx, sy: int) -> [3]u8 { return {128, 128, 128} }, "unlit face")
		levels.destroy_imported_level(&imp3)
	}

	// A level compiled without light has no lightmap at all
	none := square_bsp(false, nil)
	defer delete(none)
	imp4, ok4, _ := quake.read_bsp_level(none, "")
	if ok4 {
		meshes, names, _, _ := levels.build_imported_meshes(&imp4)
		testing.expect(t, len(meshes) == 1 && meshes[0].lightmap == "", "no lighting lump: no lightmap")
		for &m in meshes do scene.mesh_destroy(&m)
		delete(meshes)
		for n in names do delete(n)
		delete(names)
		levels.destroy_imported_level(&imp4)
	}
}

@(test)
quake3_surfaces_read_their_lightmap_page :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	data := q3_test_bsp("")
	defer delete(data)
	// One page: the surfaces' 2 x 2 block at (4, 8), each sample its own colour; one too bright,
	// which Quake III scales down as a whole (overbright: x2 must stay within full)
	page := make([]u8, 128 * 128 * 3)
	defer delete(page)
	block := [4][3]u8{{200, 100, 50}, {40, 80, 120}, {10, 20, 30}, {100, 0, 60}}
	for c, k in block {
		at := ((8 + k / 2) * 128 + 4 + k % 2) * 3
		page[at], page[at + 1], page[at + 2] = c[0], c[1], c[2]
	}
	// Rebuild the file with the page as its lightmap lump (14), the surfaces pointing into it,
	// and each drawvert's lightmap UV at its sample's centre. Their lightmap X/Y/W/H stay 0, as
	// q3map2 writes them: the drawverts alone say where the light is.
	lumps_at :: proc(d: []u8, i: int) -> (int, int) { return int(quake.read_le32(d, 8 + i * 8)), int(quake.read_le32(d, 12 + i * 8)) }
	out: [dynamic]u8
	defer delete(out)
	append(&out, ..data)
	for len(out) % 4 != 0 do append(&out, 0)
	quake.write_le32(out[:], 8 + 14 * 8, u32(len(out)))
	quake.write_le32(out[:], 12 + 14 * 8, u32(len(page)))
	append(&out, ..page)
	so, sl := lumps_at(out[:], 13)
	for s := so; s + 104 <= so + sl; s += 104 {
		quake.write_le32(out[:], s + 28, 0)
		for k in 0 ..< 4 do quake.write_le32(out[:], s + 32 + k * 4, 0)
	}
	vo, _ := lumps_at(out[:], 10)
	corner_sample := [4][2]int{{0, 0}, {1, 0}, {1, 1}, {0, 1}}   // drawverts (0,0,0) (64,0,0) (64,0,64) (0,0,64)
	for k in 0 ..< 4 {
		quake.write_le32(out[:], vo + k * 44 + 20, transmute(u32)((f32(4 + corner_sample[k].x) + 0.5) / 128))
		quake.write_le32(out[:], vo + k * 44 + 24, transmute(u32)((f32(8 + corner_sample[k].y) + 0.5) / 128))
	}
	imp, ok, msg := quake3.read_bsp_level(out[:], "")
	testing.expectf(t, ok, "Quake III BSP imports: %s", msg)
	if !ok do return
	defer levels.destroy_imported_level(&imp)
	meshes, names, mok, _ := levels.build_imported_meshes(&imp)
	defer {
		for &m in meshes do scene.mesh_destroy(&m)
		delete(meshes)
		for n in names do delete(n)
		delete(names)
	}
	testing.expect(t, mok && len(meshes) == 1 && meshes[0].lightmap != "", "the level's mesh has a lightmap")
	if !mok || len(meshes) != 1 do return
	m := &meshes[0]
	want := [4][3]u8{{127, 63, 31}, {40, 80, 120}, {10, 20, 30}, {100, 0, 60}}
	for c in m.corners {
		q := quake.to_quake(m.positions[c.vertex])
		k := 0
		for cs, i in corner_sample do if f32(cs.x) * 64 == q.x && f32(cs.y) * 64 == q.z do k = i
		s := corner_sample[k]
		got := light_at(m, c.light_uv)
		testing.expectf(t, got == want[s.y * 2 + s.x], "the corner at %v reads %v, got %v", q, want[s.y * 2 + s.x], got)
	}

	// Saved and read back: the lightmap and every corner's light UV come through the .glb
	bytes, wok, wmsg := meshio.write_glb(m^)
	testing.expectf(t, wok, "written: %s", wmsg)
	defer delete(bytes)
	back, rok, rmsg := meshio.read_gltf_bytes(bytes, "")
	testing.expectf(t, rok, "read back: %s", rmsg)
	defer scene.mesh_destroy(&back)
	testing.expect(t, back.lightmap != "", "the lightmap is saved with the mesh")
	for c in back.corners {
		q := quake.to_quake(back.positions[c.vertex])
		k := 0
		for cs, i in corner_sample do if f32(cs.x) * 64 == q.x && f32(cs.y) * 64 == q.z do k = i
		s := corner_sample[k]
		testing.expectf(t, light_at(&back, c.light_uv) == want[s.y * 2 + s.x], "read back: the corner at %v still reads its sample", q)
	}
}

@(test)
game_light_draws_texture_times_baked_light :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	// Two Quake squares: one in light 128 (full: the texture as it is), one in light 32 (a
	// quarter of the texture, as the game shows it)
	full, picture := draw_level(t, 128, .Game_Light)
	quarter, _ := draw_level(t, 32, .Game_Light)
	plain, _ := draw_level(t, 32, .Artistic)
	// light 128 under x2 shows the picture as it is
	testing.expectf(t, abs(full - picture) <= 4, "full light shows the texture as it is: %d, want %d", full, picture)
	testing.expectf(t, full > 0 && quarter > 0, "both drawn: %d, %d", full, quarter)
	testing.expectf(t, abs(quarter * 4 - full) <= full / 8, "light 32 is about a quarter of light 128 in game light: %d vs %d", quarter, full)
	testing.expectf(t, plain != quarter, "the usual preview ignores the baked light: %d vs %d", plain, quarter)

	// Quake's fullbright colours (palette 224 and up) stay as they are in dim light; others dim
	// (any game folder decodes the pictures; without a palette file a grey ramp)
	bright, bright_pic := draw_level(t, 32, .Game_Light, 230, "no-such-folder")
	dull, dull_pic := draw_level(t, 32, .Game_Light, 100, "no-such-folder")
	testing.expectf(t, bright_pic > 0 && abs(bright - bright_pic) <= 4, "a fullbright texel is unlit: %d, its picture %d", bright, bright_pic)
	testing.expectf(t, dull_pic > 0 && dull * 2 < dull_pic, "an ordinary texel dims: %d, its picture %d", dull, dull_pic)

	// The fullbright picture is saved with the mesh and read back
	light: [25]u8
	for &v in light do v = 64
	data := square_bsp(false, light[:], 0, 230)
	defer delete(data)
	imp, ok, _ := quake.read_bsp_level(data, "no-such-folder")
	if !ok do return
	defer levels.destroy_imported_level(&imp)
	meshes, names, _, _ := levels.build_imported_meshes(&imp)
	defer {
		for &m in meshes do scene.mesh_destroy(&m)
		delete(meshes)
		for n in names do delete(n)
		delete(names)
	}
	testing.expect(t, len(meshes) == 1 && len(meshes[0].group_fullbright) == 1 && meshes[0].group_fullbright[0] != "", "the group keeps its fullbright texels")
	if len(meshes) != 1 do return
	bytes, wok, _ := meshio.write_glb(meshes[0])
	defer delete(bytes)
	back, rok, _ := meshio.read_gltf_bytes(bytes, "")
	defer scene.mesh_destroy(&back)
	testing.expect(t, wok && rok && len(back.group_fullbright) == 1 && back.group_fullbright[0] != "", "the fullbright picture comes back from the .glb")
}

// One Quake square lit at `value` everywhere, its texture all palette index `pixel`, drawn from
// above: the centre pixel's red, and the red of the face's picture.
@(private = "file")
draw_level :: proc(t: ^testing.T, value: u8, mode: scene.Render_Mode, pixel: u8 = 0, game := "") -> (r: int, picture: int) {
		light: [25]u8
		for &v in light do v = value
		data := square_bsp(false, light[:], 0, pixel)
		defer delete(data)
		imp, ok, _ := quake.read_bsp_level(data, game)
		if !ok do return -1, -1
		defer levels.destroy_imported_level(&imp)
		s: scene.Scene
		defer scene.destroy(&s)
		s.sky = scene.Sky{}
		s.render_mode = mode
		res, aok, amsg := levels.add_imported_level(&s, nil, &imp)
		defer levels.destroy_import_result(&res)
		if amsg != "" do delete(amsg)
		if !aok do return -1, -1
		centre := quake.from_quake({32, 32, 0})
		s.camera = scene.Camera{target = centre, yaw = 0, pitch = 1.5, distance = 3, fov_y = 0.8}
		target := raster.target_make(32, 32)
		defer raster.target_destroy(&target)
		raster.draw(&target, &s)
		p := target.color[16 * 32 + 16]
		if tex, tok, _ := texture.texture_load(texture.resolve_mesh_group_image(&s.meshes[0], 0)); tok do picture = int(tex.pixels[0])
		return int((p >> 16) & 0xff), picture
}

@(test)
game_light_hides_the_editing_markers :: proc(t: ^testing.T) {
	frame :: proc(mode: scene.Render_Mode, marker: bool) -> [dynamic]u32 {
		s: scene.Scene
		defer scene.destroy(&s)
		s.sky = scene.Sky{}
		s.render_mode = mode
		if marker do scene.add_node(&s, "Start", scene.Player_Start{}, {0, 0, 0}, 0)
		s.camera = scene.Camera{target = {0, 0.5, 0}, yaw = 0, pitch = 0.2, distance = 4, fov_y = 0.8}
		target := raster.target_make(48, 36)
		defer raster.target_destroy(&target)
		raster.draw(&target, &s)
		out: [dynamic]u32
		append(&out, ..target.color)
		return out
	}
	empty := frame(.Artistic, false)
	working := frame(.Artistic, true)
	game := frame(.Game_Light, true)
	defer { delete(empty); delete(working); delete(game) }
	differs :: proc(a, b: []u32) -> int { n := 0; for v, i in a do if v != b[i] do n += 1; return n }
	testing.expect(t, differs(empty[:], working[:]) > 0, "the working view draws the player start")
	testing.expectf(t, differs(empty[:], game[:]) == 0, "game light draws no marker: %d pixels differ", differs(empty[:], game[:]))
}

@(test)
quake3_glowing_and_nolightmap_surfaces_keep_full_light :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	// The test level's two drawn surfaces have no lightmap and black vertex colours. A real
	// lightmap lump (so the level counts as lit), but no page for them.
	data := q3_test_bsp("")
	defer delete(data)
	out: [dynamic]u8
	defer delete(out)
	append(&out, ..data)
	page := make([]u8, 128 * 128 * 3)
	defer delete(page)
	for len(out) % 4 != 0 do append(&out, 0)
	quake.write_le32(out[:], 8 + 14 * 8, u32(len(out)))
	quake.write_le32(out[:], 12 + 14 * 8, u32(len(page)))
	append(&out, ..page)
	so := int(quake.read_le32(out[:], 8 + 13 * 8))
	for i in 0 ..< 3 do quake.write_le32(out[:], so + i * 104 + 28, 0xFFFFFFFF)   // lightmap -1
	// shader 2 ("textures/missing/not_here") is surfaceparm nolightmap
	sh := int(quake.read_le32(out[:], 8 + 1 * 8))
	quake.write_le32(out[:], sh + 2 * 72 + 64, 0x400)

	light_of :: proc(t: ^testing.T, data: []u8, game: string) -> map[string][3]u8 {
		got := make(map[string][3]u8)
		imp, ok, msg := quake3.read_bsp_level(data, game)
		if msg != "" do delete(msg)
		if !ok do return got
		defer levels.destroy_imported_level(&imp)
		meshes, names, _, _ := levels.build_imported_meshes(&imp)
		defer {
			for &m in meshes do scene.mesh_destroy(&m)
			delete(meshes)
			for n in names do delete(n)
			delete(names)
		}
		for &m in meshes do for f in m.faces {
			got[m.groups[f.group]] = light_at(&m, m.corners[f.first].light_uv)
		}
		return got
	}
	plain := light_of(t, out[:], "")
	defer delete(plain)
	testing.expectf(t, plain["textures/base_floor/skylight_spec"] == {0, 0, 0}, "a vertex-lit surface keeps its vertex colours: %v", plain["textures/base_floor/skylight_spec"])
	testing.expectf(t, plain["textures/missing/not_here"] == {128, 128, 128}, "a nolightmap surface is at full light: %v", plain["textures/missing/not_here"])

	// With the shader scripts: skylight_spec is a surface light, so it shows at full light too
	game := test_temp_path(t)
	baseq3 := strings.concatenate({game, "/baseq3"}, context.temp_allocator)
	_ = os.make_directory_all(baseq3)
	script := "textures/base_floor/skylight_spec\n{\n\tq3map_surfacelight 600\n}\n"
	pk3 := quake3.build_pk3([]quake3.Zip_Entry{{name = "scripts/test.shader", data = transmute([]u8)script}})
	defer delete(pk3)
	_ = os.write_entire_file(strings.concatenate({baseq3, "/pak9.pk3"}, context.temp_allocator), pk3)
	lit := light_of(t, out[:], game)
	defer delete(lit)
	testing.expectf(t, lit["textures/base_floor/skylight_spec"] == {128, 128, 128}, "a glowing surface without a lightmap is at full light: %v", lit["textures/base_floor/skylight_spec"])
}

@(test)
level_export_seal_sits_on_whole_units :: proc(t: ^testing.T) {
	// A floor 0.4 thick puts the seal's floor and ceiling at fractional heights unless snapped;
	// q3map2's sun does not pass such a sky ceiling (everything under it came out black)
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {20, 0.4, 20}}), {0, -0.2, 0}, mat)
	scene.add_node(&s, "Platform", scene.Shape(scene.Box{size = {4, 2, 4}}), {0, 1, -6}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	res := quake3.build_map(&lvl)
	defer delete(res.text)
	sky, fractional := 0, 0
	for line in strings.split_lines(res.text, context.temp_allocator) {
		face, ok := quake.read_map_face(strings.trim_space(line))
		if !ok || !strings.has_suffix(face.texture, "/sky") do continue
		sky += 1
		// each seal face is axis-aligned: its plane's distance must be a whole number
		n := linalg.normalize(linalg.cross(face.p2 - face.p1, face.p3 - face.p1))
		d := linalg.dot(n, face.p1)
		if abs(d - math.round(d)) > 1e-3 do fractional += 1
	}
	testing.expectf(t, sky == 36 && fractional == 0, "36 sky faces, all on whole units: %d faces, %d off", sky, fractional)
}

// A flat open level's sky ceiling was as low as a player is high: the player started stuck in it.
@(test)
level_export_open_sky_leaves_room_to_stand_and_jump :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {16, 0.5, 16}}), {0, -0.25, 0}, mat)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 3}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	res := quake2.build_map(&lvl)
	defer delete(res.text)
	ceiling := f32(1e9)
	for line in strings.split_lines(res.text, context.temp_allocator) {
		face, ok := quake.read_map_face(strings.trim_space(line))
		if !ok || !strings.has_suffix(face.texture, "/sky") do continue
		if face.p1.z == face.p2.z && face.p1.z == face.p3.z && face.p1.z > 0 do ceiling = min(ceiling, face.p1.z)
	}
	testing.expectf(t, ceiling >= 56 + 45 && ceiling < 1000, "the ceiling is %v over a floor at 0", ceiling)
}

// The mesh count and each group's opacity after importing `data` (game 1, 2 or 3).
@(private = "file")
imported_groups :: proc(data: []u8, game: int, game_dir := "") -> (meshes: int, opacity: map[string]f32) {
	opacity = make(map[string]f32)
	imp: levels.Imported_Level
	ok: bool
	msg: string
	switch game {
	case 1: imp, ok, msg = quake.read_bsp_level(data, game_dir)
	case 2: imp, ok, msg = quake2.read_bsp_level(data, game_dir)
	case: imp, ok, msg = quake3.read_bsp_level(data, game_dir)
	}
	if msg != "" do delete(msg)
	if !ok do return -1, opacity
	defer levels.destroy_imported_level(&imp)
	ms, names, _, _ := levels.build_imported_meshes(&imp)
	defer {
		for &m in ms do scene.mesh_destroy(&m)
		delete(ms)
		for n in names do delete(n)
		delete(names)
	}
	for m in ms do for g, gi in m.groups do opacity[g] = m.group_opacity[gi] if gi < len(m.group_opacity) else 0
	return len(ms), opacity
}

@(test)
trigger_brushes_are_not_drawn :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	light: [75]u8
	q1 := square_bsp(false, light[:25], trigger = true)
	defer delete(q1)
	n1, o1 := imported_groups(q1, 1)
	defer delete(o1)
	testing.expectf(t, n1 == 1, "Quake: the world only, no trigger_push model: %d meshes", n1)
	q2 := square_bsp(true, light[:], trigger = true)
	defer delete(q2)
	n2, o2 := imported_groups(q2, 2)
	defer delete(o2)
	testing.expectf(t, n2 == 1, "Quake II: the world only: %d meshes", n2)

	// Quake III: a second model, the same surfaces, owned by a trigger_teleport
	data := q3_test_bsp("", "{\n\"classname\" \"trigger_teleport\"\n\"model\" \"*1\"\n}\n")
	defer delete(data)
	out: [dynamic]u8
	defer delete(out)
	append(&out, ..data)
	mo, ml := int(quake.read_le32(out[:], 8 + 7 * 8)), int(quake.read_le32(out[:], 12 + 7 * 8))
	model := make([]u8, ml)
	defer delete(model)
	copy(model, out[mo:mo + ml])
	for len(out) % 4 != 0 do append(&out, 0)
	quake.write_le32(out[:], 8 + 7 * 8, u32(len(out)))
	quake.write_le32(out[:], 12 + 7 * 8, u32(2 * ml))
	append(&out, ..model)
	append(&out, ..model)
	n3, o3 := imported_groups(out[:], 3)
	defer delete(o3)
	testing.expectf(t, n3 == 1, "Quake III: the world only: %d meshes", n3)
}

@(test)
see_through_surfaces_keep_their_game_opacity :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	light: [75]u8
	for &v in light do v = 128
	// Quake II: trans33 a third opaque, trans66 two thirds; a plain face solid
	for c in ([3]struct{flags: u32, want: f32}{{0x10, 0.33}, {0x20, 0.66}, {0, 0}}) {
		data := square_bsp(true, light[:], surf_flags = c.flags)
		defer delete(data)
		_, op := imported_groups(data, 2)
		defer delete(op)
		testing.expectf(t, op["e1u1/floor"] == c.want, "Quake II flags %x: opacity %v, got %v", c.flags, c.want, op["e1u1/floor"])
	}

	// Quake III: a translucent shader (surfaceparm trans) is blended, by its alphaGen const once
	// the scripts are read
	data := q3_test_bsp("")
	defer delete(data)
	out: [dynamic]u8
	defer delete(out)
	append(&out, ..data)
	sh := int(quake.read_le32(out[:], 8 + 1 * 8))
	quake.write_le32(out[:], sh + 2 * 72 + 68, 0x20000001)   // not_here: solid | translucent
	_, plain := imported_groups(out[:], 3)
	defer delete(plain)
	testing.expectf(t, plain["textures/missing/not_here"] == 0.5 && plain["textures/base_floor/skylight_spec"] == 0, "translucent without scripts: half, others solid: %v", plain)
	game := test_temp_path(t)
	baseq3 := strings.concatenate({game, "/baseq3"}, context.temp_allocator)
	_ = os.make_directory_all(baseq3)
	script := "textures/missing/not_here\n{\n\tsurfaceparm trans\n\t{\n\t\tmap textures/missing/not_here.tga\n\t\tblendFunc blend\n\t\talphaGen const 0.3\n\t}\n}\n"
	pk3 := quake3.build_pk3([]quake3.Zip_Entry{{name = "scripts/test.shader", data = transmute([]u8)script}})
	defer delete(pk3)
	_ = os.write_entire_file(strings.concatenate({baseq3, "/pak9.pk3"}, context.temp_allocator), pk3)
	_, scripted := imported_groups(out[:], 3, game)
	defer delete(scripted)
	testing.expectf(t, abs(scripted["textures/missing/not_here"] - 0.3) < 1e-4, "its alphaGen const: %v", scripted["textures/missing/not_here"])

	// Drawn in Game light, a third-opaque square shows the sky through it; saved and read back
	// it keeps its opacity
	draw :: proc(flags: u32) -> (red: int, opacity: f32) {
		light: [75]u8
		for &v in light do v = 128
		data := square_bsp(true, light[:], surf_flags = flags)
		defer delete(data)
		imp, ok, _ := quake2.read_bsp_level(data, "")
		if !ok do return -1, -1
		defer levels.destroy_imported_level(&imp)
		s: scene.Scene
		defer scene.destroy(&s)
		s.sky = scene.Sky{top = {0, 0, 0}, horizon = {0, 0, 0}}
		s.render_mode = .Game_Light
		res, aok, amsg := levels.add_imported_level(&s, nil, &imp)
		defer levels.destroy_import_result(&res)
		if amsg != "" do delete(amsg)
		if !aok do return -1, -1
		s.camera = scene.Camera{target = quake.from_quake({32, 32, 0}), yaw = 0, pitch = 1.5, distance = 3, fov_y = 0.8}
		target := raster.target_make(32, 32)
		defer raster.target_destroy(&target)
		raster.draw(&target, &s)
		bytes, _, _ := meshio.write_glb(s.meshes[0])
		defer delete(bytes)
		back, rok, _ := meshio.read_gltf_bytes(bytes, "")
		defer scene.mesh_destroy(&back)
		if rok && len(back.group_opacity) > 0 do opacity = back.group_opacity[0]
		return int((target.color[16 * 32 + 16] >> 16) & 0xff), opacity
	}
	solid, _ := draw(0)
	glass, saved := draw(0x10)
	testing.expectf(t, solid > 0 && glass > 0 && glass < solid, "the see-through square is darker over a black sky: %d vs solid %d", glass, solid)
	testing.expectf(t, abs(saved - 0.33) < 1e-4, "the opacity is saved in the .glb: %v", saved)
}

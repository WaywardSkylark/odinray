// SPDX-License-Identifier: GPL-2.0-or-later
// Game light: imported compiled levels keep the light baked into them (Quake III lightmap pages,
// Quake and Quake II face samples), save it with the mesh, and the view can draw it.
package tests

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
square_bsp :: proc(q2: bool, light: []u8, style: u8 = 0) -> []u8 {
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

	ents := "{\n\"classname\" \"worldspawn\"\n}\n"
	verts, edges, surfedges, texinfo, faces, models, textures: [dynamic]u8
	defer { delete(verts); delete(edges); delete(surfedges); delete(texinfo); delete(faces); delete(models); delete(textures) }
	// (clockwise seen from above, as BSPs keep a face's front)
	for p in ([4][3]f32{{0, 0, 0}, {0, 64, 0}, {64, 64, 0}, {64, 0, 0}}) do for c in p do f32le(&verts, c)
	for e in ([5][2]u16{{0, 0}, {0, 1}, {1, 2}, {2, 3}, {3, 0}}) do for v in e do le16(&edges, v)
	for k in 1 ..= 4 do le32(&surfedges, u32(k))
	for v in ([8]f32{1, 0, 0, 0, 0, 1, 0, 0}) do f32le(&texinfo, v)
	if q2 {
		le32(&texinfo, 0); le32(&texinfo, 0)   // flags, value
		name := "e1u1/floor"
		for k in 0 ..< 32 do append(&texinfo, name[k] if k < len(name) else 0)
		le32(&texinfo, 0xFFFFFFFF)   // next frame
	} else {
		le32(&texinfo, 0); le32(&texinfo, 0)   // miptex 0, flags
		le32(&textures, 1); le32(&textures, 8)
		name := "floor"
		for k in 0 ..< 16 do append(&textures, name[k] if k < len(name) else 0)
		le32(&textures, 64); le32(&textures, 64)
		for _ in 0 ..< 4 do le32(&textures, 0)
	}
	le16(&faces, 0); le16(&faces, 0); le32(&faces, 0); le16(&faces, 4); le16(&faces, 0)
	append(&faces, style, 255, 255, 255)
	le32(&faces, 0)   // lightofs
	if q2 {
		for _ in 0 ..< 9 do f32le(&models, 0)   // mins, maxs, origin
		le32(&models, 0); le32(&models, 0); le32(&models, 1)   // headnode, first face, face count
	} else {
		for _ in 0 ..< 9 do f32le(&models, 0)
		for _ in 0 ..< 4 do le32(&models, 0)   // headnodes
		le32(&models, 0); le32(&models, 0); le32(&models, 1)   // visleafs, first face, face count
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
	// and each drawvert's lightmap UV at its sample's centre.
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
		for v, k in ([4]u32{4, 8, 2, 2}) do quake.write_le32(out[:], s + 32 + k * 4, v)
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
	draw_level :: proc(t: ^testing.T, value: u8, mode: scene.Render_Mode) -> (r: int, picture: int) {
		light: [25]u8
		for &v in light do v = value
		data := square_bsp(false, light[:])
		defer delete(data)
		imp, ok, _ := quake.read_bsp_level(data, "")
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
	full, picture := draw_level(t, 128, .Game_Light)
	quarter, _ := draw_level(t, 32, .Game_Light)
	plain, _ := draw_level(t, 32, .Artistic)
	// light 128 under x2 shows the picture as it is
	testing.expectf(t, abs(full - picture) <= 4, "full light shows the texture as it is: %d, want %d", full, picture)
	testing.expectf(t, full > 0 && quarter > 0, "both drawn: %d, %d", full, quarter)
	testing.expectf(t, abs(quarter * 4 - full) <= 20, "light 32 is a quarter of light 128 in game light: %d vs %d", quarter, full)
	testing.expectf(t, plain != quarter, "the usual preview ignores the baked light: %d vs %d", plain, quarter)
}

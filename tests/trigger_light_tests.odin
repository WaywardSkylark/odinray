// SPDX-License-Identifier: GPL-2.0-or-later
// Quake III jump pad and teleporter triggers use an invisible trigger shader rather than a
// material, so they are never drawn, lit or solid; and a level with them keeps its world lit
// with valid lightmap references.
package tests

import "core:os"
import "core:strings"
import "core:testing"
import "src:levels"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:scene"
import "src:scenefile"

// The scene the fault was found with: a floor, a platform, glass, and a jump pad and teleporter
// whose landing and destination are on the platform.
@(private = "file")
TRIGGER_LIGHT_SCENE :: `odinray scene 1
camera target 0 1 -2 yaw 0.5 pitch 0.4 distance 16 fov 50
sky top 0.35 0.55 0.9 horizon 0.8 0.87 0.95
level game q3 bake off
light sun dir 0.36 0.7 0.5 color 1 0.97 0.9
material color 0.6 0.6 0.58 roughness 0.9 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.9 0.5 0.2 roughness 0.8 metal 0 ior 0 transmission 0 emission 0 0 0
material color 0.9 0.97 1 roughness 0.02 metal 0 ior 1.5 transmission 1 emission 0 0 0
node "Floor" box size 20 0.4 20
  position 0 -0.2 0
  material 0
node "Platform" box size 4 2 4
  position 0 1 -6
  material 1
node "Glass" box size 3 2.5 0.2
  position 5 1.25 -2
  material 2
node "Start" player_start
  position 0 0.75 6
  rotation 0 0.70710677 0 0.70710677
  scale 1 1 1
  material 0
node "Jump pad" jump_pad
  target 6
  position 0 0 1
  rotation 0 0 0 1
  scale 1 1 1
  material 0
node "Landing" arrival
  position 0 2.75 -6
  rotation 0 0 0 1
  scale 1 1 1
  material 0
node "Teleporter" teleporter
  target 8
  position -5 0 3
  rotation 0 0 0 1
  scale 1 1 1
  material 0
node "Destination" arrival
  position 0 2.75 -7
  rotation 0 0.70710677 0 0.70710677
  scale 1 1 1
  material 0
`

@(private = "file")
trigger_light_level :: proc(t: ^testing.T, s: ^scene.Scene) -> (lvl: levels.Level, ok: bool) {
	read_ok, msg := scenefile.read(TRIGGER_LIGHT_SCENE, s)
	testing.expectf(t, read_ok, "the scene reads: %s", msg)
	if !read_ok do return {}, false
	return levels.describe_scene(s), true
}

@(test)
q3_triggers_use_an_invisible_trigger_shader :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	lvl, ok := trigger_light_level(t, &s)
	if !ok do return
	defer levels.destroy_level(&lvl)
	testing.expect(t, len(lvl.jumps) == 1 && len(lvl.teleports) == 1, "the level has a jump pad and a teleporter")

	q3 := quake3.build_map(&lvl)
	defer delete(q3.text)
	testing.expect(t, strings.contains(q3.text, "/trigger "), "q3: the triggers use the trigger shader")
	q3_rest := q3.text
	for line in strings.split_lines_iterator(&q3_rest) {
		if strings.contains(line, "/trigger ") do testing.expect(t, !strings.contains(line, "/mat"), "q3: a trigger face names no material")
	}
	push_at := strings.index(q3.text, "trigger_push")
	push_end := strings.index(q3.text[push_at:], "\n}\n")
	testing.expect(t, push_at >= 0 && push_end > 0 && !strings.contains(q3.text[push_at:][:push_end], "/mat"), "q3: the jump pad's brush is the trigger shader only")
	shader := quake3.build_shader(&lvl)
	defer delete(shader)
	at := strings.index(shader, "/trigger\n{")
	testing.expect(t, at >= 0, "q3: the shader script has the trigger shader")
	if at >= 0 {
		body := shader[at:][:strings.index(shader[at:], "}")]
		for parm in ([4]string{"nodraw", "nolightmap", "nonsolid", "trigger"}) {
			testing.expectf(t, strings.contains(body, strings.concatenate({"surfaceparm ", parm}, context.temp_allocator)), "q3: the trigger shader is %s", parm)
		}
	}

}

// With q3map2 present: compile the level and check the world is lit and every surface's
// lightmap reference is valid, and the triggers draw nothing.
@(test)
q3_level_with_triggers_keeps_its_world_lit :: proc(t: ^testing.T) {
	if quake.find_q3map2_bin() == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	lvl, ok := trigger_light_level(t, &s)
	if !ok do return
	defer levels.destroy_level(&lvl)
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-trigger-light"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out := strings.concatenate({root, "/pads.bsp"}, context.temp_allocator)
	exported, msg := quake3.export_level(&lvl, out, "")
	testing.expectf(t, exported, "the level compiles: %s", msg)
	if msg != "" do delete(msg)
	if !exported do return
	data, rerr := os.read_entire_file(out, context.allocator)
	testing.expect(t, rerr == nil, "the BSP is written")
	if rerr != nil do return
	defer delete(data)
	_, lumps, header_ok := quake3.read_bsp_header(data)
	testing.expect(t, header_ok, "the BSP header reads")
	if !header_ok do return
	lump :: proc(data: []u8, l: quake3.BSP_Lump) -> []u8 { return data[l.offset:][:l.length] }
	pages := lumps[quake3.LIGHTMAP_LUMP].length / (128 * 128 * 3)
	surfaces, verts := lump(data, lumps[13]), lump(data, lumps[10])
	for i in 0 ..< len(surfaces) / 104 {
		at := i * 104
		first, count := int(quake.read_le32(surfaces, at + 12)), int(quake.read_le32(surfaces, at + 16))
		page := int(i32(quake.read_le32(surfaces, at + 28)))
		testing.expectf(t, page < pages, "surface %d's lightmap %d is one of the %d pages", i, page, pages)
		if page < 0 do continue
		for v in first ..< first + count {
			u := transmute(f32)quake.read_le32(verts, v * 44 + 20)
			w := transmute(f32)quake.read_le32(verts, v * 44 + 24)
			testing.expectf(t, u >= 0 && u <= 1 && w >= 0 && w <= 1, "surface %d's lightmap coordinates are on its page", i)
		}
	}
	models := lump(data, lumps[7])
	testing.expect(t, len(models) / 40 == 3, "the world and the two triggers are models")
	for m in 1 ..< len(models) / 40 {
		testing.expectf(t, quake.read_le32(models, m * 40 + 28) == 0, "trigger model %d draws no faces", m)
	}
	// The floor's top, where nothing stands between it and the sun's sky, is lit: read at each
	// of its vertices' lightmap coordinates (q3map2 folds an evenly lit face to one texel).
	page_data := lump(data, lumps[quake3.LIGHTMAP_LUMP])
	floor, lit := 0, 0
	for i in 0 ..< len(surfaces) / 104 {
		at := i * 104
		first, count := int(quake.read_le32(surfaces, at + 12)), int(quake.read_le32(surfaces, at + 16))
		page := int(i32(quake.read_le32(surfaces, at + 28)))
		if page < 0 || page >= pages || count == 0 do continue
		// a drawVert: position at 0, lightmap coordinates at 20, normal at 28 (floats)
		if quake.read_f32(verts, first * 44 + 36) < 0.9 || abs(quake.read_f32(verts, first * 44 + 8)) > 1 do continue   // the floor's top: up, at height 0
		for k in first ..< first + count {
			s_, t_ := quake.read_f32(verts, k * 44 + 20), quake.read_f32(verts, k * 44 + 24)
			x, y := clamp(int(s_ * 128), 0, 127), clamp(int(t_ * 128), 0, 127)
			p := (page * 128 * 128 + y * 128 + x) * 3
			floor += 1
			if int(page_data[p]) + int(page_data[p + 1]) + int(page_data[p + 2]) > 60 do lit += 1
		}
	}
	testing.expectf(t, floor >= 4 && lit * 10 >= floor * 8, "the floor is lit: %d of %d vertices", lit, floor)
}

// The mean light of the floor's top (faces up at height 0) in a Quake (version 29) or Quake II
// (IBSP 38) level: its lightmap bytes, grey in Quake and RGB in Quake II.
@(private = "file")
q12_floor_light :: proc(data: []u8, q2: bool) -> (mean: f32, ok: bool) {
	base := 8 if q2 else 4
	lump :: proc(data: []u8, base, i: int) -> []u8 {
		off, n := int(quake.read_le32(data, base + i * 8)), int(quake.read_le32(data, base + i * 8 + 4))
		return data[off:][:n]
	}
	planes, faces, light := lump(data, base, 1), lump(data, base, 6 if q2 else 7), lump(data, base, 7 if q2 else 8)
	sum, count := 0, 0
	for k in 0 ..< len(faces) / 20 {
		at := k * 20
		plane, side := int(u16(faces[at]) | u16(faces[at + 1]) << 8), faces[at + 2]
		ofs := int(i32(quake.read_le32(faces, at + 16)))
		nz, dist := quake.read_f32(planes, plane * 20 + 8), quake.read_f32(planes, plane * 20 + 12)
		if side != 0 do nz, dist = -nz, -dist
		if nz < 0.99 || abs(dist) > 1 || ofs < 0 do continue
		for b in light[ofs:][:min(48 if q2 else 16, len(light) - ofs)] do sum += int(b)
		count += min(48 if q2 else 16, len(light) - ofs)
	}
	if count == 0 do return 0, false
	return f32(sum) / f32(count), true
}

// With the map compilers present: the same sun lights the floor about as brightly in Quake II
// as in Quake, as both games' engines show a lightmap byte alike. light's Quake II defaults
// baked it twice as bright, and the level looked blown out.
@(test)
q2_level_is_lit_like_quake :: proc(t: ^testing.T) {
	if quake.find_tools_bin() == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	lvl, ok := trigger_light_level(t, &s)
	if !ok do return
	defer levels.destroy_level(&lvl)
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-q2-light"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	means: [2]f32
	for q2 in ([2]bool{false, true}) {
		out := strings.concatenate({root, "/q2.bsp" if q2 else "/q1.bsp"}, context.temp_allocator)
		exported: bool
		msg: string
		if q2 do exported, msg = quake2.export_level(&lvl, out, "")
		else do exported, msg = quake.export_level(&lvl, out, "")
		testing.expectf(t, exported, "the level compiles: %s", msg)
		if msg != "" do delete(msg)
		if !exported do return
		data, rerr := os.read_entire_file(out, context.temp_allocator)
		if rerr != nil do return
		mean, found := q12_floor_light(data, q2)
		testing.expectf(t, found, "the floor has a lightmap (q2 %v)", q2)
		means[int(q2)] = mean
	}
	testing.expectf(t, means[1] > means[0] * 0.75 && means[1] < means[0] * 1.33, "floor light: Quake %.0f, Quake II %.0f", means[0], means[1])
	testing.expectf(t, means[1] < 160, "Quake II sunlit floor is not blown out: %.0f", means[1])
}

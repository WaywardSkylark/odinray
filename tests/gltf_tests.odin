// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"
import "src:meshio"
import "src:scene"

@(private)
GLTF_B64 :: "AAAAAAAAAAAAAAAAAACAPwAAAAAAAAAAAAAAAAAAgD8AAAAAAAABAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgD8AAAAAAACAPwAAAAA="

@(private)
GLTF_HAND_JSON :: `{
 "asset":{"version":"2.0"},
 "scene":0,
 "scenes":[{"nodes":[0]}],
 "nodes":[{"name":"Tri","mesh":0,"translation":[10,0,0]}],
 "meshes":[{"name":"Tri","primitives":[{"attributes":{"POSITION":0},"indices":1,"targets":[{"POSITION":2}]}],"extras":{"targetNames":["open"]}}],
 "accessors":[
  {"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},
  {"bufferView":1,"componentType":5123,"count":3,"type":"SCALAR"},
  {"bufferView":2,"componentType":5126,"count":3,"type":"VEC3"}
 ],
 "bufferViews":[
  {"buffer":0,"byteOffset":0,"byteLength":36},
  {"buffer":0,"byteOffset":36,"byteLength":6},
  {"buffer":0,"byteOffset":44,"byteLength":36}
 ],
 "buffers":[{"byteLength":80,"uri":"data:application/octet-stream;base64,` + GLTF_B64 + `"}]
}`

@(private)
gltf_volume :: proc(m: scene.Mesh, pos: []scene.Vec3) -> f32 {
	v: f32
	for f in m.faces {
		a := pos[m.corners[f.first].vertex]
		for k in 1 ..< f.count - 1 {
			b := pos[m.corners[f.first + k].vertex]
			c := pos[m.corners[f.first + k + 1].vertex]
			v += linalg.dot(a, linalg.cross(b, c)) / 6
		}
	}
	return v
}

@(private)
gltf_put_u32 :: proc(buf: ^[dynamic]u8, v: u32) {
	append(buf, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))
}

@(private)
gltf_make_glb :: proc(json_text: string, bin: []u8) -> []u8 {
	json_len := len(json_text)
	for json_len % 4 != 0 do json_len += 1
	bin_len := len(bin)
	for bin_len % 4 != 0 do bin_len += 1
	out: [dynamic]u8
	gltf_put_u32(&out, 0x46546C67)
	gltf_put_u32(&out, 2)
	gltf_put_u32(&out, u32(12 + 8 + json_len + 8 + bin_len))
	gltf_put_u32(&out, u32(json_len))
	gltf_put_u32(&out, 0x4E4F534A)
	for i in 0 ..< json_len do append(&out, json_text[i] if i < len(json_text) else u8(' '))
	gltf_put_u32(&out, u32(bin_len))
	gltf_put_u32(&out, 0x004E4942)
	for i in 0 ..< bin_len do append(&out, bin[i] if i < len(bin) else 0)
	return out[:]
}

@(test)
gltf_round_trip_keeps_groups_frames_names_and_uvs :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	for g in m.groups do delete(g)
	clear(&m.groups)
	append(&m.groups, strings.clone("A"), strings.clone("B"))
	for &f, fi in m.faces do f.group = u16(fi % 2)
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p * 1.5)
	append(&m.frames, moved)
	append(&m.frame_names, strings.clone("still"), strings.clone("grown"))

	bytes, ok, message := meshio.write_glb(m)
	defer delete(bytes)
	testing.expectf(t, ok, "writes glb: %s", message)
	if !ok do return
	back, rok, rmessage := meshio.read_gltf_bytes(bytes, "")
	defer scene.mesh_destroy(&back)
	testing.expectf(t, rok, "reads glb: %s", rmessage)
	if !rok do return
	testing.expectf(t, len(back.faces) == 12, "six quads export as twelve triangles, got %d", len(back.faces))
	for f in back.faces do testing.expect(t, f.count == 3, "every imported face is a triangle")
	testing.expectf(t, abs(gltf_volume(back, back.positions[:]) - 8) < 1e-3, "frame 0 volume %v", gltf_volume(back, back.positions[:]))
	testing.expectf(t, len(back.frames) == 1 && len(back.frames[0]) == len(back.positions), "one morph frame with every point")
	if len(back.frames) == 1 do testing.expectf(t, abs(gltf_volume(back, back.frames[0][:]) - 27) < 1e-3, "morph frame volume %v", gltf_volume(back, back.frames[0][:]))
	testing.expect(t, len(back.frame_names) == 2 && back.frame_names[1] == "grown", "morph target name becomes the frame name")
	testing.expectf(t, len(back.groups) == 2 && back.groups[0] == "A" && back.groups[1] == "B", "group names kept: %v", back.groups)
	has_uv := false
	for c in back.corners do if c.uv != {} do has_uv = true
	testing.expect(t, has_uv, "texture positions kept")
}

@(test)
gltf_reads_a_hand_written_base64_gltf_with_a_morph_target :: proc(t: ^testing.T) {
	text := GLTF_HAND_JSON
	back, ok, message := meshio.read_gltf_bytes(transmute([]u8)text, "")
	defer scene.mesh_destroy(&back)
	testing.expectf(t, ok, "base64 gltf loads: %s", message)
	if !ok do return
	testing.expect(t, len(back.positions) == 3 && len(back.faces) == 1, "one triangle")
	testing.expectf(t, linalg.length(back.positions[0] - scene.Vec3{10, 0, 0}) < 1e-4, "node translation baked in: %v", back.positions[0])
	testing.expectf(t, linalg.length(back.positions[1] - scene.Vec3{11, 0, 0}) < 1e-4, "second point: %v", back.positions[1])
	testing.expect(t, len(back.frames) == 1 && len(back.frames[0]) == 3, "morph target becomes one frame")
	testing.expectf(t, linalg.length(back.frames[0][2] - scene.Vec3{10, 2, 0}) < 1e-4, "morph delta added to base: %v", back.frames[0][2])
	testing.expect(t, len(back.frame_names) == 2 && back.frame_names[1] == "open", "target name kept")
	testing.expect(t, len(back.groups) == 1 && back.groups[0] == "Tri", "mesh name becomes group")
}

@(test)
gltf_reads_a_hand_written_glb :: proc(t: ^testing.T) {
	body := `{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0,"name":"Hand"}],"meshes":[{"name":"Hand","primitives":[{"attributes":{"POSITION":0}}]}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36}],"buffers":[{"byteLength":36}]}`
	bin: [dynamic]u8
	bin.allocator = context.temp_allocator
	for v in ([9]f32{0,0,0, 2,0,0, 0,3,0}) do gltf_put_u32(&bin, transmute(u32)v)
	bytes := gltf_make_glb(body, bin[:])
	defer delete(bytes)
	back, ok, message := meshio.read_gltf_bytes(bytes, "")
	defer scene.mesh_destroy(&back)
	testing.expectf(t, ok, "hand-written glb loads: %s", message)
	if !ok do return
	testing.expect(t, len(back.positions) == 3 && len(back.faces) == 1, "one triangle came out")
	testing.expectf(t, linalg.length(back.positions[1] - scene.Vec3{2, 0, 0}) < 1e-4, "second point: %v", back.positions[1])
	testing.expect(t, len(back.groups) == 1 && back.groups[0] == "Hand", "mesh name kept")
}

@(test)
gltf_reads_and_writes_files_by_extension :: proc(t: ^testing.T) {
	dir := test_temp_path(t)
	glb_path := strings.concatenate({dir, "/odinray-gltf-test.glb"}, context.temp_allocator)
	gltf_path := strings.concatenate({dir, "/odinray-gltf-embedded.gltf"}, context.temp_allocator)
	bin_path := strings.concatenate({dir, "/odinray gltf side.bin"}, context.temp_allocator)
	side_path := strings.concatenate({dir, "/odinray-gltf-side.gltf"}, context.temp_allocator)
	defer os.remove(glb_path)
	defer os.remove(gltf_path)
	defer os.remove(bin_path)
	defer os.remove(side_path)

	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	testing.expect(t, meshio.save_mesh(glb_path, m), "save_mesh writes .glb")
	back, ok, message := meshio.load_mesh(glb_path)
	defer scene.mesh_destroy(&back)
	testing.expectf(t, ok && len(back.faces) == 12, "load_mesh reads .glb: %s", message)
	testing.expect(t, meshio.save_mesh(gltf_path, m), "save_mesh writes .gltf")
	back2, ok2, message2 := meshio.load_mesh(gltf_path)
	defer scene.mesh_destroy(&back2)
	testing.expectf(t, ok2 && len(back2.faces) == 12, "load_mesh reads embedded .gltf: %s", message2)

	// A side .bin file next to a .gltf.
	bin := make([dynamic]u8, context.temp_allocator)
	for x in ([9]f32{0, 0, 0, 1, 0, 0, 0, 1, 0}) do gltf_put_u32(&bin, transmute(u32)x)
	testing.expect(t, os.write_entire_file(bin_path, bin[:]) == nil, "side bin written")
	side_json := `{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0,"name":"Side"}],"meshes":[{"name":"Side","primitives":[{"attributes":{"POSITION":0}}]}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36}],"buffers":[{"byteLength":36,"uri":"odinray%20gltf%20side.bin"}]}`
	testing.expect(t, os.write_entire_file(side_path, transmute([]u8)side_json) == nil, "side gltf written")
	back3, ok3, message3 := meshio.load_mesh(side_path)
	defer scene.mesh_destroy(&back3)
	testing.expectf(t, ok3 && len(back3.faces) == 1 && len(back3.positions) == 3, "load_mesh reads gltf with side bin: %s", message3)
}

@(test)
gltf_refuses_bad_buffers_modes_and_truncated_files :: proc(t: ^testing.T) {
	// Hand-written GLB file.
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	bytes, ok, message := meshio.write_glb(m)
	defer delete(bytes)
	testing.expectf(t, ok, "writes glb: %s", message)
	testing.expect(t, len(bytes) > 20, "glb has a header")
	step := max(1, len(bytes) / 60)
	for cut := 0; cut < len(bytes); cut += step {
		part, rok, rmessage := meshio.read_gltf_bytes(bytes[:cut], "")
		testing.expectf(t, !rok && rmessage != "", "truncated glb at %d bytes is refused", cut)
		scene.mesh_destroy(&part)
	}
	// Bad buffer length and wrong primitive mode.
	bad_uri, _ := strings.replace_all(GLTF_HAND_JSON, `"byteLength":80`, `"byteLength":8000`, context.temp_allocator)
	part, rok, rmessage := meshio.read_gltf_bytes(transmute([]u8)bad_uri, "")
	testing.expect(t, !rok && rmessage != "", "a short buffer is refused")
	scene.mesh_destroy(&part)
	bad_mode, _ := strings.replace_all(GLTF_HAND_JSON, `"attributes":{"POSITION":0}`, `"mode":1,"attributes":{"POSITION":0}`, context.temp_allocator)
	part, rok, rmessage = meshio.read_gltf_bytes(transmute([]u8)bad_mode, "")
	testing.expect(t, !rok && strings.contains(rmessage, "triangle"), "a non-triangle primitive is refused plainly: %s", rmessage)
	scene.mesh_destroy(&part)
	part, rok, rmessage = meshio.read_gltf_bytes(transmute([]u8)string("{not json"), "")
	testing.expect(t, !rok && rmessage != "", "bad JSON is refused")
	scene.mesh_destroy(&part)
	// Mutate the JSON chunk to overflow an accessor and a GLB header.
	for i in 0 ..< len(bytes) {
		mut := make([]u8, len(bytes))
		copy(mut, bytes)
		mut[i] ~= 0x40
		part2, mok, _ := meshio.read_gltf_bytes(mut, "")
		scene.mesh_destroy(&part2)
		if mok {
			// A few flips land in unused padding or float bits and can still parse; just ensure no crash.
		}
		delete(mut)
	}
}


@(test)
gltf_smooth_flags_survive_import_export_import :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	for &f, fi in m.faces do f.smooth = fi != 0   // one flat face, five smooth faces
	first, ok, message := meshio.write_glb(m)
	defer delete(first)
	testing.expectf(t, ok, "first export: %s", message)
	if !ok do return
	// NORMAL must be in the exported JSON.
	json_len := int(u32(first[12]) | u32(first[13]) << 8 | u32(first[14]) << 16 | u32(first[15]) << 24)
	testing.expect(t, strings.contains(string(first[20:20 + json_len]), "\"NORMAL\""), "NORMAL attribute exported")

	back, rok, rmessage := meshio.read_gltf_bytes(first, "")
	defer scene.mesh_destroy(&back)
	testing.expectf(t, rok, "first import: %s", rmessage)
	if !rok do return
	smooth_count := 0
	for f in back.faces do if f.smooth do smooth_count += 1
	testing.expectf(t, smooth_count == 10 && len(back.faces) == 12, "mixed smooth flags kept: %d of %d smooth", smooth_count, len(back.faces))
	testing.expectf(t, len(back.positions) == 8, "the box keeps its points, got %d", len(back.positions))
	// In the file smooth and flat faces have vertices of their own: a reader that doesn't know _POINT sees them.
	plain := strings.clone(string(first), context.temp_allocator)
	at := strings.index(plain, "\"_POINT\"")
	if testing.expect(t, at > 0, "the file names each vertex's point") {
		copy((transmute([]u8)plain)[at:], "\"_OTHER\"")
		split, sok2, _ := meshio.read_gltf_bytes(transmute([]u8)plain, "")
		defer scene.mesh_destroy(&split)
		testing.expectf(t, sok2 && len(split.positions) > 8, "smooth and flat faces use split vertices: %d", len(split.positions))
	}

	second, sok, smessage := meshio.write_glb(back)
	defer delete(second)
	testing.expectf(t, sok, "second export: %s", smessage)
	if !sok do return
	back2, rok2, rmessage2 := meshio.read_gltf_bytes(second, "")
	defer scene.mesh_destroy(&back2)
	testing.expectf(t, rok2, "second import: %s", rmessage2)
	if !rok2 do return
	smooth2 := 0
	for f in back2.faces do if f.smooth do smooth2 += 1
	testing.expectf(t, smooth2 == 10 && len(back2.faces) == 12, "flags survive a second cycle: %d of %d smooth", smooth2, len(back2.faces))
}

@(test)
gltf_says_how_metal_every_material_is :: proc(t: ^testing.T) {
	box := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&box)
	bare, ok, _ := meshio.write_glb(box)   // nothing known of its material
	defer delete(bare)
	testing.expect(t, ok && strings.contains(string(bare), `"metallicFactor":0,`) && strings.contains(string(bare), `"material":0`), "not metal, when nobody said so")
	bytes, wok, _ := meshio.write_glb(box, scene.Vec3{1, 0, 0}, &meshio.Nodes_Bake{metal = 0.75, roughness = 0.25})
	defer delete(bytes)
	testing.expect(t, wok && strings.contains(string(bytes), `"metallicFactor":0.75,"roughnessFactor":0.25,"baseColorFactor":[1,0,0,1]`), "a plain material's own values")
}

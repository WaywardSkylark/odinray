// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:encoding/base64"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake3"
import "src:levels"
import "src:meshio"
import "src:scene"

@(private)
reader_limits_q3_bsp :: proc(huge_verts: bool) -> []u8 {
	data := q3_test_bsp()
	surface_off := int(quake.read_le32(data, 8 + 13 * 8))
	quake.write_le32(data, surface_off + 28, 0xFFFFFFFF) // lightmap page -1, not fullbright
	if huge_verts do quake.write_le32(data, surface_off + 16, 0x7FFFFFFF)
	drawvert_off := int(quake.read_le32(data, 8 + 10 * 8))
	for i in 0 ..< 4 do for k in 0 ..< 3 do data[drawvert_off + i * 44 + 40 + k] = 100
	return data
}

@(test)
q3_vertex_lit_surface_vertex_range_is_clamped :: proc(t: ^testing.T) {
	valid := reader_limits_q3_bsp(false)
	defer delete(valid)
	vimp, vok, vmsg := quake3.read_bsp_level(valid, "")
	testing.expectf(t, vok, "valid vertex-lit surface reads: %s", vmsg)
	if vmsg != "" do delete(vmsg)
	if vok {
		defer levels.destroy_imported_level(&vimp)
		if len(vimp.models) == 1 {
			testing.expectf(t, len(vimp.models[0].faces) == 4, "valid small surface keeps its faces, got %d", len(vimp.models[0].faces))
			pix := vimp.models[0].lightmap.pixels
			testing.expectf(t, len(pix) >= 3 && pix[0] == 100 && pix[1] == 100 && pix[2] == 100, "vertex colours average to 100")
		} else {
			testing.expectf(t, len(vimp.models) == 1, "one model imported, got %d", len(vimp.models))
		}
	}

	huge := reader_limits_q3_bsp(true)
	defer delete(huge)
	himp, hok, hmsg := quake3.read_bsp_level(huge, "")
	testing.expectf(t, hok, "huge vertex count surface returns: %s", hmsg)
	if hmsg != "" do delete(hmsg)
	if hok {
		defer levels.destroy_imported_level(&himp)
		if len(himp.models) == 1 {
			testing.expectf(t, len(himp.models[0].faces) == 2, "huge vertex count surface is ignored for faces, got %d", len(himp.models[0].faces))
		} else {
			testing.expectf(t, len(himp.models) == 1, "one model imported, got %d", len(himp.models))
		}
	}
}

@(private)
reader_limits_gltf_morph_json :: proc(vertex_count, target_count: int) -> []u8 {
	zeros := make([]u8, vertex_count * 12, context.temp_allocator)
	b64, _ := base64.encode(zeros, base64.ENC_TABLE, context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0},"targets":[`)
	for i in 0 ..< target_count {
		if i > 0 do strings.write_byte(&b, ',')
		strings.write_string(&b, `{}`)
	}
	strings.write_string(&b, `]}]}],"accessors":[{"bufferView":0,"componentType":5126,"count":`)
	strings.write_int(&b, vertex_count)
	strings.write_string(&b, `,"type":"VEC3"}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":`)
	strings.write_int(&b, vertex_count * 12)
	strings.write_string(&b, `}],"buffers":[{"byteLength":`)
	strings.write_int(&b, vertex_count * 12)
	strings.write_string(&b, `,"uri":"data:application/octet-stream;base64,`)
	strings.write_string(&b, string(b64))
	strings.write_string(&b, `"}]}`)
	return transmute([]u8)strings.to_string(b)
}

@(test)
gltf_morph_target_frame_and_point_caps :: proc(t: ^testing.T) {
	modest := reader_limits_gltf_morph_json(3, 2)
	back, ok, msg := meshio.read_gltf_bytes(modest, "")
	defer scene.mesh_destroy(&back)
	testing.expectf(t, ok, "modest morph targets load: %s", msg)
	if ok {
		testing.expectf(t, len(back.frames) == 2 && len(back.frames[0]) == 3 && len(back.frames[1]) == 3, "two small morph frames")
		testing.expectf(t, len(back.positions) == 3 && len(back.faces) == 1, "base mesh loads with morphs")
	}

	many := reader_limits_gltf_morph_json(3, 513)
	bad, bok, bmsg := meshio.read_gltf_bytes(many, "")
	defer scene.mesh_destroy(&bad)
	testing.expectf(t, !bok && strings.contains(bmsg, "too many morph target frames"), "513 targets refused plainly: %s", bmsg)

	heavy := reader_limits_gltf_morph_json(16002, 512)
	bad2, hok, hmsg := meshio.read_gltf_bytes(heavy, "")
	defer scene.mesh_destroy(&bad2)
	testing.expectf(t, !hok && strings.contains(hmsg, "morph targets have too many points"), "too many morph points refused plainly: %s", hmsg)
}

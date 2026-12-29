// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake3"
import "src:levels"
import "src:lib/archive"
import "src:lib/needs"
import "src:scene"

// Two faces can use one wall picture and two different pages. The third
// face shares the second pair. The original shader still belongs to brushes.
@(test)
boxer_surface_page_pairs :: proc(t: ^testing.T) {
	b := make([]u8, 144 + 72 + 3*104 + 8)
	defer delete(b)
	put :: quake.write_le32
	copy(b, "IBSP")
	put(b, 4, 46)
	put(b, 16, 144)
	put(b, 20, 72)
	copy(b[144:], "textures/room/brick")
	put(b, 144+68, 1)
	put(b, 8+13*8, 216)
	put(b, 12+13*8, 312)
	put(b, 8+15*8, 528)
	put(b, 12+15*8, 8)
	b[528] = 73
	for i in 1..<3 do put(b, 216+i*104+28, 1)
	script := "textures/room/brick\n{\n q3map_material paint 0.5\n {\n map textures/room/brick.tga\n }\n {\n map $lightmap\n blendFunc filter\n }\n}\n"
	text, count, why := quake3.bind_pages(&b, "room", script)
	defer delete(why)
	if !testing.expect(t, count == 2 && why == "", why) do return
	_, lumps, _ := quake3.read_bsp_header(b)
	testing.expect(t, lumps[1].length == 3*72 && b[lumps[15].offset] == 73)
	for i in 0..<3 {
		base := lumps[13].offset + i*104
		testing.expect(t, int(quake.read_le32(b, base)) == min(i+1, 2))
		testing.expect(t, i32(quake.read_le32(b, base+28)) == -3)
	}
	testing.expect(t, strings.contains(text, "maps/room/lm_0000.tga") && strings.contains(text, "maps/room/lm_0001.tga"))
	testing.expect(t, strings.count(text, "tcGen lightmap") == 2)
	testing.expect(t, strings.count(text, "q3map_material paint") == 3)
}

@(private = "file")
page_found :: proc(t: ^testing.T, path: string, installed: bool) {
	a, err := archive.open(path)
	if !testing.expect(t, err == nil) do return
	defer archive.close(&a)
	f: needs.Files
	needs.open(&f, {&a})
	defer needs.close(&f)
	result, bad := needs.find(&f, {"maps/room.bsp"})
	defer needs.destroy(&result)
	if !testing.expect(t, bad == -1) do return
	for x in result.list do if x.name == "maps/room/lm_0000.tga" {
		testing.expect(t, (x.state == .Missing) == !installed)
		return
	}
	testing.expect(t, false, "Pakdin did not follow the light stage")
}

@(test)
boxer_bake_and_missing_page :: proc(t: ^testing.T) {
	if quake.find_q3map2_bin() == "" do return
	s := scene.default_scene()
	defer scene.destroy(&s)
	for &n in s.nodes do n.hidden = true
	h: scene.History
	defer scene.history_destroy(&h)
	wall := scene.add_material(&s, {color={0.7,0.4,0.3}, roughness=0.6})
	_ = scene.add_room_node(&s, &h, {}, wall)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := test_temp_path(t, "boxer-page")
	defer os.remove_all(root)
	red :: proc(user: rawptr, points, normals: []scene.Vec3, out: []scene.Vec3) -> bool {
		for &v in out do v = {0.25,0,0}
		return true
	}
	ok, why := quake3.export_level(&lvl, fmt.tprintf("%s/room.bsp", root), "", .Boxer, nil, {bake=red})
	defer delete(why)
	if !testing.expect(t, ok, why) do return
	read :: proc(root, name: string) -> []u8 {
		data, _ := os.read_entire_file(fmt.tprintf("%s/%s", root, name), context.temp_allocator)
		return data
	}
	data := read(root, "room.bsp")
	_, lumps, valid := quake3.read_bsp_header(data)
	testing.expect(t, valid && lumps[14].length == 0 && lumps[15].length > 0)
	tga := read(root, "maps/room/lm_0000.tga")
	if !testing.expect(t, len(tga)==18+3*1024*1024) do return
	// The first vertex of a lightmapped face must land on the red page, with bottom-up BGR rows.
	checked := 0
	dense := false
	for i in 0..<lumps[13].length/104 {
		at := lumps[13].offset+i*104
		shader := lumps[1].offset+int(quake.read_le32(data, at))*72
		if !strings.contains(string(data[shader:][:64]), "_p0") do continue
		v := lumps[10].offset+int(quake.read_le32(data, at+12))*44
		// A large empty page can still carry the old 16-unit spacing.
		// On these axis-aligned walls the longest edge should have one
		// light sample every four map units.
		for j in 1..<int(quake.read_le32(data, at+16)) {
			w := v + j*44
			span, pixels := f32(0), f32(0)
			for k in 0..<3 do span = max(span, abs(quake.read_f32(data, v+4*k)-quake.read_f32(data, w+4*k)))
			for k in 0..<2 do pixels = max(pixels, 1024*abs(quake.read_f32(data, v+20+4*k)-quake.read_f32(data, w+20+4*k)))
			if span >= 32 && abs(span - pixels*4) < 0.5 do dense = true
		}
		x := clamp(int(quake.read_f32(data, v+20)*1024), 0, 1023)
		y := clamp(int(quake.read_f32(data, v+24)*1024), 0, 1023)
		k := 18+((1023-y)*1024+x)*3
		testing.expect(t, tga[k]==0 && tga[k+1]==0 && tga[k+2]==137)
		checked += 1
	}
	testing.expect(t, checked > 0 && dense)
	// Game! uses loose files. A page variant must still show the wall picture.
	preview :: proc(t: ^testing.T, data: []u8, dir: string, packages: []string) {
		imported, loaded, reason := quake3.read_bsp_level(data, dir, packages)
		defer levels.destroy_imported_level(&imported)
		defer delete(reason)
		if !testing.expect(t, loaded, reason) do return
		pictured, lit := false, false
		for tex in imported.textures do if strings.has_suffix(tex.name, "_p0") && tex.image_path != "" do pictured = true
		for model in imported.models {
			a := model.lightmap
			if a.width < 1026 || a.height < 1026 do continue
			for v in model.corners {
				i := 3*(int(v.light_uv.y)*a.width+int(v.light_uv.x))
				if i >= 0 && i+2 < len(a.pixels) && a.pixels[i] == 68 && a.pixels[i+1] == 0 && a.pixels[i+2] == 0 do lit = true
			}
		}
		testing.expect(t, pictured && lit)
	}
	preview(t, data, root, nil)
	preview(t, data, "", {fmt.tprintf("%s/room.pk3", root)})
	page_found(t, fmt.tprintf("%s/room.pk3", root), true)
	short := fmt.tprintf("%s/incomplete.pk3", root)
	wrote, msg := quake3.write_pk3(short, {{"maps/room.bsp",data},{"scripts/odinray_room.shader",read(root,"scripts/odinray_room.shader")}})
	defer delete(msg)
	if testing.expect(t, wrote, msg) do page_found(t, short, false)
}

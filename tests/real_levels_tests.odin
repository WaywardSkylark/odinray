// SPDX-License-Identifier: GPL-2.0-or-later
// Real id Tech level imports and archive entry paths. The real-level tests run only when
// ODINRAY_Q1_DIR, ODINRAY_Q2_DIR, ODINRAY_Q3_DIR and ODINRAY_OA_DIR point at a game
// install (OpenArena is the folder holding baseoa).
package tests

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"
import app "src:."
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:scene"

@(private)
real_minimal_bsp :: proc() -> []u8 {
	ents := "{\n\"classname\" \"info_player_start\"\n\"origin\" \"0 0 0\"\n}\n"
	header := 4 + 15 * 8
	data := make([]u8, header + len(ents), context.allocator)
	quake.write_le32(data, 0, quake.BSP_VERSION)
	quake.write_le32(data, 4, u32(header))
	quake.write_le32(data, 8, u32(len(ents)))
	copy(data[header:], ents)
	return data
}

@(private)
real_pak_bytes :: proc(name: string, payload: []u8) -> []u8 {
	header := 12 + 64
	out := make([]u8, header + len(payload), context.allocator)
	copy(out[:4], "PACK")
	quake.write_le32(out, 4, 12)
	quake.write_le32(out, 8, 64)
	for i in 0 ..< min(len(name), 55) do out[12 + i] = name[i]
	quake.write_le32(out, 12 + 56, u32(header))
	quake.write_le32(out, 12 + 60, u32(len(payload)))
	copy(out[header:], payload)
	return out
}

@(private)
real_archive_entry :: proc(archive, entry: string) -> ([]u8, bool) {
	if strings.has_suffix(strings.to_lower(archive, context.temp_allocator), ".pak") {
		return quake.pak_read_entry_file(archive, entry)
	}
	return quake3.read_pk3_entry(archive, entry)
}

@(test)
archive_bsp_import_paths :: proc(t: ^testing.T) {
	cleanup := test_temp_path(t)
	bsp := real_minimal_bsp()
	defer delete(bsp)
	pak := real_pak_bytes("maps/arch.bsp", bsp)
	defer delete(pak)
	pk3 := quake3.build_pk3([]quake3.Zip_Entry{{name = "maps/arch.bsp", data = bsp}})
	defer delete(pk3)
	pak_path := strings.concatenate({cleanup, "/levels.pak"}, context.temp_allocator)
	pk3_path := strings.concatenate({cleanup, "/levels.pk3"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(pak_path, pak) == nil, "test PAK written")
	testing.expect(t, os.write_entire_file(pk3_path, pk3) == nil, "test PK3 written")

	for path in ([2]string{pak_path, pk3_path}) {
		s: scene.Scene
		archive_path := strings.concatenate({path, ":maps/arch.bsp"}, context.temp_allocator)
		node, msg := app.import_model(&s, nil, archive_path, "")
		testing.expectf(t, node != 0, "import from archive %s: %s", filepath.base(path), msg)
		if msg != "" do delete(msg)
		testing.expectf(t, len(s.nodes) == 1, "one node from archive %s, got %d", filepath.base(path), len(s.nodes))
		if len(s.nodes) == 1 {
			_, is_start := s.nodes[0].kind.(scene.Player_Start)
			testing.expect(t, is_start, "archive entry level keeps its player start")
		}
		bad_node, bad_msg := app.import_model(&s, nil, strings.concatenate({path, ":maps/missing.bsp"}, context.temp_allocator), "")
		testing.expectf(t, bad_node == 0 && bad_msg != "", "missing archive entry reports an error for %s", filepath.base(path))
		if bad_msg != "" do delete(bad_msg)
		scene.destroy(&s)
	}

	// Reading an entry from each archive reader directly returns the bytes unchanged.
	got_pak, pok := quake.pak_read_entry_file(pak_path, "maps/arch.bsp")
	testing.expect(t, pok && real_bytes_equal(got_pak, bsp), "PAK reader returns the entry unchanged")
	if got_pak != nil do delete(got_pak)
	got_pk3, zok := quake3.read_pk3_entry(pk3_path, "maps/arch.bsp")
	testing.expect(t, zok && real_bytes_equal(got_pk3, bsp), "PK3 reader returns the entry unchanged")
	if got_pk3 != nil do delete(got_pk3)
}

@(private)
real_env_root :: proc(env_name, data_folder: string) -> (root: string, ok: bool) {
	raw := strings.trim_space(os.get_env(env_name, context.temp_allocator))
	if raw == "" {
		fmt.printfln("note: %s is not set; skipping real level import", env_name)
		return "", false
	}
	sub, jerr := filepath.join({raw, data_folder}, context.temp_allocator)
	if jerr != .None || !os.is_dir(sub) {
		fmt.printfln("note: %s has no %s folder; skipping real level import", env_name, data_folder)
		return "", false
	}
	return raw, true
}

@(private)
real_find_archive :: proc(dir, entry: string, pk3: bool) -> (archive: string, ok: bool) {
	entries, derr := os.read_all_directory_by_path(dir, context.temp_allocator)
	if derr != nil do return "", false
	paths: [dynamic]string
	paths.allocator = context.temp_allocator
	for fi in entries {
		if fi.type == .Directory do continue
		lower := strings.to_lower(fi.name, context.temp_allocator)
		wanted := (strings.has_suffix(lower, ".pk3")) if pk3 else (strings.has_prefix(lower, "pak") && strings.has_suffix(lower, ".pak"))
		if wanted do append(&paths, strings.clone(fi.fullpath, context.temp_allocator))
	}
	os.file_info_slice_delete(entries, context.temp_allocator)
	slice.sort(paths[:])
	for p in paths {
		data, found := real_archive_entry(p, entry)
		if found {
			delete(data)
			return p, true
		}
	}
	return "", false
}

@(private)
real_bytes_equal :: proc(a, b: []u8) -> bool {
	if len(a) != len(b) do return false
	for i in 0 ..< len(a) do if a[i] != b[i] do return false
	return true
}

@(private)
Real_Level_Stats :: struct {
	ms:          f64,
	models:      int,
	meshes:      int,
	groups:      int,
	starts:      int,
	items:       int,
	lights:      int,
	found_tex:   int,
	total_tex:   int,
	found_faces: int,
	total_faces: int,
}

@(private)
real_import_level :: proc(t: ^testing.T, label, archive_path, entry, game_dir: string) -> (stats: Real_Level_Stats, ok: bool) {
	s: scene.Scene
	defer scene.destroy(&s)
	archive_arg := strings.concatenate({archive_path, ":", entry}, context.temp_allocator)
	t0 := time.tick_now()
	node, msg := app.import_model(&s, nil, archive_arg, game_dir)
	stats.ms = time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
	if node == 0 {
		testing.expectf(t, node != 0, "%s imports without error: %s", label, msg)
		if msg != "" do delete(msg)
		return stats, false
	}
	testing.expectf(t, msg == "", "%s import message is empty: %s", label, msg)
	if msg != "" do delete(msg)

	seen_tex := make(map[string]bool, context.temp_allocator)
	found_tex := make(map[string]bool, context.temp_allocator)
	for &m in s.meshes {
		group_found := make([]bool, len(m.groups), context.temp_allocator)
		for name, gi in m.groups {
			seen_tex[name] = true
			path := m.group_texture_paths[gi] if gi < len(m.group_texture_paths) else ""
			name_img := m.group_images[gi] if gi < len(m.group_images) else name
			fallback := levels.solid_color_data_uri(levels.flat_color_for_texture(name_img))
			if path != fallback {
				group_found[gi] = true
				found_tex[name] = true
			}
			delete(fallback)
		}
		stats.groups += len(m.groups)
		for f in m.faces {
			stats.total_faces += 1
			if int(f.group) < len(group_found) && group_found[f.group] do stats.found_faces += 1
		}
	}
	stats.total_tex = len(seen_tex)
	for _, is_found in found_tex do if is_found do stats.found_tex += 1
	for n in s.nodes {
		switch k in n.kind {
		case scene.Shape:
			if _, is_mesh := k.(scene.Mesh_Ref); is_mesh {
				stats.meshes += 1
			} else if _, is_sphere := k.(scene.Sphere); is_sphere {
				stats.lights += 1
			}
		case scene.Player_Start:
			stats.starts += 1
		case scene.Item:
			stats.items += 1
		case scene.CSG_Op, scene.Group, scene.Jump_Pad, scene.Teleporter, scene.Arrival:
		}
	}
	stats.models = stats.meshes
	face_share := f32(stats.found_faces) / f32(max(stats.total_faces, 1))
	testing.expectf(t, stats.meshes >= 1, "%s has model mesh nodes: %d", label, stats.meshes)
	testing.expectf(t, stats.groups >= 1, "%s has texture groups: %d", label, stats.groups)
	testing.expectf(t, stats.starts >= 1, "%s player starts become nodes: %d", label, stats.starts)
	testing.expectf(t, stats.items >= 1, "%s items become Item nodes: %d", label, stats.items)
	testing.expectf(t, face_share > 0.5, "%s most surfaces have found texture images: %.1f%%", label, face_share * 100)
	fmt.printfln("real %s: %.1f ms, %d models, %d mesh nodes, %d groups, %d starts, %d items, %d lights, textures %d/%d, faces %d/%d (%.1f%%)",
		label, stats.ms, stats.models, stats.meshes, stats.groups, stats.starts, stats.items, stats.lights,
		stats.found_tex, stats.total_tex, stats.found_faces, stats.total_faces, face_share * 100)
	return stats, true
}

@(test)
real_quake1_level_streams_import :: proc(t: ^testing.T) {
	root, ok := real_env_root("ODINRAY_Q1_DIR", "id1")
	if !ok do return
	id1, _ := filepath.join({root, "id1"}, context.temp_allocator)
	for level in ([2]string{"e1m1", "start"}) {
		entry := strings.concatenate({"maps/", level, ".bsp"}, context.temp_allocator)
		archive, found := real_find_archive(id1, entry, false)
		if !found {
			fmt.printfln("note: %s not found in ODINRAY_Q1_DIR; skipping", entry)
			continue
		}
		real_import_level(t, strings.concatenate({"Quake ", level}, context.temp_allocator), archive, entry, root)
	}
}

@(test)
real_quake2_level_streams_import :: proc(t: ^testing.T) {
	root, ok := real_env_root("ODINRAY_Q2_DIR", "baseq2")
	if !ok do return
	baseq2, _ := filepath.join({root, "baseq2"}, context.temp_allocator)
	entry := "maps/base1.bsp"
	archive, found := real_find_archive(baseq2, entry, false)
	if !found {
		fmt.printfln("note: %s not found in ODINRAY_Q2_DIR; skipping", entry)
		return
	}
	real_import_level(t, "Quake II base1", archive, entry, root)
}

@(test)
real_quake3_level_streams_import :: proc(t: ^testing.T) {
	root, ok := real_env_root("ODINRAY_Q3_DIR", "baseq3")
	if !ok do return
	baseq3, _ := filepath.join({root, "baseq3"}, context.temp_allocator)
	for level in ([2]string{"q3dm1", "q3dm17"}) {
		entry := strings.concatenate({"maps/", level, ".bsp"}, context.temp_allocator)
		archive, found := real_find_archive(baseq3, entry, true)
		if !found {
			fmt.printfln("note: %s not found in ODINRAY_Q3_DIR; skipping", entry)
			continue
		}
		real_import_level(t, strings.concatenate({"Quake III ", level}, context.temp_allocator), archive, entry, root)
	}
}

@(test)
real_openarena_level_streams_import :: proc(t: ^testing.T) {
	root, ok := real_env_root("ODINRAY_OA_DIR", "baseoa")
	if !ok do return
	baseoa, _ := filepath.join({root, "baseoa"}, context.temp_allocator)
	for level in ([2]string{"oa_dm2", "oa_dm3"}) {
		entry := strings.concatenate({"maps/", level, ".bsp"}, context.temp_allocator)
		archive, found := real_find_archive(baseoa, entry, true)
		if !found {
			fmt.printfln("note: %s not found in ODINRAY_OA_DIR; skipping", entry)
			continue
		}
		real_import_level(t, strings.concatenate({"OpenArena ", level}, context.temp_allocator), archive, entry, root)
	}
}

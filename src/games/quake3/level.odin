// SPDX-License-Identifier: GPL-2.0-or-later
// Export a Quake III Arena or OpenArena level and pack it as a drop-in .pk3.
package quake3

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:games/quake"
import "src:levels"

Game :: enum { Quake3, OpenArena, Boxer }

Target :: struct {
	code, name, folder: string,
	limits: quake.MD3_Limits,
	tiles: levels.Tile_Rule,
	light: f32,   // see levels.lightmap_rgb
}

TARGETS :: [Game]Target{
	.Quake3 = {"q3", "Quake III Arena", "baseq3", quake.GAME_LIMITS, Q3_TILES, 0.5},
	.OpenArena = {"oa", "OpenArena", "baseoa", quake.GAME_LIMITS, Q3_TILES, 0.5},
	.Boxer = {"boxer", "Boxer", "base", {quake.MD3_MAX_VERTS, quake.MD3_MAX_TRIANGLES}, {max = 8192, powers = true}, 1},   // external pages are sampled directly
}
BOXER :: TARGETS[Game.Boxer]

target :: proc(game: Game) -> Target {
	all := TARGETS
	return all[game]
}

BSP_MAGIC :: "IBSP"
BSP_VERSION :: 46
BSP_LUMP_COUNT :: 17

BSP_Lump :: struct {
	offset: int,
	length: int,
}

// Read a Quake III BSP46 header (magic, version and the 17 lump table entries).
read_bsp_header :: proc(data: []u8) -> (version: int, lumps: [BSP_LUMP_COUNT]BSP_Lump, ok: bool) {
	if len(data) < 8 + BSP_LUMP_COUNT * 8 do return
	if string(data[:4]) != BSP_MAGIC do return
	version = int(quake.read_le32(data, 4))
	for i in 0 ..< BSP_LUMP_COUNT {
		at := 8 + i * 8
		lumps[i].offset = int(quake.read_le32(data, at))
		lumps[i].length = int(quake.read_le32(data, at + 4))
	}
	return version, lumps, true
}

// OpenArena is the same engine and map format as Quake III Arena; it only names its game
// folder baseoa in q3map2's search path.
@(private)
basegame_dir :: proc(game: Game) -> string {
	return target(game).folder
}

@(private)
q3map2_basegame :: proc(game: Game) -> string {
	return target(game).folder if game != .Quake3 else ""
}

@(private)
read_file_temp :: proc(path: string) -> ([]u8, bool) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return nil, false
	return data, true
}

// Export a plain level as a Quake III Arena or OpenArena level. Writes <stem>.map,
// <stem>.bsp, <stem>.pk3 and unpacked textures/ scripts/ env/ assets beside bsp_path, runs
// q3map2 -bsp/-vis/-light, then bspc -bsp2aas when available and packs <stem>.aas beside the
// .bsp and into the .pk3. On success message may list skipped objects or a missing/failed bspc;
// on failure it is a short plain error. Either message is owned by the caller when not "".
// With a baker, the lightmaps q3map2 lit are lit again by the baker (odinray's raytracer).
export_level :: proc(lvl: ^levels.Level, bsp_path: string, game_dir: string = "", game := Game.Quake3, progress: quake.Progress_Proc = nil, baker := levels.Lightmap_Baker{}) -> (ok: bool, message: string) {
	if lvl == nil do return false, fmt.aprintf("no level to export")
	_ = game_dir   // Quake III/OpenArena textures are palette-free; no game folder is needed.
	out_dir, stem, out_ok, out_msg := quake.level_output(bsp_path)
	if !out_ok do return false, out_msg
	if game == .Boxer && (len(page_name(stem, 0)) > 63 || strings.contains_any(stem, " \t\n\r{}\"") || stem == "." || stem == ".." || stem == "") {
		return false, fmt.aprintf("use a short map name without spaces for Boxer's light pages")
	}
	if mine, why := quake.level_files_ours(out_dir, stem, {".bsp", ".aas", ".pk3"}); !mine do return false, why
	// The level's textures, shaders and sky go under a folder of its own name, so another
	// odinray level in the same game folder cannot replace them.
	lvl.asset_dir = levels.asset_dir_for_stem(stem)
	defer lvl.asset_dir = ""

	shine := room_picture(lvl, baker) if game == .Boxer && shine_name_ok(stem) else nil
	res := build_map(lvl, game, stem if shine != nil else "", game == .Boxer && baker.bake != nil)
	defer delete(res.text)
	props, entities, left_out := q3_props(lvl)
	map_text := strings.concatenate({res.text, entities}, context.temp_allocator)
	levels.name_models_left_out(lvl, left_out)
	map_file := strings.concatenate({stem, ".map"}, context.temp_allocator)
	map_path, _ := filepath.join({out_dir, map_file}, context.temp_allocator)
	if os.write_entire_file(map_path, transmute([]u8)map_text) != nil {
		return false, fmt.aprintf("could not write %s", map_path)
	}

	asset_ok, asset_msg := write_level_assets(lvl, out_dir, game)
	if !asset_ok do return false, asset_msg
	if asset_msg != "" do delete(asset_msg)

	stage_dir := fmt.tprintf(".odinray-q3-stage-%s", stem)
	stage, stage_err := filepath.join({out_dir, stage_dir}, context.temp_allocator)
	if stage_err != .None do return false, fmt.aprintf("bad output folder %s", out_dir)
	_ = os.remove_all(stage)
	_ = os.make_directory_all(stage)
	defer os.remove_all(stage)
	base := basegame_dir(game)
	stage_maps, _ := filepath.join({stage, "maps"}, context.temp_allocator)
	stage_home, _ := filepath.join({stage, "home"}, context.temp_allocator)
	stage_base, _ := filepath.join({stage, base}, context.temp_allocator)
	_ = os.make_directory_all(stage_maps)
	_ = os.make_directory_all(stage_home)
	stage_map, _ := filepath.join({stage, "maps", map_file}, context.temp_allocator)
	if os.write_entire_file(stage_map, transmute([]u8)map_text) != nil {
		return false, fmt.aprintf("could not write %s", stage_map)
	}
	stage_assets_ok, stage_assets_msg := write_level_assets(lvl, stage_base, game)
	if !stage_assets_ok do return false, stage_assets_msg
	if stage_assets_msg != "" do delete(stage_assets_msg)
	for folder in ([]string{out_dir, stage_base}) do if why := write_props(props, folder); why != "" do return false, why

	map_rel := strings.concatenate({"maps/", map_file}, context.temp_allocator)
	bsp_file := strings.concatenate({stem, ".bsp"}, context.temp_allocator)
	bsp_rel := strings.concatenate({"maps/", bsp_file}, context.temp_allocator)
	bsp_data, built, build_msg := quake.compile_q3map2_level(stage, map_rel, bsp_rel, q3map2_basegame(game), progress, len(props) > 0, baker.bake != nil, BOXER_PAGE if game == .Boxer else 0)
	if !built do return false, build_msg
	defer delete(bsp_data)
	version, _, header_ok := read_bsp_header(bsp_data)
	if !header_ok || version != BSP_VERSION {
		return false, fmt.aprintf("%s is not a Quake III BSP (IBSP version 46)", bsp_file)
	}
	entries := make([dynamic]Zip_Entry, context.temp_allocator)
	dir := levels.asset_dir(lvl)
	if baker.bake != nil && progress != nil && !progress(4, 4, "bake") do return false, fmt.aprintf("export canceled")
	if game == .Boxer {
		if why := external_pages(&bsp_data, stage, out_dir, stem, dir, baker, &entries); why != "" do return false, why
		if baker.bake != nil {
			if baked, why := bake_grid(bsp_data, baker); !baked do return false, why
		}
		if shine != nil {
			name := fmt.tprintf("maps/%s.shine", stem)
			path, _ := filepath.join({out_dir, name}, context.temp_allocator)
			_ = os.make_directory_all(filepath.dir(path))
			if !write_asset_file(path, shine) do return false, fmt.aprintf("could not write %s", path)
			append(&entries, Zip_Entry{name, shine})
		}
	} else if baker.bake != nil {
		if baked, why := bake_lightmaps(bsp_data, baker, share=target(game).light); !baked do return false, why
	}
	if game == .Boxer || baker.bake != nil {
		// bspc puts the checksum of the level it reads into the .aas; the game wants the finished level's
		stage_bsp, _ := filepath.join({stage, bsp_rel}, context.temp_allocator)
		if os.write_entire_file(stage_bsp, bsp_data) != nil do return false, fmt.aprintf("could not write %s", stage_bsp)
	}
	bsp_out, _ := filepath.join({out_dir, bsp_file}, context.temp_allocator)
	if os.write_entire_file(bsp_out, bsp_data) != nil {
		return false, fmt.aprintf("could not write %s", bsp_out)
	}

	// Make bot navigation with bspc when it is installed; a missing or failed bspc leaves the
	// level playable without bots and reports a plain message.
	aas_file := strings.concatenate({stem, ".aas"}, context.temp_allocator)
	aas_rel := strings.concatenate({"maps/", aas_file}, context.temp_allocator)
	aas_out, _ := filepath.join({out_dir, aas_file}, context.temp_allocator)
	_ = os.remove(aas_out)
	aas_data: []u8
	bspc_msg := ""
	defer if aas_data != nil do delete(aas_data)
	defer if bspc_msg != "" do delete(bspc_msg)
	if data, aas_ok, aas_msg := quake.compile_bspc_aas(stage, bsp_rel, aas_rel); aas_ok {
		aas_data = data
		if aas_msg != "" do delete(aas_msg)
		if os.write_entire_file(aas_out, aas_data) != nil {
			return false, fmt.aprintf("could not write %s", aas_out)
		}
	} else if aas_msg != "" {
		bspc_msg = fmt.aprintf("exported without bots: %s", aas_msg)
		delete(aas_msg)
	} else {
		bspc_msg = fmt.aprintf("exported without bots: bspc failed")
	}

	// Pack the compiled map and all assets it references as a drop-in .pk3.
	for suffix in SKYBOX_SUFFIXES {
		path, _ := filepath.join({out_dir, skybox_name(dir, suffix)}, context.temp_allocator)
		data, rerr := read_file_temp(path)
		if !rerr do return false, fmt.aprintf("could not read %s", path)
		append(&entries, Zip_Entry{name = skybox_name(dir, suffix), data = data})
	}
	env_path, _ := filepath.join({out_dir, metal_env_name(dir)}, context.temp_allocator)
	if env_data, env_ok := read_file_temp(env_path); env_ok {
		append(&entries, Zip_Entry{name = metal_env_name(dir), data = env_data})
	} else {
		return false, fmt.aprintf("could not read %s", env_path)
	}
	append(&entries, Zip_Entry{name = strings.concatenate({"maps/", bsp_file}, context.temp_allocator), data = bsp_data})
	if aas_data != nil do append(&entries, Zip_Entry{name = aas_rel, data = aas_data})
	shader_path, _ := filepath.join({out_dir, shader_file_name(dir)}, context.temp_allocator)
	shader_data, shader_read := read_file_temp(shader_path)
	if !shader_read do return false, fmt.aprintf("could not read %s", shader_path)
	append(&entries, Zip_Entry{name = shader_file_name(dir), data = shader_data})
	material_count := max(len(lvl.materials), 1)
	for i in 0 ..< material_count {
		name := material_image_name(dir, i)
		path, _ := filepath.join({out_dir, name}, context.temp_allocator)
		data, rerr := read_file_temp(path)
		if !rerr do return false, fmt.aprintf("could not read %s", path)
		append(&entries, Zip_Entry{name = name, data = data})
	}
	pk3_file := strings.concatenate({stem, ".pk3"}, context.temp_allocator)
	pk3_path, _ := filepath.join({out_dir, pk3_file}, context.temp_allocator)
	pk3_ok, pk3_msg := write_pk3(pk3_path, entries[:])
	if !pk3_ok do return false, pk3_msg
	if pk3_msg != "" do delete(pk3_msg)

	msg := q3_skipped_message(lvl)
	if note := skipped_surface_note(lvl); note != "" {
		if msg == "" {
			msg = note
		} else {
			combined := fmt.aprintf("%s; %s", msg, note)
			delete(msg)
			delete(note)
			msg = combined
		}
	}
	if bspc_msg != "" {
		if msg == "" {
			msg = bspc_msg
			bspc_msg = ""
		} else {
			combined := fmt.aprintf("%s; %s", msg, bspc_msg)
			delete(msg)
			msg = combined
		}
	}
	return true, msg
}

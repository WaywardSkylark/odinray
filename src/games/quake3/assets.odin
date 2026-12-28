// SPDX-License-Identifier: GPL-2.0-or-later
// Write Quake III / OpenArena level assets: true-colour material TGAs, skybox faces and shader.
package quake3

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "src:levels"
import "src:scene"
import "src:texture"

@(private)
write_asset_file :: proc(path: string, data: []u8) -> bool {
	return os.write_entire_file(path, data) == nil
}

// Write textures/<dir>/matN.tga, scripts/<dir>.shader and env/<dir>_*.tga below out_dir, where
// <dir> is the level's asset folder.
// On failure message is a plain error owned by the caller; "" on success.
write_level_assets :: proc(lvl: ^levels.Level, out_dir: string, game := Game.Quake3) -> (ok: bool, message: string) {
	if lvl == nil do return false, fmt.aprintf("no level to export")
	dir := levels.asset_dir(lvl)
	tex_dir, te := filepath.join({out_dir, "textures", dir}, context.temp_allocator)
	script_dir, se := filepath.join({out_dir, "scripts"}, context.temp_allocator)
	env_dir, ee := filepath.join({out_dir, "env"}, context.temp_allocator)
	if te != .None || se != .None || ee != .None do return false, fmt.aprintf("bad output folder %s", out_dir)
	for dir in ([3]string{tex_dir, script_dir, env_dir}) {
		if err := os.make_directory_all(dir); err != nil && !os.is_dir(dir) {
			return false, fmt.aprintf("cannot create output folder %s", dir)
		}
	}
	material_count := max(len(lvl.materials), 1)
	for i in 0 ..< material_count {
		path, pe := filepath.join({tex_dir, fmt.tprintf("mat%d.tga", i)}, context.temp_allocator)
		if pe != .None do return false, fmt.aprintf("could not write texture %d", i)
		data: []u8
		if i < len(lvl.materials) {
			m := lvl.materials[i]
			if game == .Boxer && m.transmission > 0 || levels.patterned(m) {
				data = build_material_tga(m, target(game).tiles, game == .Boxer)
			} else {
				data = build_solid_tga(m.color)
			}
			if game == .Boxer && m.glows && m.transmission <= 0 do dim_tga(data, 1 / BOXER_GLOW)
		} else {
			data = build_solid_tga(scene.Vec3{0.5, 0.5, 0.5})
		}
		written := write_asset_file(path, data)
		delete(data)
		if !written do return false, fmt.aprintf("could not write %s", path)
	}
	shader := build_shader(lvl, game)
	shader_path, spe := filepath.join({out_dir, shader_file_name(dir)}, context.temp_allocator)
	if spe != .None {
		delete(shader)
		return false, fmt.aprintf("could not write %s", shader_file_name(dir))
	}
	written := write_asset_file(shader_path, transmute([]u8)shader)
	delete(shader)
	if !written do return false, fmt.aprintf("could not write %s", shader_path)
	sky_color := lvl.background_color
	if sky_color == {} do sky_color = scene.Vec3{0.25, 0.4, 0.65}
	if lvl.sky.image != "" {
		env, _ := filepath.join({out_dir, "env"}, context.temp_allocator)
		_ = os.make_directory_all(env)
		if failed := texture.sky_write_sides(lvl.sky, env, fmt.tprintf("%s_", dir), Q3_SKY_MAX); failed != "" do return false, fmt.aprintf("could not write %s", failed)
	} else do for suffix in SKYBOX_SUFFIXES {
		path, pe := filepath.join({out_dir, skybox_name(dir, suffix)}, context.temp_allocator)
		if pe != .None do return false, fmt.aprintf("could not write skybox %s", suffix)
		data := build_solid_tga(sky_color)
		written = write_asset_file(path, data)
		delete(data)
		if !written do return false, fmt.aprintf("could not write %s", path)
	}
	horizon := lvl.background_horizon
	if horizon == {} do horizon = sky_color
	env_path, env_err := filepath.join({out_dir, metal_env_name(dir)}, context.temp_allocator)
	if env_err != .None do return false, fmt.aprintf("could not write metal environment map")
	env_data := build_env_tga(sky_color, horizon)
	env_ok := write_asset_file(env_path, env_data)
	delete(env_data)
	if !env_ok do return false, fmt.aprintf("could not write %s", env_path)
	return true, ""
}

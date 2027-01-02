// SPDX-License-Identifier: GPL-2.0-or-later
// Quake III Arena / OpenArena .map exporter hooks for the shared id Tech map builder.
package quake3

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import "src:games/quake"
import "src:levels"
import "src:scene"

// Quake III entity class names used by the level exporter.
ENTITY_WORLDSPAWN :: "worldspawn"
ENTITY_PLAYER_DEATHMATCH :: "info_player_deathmatch"
ENTITY_PLAYER_START :: "info_player_start"
ENTITY_LIGHT :: "light"

Q3_SURFACES_SUPPORTED :: bit_set[scene.Game_Surface]{.Solid, .No_Collision, .Water, .Slick}

// Quake III / OpenArena has no ladder surface, so ladders are reported skipped.
skipped_surface_note :: proc(lvl: ^levels.Level, allocator := context.allocator) -> string {
	return levels.surface_note(lvl, Q3_SURFACES_SUPPORTED, {.Tiles, .Wide, .Box}, allocator)
}

@(private)
q3_write_texture_name :: proc(material: int, surface: scene.Game_Surface, dir: string, b: ^strings.Builder) {
	if material == CLIP_MATERIAL {
		strings.write_string(b, clip_map_name(dir))
	} else if material == TRIGGER_MATERIAL {
		strings.write_string(b, trigger_map_name(dir))
	} else if material < 0 {
		strings.write_string(b, sky_map_name(dir))
	} else {
		// Quake III gets surface behaviour from the shader name, not the face flags.
		strings.write_string(b, q3_material_surface_map_name(dir, material, surface))
	}
}

@(private)
q3_write_face_tail :: proc(material: int, transmission: f32, surface: scene.Game_Surface, detail: bool, b: ^strings.Builder) {
	_, _, _ = material, transmission, surface   // shaders, not face flags, carry contents/surface
	strings.write_string(b, " 134217728 0 0\n" if detail else " 0 0 0\n")
}

@(private)
q3_write_worldspawn_keys :: proc(b: ^strings.Builder, wad_name: string) {
	_ = b
	_ = wad_name
}

@(private)
q3_write_worldspawn_sun :: proc(b: ^strings.Builder, sun: levels.Sun) {
	_ = b
	_ = sun
}

@(private)
q3_write_light :: proc(b: ^strings.Builder, l: quake.Map_Light) {
	mx := max(l.color.x, max(l.color.y, l.color.z))
	if mx <= 0 do return
	strings.write_string(b, "{\n\"classname\" \"")
	strings.write_string(b, ENTITY_LIGHT)
	strings.write_string(b, "\"\n\"origin\" \"")
	quake.wvec3(b, l.origin)
	strings.write_string(b, "\"\n\"light\" \"")
	quake.wfloat(b, l.brightness)
	strings.write_string(b, "\"\n\"_color\" \"")
	quake.wfloat(b, l.color.x / mx)
	strings.write_byte(b, ' ')
	quake.wfloat(b, l.color.y / mx)
	strings.write_byte(b, ' ')
	quake.wfloat(b, l.color.z / mx)
	if l.spot > 0 && linalg.length(l.aim) > 0.5 {
		// A spot: q3map2 aims a light at its target, the cone `radius` units across there.
		REACH :: f32(256)
		fmt.sbprintf(b, "\"\n\"target\" \"odinray_spot_%d\"\n\"radius\" \"", l.index)
		quake.wfloat(b, REACH * math.tan(min(l.spot, math.to_radians(f32(80)))))
		fmt.sbprintf(b, "\"\n}}\n{{\n\"classname\" \"info_null\"\n\"targetname\" \"odinray_spot_%d\"\n\"origin\" \"", l.index)
		quake.wvec3(b, l.origin + l.aim * REACH)
	}
	strings.write_string(b, "\"\n}\n")
}

@(private)
Q3_Map_Context :: struct {
	lvl:   ^levels.Level,
	shine: string,   // the name of the level's room picture, "" without one
	grid:  bool,     // finer steps for the light grid: see light_grid.odin
}

@(private)
q3_keep_solid :: proc(solid_index: int, user_data: rawptr) -> bool {
	ctx := cast(^Q3_Map_Context)user_data
	if ctx == nil || ctx.lvl == nil do return true
	for curve in ctx.lvl.curves {
		if curve.solid == solid_index do return !curve_patchable(curve)
	}
	return true
}

@(private)
q3_before_seal :: proc(b: ^quake.Map_Builder, user_data: rawptr) {
	ctx := cast(^Q3_Map_Context)user_data
	if ctx == nil || ctx.lvl == nil do return
	for p in ctx.lvl.props do for v in p.mesh.positions do quake.include_point(b, quake.to_quake(p.middle + v))
	for curve in ctx.lvl.curves {
		if !curve_patchable(curve) do continue
		include_curve_bounds(b, curve)
		if !curve_needs_clip_brush(curve) do continue
		if clip, ok := make_curve_clip_brush(curve); ok {
			append(&b.brushes, clip)
			b.clip_brushes += 1
		}
	}
}

@(private)
q3_write_worldspawn_extra :: proc(b: ^strings.Builder, bld: ^quake.Map_Builder, user_data: rawptr) {
	ctx := cast(^Q3_Map_Context)user_data
	if ctx == nil || ctx.lvl == nil do return
	if ctx.shine != "" do fmt.sbprintf(b, "\"_shine\" \"%s\"\n", ctx.shine)
	if ctx.grid && len(bld.brushes) > 0 {
		lo, hi := scene.Vec3(max(f32)), scene.Vec3(min(f32))
		for &brush in bld.brushes do for f in brush.faces[:brush.face_count] do for v, i in f.point {
			lo[i], hi[i] = min(lo[i], v), max(hi[i], v)
		}
		step := grid_step(hi - lo)
		fmt.sbprintf(b, "\"gridsize\" \"%d %d %d\"\n", step, step, step)
	}
	for curve in ctx.lvl.curves {
		if !curve_patchable(curve) do continue
		material_scale := f32(1)
		if curve.material >= 0 && curve.material < len(ctx.lvl.materials) {
			material_scale = levels.material_texture_scale(ctx.lvl.materials[curve.material])
		}
		grids, ok := build_curve_grids(curve, material_scale)
		if ok {
			for &grid in grids {
				write_patch_def2(b, &grid, curve.material, levels.asset_dir(ctx.lvl), curve.surface)
				bld.patches += 1
			}
		}
		destroy_curve_grids(&grids)
	}
}

q3_map_format :: proc(ctx: ^Q3_Map_Context = nil, game := Game.Quake3) -> quake.Map_Format {
	return quake.Map_Format{
		tiles = target(game).tiles,
		write_texture_name = q3_write_texture_name,
		write_face_tail = q3_write_face_tail,
		write_worldspawn_keys = q3_write_worldspawn_keys,
		worldspawn_class = ENTITY_WORLDSPAWN,
		player_start_class = ENTITY_PLAYER_DEATHMATCH,
		secondary_player_class = ENTITY_PLAYER_START,
		light_class = ENTITY_LIGHT,
		item_classname = item_classname,
		jump_target_class = "target_position",
		teleport_class = "trigger_teleport",
		teleport_is_point = false,
		teleport_dest_class = "misc_teleporter_dest",
		teleport_dest_drop = 0,   // the destination is the standing point
		trigger_material = TRIGGER_MATERIAL,
		write_light = q3_write_light,
		write_worldspawn_sun = q3_write_worldspawn_sun,
		keep_solid = q3_keep_solid,
		before_seal = q3_before_seal,
		write_worldspawn_extra = q3_write_worldspawn_extra,
		user_data = rawptr(ctx),
	}
}

// Build the Quake III map text from a plain level description. Caller owns the returned text.
build_map :: proc(lvl: ^levels.Level, game := Game.Quake3, shine := "", grid := false) -> quake.Map_Result {
	ctx := Q3_Map_Context{lvl = lvl, shine = shine, grid = grid}
	return quake.build_map_with_format(lvl, q3_map_format(&ctx, game), "")
}

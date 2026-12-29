// SPDX-License-Identifier: GPL-2.0-or-later
// Quake III / OpenArena shader script generation for materials and the sky.
package quake3

import "core:fmt"
import "core:math"
import "core:strings"
import "src:games/quake"
import "src:maths"
import "src:levels"
import "src:scene"

Q3_SKY_MAX :: 1024   // a side of the sky's box
SKYBOX_SUFFIXES :: [6]string{"bk", "dn", "ft", "lf", "rt", "up"}

// Every name lives under the level's own folder (levels.asset_dir), e.g. odinray_hall, so
// levels installed together never share a texture, shader script or sky picture.
sky_map_name :: proc(dir: string) -> string { return fmt.tprintf("%s/sky", dir) }
sky_shader_name :: proc(dir: string) -> string { return fmt.tprintf("textures/%s/sky", dir) }
clip_map_name :: proc(dir: string) -> string { return fmt.tprintf("%s/clip", dir) }
clip_shader_name :: proc(dir: string) -> string { return fmt.tprintf("textures/%s/clip", dir) }
trigger_map_name :: proc(dir: string) -> string { return fmt.tprintf("%s/trigger", dir) }
trigger_shader_name :: proc(dir: string) -> string { return fmt.tprintf("textures/%s/trigger", dir) }
shader_file_name :: proc(dir: string) -> string { return fmt.tprintf("scripts/%s.shader", dir) }
skybox_prefix :: proc(dir: string) -> string { return fmt.tprintf("env/%s", dir) }

material_map_name :: proc(dir: string, index: int) -> string {
	return fmt.tprintf("%s/mat%d", dir, index)
}

material_shader_name :: proc(dir: string, index: int) -> string {
	return fmt.tprintf("textures/%s/mat%d", dir, index)
}

material_image_name :: proc(dir: string, index: int) -> string {
	return fmt.tprintf("textures/%s/mat%d.tga", dir, index)
}

// Suffix appended to a material's map/shader name for non-solid game surfaces. Quake III
// gets surface behaviour from shaders, not the numeric flags on .map faces.
q3_surface_suffix :: proc(surface: scene.Game_Surface) -> string {
	switch surface {
	case .No_Collision: return "_nonsolid"
	case .Water:        return "_water"
	case .Slick:        return "_slick"
	case .Solid, .Ladder, .Left_Out:
		return ""
	}
	return ""
}

q3_material_surface_map_name :: proc(dir: string, material: int, surface: scene.Game_Surface) -> string {
	suffix := q3_surface_suffix(surface)
	if suffix == "" do return material_map_name(dir, material)
	return fmt.tprintf("%s%s", material_map_name(dir, material), suffix)
}

q3_material_surface_shader_name :: proc(dir: string, material: int, surface: scene.Game_Surface) -> string {
	return fmt.tprintf("textures/%s", q3_material_surface_map_name(dir, material, surface))
}

skybox_name :: proc(dir, suffix: string) -> string {
	return fmt.tprintf("env/%s_%s.tga", dir, suffix)
}

// The self-contained reflection map used by metal materials; its pixels are a sky-to-ground
// gradient, so chrome and gold pick up highlights without relying on the game's own assets.
metal_env_name :: proc(dir: string) -> string {
	return fmt.tprintf("env/%s_env.tga", dir)
}

// Metal reflections are a faint tinted sheen, never the sky at full strength: the brightest
// linear channel in the env map is METAL_ENV_MAX, and the stage multiplies it by the material
// colour times METAL_ENV_TINT. Their product bounds the strongest possible addition.
METAL_ENV_MAX :: f32(0.12)
METAL_ENV_GROUND :: f32(0.01)
METAL_ENV_TINT :: f32(0.30)

// Build the level's shader script (scripts/<asset folder>.shader). Each material gets a small shader over its solid TGA, and the
// seal's sky shader carries the sky surfaceparm, skyParms and q3map_sun sun. Caller deletes it.
build_shader :: proc(lvl: ^levels.Level, game := Game.Quake3) -> string {
	b := strings.builder_make(context.allocator)
	dir := levels.asset_dir(lvl)
	material_count := max(len(lvl.materials), 1)
	for i in 0 ..< material_count {
		if i < len(lvl.materials) && lvl.materials[i].transmission > 0 {
			write_glass_shader(&b, dir, i, lvl.materials[i], game)
			continue
		}
		m: levels.Material
		if i < len(lvl.materials) do m = lvl.materials[i]
		write_base_material_shader(&b, dir, i, m, game)
	}
	seen_variants := make(map[[2]int]bool)
	defer delete(seen_variants)
	for &solid in lvl.solids do for i in -1 ..< solid.face_count {   // its material, then its faces' own pictures
		if i >= 0 && solid.faces[i].skin == 0 do continue
		material := solid.material if i < 0 else levels.face_material(lvl, &solid, solid.faces[i])
		key, ok := q3_surface_variant_key(material, solid.surface)
		if !ok || key in seen_variants do continue
		seen_variants[key] = true
		m: levels.Material
		if material >= 0 && material < len(lvl.materials) do m = lvl.materials[material]
		write_surface_variant_shader(&b, dir, material, solid.surface, m, game)
	}
	for curve in lvl.curves {
		key, ok := q3_surface_variant_key(curve.material, curve.surface)
		if !ok || key in seen_variants do continue
		seen_variants[key] = true
		m: levels.Material
		if curve.material >= 0 && curve.material < len(lvl.materials) do m = lvl.materials[curve.material]
		write_surface_variant_shader(&b, dir, curve.material, curve.surface, m, game)
	}
	for &p in lvl.props do for material in levels.prop_materials(lvl, &p) {
		key, ok := q3_surface_variant_key(material, p.surface)
		if !ok || key in seen_variants do continue
		seen_variants[key] = true
		if material < len(lvl.materials) do write_surface_variant_shader(&b, dir, material, p.surface, lvl.materials[material], game)
	}
	strings.write_string(&b, sky_shader_name(dir))
	strings.write_string(&b, "\n{\n")
	strings.write_string(&b, "\tsurfaceparm noimpact\n\tsurfaceparm nolightmap\n\tsurfaceparm nomarks\n\tsurfaceparm sky\n")
	strings.write_string(&b, "\tskyParms ")
	strings.write_string(&b, skybox_prefix(dir))
	strings.write_string(&b, " - -\n")
	if lvl.have_sun {
		mx := max(lvl.sun.color.x, max(lvl.sun.color.y, lvl.sun.color.z))
		dl := maths.length(lvl.sun.dir)
		if mx > 0 && dl > 1e-9 {
			q := quake.to_quake_dir(lvl.sun.dir / dl)
			ql := maths.length(q)
			if ql > 1e-9 {
				q /= ql
				tx, ty := q.x, q.y
				if abs(tx) < 1e-9 do tx = 0
				if abs(ty) < 1e-9 do ty = 0
				degrees := f32(0)
				if math.hypot(tx, ty) >= 1e-9 {
					degrees = math.to_degrees(math.atan2(ty, tx))
					if degrees < 0 do degrees += 360
					if degrees >= 360 do degrees -= 360
				}
				elevation := math.to_degrees(math.asin(clamp(q.z, -1, 1)))
				strings.write_string(&b, "\tq3map_sun ")
				quake.wfloat(&b, clamp(lvl.sun.color.x, 0, 1))
				strings.write_byte(&b, ' ')
				quake.wfloat(&b, clamp(lvl.sun.color.y, 0, 1))
				strings.write_byte(&b, ' ')
				quake.wfloat(&b, clamp(lvl.sun.color.z, 0, 1))
				strings.write_string(&b, " 200 ")
				quake.wfloat(&b, degrees)
				strings.write_byte(&b, ' ')
				quake.wfloat(&b, elevation)
				strings.write_byte(&b, '\n')
			}
		}
	}
	strings.write_string(&b, "}\n\n")
	strings.write_string(&b, clip_shader_name(dir))
	strings.write_string(&b, "\n{\n\tsurfaceparm nodraw\n\tsurfaceparm nolightmap\n\tsurfaceparm nomarks\n\tsurfaceparm noimpact\n\tsurfaceparm playerclip\n}\n")
	// Jump pad and teleporter triggers: the game only needs their volume.
	strings.write_string(&b, "\n")
	strings.write_string(&b, trigger_shader_name(dir))
	strings.write_string(&b, "\n{\n\tsurfaceparm nodraw\n\tsurfaceparm nolightmap\n\tsurfaceparm nomarks\n\tsurfaceparm nonsolid\n\tsurfaceparm trans\n\tsurfaceparm trigger\n}\n")
	return strings.to_string(b)
}

@(private)
q3_surface_variant_key :: proc(material: int, surface: scene.Game_Surface) -> (key: [2]int, ok: bool) {
	if material < 0 do return {}, false
	if surface != .No_Collision && surface != .Water && surface != .Slick do return {}, false
	return {material, int(surface)}, true
}

// The picture a material's stage draws: its own, or one of the game's. The shader's editor image is
// always its own, so every texture is as big as a tile to the map compiler.
@(private)
drawn_image_name :: proc(dir: string, index: int, m: levels.Material) -> string {
	return m.own.name if m.own.name != "" else material_image_name(dir, index)
}

@(private)
write_base_material_shader :: proc(b: ^strings.Builder, dir: string, index: int, m: levels.Material, game: Game) {
	strings.write_string(b, material_shader_name(dir, index))
	strings.write_string(b, "\n{\n\tqer_editorimage ")
	strings.write_string(b, material_image_name(dir, index))
	write_base_material_stages(b, dir, index, m, game)
	strings.write_string(b, "}\n\n")
}

@(private)
write_base_material_stages :: proc(b: ^strings.Builder, dir: string, index: int, m: levels.Material, game: Game) {
	if game == .Boxer {
		if m.glows do strings.write_string(b, "\n\tsurfaceparm nolightmap")   // its own light is all it shows
		material_stage(b, drawn_image_name(dir, index, m), m)
		if m.glows do return
		strings.write_string(b, "\t{\n\t\tmap $lightmap\n\t\tblendFunc filter\n\t\trgbGen identity\n\t}\n")
		return
	}
	strings.write_string(b, "\n\t{\n\t\tmap $lightmap\n\t\trgbGen identity\n\t}\n\t{\n\t\tmap ")
	strings.write_string(b, drawn_image_name(dir, index, m))
	strings.write_string(b, "\n\t\tblendFunc GL_DST_COLOR GL_ZERO\n\t\trgbGen identity\n\t}\n")
	if m.metal > 0 {
		tint := scene.Vec3{
			clamp(m.color.x * METAL_ENV_TINT, 0, 1),
			clamp(m.color.y * METAL_ENV_TINT, 0, 1),
			clamp(m.color.z * METAL_ENV_TINT, 0, 1),
		}
		strings.write_string(b, "\t{\n\t\tmap ")
		strings.write_string(b, metal_env_name(dir))
		strings.write_string(b, "\n\t\ttcGen environment\n\t\trgbGen const ( ")
		quake.wfloat(b, tint.x)
		strings.write_byte(b, ' ')
		quake.wfloat(b, tint.y)
		strings.write_byte(b, ' ')
		quake.wfloat(b, tint.z)
		strings.write_string(b, " )\n\t\tblendFunc GL_ONE GL_ONE\n\t\ttcMod scale 0.5 0.5\n\t}\n")
	}
}

@(private)
write_surface_variant_shader :: proc(b: ^strings.Builder, dir: string, index: int, surface: scene.Game_Surface, m: levels.Material, game: Game) {
	strings.write_string(b, q3_material_surface_shader_name(dir, index, surface))
	strings.write_string(b, "\n{\n\tqer_editorimage ")
	strings.write_string(b, material_image_name(dir, index))
	switch surface {
	case .No_Collision:
		strings.write_string(b, "\n\tsurfaceparm nonsolid")
		write_base_material_stages(b, dir, index, m, game)
	case .Slick:
		strings.write_string(b, "\n\tsurfaceparm slick")
		write_base_material_stages(b, dir, index, m, game)
	case .Water:
		strings.write_string(b, "\n\tqer_trans 0.5")
		strings.write_string(b, "\n\tsurfaceparm water")
		strings.write_string(b, "\n\tsurfaceparm trans")
		strings.write_string(b, "\n\tsurfaceparm nomarks")
		strings.write_string(b, "\n\tsurfaceparm nosteps")
		strings.write_string(b, "\n\tcull none")
		strings.write_string(b, "\n\t{\n\t\tmap ")
		strings.write_string(b, drawn_image_name(dir, index, m))
		strings.write_string(b, "\n\t\tblendFunc blend\n\t\trgbGen identity\n\t\talphaGen const 0.5\n\t}\n")
	case .Solid, .Ladder, .Left_Out:
		return
	}
	strings.write_string(b, "}\n\n")
}

// How opaque glass looks in Quake III, for its shader and the game preview: 1 for a solid material.
q3_glass_opacity :: proc(transmission: f32) -> f32 {
	if transmission <= 0 do return 1
	return clamp(1 - 0.7 * transmission, 0.3, 1)
}

// Glass: the material's colour blended over what is behind, both sides drawn, lit by nothing
// (so it has no lightmap) and marked translucent so q3map2 lets light through it.
@(private)
write_glass_shader :: proc(b: ^strings.Builder, dir: string, index: int, m: levels.Material, game: Game) {
	alpha := q3_glass_opacity(m.transmission)
	strings.write_string(b, material_shader_name(dir, index))
	strings.write_string(b, "\n{\n\tqer_editorimage ")
	strings.write_string(b, material_image_name(dir, index))
	strings.write_string(b, "\n\tqer_trans ")
	quake.wfloat(b, alpha)
	if game == .Boxer {
		strings.write_string(b, "\n\tsurfaceparm trans\n\tsurfaceparm nolightmap\n\tsurfaceparm nomarks\n\tcull none")
		material_stage(b, material_image_name(dir, index), m)
		strings.write_string(b, "}\n\n")
		return
	}
	strings.write_string(b, "\n\tsurfaceparm trans\n\tsurfaceparm nolightmap\n\tsurfaceparm nomarks\n\tcull none\n\t{\n\t\tmap ")
	strings.write_string(b, drawn_image_name(dir, index, m))
	strings.write_string(b, "\n\t\tblendFunc blend\n\t\trgbGen identity\n\t\talphaGen const ")
	quake.wfloat(b, alpha)
	strings.write_string(b, "\n\t}\n}\n\n")
}

// A colour stage comes first so the renderer can apply the room reflection
// before a wall's lightmap. Imported shader references bypass this writer.
@(private)
material_stage :: proc(b: ^strings.Builder, image: string, m: levels.Material, model := false, mask := "") {
	kind := "paint"
	if m.transmission > 0 do kind = "glass"
	else if m.glows do kind = "glow"
	else if m.metal > 0 do kind = "metal"
	fmt.sbprintf(b, "\n\tq3map_material %s ", kind)
	quake.wfloat(b, clamp(m.roughness, 0, 1))
	if mask != "" do fmt.sbprintf(b, " %s", mask)
	strings.write_string(b, "\n\t{\n\t\tmap ")
	strings.write_string(b, image)
	if m.transmission > 0 do strings.write_string(b, "\n\t\tblendFunc blend")
	rgb := "lightingDiffuse" if model else ("exactVertex" if m.transmission > 0 else "identity")
	fmt.sbprintf(b, "\n\t\trgbGen %s\n", rgb)
	strings.write_string(b, "\t}\n")
}

@(private)
glass_alpha :: proc(pixels: []u8, transmission: f32) {
	opacity := q3_glass_opacity(transmission)
	for i := 3; i < len(pixels); i += 4 do pixels[i] = u8(math.round(f32(pixels[i]) * opacity))
}

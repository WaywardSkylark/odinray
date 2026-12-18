// SPDX-License-Identifier: GPL-2.0-or-later
// Quake III / OpenArena shader script generation for materials and the sky.
package quake3

import "core:fmt"
import "core:math"
import "core:strings"
import "src:games/quake"
import "src:maths"
import "src:levels"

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

skybox_name :: proc(dir, suffix: string) -> string {
	return fmt.tprintf("env/%s_%s.tga", dir, suffix)
}

// Build the level's shader script (scripts/<asset folder>.shader). Each material gets a small shader over its solid TGA, and the
// seal's sky shader carries the sky surfaceparm, skyParms and q3map_sun sun. Caller deletes it.
build_shader :: proc(lvl: ^levels.Level) -> string {
	b := strings.builder_make(context.allocator)
	dir := levels.asset_dir(lvl)
	material_count := max(len(lvl.materials), 1)
	for i in 0 ..< material_count {
		if i < len(lvl.materials) && lvl.materials[i].transmission > 0 {
			write_glass_shader(&b, dir, i, lvl.materials[i].transmission)
			continue
		}
		strings.write_string(&b, material_shader_name(dir, i))
		strings.write_string(&b, "\n{\n\tqer_editorimage ")
		strings.write_string(&b, material_image_name(dir, i))
		strings.write_string(&b, "\n\t{\n\t\tmap $lightmap\n\t\trgbGen identity\n\t}\n\t{\n\t\tmap ")
		strings.write_string(&b, material_image_name(dir, i))
		strings.write_string(&b, "\n\t\tblendFunc GL_DST_COLOR GL_ZERO\n\t\trgbGen identity\n\t}\n}\n\n")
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

// How opaque glass looks in Quake III, for its shader and the game preview: 1 for a solid material.
q3_glass_opacity :: proc(transmission: f32) -> f32 {
	if transmission <= 0 do return 1
	return clamp(1 - 0.7 * transmission, 0.3, 1)
}

// Glass: the material's colour blended over what is behind, both sides drawn, lit by nothing
// (so it has no lightmap) and marked translucent so q3map2 lets light through it.
@(private)
write_glass_shader :: proc(b: ^strings.Builder, dir: string, index: int, transmission: f32) {
	alpha := q3_glass_opacity(transmission)
	strings.write_string(b, material_shader_name(dir, index))
	strings.write_string(b, "\n{\n\tqer_editorimage ")
	strings.write_string(b, material_image_name(dir, index))
	strings.write_string(b, "\n\tqer_trans ")
	quake.wfloat(b, alpha)
	strings.write_string(b, "\n\tsurfaceparm trans\n\tsurfaceparm nolightmap\n\tsurfaceparm nomarks\n\tcull none\n\t{\n\t\tmap ")
	strings.write_string(b, material_image_name(dir, index))
	strings.write_string(b, "\n\t\tblendFunc blend\n\t\trgbGen identity\n\t\talphaGen const ")
	quake.wfloat(b, alpha)
	strings.write_string(b, "\n\t}\n}\n\n")
}

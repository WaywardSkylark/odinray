// SPDX-License-Identifier: GPL-2.0-or-later
// One thing of the scene as an MD3 with its pictures, for a package.
package quake3

import "core:fmt"
import "core:math/linalg"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "src:games/quake"
import "src:levels"
import "src:maths"
import "src:scene"
import "src:texture"

// The model as the file holds it: as big as `scale` makes it in the scene, in the game's units, with the material's
// pattern laid on the parts that have no picture of their own; looks is each group's material. It shares what doesn't change with m; the rest is in temp
// memory. A model with keys has to be baked first.
model_to_export :: proc(m: scene.Mesh, looks: []levels.Material, scale: scene.Vec3, game := Game.Quake3) -> scene.Mesh {
	context.allocator = context.temp_allocator
	out := m
	sized :: proc(points: []scene.Vec3, by: scene.Vec3) -> [dynamic]scene.Vec3 {
		list := make([dynamic]scene.Vec3, len(points))
		for p, i in points do list[i] = p * by
		return list
	}
	first := m.positions[:] if len(m.frames) > 0 else scene.mesh_points(m)
	out.corners = slice.clone_to_dynamic(m.corners[:])
	prop := levels.Prop{mesh = m}
	prop.mesh.positions = sized(first, scale)
	for look, i in looks {
		if _, done := slice.linear_search(looks[:i], look); done || !levels.patterned(look) do continue
		prop.mesh.corners = out.corners
		prop.mesh.faces = slice.clone_to_dynamic(m.faces[:])
		for &f in prop.mesh.faces do f.group = 0 if !own_picture(m, int(f.group)) && !(game == .Boxer && scene.group_mask(m, int(f.group)) != "") && looks[min(int(f.group), len(looks) - 1)] == look else 1
		out.corners = levels.prop_corners(&prop, look, true)
	}
	if scale.x * scale.y * scale.z < 0 do for f in m.faces do slice.reverse(out.corners[f.first:][:f.count])
	by := scale * quake.Q1_SCALE
	out.positions = sized(first, by)
	out.frames = make([dynamic][dynamic]scene.Vec3, len(m.frames))
	for f, i in m.frames do out.frames[i] = sized(f[:], by)
	out.kept_normals, out.kept_triangles = {}, {}
	if raw_data(first) == raw_data(m.positions) {   // not in a pose
		whole := m
		scene.mesh_take_normals(&out, &whole, linalg.matrix4_scale(by))
	}
	out.tags = make([dynamic]scene.Mesh_Tag, len(m.tags))
	for tag, i in m.tags {
		out.tags[i] = {name = tag.name, frames = slice.clone_to_dynamic(tag.frames[:])}
		for &f in out.tags[i].frames do f.origin *= by
	}
	return out
}

@(private = "file")
own_picture :: proc(m: scene.Mesh, group: int) -> bool {
	return group < len(m.group_images) && m.group_images[group] != "" || group < len(m.group_texture_paths) && m.group_texture_paths[group] != ""
}

// What Quake III would refuse of a model from model_to_export.
model_over :: proc(m: scene.Mesh, limits := quake.GAME_LIMITS) -> (over: Player_Over) {
	over.splits = true
	parts_over(m, .Legs, &over, limits)
	return
}

// The files of a model from model_to_export: STEM.md3, which is the last one, and before it a picture for each different
// one it wears, STEM.tga or STEM_1.tga and on. Free them with player_entries_free. optimize is as in build_player.
// far adds its far versions, STEM_1.md3 and STEM_2.md3; what message says of them may come with ok.
// looks is each group's material, whose colour tints the model's own pictures, as it does in the scene.
build_model :: proc(m: scene.Mesh, looks: []levels.Material, stem: string, optimize: bool, game := Game.Quake3, far := false) -> (entries: [dynamic]Zip_Entry, ok: bool, message: string) {
	if len(stem) + len("_99.tga") > 63 do return nil, false, fmt.tprintf("%s.md3 is too long a name for the game", stem)
	m := m
	used := make([]bool, max(len(m.groups), 1), context.temp_allocator)
	for f in m.faces do if int(f.group) < len(used) do used[f.group] = true
	files := make([]int, len(used), context.temp_allocator)   // each group's picture, by its place in pictures
	Skin :: struct { tex: ^texture.Texture, look: levels.Material, mask: ^texture.Texture }   // no tex: the material's; mask: the painted finish, for Boxer alone
	masked := false
	pictures := make([dynamic]Skin, context.temp_allocator)
	warnings := strings.builder_make(context.temp_allocator)
	original := make([]string, len(used), context.temp_allocator)
	for u, g in used {
		if !u do continue
		look := looks[min(g, len(looks) - 1)]
		shader := m.group_shaders[g] if g < len(m.group_shaders) else ""
		mask: ^texture.Texture
		if game == .Boxer && scene.group_mask(m, g) != "" {
			if mask = texture.load_mesh_mask(&m, g); mask == nil {
				if len(strings.to_string(warnings)) > 0 do strings.write_byte(&warnings, '\n')
				fmt.sbprintf(&warnings, "Surface %s: the picture of its painted finish can't be read", m.groups[g])
			} else do masked = true
		}
		if shader != "" && !look.changed_look && mask == nil {
			original[g] = m.group_shaders[g]
			if _, loaded, _ := texture.load_mesh_group(&m, g); !loaded {
				missing_preview(&warnings, &m, g)
			}
			continue
		}
		tex: ^texture.Texture
		if own_picture(m, g) {
			why: string
			if tex, ok, why = texture.load_mesh_group(&m, g); !ok {
				if shader == "" do return nil, false, fmt.tprintf("the picture of %s can't be read: %s", m.groups[g], why)
				missing_preview(&warnings, &m, g, false)
			}
		}
		look.changed_look = false
		skin := Skin{tex, look, mask}
		if tex == nil && mask != nil && levels.patterned(look) {   // the mask lies on the model's own places, a pattern doesn't
			skin.look.pattern, skin.look.graph = {}, {}
			if len(strings.to_string(warnings)) > 0 do strings.write_byte(&warnings, '\n')
			fmt.sbprintf(&warnings, "Surface %s: its look's pattern is left out under the painted finish", m.groups[g] if g < len(m.groups) else "")
		}
		if tex != nil {
			if game == .Boxer {
				skin.look.pattern, skin.look.graph = {}, {}
			} else {
				skin.look = {color = skin.look.color}
			}
		}
		at, had := slice.linear_search(pictures[:], skin)
		if !had {
			at = len(pictures)
			append(&pictures, skin)
		}
		files[g] = at
	}
	if masked && len(stem) + len("_99_mask.tga") > 63 do return nil, false, fmt.tprintf("%s_mask.tga is too long a name for the game", stem)
	name :: proc(stem: string, at, count: int) -> string {
		return fmt.tprintf("%s.tga", stem) if count == 1 else fmt.tprintf("%s_%d.tga", stem, at + 1)
	}
	m.group_images = make([dynamic]string, len(used), context.temp_allocator)
	for at, g in files {
		image := name(stem, at, len(pictures))
		m.group_images[g] = original[g] if original[g] != "" else image
		if game == .Boxer && original[g] == "" do m.group_images[g] = image[:len(image) - 4]
		if used[g] && original[g] == "" && g < len(m.group_shaders) {
			if len(strings.to_string(warnings)) > 0 do strings.write_byte(&warnings, '\n')
			if m.group_shaders[g] == "" {
				fmt.sbprintf(&warnings, "Surface %s uses the new picture %s", m.groups[g], image)
			} else {
				fmt.sbprintf(&warnings, "Surface %s changed. Replaced shader %s with %s", m.groups[g], m.group_shaders[g], image)
			}
		}
	}
	bytes: []u8
	fit := quake.MD3_Fit.Game if optimize else .Format
	bytes, ok, message = quake.write_md3(m, fmt.tprintf("%s.md3", stem), fit, target(game).limits)
	if !ok do return nil, false, message
	if far do if note := add_far(&entries, m, stem, fit, target(game).limits); note != "" {
		if len(strings.to_string(warnings)) > 0 do strings.write_byte(&warnings, '\n')
		strings.write_string(&warnings, note)
	}
	script := strings.builder_make(context.temp_allocator)
	for skin, at in pictures {
		image := name(stem, at, len(pictures))
		if game == .Boxer {
			strings.write_string(&script, image[:len(image) - 4])
			strings.write_string(&script, "\n{")
			mask := ""
			if skin.mask != nil {   // plain numbers: 32 bits, as they are
				mask = fmt.tprintf("%s_mask.tga", image[:len(image) - 4])
				append(&entries, Zip_Entry{strings.clone(mask), texture.tga_bytes(skin.mask.pixels, skin.mask.width, skin.mask.height, 4)})
			}
			material_stage(&script, image, skin.look, model = true, mask = mask)
			strings.write_string(&script, "}\n\n")
		}
		data: []u8
		tex, look := skin.tex, skin.look
		if tex == nil do data = build_material_tga(look, target(game).tiles, game == .Boxer)
		else {
			rgba := slice.clone(tex.pixels, context.temp_allocator)
			if look.color != {1, 1, 1} {
				tint: [3][256]u8
				for &row, k in tint do for &v, i in row do v = u8(maths.to_srgb8(texture.srgb_to_linear(f32(i) / 255) * look.color[k]))
				for i := 0; i < len(rgba); i += 4 do for k in 0 ..< 3 do rgba[i + k] = tint[k][rgba[i + k]]
			}
			if game == .Boxer && look.transmission > 0 do glass_alpha(rgba, look.transmission)
			data = picture_tga(rgba, tex.width, tex.height)
		}
		append(&entries, Zip_Entry{strings.clone(image), data})
	}
	if text := strings.to_string(script); text != "" {
		key, _ := strings.replace_all(stem, "/", "_", context.temp_allocator)
		append(&entries, Zip_Entry{fmt.aprintf("scripts/%s.shader", key), slice.clone(transmute([]u8)text)})
	}
	append(&entries, Zip_Entry{fmt.aprintf("%s.md3", stem), bytes})
	return entries, true, strings.to_string(warnings)
}

// A missing preview does not make a referenced shader invalid in the game.
@(private = "file")
missing_preview :: proc(b: ^strings.Builder, m: ^scene.Mesh, g: int, keep := true) {
	shader := m.group_shaders[g]
	if len(strings.to_string(b^)) > 0 do strings.write_byte(b, '\n')
	fmt.sbprintf(b, "Surface %s %s shader %s. No preview. ", m.groups[g], "keeps" if keep else "used", shader)
	if m.source == "" || strings.has_prefix(m.source, texture.GAME_FILE) {
		fmt.sbprintf(b, "Tried scripts/*.shader and %s in the game packages", m.group_texture_paths[g] if g < len(m.group_texture_paths) && m.group_texture_paths[g] != "" else shader)
		return
	}
	root, pictures := quake.model_scripts(m.source)
	image, found := pictures[strings.to_lower(shader, context.temp_allocator)]
	fmt.sbprintf(b, "Shader %s in %sscripts/*.shader. Tried ", "found" if found else "not found", root)
	if found do fmt.sbprintf(b, "%s, ", strings.concatenate({root, image}, context.temp_allocator))
	fmt.sbprintf(b, "%s/%s and %s%s (.tga, .jpg, .png)", filepath.dir(m.source), shader, root, shader)
}

// The far versions of a model, STEM_1.md3 and STEM_2.md3, which the game shows when it is small on the screen. note
// says which has more triangles than it should, because fewer would show. The game wants no _2 without a _1.
@(private)
add_far :: proc(entries: ^[dynamic]Zip_Entry, m: scene.Mesh, stem: string, fit: quake.MD3_Fit, limits: quake.MD3_Limits, keep_rims := false) -> (note: string) {
	full := 0
	for f in m.faces do full += max(int(f.count) - 2, 0)
	if full == 0 do return ""
	shares, outline := scene.FAR_SHARES, scene.FAR_OUTLINE
	last := full
	for share, i in shares {
		name := fmt.tprintf("%s_%d.md3", stem, i + 1)
		file := name[strings.last_index_byte(name, '/') + 1:]
		far, _ := scene.mesh_far(m, share, outline[i], keep_rims)
		defer scene.mesh_destroy(&far)
		if len(far.faces) >= last do return fmt.tprintf("%s%sno %s, fewer triangles would show", note, "; " if note != "" else "", file)
		last = len(far.faces)
		bytes, ok, why := quake.write_md3(far, name, fit, limits)
		if !ok do return fmt.tprintf("%s%sno %s: %s", note, "; " if note != "" else "", file, why)
		append(entries, Zip_Entry{strings.clone(name), bytes})
		if f32(last) > f32(full) * share * 1.02 + 1 do note = fmt.tprintf("%s%s%s keeps %d of %d triangles, fewer would show", note, "; " if note != "" else "", file, last, full)
	}
	return
}

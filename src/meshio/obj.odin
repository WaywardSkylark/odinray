// SPDX-License-Identifier: GPL-2.0-or-later
// Reading and writing Wavefront OBJ, the plain-text mesh format every 3D program understands.
// Kept: points, texture positions, faces of any size, groups, smoothing. Dropped: normals (they
// are worked out from the faces), materials (the scene's materials are used), curves.
package meshio

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "src:games/quake"
import "src:lib/savefile"
import "src:paint"
import "src:scene"
import "src:texture"

@(private)
meshio_native_path :: proc(path: string) -> string {
	if path == "" do return path
	native, err := os.replace_path_separators(path, rune(filepath.SEPARATOR), context.temp_allocator)
	return native if err == nil else path
}

@(private)
obj_dir_of :: proc(path: string) -> string {
	for i := len(path) - 1; i >= 0; i -= 1 {
		if path[i] == '/' || path[i] == '\\' do return path[:i + 1]
	}
	return ""
}

// The name after a line's first word, spaces inside it included.
@(private)
obj_name :: proc(line: string) -> string {
	s := strings.trim_space(line)
	at := strings.index_any(s, " \t")
	return strings.trim_space(s[at:]) if at >= 0 else ""
}

@(private)
obj_read_mtl :: proc(materials: ^map[string]string, base_dir, mtl_name: string) {
	if mtl_name == "" do return
	base := meshio_native_path(base_dir)
	name := meshio_native_path(mtl_name)
	path := name
	if !strings.has_prefix(name, "/") && !strings.has_prefix(name, "\\") do path = strings.concatenate({base, name}, context.temp_allocator)
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return
	text := string(data)
	rest_text := text
	current := ""
	for line in strings.split_lines_iterator(&rest_text) {
		s := strings.trim_space(line)
		if s == "" || strings.has_prefix(s, "#") do continue
		fields := strings.fields(s, context.temp_allocator)
		if len(fields) == 0 do continue
		switch fields[0] {
		case "newmtl":
			if len(fields) > 1 do current = strings.clone(obj_name(s), context.temp_allocator)
		case "map_Kd":
			if current == "" do continue
			value := strings.trim_space(s[len("map_Kd"):])
			if len(value) >= 2 && ((value[0] == '"' && value[len(value) - 1] == '"') || (value[0] == '\'' && value[len(value) - 1] == '\'')) {
				value = value[1:len(value) - 1]
			}
			if value != "" do materials[current] = strings.clone(value, context.temp_allocator)
		}
	}
}

// The message is static or temporary text; when ok is false the mesh is empty.
read_obj :: proc(text: string, base_dir: string = "") -> (m: scene.Mesh, ok: bool, message: string) {
	bdir := meshio_native_path(base_dir)
	materials := make(map[string]string, context.temp_allocator)
	current_material := ""
	Part :: struct { name, material: string }
	parts := make(map[Part]u16, context.temp_allocator)
	part := ""
	uvs := make([dynamic][2]f32, context.temp_allocator)
	face_v := make([dynamic]u32, context.temp_allocator)
	face_uv := make([dynamic][2]f32, context.temp_allocator)
	group: u16 = 0
	group_used := false   // a face has been read since the part or material last changed
	smooth := false
	fail :: proc(m: ^scene.Mesh, line_no: int, what: string) -> (scene.Mesh, bool, string) {
		scene.mesh_destroy(m)
		return {}, false, fmt.tprintf("line %d: %s", line_no, what)
	}
	rest := text
	line_no := 0
	recipe := ""
	for line in strings.split_lines_iterator(&rest) {
		line_no += 1
		if strings.has_prefix(line, OBJ_RECIPE) {
			recipe = line[len(OBJ_RECIPE):]
			continue
		}
		f := strings.fields(line, context.temp_allocator)
		if len(f) == 0 || strings.has_prefix(f[0], "#") do continue
		switch f[0] {
		case "v":
			if len(f) < 4 do return fail(&m, line_no, "a point needs three numbers")
			p: scene.Vec3
			for i in 0 ..< 3 {
				v, num_ok := strconv.parse_f32(f[i + 1])
				if !num_ok do return fail(&m, line_no, "a point needs three numbers")
				p[i] = v
			}
			append(&m.positions, p)
		case "vt":
			uv: [2]f32
			for i in 0 ..< min(2, len(f) - 1) do uv[i], _ = strconv.parse_f32(f[i + 1])
			uv.y = 1 - uv.y   // OBJ counts v from the bottom; odinray, glTF and Quake from the top
			append(&uvs, uv)
		case "mtllib":
			rest_mtl := strings.trim_space(line[len("mtllib"):])
			if rest_mtl != "" do obj_read_mtl(&materials, bdir, rest_mtl)
		case "g", "o":
			// The first name since the last face counts.
			if group_used || part == "" do part = obj_name(line) if len(f) > 1 else "part"
			group_used = false
		case "usemtl":
			// Another material in the middle of a part starts one named after it.
			if len(f) < 2 || obj_name(line) == current_material && part != "" do continue
			current_material = obj_name(line)
			if group_used || part == "" do part = current_material
			group_used = false
		case "s":
			smooth = len(f) > 1 && f[1] != "off" && f[1] != "0"
		case "f":
			clear(&face_v)
			clear(&face_uv)
			for corner in f[1:] {
				parts := strings.split(corner, "/", context.temp_allocator)
				vi, v_ok := strconv.parse_int(parts[0])
				if !v_ok do return fail(&m, line_no, "a face corner is not a number")
				if vi < 0 do vi += len(m.positions) + 1   // negative counts back from the newest point
				if vi < 1 || vi > len(m.positions) do return fail(&m, line_no, "a face names a point that does not exist")
				uv: [2]f32
				if len(parts) > 1 && parts[1] != "" {
					ti, _ := strconv.parse_int(parts[1])
					if ti < 0 do ti += len(uvs) + 1
					if ti >= 1 && ti <= len(uvs) do uv = uvs[ti - 1]
				}
				append(&face_v, u32(vi - 1))
				append(&face_uv, uv)
			}
			if len(face_v) < 3 do continue   // a line or a point: nothing to draw
			if !group_used {
				// A name and material seen before are the same group: parts may take turns in a file.
				if part == "" do part = "part"
				key := Part{part, current_material}
				known: bool
				if group, known = parts[key]; !known {
					group = u16(len(m.groups))
					parts[key] = group
					append(&m.groups, strings.clone(part))
					append(&m.group_images, strings.clone(materials[current_material]))
				}
			}
			scene.mesh_add_face(&m, face_v[:], face_uv[:], group, smooth)
			group_used = true
		}
	}
	if len(m.faces) == 0 do return fail(&m, line_no, "no faces found")
	if recipe != "" {
		if note, err := json.parse_string(recipe, allocator = context.temp_allocator); err == .None {
			if o, is_obj := gltf_obj(note); is_obj do recipe_from_json(&m, o)
		}
	}
	return m, true, ""
}

@(private)
obj_material_name :: proc(m: scene.Mesh, group: int) -> string {
	name := "part"
	if group >= 0 && group < len(m.groups) && m.groups[group] != "" do name = m.groups[group]
	b := strings.builder_make(context.temp_allocator)
	for ch in transmute([]u8)name {
		if ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' do strings.write_byte(&b, '_')
		else do strings.write_byte(&b, ch)
	}
	return strings.to_string(b)
}

// The caller owns the text. Points no face uses are left out.
write_obj :: proc(m: scene.Mesh, mtl_name: string = "") -> string {
	b := strings.builder_make()
	strings.write_string(&b, "# odinray mesh\n")
	if recipe := recipe_json(m); recipe != "" do fmt.sbprintf(&b, "%s%s\n", OBJ_RECIPE, recipe)
	if mtl_name != "" do fmt.sbprintf(&b, "mtllib %s\n", mtl_name)
	number := make([]u32, len(m.positions), context.temp_allocator)   // a point's number in the file; 0 is unused
	for f in m.faces do for i in f.first ..< f.first + f.count do number[m.corners[i].vertex] = 1
	next: u32 = 0
	for p, i in m.positions {
		if number[i] == 0 do continue
		next += 1
		number[i] = next
		fmt.sbprintf(&b, "v %v %v %v\n", p.x, p.y, p.z)
	}
	textured := false
	for c in m.corners do if c.uv != {} {
		textured = true
		break
	}
	if textured do for c in m.corners do fmt.sbprintf(&b, "vt %v %v\n", c.uv.x, 1 - c.uv.y)
	group := -1
	smooth := false
	for f in m.faces {
		if int(f.group) != group {
			group = int(f.group)
			fmt.sbprintf(&b, "g %s\n", m.groups[group] if group < len(m.groups) else "part")
			fmt.sbprintf(&b, "usemtl %s\n", obj_material_name(m, group))
		}
		if f.smooth != smooth {
			smooth = f.smooth
			strings.write_string(&b, "s 1\n" if smooth else "s off\n")
		}
		strings.write_string(&b, "f")
		for i in f.first ..< f.first + f.count {
			if textured {
				fmt.sbprintf(&b, " %d/%d", number[m.corners[i].vertex], i + 1)
			} else {
				fmt.sbprintf(&b, " %d", number[m.corners[i].vertex])
			}
		}
		strings.write_string(&b, "\n")
	}
	return strings.to_string(b)
}

load_obj :: proc(path: string) -> (m: scene.Mesh, ok: bool, message: string) {
	native := meshio_native_path(path)
	data, err := os.read_entire_file(native, context.temp_allocator)
	if err != nil do return {}, false, "could not read the file"
	m, ok, message = read_obj(string(data), obj_dir_of(native))
	if ok {
		m.source = strings.clone(path)
		m.saved = m.version
	}
	return
}

@(private)
obj_path_stem :: proc(path: string) -> string {
	base := path
	for i := len(path) - 1; i >= 0; i -= 1 {
		if path[i] == '/' || path[i] == '\\' {
			base = path[i + 1:]
			break
		}
	}
	lower := strings.to_lower(base, context.temp_allocator)
	if strings.has_suffix(lower, ".obj") do return base[:len(base) - 4]
	return base
}

// colors: each group's own, for a mesh with several looks.
save_obj :: proc(path: string, m: scene.Mesh, colors: []scene.Vec3 = nil) -> bool {
	m := m
	native := meshio_native_path(path)
	stem := obj_path_stem(native)
	mtl_basename := fmt.aprintf("%s.odinray.mtl", stem, allocator = context.temp_allocator)
	obj_dir := obj_dir_of(native)
	mtl_path := strings.concatenate({obj_dir, mtl_basename}, context.temp_allocator)
	used_group := make([]bool, len(m.groups), context.temp_allocator)
	for f in m.faces do if int(f.group) < len(used_group) do used_group[f.group] = true
	Mtl_Entry :: struct { material, image: string, group: int }
	entries: [dynamic]Mtl_Entry
	entries.allocator = context.temp_allocator
	for g in 0 ..< len(m.groups) {
		if !used_group[g] do continue
		img := m.group_images[g] if g < len(m.group_images) else ""
		resolved := texture.resolve_mesh_group_image(&m, g)
		if resolved == "" && img != "" {
			candidate := meshio_native_path(strings.concatenate({obj_dir, img}, context.temp_allocator))
			if os.exists(candidate) do resolved = candidate
		}
		if resolved == "" || strings.has_prefix(resolved, "data:") || strings.has_prefix(resolved, "DATA:") {
			if g < len(colors) do append(&entries, Mtl_Entry{material = obj_material_name(m, g), group = g})
			continue
		}
		out_path := resolved
		base := obj_dir if obj_dir != "" else "."
		if rel, rerr := filepath.rel(base, resolved, context.temp_allocator); rerr == .None && rel != "" do out_path = rel
		append(&entries, Mtl_Entry{obj_material_name(m, g), savefile.written_path(out_path, allocator = context.temp_allocator), g})
	}
	if len(entries) > 0 {
		// Only replace a material file that carries our marker.
		if os.exists(mtl_path) {
			old, rerr := os.read_entire_file(mtl_path, context.temp_allocator)
			if rerr != nil do return false
			if !strings.has_prefix(string(old), "# odinray material\n") do return false
		}
		mtl := strings.builder_make()
		defer strings.builder_destroy(&mtl)
		strings.write_string(&mtl, "# odinray material\n")
		for e in entries {
			fmt.sbprintf(&mtl, "newmtl %s\n", e.material)
			if e.group < len(colors) do fmt.sbprintf(&mtl, "Kd %v %v %v\n", colors[e.group].r, colors[e.group].g, colors[e.group].b)
			if e.image != "" do fmt.sbprintf(&mtl, "map_Kd %s\n", e.image)
			strings.write_byte(&mtl, '\n')
		}
		if savefile.write(mtl_path, transmute([]u8)strings.to_string(mtl)) != nil do return false
	}
	text := write_obj(m, mtl_basename if len(entries) > 0 else "")
	defer delete(text)
	return savefile.write(native, transmute([]u8)text) == nil
}

// Name a mesh's pictures by their whole paths: those beside its file are found from its folder, so
// this goes before the mesh gets another file.
pin_pictures :: proc(m: ^scene.Mesh) {
	for len(m.group_images) < len(m.groups) do append(&m.group_images, strings.clone(""))
	for len(m.group_texture_paths) < len(m.groups) do append(&m.group_texture_paths, strings.clone(""))
	for &img, g in m.group_images {
		if img == "" || strings.has_prefix(img, "data:") do continue
		if found := texture.resolve_mesh_group_image(m, g); found != "" {
			abs, aerr := filepath.abs(found, context.temp_allocator)
			pinned := strings.clone(abs if aerr == nil else found)
			delete(img)
			img = pinned
			if g < len(m.group_texture_paths) {
				delete(m.group_texture_paths[g])
				m.group_texture_paths[g] = strings.clone(pinned)
			}
		}
	}
}

// Whether a mesh has something from a game's model file that OBJ has no place for.
@(private)
obj_loses :: proc(m: scene.Mesh) -> bool {
	if len(m.group_shaders) + len(m.frames) + len(m.tags) + len(m.frame_loops) + len(m.kept_triangles) > 0 do return true
	for v in m.group_alpha_cutoff do if v > 0 do return true
	for v in m.group_opacity do if v > 0 do return true
	for v in m.group_emission do if v != {} do return true
	for v in m.group_fullbright do if v != "" do return true
	return false
}

// Before a scene is saved: write every mesh that has changed, or has never had a file, to its
// OBJ. A mesh with no file gets one beside the scene: "room.odinray" gives "room-mesh2.obj".
// Meshes no visible node uses are left alone.
save_scene_meshes :: proc(s: ^scene.Scene, scene_path: string, copy_only := false) -> bool {
	sp := meshio_native_path(scene_path)
	all_ok := paint.paint_save_scene(s, sp, copy_only)
	for &m, i in s.meshes {
		used := false
		has_node_color := false
		node_color := scene.Vec3{}
		for n in s.nodes {
			if n.hidden do continue
			if shape, is_shape := n.kind.(scene.Shape); is_shape {
				if ref, is_mesh := shape.(scene.Mesh_Ref); is_mesh && int(ref.mesh) == i + 1 {
					if !used && int(n.material) >= 0 && int(n.material) < len(s.materials) {
						node_color = s.materials[int(n.material)].color
						has_node_color = true
					}
					used = true
				}
			}
		}
		if !used || (m.source != "" && m.saved == m.version) do continue
		base := strings.trim_suffix(sp, ".odinray")
		rigged := len(m.bones) > 0
		prelit := scene.mesh_has_colors(m)   // OBJ has no corner colours either
		if m.source == "" {
			embedded_images := false
			for g in 0 ..< len(m.groups) {
				img := m.group_images[g] if g < len(m.group_images) else ""
				resolved := texture.resolve_mesh_group_image(&m, g)
				if strings.has_prefix(img, "data:") || strings.has_prefix(img, "DATA:") || strings.has_prefix(resolved, "data:") || strings.has_prefix(resolved, "DATA:") {
					embedded_images = true
					break
				}
			}
			// (OBJ has no place for baked light: a mesh with a lightmap goes in a .glb)
			if rigged || prelit || embedded_images || m.lightmap != "" || obj_loses(m) do m.source = fmt.aprintf("%s-mesh%d.glb", base, i + 1)
			else do m.source = fmt.aprintf("%s-mesh%d.obj", base, i + 1)
		}
		// Never write over an imported file (OBJ, glTF, MD2, MD3, MDL): only this scene's own side
		// files are rewritten; any other source moves to a side .glb beside the scene.
		source_native := meshio_native_path(m.source)
		side_target := fmt.aprintf("%s-mesh%d.glb", base, i + 1, allocator = context.temp_allocator)
		side_obj := fmt.aprintf("%s-mesh%d.obj", base, i + 1, allocator = context.temp_allocator)
		needs_side_glb := source_native != side_target && (rigged || prelit || source_native != side_obj)
		if needs_side_glb {
			pin_pictures(&m)
			delete(m.source)
			m.source = fmt.aprintf("%s-mesh%d.glb", base, i + 1)
		}
		color_arg: Maybe(scene.Vec3) = nil
		if has_node_color do color_arg = node_color
		if save_mesh(m.source, m, color_arg, name_game_files = true) {
			m.saved = m.version
		} else {
			all_ok = false
		}
	}
	return all_ok
}

// The colour an imported model's material starts with: white when it has pictures, since the
// picture is multiplied by it and grey would darken it; light grey otherwise.
import_color :: proc(m: scene.Mesh) -> scene.Vec3 {
	m := m
	if m.has_import_color do return m.import_color
	for g in 0 ..< len(m.groups) {
		if texture.resolve_mesh_group_image(&m, g) != "" do return {1, 1, 1}
	}
	return {0.7, 0.7, 0.7}
}

// Reads a model in a game's files by its texture.GAME_FILE name; src/games sets it at start. When it
// can't, m is a box that stands in for it, and the caller's all the same.
game_model_read: proc(name: string) -> (m: scene.Mesh, ok: bool, message: string)

// Read a model by its file name's ending: known formats, otherwise OBJ; or out of a game's files.
load_mesh :: proc(path: string) -> (m: scene.Mesh, ok: bool, message: string) {
	if strings.has_prefix(path, texture.GAME_FILE) {
		if game_model_read == nil do return {}, false, "no games are known"
		m, ok, message = game_model_read(path)
		if !ok do scene.mesh_destroy(&m)
		return
	}
	lower := strings.to_lower(path, context.temp_allocator)
	if strings.has_suffix(lower, ".md2") do return quake.load_md2(path)
	if strings.has_suffix(lower, ".mdl") do return quake.load_mdl(path)
	if strings.has_suffix(lower, ".md3") do return quake.load_md3(path)
	if strings.has_suffix(lower, ".gltf") || strings.has_suffix(lower, ".glb") do return load_gltf(path)
	return load_obj(path)
}

// Write a mesh in the format its file name asks for. name_game_files: for a scene's own side file,
// where a picture in a game's files is named and not copied.
save_mesh :: proc(path: string, m: scene.Mesh, material_color: Maybe(scene.Vec3) = nil, name_game_files := false) -> bool {
	lower := strings.to_lower(path, context.temp_allocator)
	// Quake's model formats store whole frames: a model animated by keys is baked into them.
	if len(m.keys) > 0 && (strings.has_suffix(lower, ".md2") || strings.has_suffix(lower, ".mdl") || strings.has_suffix(lower, ".md3")) {
		baked := scene.mesh_bake_keys(m)
		defer scene.mesh_destroy(&baked)
		clear(&baked.keys)
		return save_mesh(path, baked, material_color)
	}
	if strings.has_suffix(lower, ".md2") {
		ok, _ := quake.save_md2(path, m)
		return ok
	}
	if strings.has_suffix(lower, ".mdl") {
		ok, _ := quake.save_mdl(path, m)
		return ok
	}
	if strings.has_suffix(lower, ".md3") {
		ok, _ := quake.save_md3(path, m)
		return ok
	}
	if strings.has_suffix(lower, ".glb") {
		ok, _ := save_glb(path, m, material_color, name_game_files = name_game_files)
		return ok
	}
	if strings.has_suffix(lower, ".gltf") {
		ok, _ := save_gltf(path, m, material_color)
		return ok
	}
	return save_obj(path, m)
}

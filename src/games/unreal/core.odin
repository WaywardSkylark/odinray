// SPDX-License-Identifier: GPL-2.0-or-later
// Unreal Tournament and UT2004 as game cores: the textures and the meshes in their packages. A thing is named "Textures/Ancient.utx#Group.Name", as the editor groups them.
package unreal

import "core:fmt"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "src:games/gamecore"
import "src:games/quake"
import "src:maths"
import "src:scene"

CORE_UT99 :: gamecore.Core{
	code = "ut99", name = "UT99",
	model_units = 1,   // read at odinray's size
	mark = "System/Botpack.u",
	open = ut99_open, close = core_close, list = core_list, sources = ut99_sources, list_by_source = true, picture = core_picture, model = core_model, item = core_item, level_name = core_level_name,
}
CORE_UT2004 :: gamecore.Core{
	code = "ut2004", name = "UT2004",
	model_units = 1,
	mark = "System/XGame.u",
	open = ut2004_open, close = core_close, list = core_list, sources = ut2004_sources, list_by_source = true, picture = core_picture, model = core_model, item = core_item, level_name = core_level_name,
}

@(private = "file")
Core_Files :: struct {
	code:   string,
	finder: Texture_Finder,
	names:  []string,   // the packages, in order; the index's own strings
}

@(private = "file")
ut99_open :: proc(folder: string) -> (rawptr, string) { return core_open(folder, "ut99", "botpack") }
@(private = "file")
ut2004_open :: proc(folder: string) -> (rawptr, string) { return core_open(folder, "ut2004", "xgame") }

// Both games have the same folders; each has a package of its own by which it is known.
@(private = "file")
core_open :: proc(folder, code, own: string) -> (files: rawptr, why: string) {
	idx: Package_Index
	package_index_add_root(&idx, strings.trim_space(folder))
	if package_index_find(idx, own) == "" {
		package_index_destroy(&idx)
		return nil, fmt.tprintf("there is no System folder with %s.u in it", own)
	}
	f := new(Core_Files)
	f.code, f.finder.index = code, idx
	names := make([dynamic]string)
	for name in idx do append(&names, name)
	slice.sort(names[:])
	f.names = names[:]
	return f, ""
}

@(private = "file")
ut99_sources :: proc(folder: string) -> []gamecore.Source { return core_sources(folder, "botpack") }
@(private = "file")
ut2004_sources :: proc(folder: string) -> []gamecore.Source { return core_sources(folder, "xgame") }

@(private = "file")
core_sources :: proc(folder, own: string) -> []gamecore.Source {
	context.allocator = context.temp_allocator
	idx: Package_Index
	out: [dynamic]gamecore.Source
	package_index_add_root(&idx, strings.trim_space(folder), &out)
	if package_index_find(idx, own) == "" do return nil
	slice.sort_by(out[:], proc(a, b: gamecore.Source) -> bool { return package_key(a.path) < package_key(b.path) })   // the order core_list goes in
	return out[:]
}

@(private = "file")
package_key :: proc(path: string) -> string { return strings.to_lower(filepath.stem(path), context.temp_allocator) }

@(private = "file")
core_close :: proc(files: rawptr) {
	f := (^Core_Files)(files)
	delete(f.names)
	texture_finder_destroy(&f.finder)
	free(f)
}

// Where a package's export is, as a saved scene names it (temp memory).
@(private = "file")
core_path :: proc(file: string, p: ^Package, e: ^Export) -> string {
	name := e.name
	up := e.outer
	for _ in 0 ..< 16 {
		o := export_of(p, up)
		if o == nil do break
		name = strings.concatenate({o.name, ".", name}, context.temp_allocator)
		up = o.outer
	}
	return fmt.tprintf("%s/%s#%s", filepath.base(filepath.dir(file)), filepath.base(file), name)
}

@(private = "file")
is_picture :: proc(p: ^Package, e: ^Export) -> bool {
	class := strings.to_lower(export_class(p, e), context.temp_allocator)
	// a scripted one is drawn while the game runs: there is no picture in the file
	return strings.has_suffix(class, "texture") && class != "scriptedtexture" && class != "triggeredtexture"
}

@(private = "file")
is_model :: proc(p: ^Package, e: ^Export) -> bool {
	return is_moving_mesh(p, e) || is_ue2(p) && export_class(p, e) == "StaticMesh"
}

@(private = "file")
core_list :: proc(files: rawptr, step: int, found: gamecore.Found, user: rawptr) -> (done: bool) {
	f := (^Core_Files)(files)
	if step >= len(f.names) do return true
	p := finder_package(&f.finder, f.names[step])
	if p == nil do return false
	for &e in p.exports {
		if is_picture(p, &e) do found(user, {core_path(f.finder.open_path, p, &e), .Picture})
		else if is_model(p, &e) do found(user, {core_path(f.finder.open_path, p, &e), .Model})
	}
	return false
}

// The package and export a path names; ref is the export as an object reference.
@(private = "file")
core_find :: proc(f: ^Core_Files, path: string, model: bool) -> (p: ^Package, pkg_name: string, ref: int) {
	file, _ := gamecore.split_part(path)
	pkg_name = strings.to_lower(filepath.short_stem(filepath.base(file)), context.temp_allocator)
	p = finder_package(&f.finder, pkg_name)
	if p == nil do return nil, "", 0
	_, want := gamecore.split_part(path)
	for &e, i in p.exports {
		// the last name first: whole paths are put together only for the few that share it
		if !strings.has_suffix(want, e.name) || !(is_model(p, &e) if model else is_picture(p, &e)) do continue
		if _, name := gamecore.split_part(core_path(file, p, &e)); name == want do return p, pkg_name, i + 1
	}
	return nil, "", 0
}

// After a texture's name: its first colour is see-through, though the texture doesn't say so. A mesh's
// faces can ask for that. No name in a package has this sign.
@(private = "file")
MASKED :: "*"

@(private = "file")
core_picture :: proc(files: rawptr, path: string, max_side: int) -> (w, h, full_w, full_h: int, rgba: []u8, ok: bool) {
	f := (^Core_Files)(files)
	masked := strings.has_suffix(path, MASKED)
	p, _, ref := core_find(f, strings.trim_suffix(path, MASKED), model = false)
	if p == nil do return
	pic := read_texture(p, export_of(p, ref), max_side, masked) or_return
	return pic.w, pic.h, pic.width, pic.height, slice.clone(pic.rgba), true
}

// "Package.Group.Name"; only plain textures, for a level's file has to say the class as well.
@(private = "file")
core_level_name :: proc(files: rawptr, path: string) -> string {
	p, _, ref := core_find((^Core_Files)(files), path, model = false)
	if p == nil || export_class(p, export_of(p, ref)) != "Texture" do return ""
	file, name := gamecore.split_part(path)
	return fmt.tprintf("%s.%s", filepath.short_stem(filepath.base(file)), name)
}

@(private = "file")
core_model :: proc(files: rawptr, path: string, name_of: proc(code, path: string) -> string) -> (m: scene.Mesh, ok: bool, why: string) {
	f := (^Core_Files)(files)
	p, pkg_name, ref := core_find(f, path, model = true)
	if p == nil do return {}, false, "it is not in the game's files"
	if is_moving_mesh(p, export_of(p, ref)) {
		skins: []Skin
		m, skins, ok = moving_mesh_model(&f.finder, p, pkg_name, ref)
		if !ok do return {}, false, "this mesh is of a kind that can't be read"
		for skin, group in skins do core_model_picture(f, &m, group, skin, name_of)
		m.import_color, m.has_import_color = {1, 1, 1}, true
		return m, true, ""
	}
	mesh, read := read_static_mesh(p, export_of(p, ref))
	if !read || len(mesh.positions) == 0 do return {}, false, "this mesh is of a kind that can't be read"
	for v in mesh.positions do append(&m.positions, from_unreal(v, .UT2004))
	for s, si in mesh.sections {
		group := -1
		for tri in 0 ..< s.triangles {
			at := s.first_index + tri * 3
			if at + 3 > len(mesh.indices) do break
			vs: [3]u32
			uvs: [3][2]f32
			normal: [3]f32
			good := true
			for k in 0 ..< 3 {
				i := int(mesh.indices[at + k])
				if i >= len(mesh.positions) {
					good = false
					break
				}
				vs[k], uvs[k] = u32(i), mesh.uvs[i]
				normal += mesh.normals[i]
			}
			if !good do continue
			// seen from the side its corners' normals point to; swapping y and z turns the order about
			n := newell({mesh.positions[vs[0]], mesh.positions[vs[1]], mesh.positions[vs[2]]})
			if maths.dot(scene.Vec3(n), scene.Vec3(normal)) > 0 do vs[1], vs[2], uvs[1], uvs[2] = vs[2], vs[1], uvs[2], uvs[1]
			if group < 0 {
				group = len(m.groups)
				append(&m.groups, fmt.aprintf("part %d", si + 1))
			}
			scene.mesh_add_face(&m, vs[:], uvs[:], u16(group))
		}
		if group < 0 do continue
		for len(m.group_opacity) < group do append(&m.group_opacity, 0)
		append(&m.group_opacity, texture_finder_blend(&f.finder, pkg_name, s.material))
		core_model_picture(f, &m, group, {pkg = pkg_name, ref = s.material}, name_of)
	}
	m.import_color, m.has_import_color = {1, 1, 1}, true
	return m, true, ""
}

// The packages with the pickups' classes, in the order asked.
@(private = "file", rodata)
UT99_PICKUPS := [?]string{"botpack", "unrealshare", "unreali"}
@(private = "file", rodata)
UT2004_PICKUPS := [?]string{"xpickups", "xweapons", "xgame"}

// A class says the mesh its pickup shows and the size it is drawn at, or a class it is made from does.
@(private = "file")
core_item :: proc(files: rawptr, class: string) -> (path: string, size: scene.Vec3) {
	f := (^Core_Files)(files)
	ut99 := f.code == "ut99"
	home, name := "", class
	for pkg in (UT99_PICKUPS[:] if ut99 else UT2004_PICKUPS[:]) do if home == "" && find_export(finder_package(&f.finder, pkg), "Class", name) != nil do home = pkg

	mesh_home, mesh := "", ""
	scale: f32
	scale_3d: [3]f32
	for _ in 0 ..< 20 {   // its class, then the one that is made from, and so on
		p := finder_package(&f.finder, home)
		e := find_export(p, "Class", name)
		if e == nil do break
		props, _ := class_defaults(p, e)
		if ref := prop_object(props, "Mesh" if ut99 else "StaticMesh"); mesh == "" && ref != 0 {
			mesh_home, mesh = home if ref > 0 else strings.clone(ref_package(p, ref), context.temp_allocator), strings.clone(ref_name(p, ref), context.temp_allocator)
		}
		if scale == 0 do scale = prop_float(props, "DrawScale", 0)
		if scale_3d == {} do scale_3d = prop_vec(props, "DrawScale3D")
		if e.super == 0 do break
		home, name = home if e.super > 0 else strings.clone(ref_package(p, e.super), context.temp_allocator), strings.clone(ref_name(p, e.super), context.temp_allocator)
	}
	if mesh == "" do return
	if scale == 0 do scale = 1
	if scale_3d == {} do scale_3d = 1

	p := finder_package(&f.finder, mesh_home)
	if p == nil do return
	for &e in p.exports do if is_model(p, &e) && strings.equal_fold(e.name, mesh) {
		if ut99 do scale /= class_look(p, mesh).size   // a mesh is read at the size of the first class that is one
		return core_path(f.finder.open_path, p, &e), {scale_3d.x, scale_3d.z, scale_3d.y} * scale
	}
	return
}

// A part whose opacity is 1 is light: the game adds it to what is behind, so a dark picture hardly shows.
// shortcut: one share for the whole part, by its picture's brightness; add the light once the view can.
@(private = "file")
light_opacity :: proc(rgba: []u8) -> f32 {
	sum := 0
	for i := 0; i + 3 < len(rgba); i += 4 do sum += int(max(rgba[i], rgba[i + 1], rgba[i + 2]))
	return clamp(f32(sum) / (255 * f32(max(len(rgba) / 4, 1))), 0.2, 0.9)
}

// Name a group's picture. It may close the package that is open: nothing of that is used after this.
@(private = "file")
core_model_picture :: proc(f: ^Core_Files, m: ^scene.Mesh, group: int, skin: Skin, name_of: proc(code, path: string) -> string) {
	image := strings.clone("")
	if pic, got := texture_finder_read(&f.finder, skin.pkg, skin.ref, 1); got {
		if group < len(m.group_opacity) && m.group_opacity[group] == 1 do m.group_opacity[group] = light_opacity(pic.rgba)
		// by its file: the search may have gone on to another package after this one
		q := finder_package(&f.finder, filepath.short_stem(filepath.base(pic.path)))
		e := &q.exports[pic.export]
		path := core_path(f.finder.open_path, q, e)
		props, _ := export_props(q, e)
		if skin.masked && !prop_bool(props, "bMasked") do path = strings.concatenate({path, MASKED}, context.temp_allocator)
		delete(image)
		image = name_of(f.code, path)
	}
	quake.model_picture(m, group, image)
}

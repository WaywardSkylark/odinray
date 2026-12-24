// SPDX-License-Identifier: GPL-2.0-or-later
// The pictures a mesh leaves to whoever uses it. UT99's actors give them in the default values kept
// with each class; UT2004's players have theirs in the game's player lists, which are plain text.
// Only stored values are read here: a class's script is passed over.
package unreal

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:scene"

Skin :: struct {
	pkg:    string,
	ref:    int,    // an object reference in that package; 0 for none
	masked: bool,   // its first colour is see-through
}

// What the game puts on a mesh. In the temp allocator.
Mesh_Look :: struct {
	slots: [8]string,   // "Package.Name" for each of its textures, "" when not said
	all:   string,      // for every other one
	last:  string,      // when the mesh has no picture at all
	set:   string,      // a player's set of skins, "Package.name" with the slot's number after it
	size:  f32,
}

// A class's default values. They end the class's record, after its script and a few lists whose
// place isn't stored, so this looks for the one place from which all the rest reads right to the end.
class_defaults :: proc(p: ^Package, e: ^Export) -> (props: []Prop, ok: bool) {
	if e.class != 0 || e.size <= 0 do return
	data := export_data(p, e)
	if data == nil do return
	end := e.offset + e.size
	next: for at in e.offset ..< end - 26 {
		r := Reader{data = p.data[:end], at = at + 20}   // past its flags and number
		n := r_index(&r)
		if n < 1 || n > 200 do continue
		for _ in 0 ..< n {   // the classes it needs
			ref, deep := r_index(&r), r_i32(&r)
			r_u32(&r)
			if r.bad || ref == 0 || deep < 0 || deep > 1 do continue next
			if o := export_of(p, ref); o != nil {
				if o.class != 0 do continue next
			} else if i := import_of(p, ref); i == nil || i.class_name != "Class" do continue next
		}
		lists := 2 if is_ue2(p) else 1
		for list in 0 ..< lists {
			count := r_index(&r)
			if count < 0 || count > 200 do continue next
			for _ in 0 ..< count do if name := r_index(&r); r.bad || name < 0 || name >= len(p.names) do continue next
			if list == 0 {
				r_index(&r)   // the class it must be inside of, and its settings file
				if name := r_index(&r); r.bad || name < 0 || name >= len(p.names) do continue next
			}
		}
		props = read_props(p, &r)
		if !r.bad && r.at == end do return props, true
	}
	return nil, false
}

// What the classes of a package put on one of its meshes.
class_look :: proc(p: ^Package, mesh: string) -> (look: Mesh_Look) {
	shown := false   // a class that is this mesh was found
	for &e in p.exports {
		props := class_defaults(p, &e) or_continue
		if strings.equal_fold(ref_name(p, prop_object(props, "Mesh")), mesh) {
			if !shown do look.size = prop_float(props, "DrawScale", 1)
			shown = true
		} else {
			named := false
			for name in ([?]string{"PickupViewMesh", "PlayerViewMesh", "ThirdPersonMesh"}) do named |= strings.equal_fold(ref_name(p, prop_object(props, name)), mesh)
			for name in ([?]string{"SelectionMesh", "SpecialMesh"}) do named |= strings.equal_fold(last_name(prop_text(props, name)), mesh)
			if !named do continue
		}
		give :: proc(p: ^Package, to: ^string, ref: int) { if to^ == "" && ref != 0 do to^ = full_name(p, ref) }
		for &slot, i in look.slots do if pr := prop_find(props, "MultiSkins", i); pr != nil && pr.type == .Object {
			r := Reader{data = pr.data}
			give(p, &slot, r_index(&r))
		}
		if pr := prop_find(props, "Skins"); pr != nil && pr.type == .Array {   // UT2004's
			r := Reader{data = pr.data}
			count := min(read_count(&r, 1), len(look.slots))
			for i in 0 ..< count do give(p, &look.slots[i], r_index(&r))
		}
		give(p, &look.all, prop_object(props, "Skin"))
		if texture := prop_object(props, "Texture"); !strings.has_prefix(ref_name(p, texture), "S_") do give(p, &look.last, texture)   // S_: the editor's own signs
		if look.set == "" do look.set = prop_text(props, "DefaultSkinName")
	}
	if look.size <= 0 do look.size = 1
	return
}

@(private = "file")
prop_text :: proc(props: []Prop, name: string) -> string {
	pr := prop_find(props, name)
	if pr == nil || pr.type != .Str do return ""
	r := Reader{data = pr.data}
	return r_string(&r)
}

@(private = "file")
last_name :: proc(name: string) -> string { return name[strings.last_index_byte(name, '.') + 1:] }

// "Package.Name"; the package is left out for a thing in this one.
@(private = "file")
full_name :: proc(p: ^Package, ref: int) -> string {
	return fmt.tprintf("%s.%s", ref_package(p, ref), ref_name(p, ref))
}

// What UT2004's player lists put on a mesh: the body's skin first, then the face's.
player_look :: proc(system, pkg, mesh: string) -> (look: Mesh_Look) {
	context.allocator = context.temp_allocator
	look.size = 1
	infos, err := os.read_all_directory_by_path(system, context.temp_allocator)
	if err != nil do return
	want := fmt.tprintf("%s.%s", pkg, mesh)
	for info in infos {
		if !strings.equal_fold(filepath.ext(info.name), ".upl") do continue
		data, read_err := os.read_entire_file(info.fullpath, context.temp_allocator)
		if read_err != nil do continue
		text := string(data)
		for line in strings.split_lines_iterator(&text) {
			if !strings.equal_fold(list_value(line, "Mesh"), want) do continue
			look.slots[0], look.slots[1] = list_value(line, "BodySkin"), list_value(line, "FaceSkin")
			return
		}
	}
	return
}

// The value after ",KEY=" or "(KEY=" in a line of a player list.
@(private = "file")
list_value :: proc(line, key: string) -> string {
	rest := line
	for {
		at := strings.index(rest, key)
		if at < 0 do return ""
		starts := at > 0 && (rest[at - 1] == ',' || rest[at - 1] == '(')
		rest = rest[at + len(key):]
		if !starts || !strings.has_prefix(rest, "=") do continue
		end := strings.index_any(rest, ",)")
		return strings.trim_space(rest[1:end if end > 0 else len(rest)])
	}
}

// The thing "Package.Name" names; home is the package for a name without one.
@(private = "file")
skin_find :: proc(f: ^Texture_Finder, home, name: string) -> (skin: Skin) {
	dot := strings.index_byte(name, '.')
	if dot < 0 do return
	skin.pkg = name[:dot] if dot > 0 else home
	p := finder_package(f, skin.pkg)
	if p == nil do return
	for &e, i in p.exports do if is_look(p, &e) && strings.equal_fold(e.name, last_name(name)) do return {pkg = skin.pkg, ref = i + 1}
	return
}

@(private = "file")
is_look :: proc(p: ^Package, e: ^Export) -> bool { return e.class != 0 && export_class(p, e) != "Palette" && export_class(p, e) != "Package" }

// One slot of a player's set of skins: "cmdo2" for the second, else the first with more to its name
// ("cmdo4Blake", a face) that isn't a team's ("cmdo2T_0"), else the one of just that name.
@(private = "file")
skin_of_set :: proc(f: ^Texture_Finder, set: string, slot: int) -> (skin: Skin) {
	name := fmt.tprintf("%s%d", set, slot + 1)
	if skin = skin_find(f, "", name); skin.ref != 0 do return
	dot := strings.index_byte(set, '.')
	if dot <= 0 do return
	p := finder_package(f, set[:dot])
	if p == nil do return
	start, team := strings.to_lower(last_name(name), context.temp_allocator), strings.to_lower(fmt.tprintf("%st_", last_name(name)), context.temp_allocator)
	for &e, i in p.exports {
		lower := strings.to_lower(e.name, context.temp_allocator)
		if is_look(p, &e) && strings.has_prefix(lower, start) && !strings.has_prefix(lower, team) do return {pkg = set[:dot], ref = i + 1}
	}
	return skin_find(f, "", set)
}

// The texture for a slot the mesh leaves empty, `other` being one it has in another place; none when
// the game's files don't say.
@(private = "file")
look_skin :: proc(f: ^Texture_Finder, home: string, look: Mesh_Look, slot, other: int) -> (skin: Skin) {
	if slot >= 0 && slot < len(look.slots) do if skin = skin_find(f, home, look.slots[slot]); skin.ref != 0 do return
	if skin = skin_find(f, home, look.all); skin.ref != 0 do return
	if skin = skin_of_set(f, look.set, slot); skin.ref != 0 do return
	if other != 0 do return {pkg = home, ref = other}
	return skin_find(f, home, look.last)
}

// A mesh as odinray keeps one, and the texture for each of its groups: its own, or what whoever uses
// it puts there. home is the package's name.
@(private)
moving_mesh_model :: proc(f: ^Texture_Finder, p: ^Package, home: string, ref: int) -> (m: scene.Mesh, skins: []Skin, ok: bool) {
	e := export_of(p, ref)
	src := read_moving_mesh(p, e) or_return
	name := strings.clone(e.name, context.temp_allocator)
	ue2 := is_ue2(p)
	other := 0
	for t in src.textures do if other == 0 do other = t
	look := Mesh_Look{size = 1}
	if !ue2 {
		look = class_look(p, name)
		if strings.equal_fold(home, "EpicCustomModels") do if q := finder_package(f, "multimesh"); q != nil do look = class_look(q, name)   // its players are in another package
	}
	slots: [][2]int
	m, slots = moving_mesh_scene(src, ue2, look.size)
	own :: proc(src: Moving_Mesh, slot: int) -> int { return src.textures[slot] if slot >= 0 && slot < len(src.textures) else 0 }
	bare := false
	for s in slots do bare |= own(src, s[0]) == 0
	if ue2 && bare {
		look = player_look(filepath.dir(package_index_find(f.index, "xgame")), home, name)
		if look.slots[0] == "" {   // the meshes of "XGame_rc" are used by "XGame"
			user := strings.trim_suffix(home, "_rc")
			if q := finder_package(f, user); q != nil do look = class_look(q, name)
			for &slot in look.slots do if strings.has_prefix(slot, ".") do slot = fmt.tprintf("%s%s", user, slot)
		}
	}
	skins = make([]Skin, len(slots), context.temp_allocator)
	for s, g in slots {
		skins[g] = {pkg = home, ref = own(src, s[0])}
		if skins[g].ref == 0 do skins[g] = look_skin(f, home, look, s[0], other)
		skins[g].masked = u32(s[1]) & POLY_MASKED != 0
		append(&m.group_alpha_cutoff, 0.5 if skins[g].masked else 0)
		// shortcut: the game adds the light of such a part to what is behind it; half see-through stands in
		append(&m.group_opacity, 0.5 if u32(s[1]) & POLY_TRANSLUCENT != 0 else 0)
	}
	return m, skins, true
}

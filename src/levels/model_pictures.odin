// SPDX-License-Identifier: GPL-2.0-or-later
// The pictures of models a game keeps whole: each becomes a material of the level, once, whatever number
// of models and parts have it.
package levels

import "core:fmt"
import "core:slice"
import "core:strings"
import "src:scene"
import "src:texture"

@(private = "file")
PICTURES_NAMED :: 4   // in the export's message

// Sort a prop's faces by the picture they have: a face's group is then its place in prop.pictures, whose
// first is 0, the prop's own material. A picture that can't be read counts as none and is named.
@(private)
take_pictures :: proc(p: ^Prop, m: ^scene.Mesh) {
	append(&p.pictures, 0)
	has := make([]bool, max(len(m.groups), 1), context.temp_allocator)
	for f in m.faces do if int(f.group) < len(has) do has[f.group] = true
	place := make([]u16, max(len(m.groups), 1), context.temp_allocator)
	for g in 0 ..< len(m.groups) {
		img := m.group_images[g] if g < len(m.group_images) else ""
		if img == "" || !has[g] do continue
		path := texture.resolve_mesh_group_image(m, g)
		id := scene.picture_intern(path if path != "" else img)
		w, h: int
		if scene.picture_size != nil do w, h = scene.picture_size(id)
		if w <= 0 || h <= 0 {
			name := picture_label(img)
			if !slice.contains(p.unread[:], name) do append(&p.unread, strings.clone(name))
			continue
		}
		at, had := slice.linear_search(p.pictures[:], id)
		if !had {
			at = len(p.pictures)
			append(&p.pictures, id)
		}
		place[g] = u16(at)
	}
	for &f in p.mesh.faces do f.group = place[f.group] if int(f.group) < len(place) else 0
}

// For the message: a file's name, never the whole of a picture kept inside the model's file.
@(private = "file")
picture_label :: proc(img: string) -> string {
	if len(img) >= 5 && strings.equal_fold(img[:5], "data:") do return "one inside its file"
	return img[strings.last_index_any(img, "/\\") + 1:]
}

// The material of each of the prop's groups (temp allocator), for a game that takes the prop as it is.
// Its pictures are added to the level's materials the first time: call it before those are written.
prop_materials :: proc(l: ^Level, p: ^Prop) -> []int {
	out := make([]int, max(len(p.pictures), 1), context.temp_allocator)
	out[0] = p.material
	base := l.materials[p.material] if p.material >= 0 && p.material < len(l.materials) else Material{color = {1, 1, 1}}
	for id, g in p.pictures do if id != 0 {
		// a pattern the material has isn't seen through the picture
		want := Material{color = base.color, transmission = base.transmission, metal = base.metal,
			pattern = {kind = .Picture, picture = id, scale = 1}, model = true}
		at, had := slice.linear_search(l.materials[:], want)
		if !had {
			at = len(l.materials)
			append(&l.materials, want)
		}
		out[g] = at
	}
	return out
}

// "pictures that can't be read, so the material's colour is there: skin.png" or "" (temp allocator).
@(private)
unread_message :: proc(l: ^Level) -> string {
	names := make([dynamic]string, context.temp_allocator)
	for p in l.props do for name in p.unread do if !slice.contains(names[:], name) do append(&names, name)
	if len(names) == 0 do return ""
	shown := strings.join(names[:min(len(names), PICTURES_NAMED)], ", ", context.temp_allocator)
	if len(names) > PICTURES_NAMED do shown = fmt.tprintf("%s and %d more", shown, len(names) - PICTURES_NAMED)
	return fmt.tprintf("models' pictures that can't be read, so their material is there: %s", shown)
}

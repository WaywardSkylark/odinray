// SPDX-License-Identifier: GPL-2.0-or-later
// The pictures of models: each becomes a material of the level, once, whatever number of models and parts
// have it, for the games that show them: on a model kept whole, or on the faces of the solids it became.
package levels

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:strings"
import "src:scene"
import "src:texture"

@(private = "file")
PICTURES_NAMED :: 4   // in the export's message

// The picture of each of the model's groups, 0 for none (temp allocator). One that can't be read counts
// as none and is named in unread.
@(private)
group_pictures :: proc(m: ^scene.Mesh, unread: ^[dynamic]string) -> []u32 {
	has := make([]bool, max(len(m.groups), 1), context.temp_allocator)
	for f in m.faces do if int(f.group) < len(has) do has[f.group] = true
	out := make([]u32, max(len(m.groups), 1), context.temp_allocator)
	for g in 0 ..< len(m.groups) {
		img := m.group_images[g] if g < len(m.group_images) else ""
		if img == "" || !has[g] do continue
		path := texture.resolve_mesh_group_image(m, g)
		id := scene.picture_intern(path if path != "" else img)
		w, h: int
		if scene.picture_size != nil do w, h = scene.picture_size(id)
		if w <= 0 || h <= 0 {
			name := picture_label(img)
			if !slice.contains(unread[:], name) do append(unread, strings.clone(name))
			continue
		}
		out[g] = id
	}
	return out
}

// Sort a prop's faces by the picture they have: a face's group is then its place in prop.pictures, whose
// first is 0, the prop's own material.
@(private)
take_pictures :: proc(p: ^Prop, m: ^scene.Mesh) {
	append(&p.pictures, 0)
	ids := group_pictures(m, &p.unread)
	place := make([]u16, len(ids), context.temp_allocator)
	for id, g in ids {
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
	for id, g in p.pictures do if id != 0 do out[g] = picture_material(l, p.material, id)
	return out
}

// The level's material of a model's picture on a model of this material, added the first time.
@(private = "file")
picture_material :: proc(l: ^Level, material: int, id: u32) -> int {
	base := l.materials[material] if material >= 0 && material < len(l.materials) else Material{color = {1, 1, 1}}
	// a pattern the material has isn't seen through the picture
	want := Material{color = base.color, transmission = base.transmission, roughness = base.roughness, metal = base.metal, glows = base.glows,
		pattern = {kind = .Picture, picture = id, scale = 1}, model = true}
	at, had := slice.linear_search(l.materials[:], want)
	if !had {
		at = len(l.materials)
		append(&l.materials, want)
	}
	return at
}

// A picture as it lies on a flat face: at p it shows its place {dot(p - origin, u), dot(p - origin, v)},
// counted in pictures, v down.
Skin :: struct {
	picture:      u32,
	origin, u, v: scene.Vec3,
}

// For a game that can lay a picture any way on a face: the solids' skins become materials, to be asked
// for with face_material, and the ones that can't be read are named. Call it before the materials are written.
use_skins :: proc(l: ^Level) {
	for &solid in l.solids do for f in solid.faces[:solid.face_count] do if f.skin != 0 do _ = face_material(l, &solid, f)
	if l.skins_used do return
	l.skins_used = true
	if len(l.skins_unread) == 0 do return
	add_to_models_message(l, unread_message(l, false))
	delete(l.skipped_message)
	l.skipped_message = skipped_message(l.skipped, l.models_left_out)
}

// The material of a solid's face, its skin's when it has one.
face_material :: proc(l: ^Level, solid: ^Solid, f: Face) -> int {
	if f.skin == 0 do return solid.material
	return picture_material(l, solid.material, l.skins[f.skin - 1].picture)
}

SKIN_SLACK :: f32(0.005)   // of the picture: how far a corner may be from its place

// How the picture lies on a face with these corners and their places on it: no skin (picture 0) when the
// face or its piece of the picture has no area, or no flat laying puts every corner in its place.
@(private)
fit_skin :: proc(picture: u32, points: []scene.Vec3, places: [][2]f32) -> Skin {
	if picture == 0 || len(points) < 3 do return {}
	a, best, area := points[0], 0, f32(0)
	for k in 1 ..< len(points) - 1 {
		if size := linalg.length(linalg.cross(points[k] - a, points[k + 1] - a)); size > area do best, area = k, size
	}
	if best == 0 do return {}
	e1, e2 := points[best] - a, points[best + 1] - a
	s1, s2 := places[best] - places[0], places[best + 1] - places[0]
	det := s1.x * s2.y - s2.x * s1.y
	if !(area > 1e-10) || !(abs(det) > 1e-4 * linalg.length(s1) * linalg.length(s2)) || !(abs(det) > 1e-10) do return {}
	n := linalg.cross(e1, e2)
	d1, d2 := linalg.cross(e2, n) / linalg.dot(n, n), linalg.cross(n, e1) / linalg.dot(n, n)
	// it starts at the picture's corner nearest before the face's first: whole pictures further is the same
	start := places[0] - linalg.floor(places[0])
	skin := Skin{
		picture = picture,
		origin  = a - e1 * ((start.x * s2.y - start.y * s2.x) / det) - e2 * ((start.y * s1.x - start.x * s1.y) / det),
		u       = d1 * s1.x + d2 * s2.x,
		v       = d1 * s1.y + d2 * s2.y,
	}
	return skin if skin_fits(skin, picture, points, places) else {}
}

// Does the skin, laid on, give a face of its plane the same picture in the same places?
@(private)
skin_fits :: proc(skin: Skin, picture: u32, points: []scene.Vec3, places: [][2]f32) -> bool {
	if skin.picture == 0 || skin.picture != picture do return false
	whole: [2]f32
	for p, i in points {
		off := [2]f32{linalg.dot(p - skin.origin, skin.u), linalg.dot(p - skin.origin, skin.v)} - places[i]
		if i == 0 do whole = {math.round(off.x), math.round(off.y)}
		if !(abs(off.x - whole.x) < SKIN_SLACK && abs(off.y - whole.y) < SKIN_SLACK) do return false
	}
	return true
}

// Keep a skin in the level's list; what a face says of it.
@(private)
keep_skin :: proc(skins: ^[dynamic]Skin, skin: Skin) -> int {
	if skin.picture == 0 do return 0
	append(skins, skin)
	return len(skins)
}

// "pictures that can't be read, so the material's colour is there: skin.png" or "" (temp allocator).
@(private)
unread_message :: proc(l: ^Level, props := true) -> string {
	names := make([dynamic]string, context.temp_allocator)
	if l.skins_used do for name in l.skins_unread do if !slice.contains(names[:], name) do append(&names, name)
	if props do for p in l.props do for name in p.unread do if !slice.contains(names[:], name) do append(&names, name)
	if len(names) == 0 do return ""
	shown := strings.join(names[:min(len(names), PICTURES_NAMED)], ", ", context.temp_allocator)
	if len(names) > PICTURES_NAMED do shown = fmt.tprintf("%s and %d more", shown, len(names) - PICTURES_NAMED)
	return fmt.tprintf("models' pictures that can't be read, so their material is there: %s", shown)
}

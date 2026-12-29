// SPDX-License-Identifier: GPL-2.0-or-later
// What pictures a scene uses, what they take in memory, and which can't be found.
package texture

import "core:slice"
import "core:strings"
import "core:sync"
import "src:scene"

Scene_Picture :: struct {
	name:     string,       // the file or data: URI the scene names it by; the scene's own
	tex:      ^Texture,     // as the view shows it; nil when it can't be read
	w, h:     int,
	bytes:    int,          // its pixels, without the view's own copies
	uses:     int,          // things that show it
	material: bool,         // on a material: a game gets it as a small tile
	scales:   [2]f32,       // the smallest and the biggest size it has on materials
	last:     scene.Node_ID,   // the thing counted last
}

// The pictures of everything in the scene, the missing first, then the biggest (temp memory). Reads
// those that have not been read yet. A picture under several names is listed once.
scene_pictures :: proc(s: ^scene.Scene) -> []Scene_Picture {
	list := make([dynamic]Scene_Picture, context.temp_allocator)
	by_name := make(map[string]int, context.temp_allocator)
	by_tex := make(map[^Texture]int, context.temp_allocator)
	add :: proc(list: ^[dynamic]Scene_Picture, by_name: ^map[string]int, by_tex: ^map[^Texture]int, name, path: string, node: scene.Node_ID, scale := f32(0)) {
		if name == "" do return
		at, known := by_name[name]
		if !known {
			tex: ^Texture
			ok := false
			if path != "" do tex, ok, _ = texture_load_view(path)
			if !ok do tex, ok, _ = texture_load(name)   // a painted picture has no file yet
			if ok do at, known = by_tex[tex]
			if !known {
				at = len(list)
				p := Scene_Picture{name = name, tex = tex if ok else nil}
				if ok {
					p.w, p.h, p.bytes = tex.width, tex.height, len(tex.pixels)
					if full := texture_lookup(name); full != nil && full != tex && is_game_picture(name) {
						p.w, p.h = full.width, full.height
						p.bytes += len(full.pixels)
					}
					by_tex[tex] = at
				}
				append(list, p)
			}
			by_name[name] = at
		}
		p := &list[at]
		if scale > 0 {
			p.scales = {min(p.scales[0], scale), max(p.scales[1], scale)} if p.material else scale
			p.material = true
		}
		if p.uses == 0 || p.last != node do p.uses += 1
		p.last = node
	}
	for &n in s.nodes {
		if n.hidden do continue   // deleted
		for id in scene.node_looks(s, &n) do if int(id) < len(s.materials) {
			for p in scene.material_pictures(&s.materials[id]) {
				name := scene.picture_name(p.picture)
				add(&list, &by_name, &by_tex, name, name, n.id, p.scale if p.scale > 0 else 1)
			}
		}
		shape, is_shape := n.kind.(scene.Shape)
		if !is_shape do continue
		ref, is_mesh := shape.(scene.Mesh_Ref)
		if !is_mesh do continue
		m := scene.find_mesh(s, ref.mesh)
		if m == nil do continue
		for g in 0 ..< len(m.groups) {
			path := strings.clone(resolve_mesh_group_image(m, g), context.temp_allocator)
			img := m.group_images[g] if g < len(m.group_images) else ""
			// The full name tells two models' "skin.png" apart, once it is known.
			add(&list, &by_name, &by_tex, path if path != "" else img, path, n.id)
		}
		add(&list, &by_name, &by_tex, m.lightmap, m.lightmap, n.id)
		for uri in m.group_fullbright do add(&list, &by_name, &by_tex, uri, uri, n.id)
		for uri in m.group_mask do add(&list, &by_name, &by_tex, uri, uri, n.id)
	}
	for name in sky_files(s.sky) do add(&list, &by_name, &by_tex, name, name, 0)
	slice.stable_sort_by(list[:], proc(a, b: Scene_Picture) -> bool {
		if (a.tex == nil) != (b.tex == nil) do return a.tex == nil
		return a.bytes > b.bytes
	})
	return list[:]
}

// Everything the cache holds, in bytes: also pictures of scenes opened before and of undone work.
texture_held_bytes :: proc() -> (bytes: int) {
	sync.mutex_lock(&texture_lock)
	defer sync.mutex_unlock(&texture_lock)
	seen := make(map[^Texture]bool, context.temp_allocator)
	count :: proc(seen: ^map[^Texture]bool, tex: ^Texture) -> int {
		if tex == nil || seen[tex] do return 0
		seen[tex] = true
		return len(tex.pixels)
	}
	for _, tex in texture_cache do bytes += count(&seen, tex)
	for tex in texture_retired do bytes += count(&seen, tex)
	return
}

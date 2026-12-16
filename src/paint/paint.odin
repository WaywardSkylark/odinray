// SPDX-License-Identifier: GPL-2.0-or-later
// Texture painting: preparing a painted copy, soft sRGB-correct stamping, tile undo and
// writing painted pictures beside the scene. No UI and no renderer imports.
package paint

import "core:fmt"
import "core:math"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:sync"
import "src:scene"
import "src:texture"

PAINT_SIZE :: 1024
TILE :: 64

// A paint-owned PNG carries this fixed tEXt chunk so a later save may replace its own file
// but never a picture written by someone else.
@(private)
PNG_MARKER_CHUNK := [25]u8{0, 0, 0, 13, 't', 'E', 'X', 't', 'o', 'd', 'i', 'n', 'r', 'a', 'y', 0, 'p', 'a', 'i', 'n', 't', 0xf4, 0x7b, 0x4e, 0xe0}

@(private)
Tile_Key :: struct { x, y: int }

@(private)
Stroke_Tile :: struct {
	before: []u8,
	w, h:   int,
}

@(private)
Stroke :: struct {
	tex:     ^texture.Texture,
	scr:     ^scene.Scene,
	mesh_id: scene.Mesh_ID,
	group:   int,
	name:    string,
	tiles:   map[Tile_Key]Stroke_Tile,
	active:  bool,
}

@(private)
paint_lock: sync.Mutex
@(private)
active_strokes: map[^texture.Texture]^Stroke
@(private)
paint_serial: int

@(private)
paint_native_path :: proc(path: string) -> string {
	if path == "" do return path
	native, err := os.replace_path_separators(path, rune(filepath.SEPARATOR), context.temp_allocator)
	return native if err == nil else path
}

@(private)
paint_ensure_hook :: proc() {
	scene.set_paint_tile_apply(paint_apply)
}

@(private)
linear_to_srgb :: proc(c: f32) -> f32 {
	x := clamp(c, 0, 1)
	return 12.92 * x if x <= 0.0031308 else 1.055 * math.pow(x, 1 / 2.4) - 0.055
}

@(private)
mesh_has_uvs :: proc(m: scene.Mesh) -> bool {
	for c in m.corners {
		if c.uv.x != 0 || c.uv.y != 0 do return true
	}
	return false
}

@(private)
paint_prepare_unlocked :: proc(s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int) -> (tex: ^texture.Texture, ok: bool, message: string) {
	m := scene.find_mesh(s, mesh_id)
	if m == nil do return nil, false, "mesh does not exist"
	if group < 0 || group >= len(m.groups) do return nil, false, "group index is out of range"
	for len(m.group_images) < len(m.groups) do append(&m.group_images, strings.clone(""))
	for len(m.group_texture_paths) < len(m.groups) do append(&m.group_texture_paths, strings.clone(""))
	img := m.group_images[group]
	if img != "" && texture.texture_is_painted(img) {
		if existing := texture.texture_lookup(img); existing != nil do return existing, true, ""
	}
	existing_tex: ^texture.Texture
	if img != "" {
		t, tok, tmsg := texture.load_mesh_group(m, group)
		if !tok do return nil, false, tmsg
		existing_tex = t
	} else {
		if !mesh_has_uvs(m^) {
			if h != nil {
				if !scene.mesh_unwrap_step(s, h, mesh_id, 0.02) do return nil, false, "could not unwrap the mesh for painting"
			} else {
				_ = scene.mesh_unwrap(m, 0.02)
			}
			m = scene.find_mesh(s, mesh_id)
			if m == nil do return nil, false, "mesh does not exist"
			for len(m.group_images) < len(m.groups) do append(&m.group_images, strings.clone(""))
		}
	}
	w, hgt := PAINT_SIZE, PAINT_SIZE
	pixels: []u8
	if existing_tex != nil {
		w, hgt = existing_tex.width, existing_tex.height
		pixels = make([]u8, len(existing_tex.pixels))
		copy(pixels, existing_tex.pixels)
	} else {
		pixels = make([]u8, w * hgt * 4)
		if len(pixels) > 0 do mem.set(&pixels[0], 255, len(pixels))
	}
	paint_serial += 1
	name := fmt.aprintf("paint-mesh%d-group%d-%d.png", mesh_id, group, paint_serial)
	new_tex := texture.texture_register_painted(name, w, hgt, pixels)
	new_tex.owner_scene = s
	new_tex.owner_mesh = mesh_id
	delete(m.group_images[group])
	m.group_images[group] = strings.clone(name)
	delete(m.group_texture_paths[group])
	m.group_texture_paths[group] = strings.clone("")
	delete(name)
	m.version += 1
	scene.touch(s)
	return new_tex, true, ""
}

// Make sure a mesh group has a paintable texture. If it has no picture, a white 1024x1024
// texture is created, after unwrapping the mesh when it has no UVs. An existing picture is
// copied so the original file is never touched.
paint_prepare :: proc(s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int) -> (tex: ^texture.Texture, ok: bool, message: string) {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	paint_ensure_hook()
	return paint_prepare_unlocked(s, h, mesh_id, group)
}

// Start one undoable paint stroke on a prepared mesh group.
paint_stroke_begin :: proc(s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int) -> bool {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	paint_ensure_hook()
	tex, ok, _ := paint_prepare_unlocked(s, h, mesh_id, group)
	if !ok do return false
	if active_strokes == nil do active_strokes = make(map[^texture.Texture]^Stroke)
	if _, has := active_strokes[tex]; has do return false
	m := scene.find_mesh(s, mesh_id)
	if m == nil do return false
	st := new(Stroke)
	st.tex = tex
	st.scr = s
	st.mesh_id = mesh_id
	st.group = group
	st.name = strings.clone(m.group_images[group] if group < len(m.group_images) else "")
	st.tiles = make(map[Tile_Key]Stroke_Tile)
	st.active = true
	active_strokes[tex] = st
	return true
}

// Begin a stroke with a token. Monotonic names are also available as paint_stroke_begin/end.
stroke_begin :: proc(s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int) -> bool {
	return paint_stroke_begin(s, h, mesh_id, group)
}
begin_stroke :: stroke_begin
paint_begin_stroke :: paint_stroke_begin

@(private)
stroke_snapshot_tile :: proc(st: ^Stroke, tex: ^texture.Texture, tx, ty: int) {
	key := Tile_Key{tx, ty}
	if _, has := st.tiles[key]; has do return
	ox, oy := tx * TILE, ty * TILE
	w := min(TILE, tex.width - ox)
	h := min(TILE, tex.height - oy)
	if w <= 0 || h <= 0 do return
	before := make([]u8, w * h * 4)
	for row in 0 ..< h {
		src := ((oy + row) * tex.width + ox) * 4
		dst := row * w * 4
		copy(before[dst:dst + w * 4], tex.pixels[src:src + w * 4])
	}
	st.tiles[key] = Stroke_Tile{before, w, h}
}

// Soft round brush in texture space. `colour` is linear RGB, blending happens in linear light
// and writes back sRGB bytes; painting wraps with texture repeat. While a stroke is active,
// only the 64x64 tiles actually touched are recorded for undo.
paint_stamp :: proc(tex: ^texture.Texture, uv: [2]f32, radius_uv: f32, colour: scene.Vec3, hardness: f32, opacity: f32) {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	paint_ensure_hook()
	if tex == nil || tex.width <= 0 || tex.height <= 0 || len(tex.pixels) < tex.width * tex.height * 4 do return
	radius_px := max(radius_uv, 0) * f32(min(tex.width, tex.height))
	if radius_px <= 0 do return
	op := clamp(opacity, 0, 1)
	if op <= 0 do return
	hard := clamp(hardness, 0, 1)
	inner := radius_px * hard
	u := uv.x - math.floor(uv.x)
	v := uv.y - math.floor(uv.y)
	cx := u * f32(tex.width) - 0.5
	cy := v * f32(tex.height) - 0.5
	src_r := clamp(colour.x, 0, 1)
	src_g := clamp(colour.y, 0, 1)
	src_b := clamp(colour.z, 0, 1)
	st: ^Stroke
	if active_strokes != nil {
		if found, has := active_strokes[tex]; has && found.active do st = found
	}
	x0 := int(math.floor(cx - radius_px))
	x1 := int(math.ceil(cx + radius_px))
	y0 := int(math.floor(cy - radius_px))
	y1 := int(math.ceil(cy + radius_px))
	touched := false
	for y in y0 ..= y1 {
		dy := f32(y) - cy
		for x in x0 ..= x1 {
			dx := f32(x) - cx
			d := math.sqrt(dx * dx + dy * dy)
			if d > radius_px do continue
			fall := f32(1)
			if d > inner {
				t := clamp((radius_px - d) / (radius_px - inner), 0, 1)
				fall = t * t * (3 - 2 * t)
			}
			a := fall * op
			if a <= 0 do continue
			wx := ((x % tex.width) + tex.width) % tex.width
			wy := ((y % tex.height) + tex.height) % tex.height
			if st != nil do stroke_snapshot_tile(st, tex, wx / TILE, wy / TILE)
			idx := (wy * tex.width + wx) * 4
			dr := texture.srgb_to_linear(f32(tex.pixels[idx]) / 255)
			dg := texture.srgb_to_linear(f32(tex.pixels[idx + 1]) / 255)
			db := texture.srgb_to_linear(f32(tex.pixels[idx + 2]) / 255)
			or := dr + (src_r - dr) * a
			og := dg + (src_g - dg) * a
			ob := db + (src_b - db) * a
			tex.pixels[idx] = u8(clamp(int(math.round(linear_to_srgb(or) * 255)), 0, 255))
			tex.pixels[idx + 1] = u8(clamp(int(math.round(linear_to_srgb(og) * 255)), 0, 255))
			tex.pixels[idx + 2] = u8(clamp(int(math.round(linear_to_srgb(ob) * 255)), 0, 255))
			touched = true
		}
	}
	if touched {
		tex.version += 1
		texture.texture_mark_dirty(tex)
		scr := tex.owner_scene
		mid := tex.owner_mesh
		if scr == nil && st != nil {
			scr = st.scr
			mid = st.mesh_id
		}
		if scr != nil {
			if m := scene.find_mesh(scr, mid); m != nil do m.version += 1
			scene.touch(scr)
		}
	}
}

// Finish the stroke, recording the touched 64x64 tiles as one undo step.
paint_stroke_end :: proc(s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int) -> bool {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	paint_ensure_hook()
	if active_strokes == nil do return false
	st: ^Stroke
	tex_key: ^texture.Texture
	for k, v in active_strokes {
		if v.scr == s && v.mesh_id == mesh_id && v.group == group && v.active {
			st = v
			tex_key = k
			break
		}
	}
	if st == nil do return false
	tex := st.tex
	keys := make([]Tile_Key, len(st.tiles), context.temp_allocator)
	i := 0
	for k in st.tiles {
		keys[i] = k
		i += 1
	}
	slice.sort_by(keys, proc(a, b: Tile_Key) -> bool {
		if a.y != b.y do return a.y < b.y
		return a.x < b.x
	})
	tiles := make([]scene.Paint_Tile, len(keys))
	for key, ti in keys {
		rec := st.tiles[key]
		after := make([]u8, rec.w * rec.h * 4)
		for row in 0 ..< rec.h {
			src := ((key.y * TILE + row) * tex.width + key.x * TILE) * 4
			dst := row * rec.w * 4
			copy(after[dst:dst + rec.w * 4], tex.pixels[src:src + rec.w * 4])
		}
		tiles[ti] = scene.Paint_Tile{key.x * TILE, key.y * TILE, rec.w, rec.h, rec.before, after}
	}
	delete_key(&active_strokes, tex_key)
	if len(active_strokes) == 0 {
		delete(active_strokes)
		active_strokes = nil
	}
	if len(tiles) > 0 {
		scene.push_paint_edit(s, h, mesh_id, st.name, tiles)
	} else {
		delete(tiles)
	}
	delete(st.tiles)
	delete(st.name)
	free(st)
	return true
}

stroke_end :: proc(s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int) -> bool {
	return paint_stroke_end(s, h, mesh_id, group)
}
end_stroke :: stroke_end
paint_end_stroke :: paint_stroke_end

@(private)
paint_apply :: proc(name: string, tiles: []scene.Paint_Tile, after: bool) {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	tex := texture.texture_lookup(name)
	if tex == nil do return
	for t in tiles {
		src := t.after if after else t.before
		if len(src) < t.w * t.h * 4 do continue
		for row in 0 ..< t.h {
			dst_off := ((t.y + row) * tex.width + t.x) * 4
			src_off := row * t.w * 4
			if dst_off < 0 || dst_off + t.w * 4 > len(tex.pixels) do continue
			copy(tex.pixels[dst_off:dst_off + t.w * 4], src[src_off:src_off + t.w * 4])
		}
	}
	tex.version += 1
	texture.texture_mark_dirty(tex)
}

@(private)
paint_png_is_ours :: proc(data: []u8) -> bool {
	return strings.contains(string(data), string(PNG_MARKER_CHUNK[:]))
}

@(private)
paint_png_encode :: proc(tex: ^texture.Texture) -> (data: []u8, ok: bool) {
	raw, rok := texture.texture_png(tex)
	if !rok || len(raw) < 12 do return nil, false
	out := make([dynamic]u8, context.temp_allocator)
	append(&out, ..raw[:len(raw) - 12])
	append(&out, ..PNG_MARKER_CHUNK[:])
	append(&out, ..raw[len(raw) - 12:])
	return out[:], true
}

// Write every painted texture as a PNG beside the scene and point group_images at the files.
// Existing files that do not carry our PNG marker are never overwritten.
paint_save_scene :: proc(s: ^scene.Scene, scene_path: string) -> bool {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	sp := paint_native_path(scene_path)
	base := strings.trim_suffix(sp, ".odinray")
	all_ok := true
	for &m, mi in s.meshes {
		for len(m.group_texture_paths) < len(m.group_images) do append(&m.group_texture_paths, strings.clone(""))
		for g in 0 ..< len(m.group_images) {
			img := m.group_images[g]
			if img == "" || !texture.texture_is_painted(img) do continue
			tex := texture.texture_lookup(img)
			if tex == nil do continue
			target := fmt.aprintf("%s-mesh%d-group%d.png", base, mi + 1, g, allocator = context.temp_allocator)
			candidate := target
			suffix := 0
			for os.exists(candidate) {
				old, rerr := os.read_entire_file(candidate, context.temp_allocator)
				if rerr != nil {
					suffix += 1
					candidate = fmt.aprintf("%s-mesh%d-group%d-%d.png", base, mi + 1, g, suffix, allocator = context.temp_allocator)
					continue
				}
				if paint_png_is_ours(old) do break
				suffix += 1
				candidate = fmt.aprintf("%s-mesh%d-group%d-%d.png", base, mi + 1, g, suffix, allocator = context.temp_allocator)
			}
			abs, aerr := filepath.abs(candidate, context.temp_allocator)
			saved_path := abs if aerr == nil else candidate
			if !tex.paint_dirty && m.group_images[g] == saved_path && os.exists(saved_path) do continue
			png, pok := paint_png_encode(tex)
			if !pok {
				all_ok = false
				continue
			}
			if os.write_entire_file(candidate, png) != nil {
				all_ok = false
				continue
			}
			texture.texture_mark_clean(tex)
			texture.texture_alias(saved_path, tex)
			delete(m.group_images[g])
			m.group_images[g] = strings.clone(saved_path)
			delete(m.group_texture_paths[g])
			m.group_texture_paths[g] = strings.clone("")
			m.version += 1
			scene.touch(s)
		}
	}
	return all_ok
}

// Alias matching the meshio save entry point's wording.
save_scene :: paint_save_scene

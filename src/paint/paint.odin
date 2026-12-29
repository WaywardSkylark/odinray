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
import "src:lib/savefile"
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
	mask:    bool,   // on the group's finish, not its colours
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

// Tiled faces (the tile sheet's group) do not count: their places are the tiles, not a layout.
@(private)
mesh_has_uvs :: proc(m: scene.Mesh) -> bool {
	tiles := scene.mesh_tiles_group(m)
	for f in m.faces {
		if int(f.group) == tiles do continue
		for c in m.corners[f.first:][:f.count] do if c.uv.x != 0 || c.uv.y != 0 do return true
	}
	return false
}

// See that every face of a group has a place of its own on the picture.
@(private)
paint_layout :: proc(s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int) -> (ok: bool, message: string) {
	m := scene.find_mesh(s, mesh_id)
	if group < len(m.group_images) && texture.texture_is_painted(m.group_images[group]) do return true, ""
	// The tile sheet is painted where it is: its faces share tiles on purpose. A picture odinray
	// painted (its file carries the mark) keeps its places too: odinray or the user laid them out.
	if m.groups[group] != scene.TILES_GROUP && !paint_file_is_ours(m, group) {
		if fine, why := paint_relayout_if_overlapping(s, h, mesh_id, group); !fine do return false, why
		m = scene.find_mesh(s, mesh_id)
	}
	for len(m.group_images) < len(m.groups) do append(&m.group_images, strings.clone(""))
	if m.group_images[group] != "" || mesh_has_uvs(m^) do return true, ""
	if h == nil do _ = scene.mesh_unwrap(m, 0.02)
	else if !scene.mesh_unwrap_step(s, h, mesh_id, 0.02) do return false, "could not unwrap the mesh for painting"
	m = scene.find_mesh(s, mesh_id)
	for len(m.group_images) < len(m.groups) do append(&m.group_images, strings.clone(""))
	return true, ""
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
	if lok, lmsg := paint_layout(s, h, mesh_id, group); !lok do return nil, false, lmsg
	m = scene.find_mesh(s, mesh_id)
	img = m.group_images[group]
	if img != "" && texture.texture_is_painted(img) {
		if existing := texture.texture_lookup(img); existing != nil do return existing, true, ""
	}
	existing_tex: ^texture.Texture
	if img != "" {
		t, tok, tmsg := texture.load_mesh_group(m, group)
		if !tok do return nil, false, tmsg
		existing_tex = t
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
	record := h != nil && group < len(m.group_shaders) && m.group_shaders[group] != ""
	before: scene.Mesh
	if record do before = scene.mesh_edit_begin(s, mesh_id)
	scene.mesh_drop_shader(m, group)
	delete(m.group_images[group])
	m.group_images[group] = strings.clone(name)
	delete(m.group_texture_paths[group])
	m.group_texture_paths[group] = strings.clone("")
	delete(name)
	m.version += 1
	scene.touch(s)
	if record do scene.mesh_edit_commit(s, h, mesh_id, before)
	return new_tex, true, ""
}

// Lay a mesh's texture out again when its places overlap or leave the square (meshes made before
// shapes got their own layout, or imported that way), so a stroke on one face cannot show on
// another. Pictures already on it are carried over to the new layout, so it looks the same.
// One undo step, which also brings the old pictures back.
@(private)
paint_relayout_if_overlapping :: proc(s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int) -> (ok: bool, message: string) {
	m := scene.find_mesh(s, mesh_id)
	if m == nil do return false, "mesh does not exist"
	tiles := scene.mesh_tiles_group(m^)
	if !mesh_has_uvs(m^) || !scene.mesh_uvs_overlap(m^, tiles) do return true, ""
	old_tex := make([]^texture.Texture, len(m.groups), context.temp_allocator)
	for g in 0 ..< min(len(m.groups), len(m.group_images)) {
		if m.group_images[g] == "" || g == tiles do continue
		if g != group && g < len(m.group_shaders) && m.group_shaders[g] != "" do continue
		t, tok, tmsg := texture.load_mesh_group(m, g)
		if !tok do return false, tmsg
		old_tex[g] = t
	}
	for name, g in m.group_mask do if name != "" && g != tiles && texture.load_mesh_mask(m, g) == nil do return false, "the picture of its painted finish can't be read"
	old_uv := make([][2]f32, len(m.corners), context.temp_allocator)
	for c, i in m.corners do old_uv[i] = c.uv
	before: scene.Mesh
	if h != nil do before = scene.mesh_edit_begin(s, mesh_id)
	if !scene.mesh_unwrap(m, 0.02) {
		if h != nil do scene.mesh_destroy(&before)
		return false, "could not lay out the mesh's texture for painting"
	}
	// A shader still samples its original picture, so keep its original UVs too.
	for f in m.faces do if int(f.group) == tiles || (int(f.group) != group && int(f.group) < len(m.group_shaders) && m.group_shaders[f.group] != "") {
		for k in f.first ..< f.first + f.count do m.corners[k].uv = old_uv[k]
	}
	for t, g in old_tex {
		if t == nil do continue
		pixels := paint_transfer(m^, g, old_uv, t)
		paint_serial += 1
		name := fmt.aprintf("paint-mesh%d-group%d-%d.png", mesh_id, g, paint_serial)
		new_tex := texture.texture_register_painted(name, max(t.width, PAINT_SIZE), max(t.height, PAINT_SIZE), pixels)
		new_tex.owner_scene = s
		new_tex.owner_mesh = mesh_id
		new_tex.paint_dirty = true
		scene.mesh_drop_shader(m, g)
		delete(m.group_images[g])
		m.group_images[g] = name
		if g < len(m.group_texture_paths) {
			delete(m.group_texture_paths[g])
			m.group_texture_paths[g] = strings.clone("")
		}
	}
	for g in 0 ..< len(m.group_mask) {
		if g == tiles || g != group && g < len(m.group_shaders) && m.group_shaders[g] != "" do continue
		old := texture.load_mesh_mask(m, g)
		if old == nil do continue
		mask_register(s, m, mesh_id, g, max(old.width, MASK_SIZE), max(old.height, MASK_SIZE), paint_transfer(m^, g, old_uv, old, MASK_SIZE, {255, 128, 0, 0}))
	}
	m.version += 1
	if h != nil do scene.mesh_edit_commit(s, h, mesh_id, before)
	scene.touch(s)
	return true, ""
}

// A new picture for group g in the mesh's current layout: every face's texels copied from where
// that face was in the old picture (old_uv, one per corner), then grown a few texels past the
// face edges so filtering at the seams picks up the face's own colour.
@(private)
paint_transfer :: proc(m: scene.Mesh, g: int, old_uv: [][2]f32, old: ^texture.Texture, least := PAINT_SIZE, empty := [4]u8{255, 255, 255, 255}) -> []u8 {
	empty := empty
	// Faces get less room each in the new layout, so never go below the usual paint size.
	w, hgt := max(old.width, least), max(old.height, least)
	pixels := make([]u8, w * hgt * 4)
	for i := 0; i < len(pixels); i += 4 do copy(pixels[i:][:4], empty[:])
	filled := make([]bool, w * hgt, context.temp_allocator)
	for f in m.faces {
		if int(f.group) != g || f.count < 3 do continue
		ia := f.first
		a := m.corners[ia].uv * [2]f32{f32(w), f32(hgt)}
		for k in 1 ..< f.count - 1 {
			ib, ic := f.first + k, f.first + k + 1
			b := m.corners[ib].uv * [2]f32{f32(w), f32(hgt)}
			c := m.corners[ic].uv * [2]f32{f32(w), f32(hgt)}
			area := (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
			if abs(area) < 1e-9 do continue
			x0 := max(int(min(a.x, b.x, c.x)), 0)
			x1 := min(int(max(a.x, b.x, c.x)), w - 1)
			y0 := max(int(min(a.y, b.y, c.y)), 0)
			y1 := min(int(max(a.y, b.y, c.y)), hgt - 1)
			for y in y0 ..= y1 {
				for x in x0 ..= x1 {
					p := [2]f32{f32(x) + 0.5, f32(y) + 0.5}
					w0 := ((b.x - p.x) * (c.y - p.y) - (c.x - p.x) * (b.y - p.y)) / area
					w1 := ((c.x - p.x) * (a.y - p.y) - (a.x - p.x) * (c.y - p.y)) / area
					w2 := 1 - w0 - w1
					if w0 < 0 || w1 < 0 || w2 < 0 do continue
					src := old_uv[ia] * w0 + old_uv[ib] * w1 + old_uv[ic] * w2
					sx := clamp(int((src.x - math.floor(src.x)) * f32(old.width)), 0, old.width - 1)
					sy := clamp(int((src.y - math.floor(src.y)) * f32(old.height)), 0, old.height - 1)
					copy(pixels[(y * w + x) * 4:][:4], old.pixels[(sy * old.width + sx) * 4:][:4])
					filled[y * w + x] = true
				}
			}
		}
	}
	// Grow the faces into the padding around them.
	for _ in 0 ..< 4 {
		grown := make([]bool, len(filled), context.temp_allocator)
		copy(grown, filled)
		for y in 0 ..< hgt {
			for x in 0 ..< w {
				if filled[y * w + x] do continue
				for d in ([4][2]int{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
					nx, ny := x + d.x, y + d.y
					if nx < 0 || ny < 0 || nx >= w || ny >= hgt || !filled[ny * w + nx] do continue
					copy(pixels[(y * w + x) * 4:][:4], pixels[(ny * w + nx) * 4:][:4])
					grown[y * w + x] = true
					break
				}
			}
		}
		filled = grown
	}
	return pixels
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

MASK_SIZE :: PAINT_SIZE / 2   // of a new finish: it needs fewer details than the colours

@(private)
mask_register :: proc(s: ^scene.Scene, m: ^scene.Mesh, mesh_id: scene.Mesh_ID, group, w, h: int, pixels: []u8) -> ^texture.Texture {
	paint_serial += 1
	name := fmt.tprintf("paint-mesh%d-group%d-mask-%d.png", mesh_id, group, paint_serial)
	tex := texture.texture_register_painted(name, w, h, pixels)
	tex.owner_scene, tex.owner_mesh = s, mesh_id
	scene.group_mask_put(m, group, name)
	return tex
}

// Make sure a mesh group has a finish that can be painted. A new one says all over what `start` says,
// which is the look's own finish. One from a file is copied, so the file is not touched. An undo step.
mask_prepare :: proc(s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int, start: [scene.Finish]f32) -> (tex: ^texture.Texture, ok: bool, message: string) {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	paint_ensure_hook()
	m := scene.find_mesh(s, mesh_id)
	if m == nil do return nil, false, "mesh does not exist"
	if group < 0 || group >= len(m.groups) do return nil, false, "group index is out of range"
	old := texture.load_mesh_mask(m, group)
	if old != nil && old.painted do return old, true, ""
	if old == nil && scene.group_mask(m^, group) != "" do return nil, false, "the picture of its painted finish can't be read"
	if old == nil {
		if fine, why := paint_layout(s, h, mesh_id, group); !fine do return nil, false, why
		m = scene.find_mesh(s, mesh_id)
	}
	w, hgt := MASK_SIZE, MASK_SIZE
	pixels: []u8
	if old != nil {
		w, hgt = old.width, old.height
		pixels = slice.clone(old.pixels)
	} else {
		if m.group_images[group] != "" do if picture, found, _ := texture.load_mesh_group(m, group); found {
			w, hgt = picture.width, picture.height
			if min(w, hgt) >= PAINT_SIZE do w, hgt = w / 2, hgt / 2
		}
		fill: [4]u8
		for v, k in start do fill[int(k)] = u8(math.round(clamp(v, 0, 1) * 255))
		pixels = make([]u8, w * hgt * 4)
		for i := 0; i < len(pixels); i += 4 do copy(pixels[i:][:4], fill[:])
	}
	before: scene.Mesh
	if h != nil do before = scene.mesh_edit_begin(s, mesh_id)
	tex = mask_register(s, m, mesh_id, group, w, hgt, pixels)
	m.version += 1
	scene.touch(s)
	if h != nil do scene.mesh_edit_commit(s, h, mesh_id, before)
	return tex, true, ""
}

// Start one undoable paint stroke on a prepared mesh group: on its colours, or with mask on its finish
// (after mask_prepare). A stroke on each may be open at once.
paint_stroke_begin :: proc(s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int, mask := false) -> bool {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	paint_ensure_hook()
	tex: ^texture.Texture
	if mask {
		if m := scene.find_mesh(s, mesh_id); m != nil do tex = texture.load_mesh_mask(m, group)
		if tex == nil || !tex.painted do return false
	} else {
		ok: bool
		tex, ok, _ = paint_prepare_unlocked(s, h, mesh_id, group)
		if !ok do return false
	}
	if active_strokes == nil do active_strokes = make(map[^texture.Texture]^Stroke)
	if _, has := active_strokes[tex]; has do return false
	m := scene.find_mesh(s, mesh_id)
	if m == nil do return false
	st := new(Stroke)
	st.tex = tex
	st.scr = s
	st.mesh_id = mesh_id
	st.group, st.mask = group, mask
	st.name = strings.clone(scene.group_mask(m^, group) if mask else (m.group_images[group] if group < len(m.group_images) else ""))
	st.tiles = make(map[Tile_Key]Stroke_Tile)
	st.active = true
	active_strokes[tex] = st
	return true
}

// Start one undoable stroke on a material's painted picture (it belongs to no model: its strokes
// are ended with mesh 0, group -1).
picture_stroke_begin :: proc(s: ^scene.Scene, h: ^scene.History, tex: ^texture.Texture, name: string) -> bool {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	paint_ensure_hook()
	if tex == nil || name == "" do return false
	if active_strokes == nil do active_strokes = make(map[^texture.Texture]^Stroke)
	if _, has := active_strokes[tex]; has do return false
	st := new(Stroke)
	st.tex, st.scr, st.mesh_id, st.group = tex, s, 0, -1
	st.name = strings.clone(name)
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
	stamp(tex, uv, radius_uv, {colour.x, colour.y, colour.z, 0}, {0, 1, 2}, true, hardness, opacity)
}

// The same brush on a finish: the parts in `on` go to their value, the others stay.
mask_stamp :: proc(tex: ^texture.Texture, uv: [2]f32, radius_uv: f32, values: [scene.Finish]f32, on: bit_set[scene.Finish], hardness: f32, opacity: f32) {
	to: [4]f32
	channels: bit_set[0 ..< 4]
	for v, k in values do if k in on {
		to[int(k)] = v
		channels += {int(k)}
	}
	stamp(tex, uv, radius_uv, to, channels, false, hardness, opacity)
}

// curve: the bytes are sRGB colours, mixed in linear light; without it they are plain numbers.
@(private)
stamp :: proc(tex: ^texture.Texture, uv: [2]f32, radius_uv: f32, to: [4]f32, channels: bit_set[0 ..< 4], curve: bool, hardness: f32, opacity: f32) {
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
			for k in channels {
				was := f32(tex.pixels[idx + k]) / 255
				if curve do was = texture.srgb_to_linear(was)
				now := was + (clamp(to[k], 0, 1) - was) * a
				if curve do now = linear_to_srgb(now)
				tex.pixels[idx + k] = u8(clamp(int(math.round(now * 255)), 0, 255))
			}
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
paint_stroke_end :: proc(s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int, mask := false) -> bool {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	paint_ensure_hook()
	if active_strokes == nil do return false
	st: ^Stroke
	tex_key: ^texture.Texture
	for k, v in active_strokes {
		if v.scr == s && v.mesh_id == mesh_id && v.group == group && v.mask == mask && v.active {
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
// Existing files that do not carry our PNG marker are never overwritten. copy_only is for a copy of
// the scene: a picture saved already stays where it is, and the others still count as unsaved.
paint_save_scene :: proc(s: ^scene.Scene, scene_path: string, copy_only := false) -> bool {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	sp := paint_native_path(scene_path)
	base := strings.trim_suffix(sp, ".odinray")
	all_ok := true
	for &m, mi in s.meshes {
		for len(m.group_texture_paths) < len(m.group_images) do append(&m.group_texture_paths, strings.clone(""))
		for part in 0 ..< 2 do for &held, g in (m.group_images if part == 0 else m.group_mask) {   // its colours, then its finish
			img := held
			kind := "" if part == 0 else "-mask"
			if img == "" || !texture.texture_is_painted(img) do continue
			tex := texture.texture_lookup(img)
			if tex == nil || (copy_only && !tex.paint_dirty && os.exists(img)) do continue
			target := fmt.aprintf("%s-mesh%d-group%d%s.png", base, mi + 1, g, kind, allocator = context.temp_allocator)
			candidate := target
			suffix := 0
			for os.exists(candidate) {
				old, rerr := os.read_entire_file(candidate, context.temp_allocator)
				if rerr != nil {
					suffix += 1
					candidate = fmt.aprintf("%s-mesh%d-group%d%s-%d.png", base, mi + 1, g, kind, suffix, allocator = context.temp_allocator)
					continue
				}
				if paint_png_is_ours(old) do break
				suffix += 1
				candidate = fmt.aprintf("%s-mesh%d-group%d%s-%d.png", base, mi + 1, g, kind, suffix, allocator = context.temp_allocator)
			}
			abs, aerr := filepath.abs(candidate, context.temp_allocator)
			saved_path := abs if aerr == nil else candidate
			if !tex.paint_dirty && img == saved_path && os.exists(saved_path) do continue
			png, pok := paint_png_encode(tex)
			if !pok {
				all_ok = false
				continue
			}
			if savefile.write(candidate, png) != nil {
				all_ok = false
				continue
			}
			if !copy_only do texture.texture_mark_clean(tex)
			texture.texture_alias(saved_path, tex)
			delete(held)
			held = strings.clone(saved_path)
			if part == 1 do continue   // the scene file names it, not the model's
			scene.mesh_drop_shader(&m, g)
			delete(m.group_texture_paths[g])
			m.group_texture_paths[g] = strings.clone("")
			m.version += 1
			scene.touch(s)
		}
	}
	// Materials' painted pictures, the same way: NAME-pictureM.png, pointed at by the material.
	// One in the material's graph is NAME-pictureM-nK.png.
	for &mat, mi in s.materials do for p in scene.material_pictures(&mat) {
		img := scene.picture_name(p.picture)
		if img == "" || !texture.texture_is_painted(img) do continue
		tex := texture.texture_lookup(img)
		if tex == nil || (copy_only && !tex.paint_dirty && os.exists(img)) do continue
		stem := fmt.tprintf("%s-picture%d", base, mi + 1)
		for &n, k in mat.graph.nodes[:mat.graph.count] do if p == &n.pattern do stem = fmt.tprintf("%s-n%d", stem, k + 1)
		candidate := strings.concatenate({stem, ".png"}, context.temp_allocator)
		for suffix := 1; os.exists(candidate); suffix += 1 {
			old, rerr := os.read_entire_file(candidate, context.temp_allocator)
			if rerr == nil && paint_png_is_ours(old) do break
			candidate = fmt.aprintf("%s-%d.png", stem, suffix, allocator = context.temp_allocator)
		}
		abs, aerr := filepath.abs(candidate, context.temp_allocator)
		saved_path := abs if aerr == nil else candidate
		if !tex.paint_dirty && img == saved_path && os.exists(saved_path) do continue
		png, pok := paint_png_encode(tex)
		if !pok || savefile.write(candidate, png) != nil {
			all_ok = false
			continue
		}
		if !copy_only do texture.texture_mark_clean(tex)
		texture.texture_alias(saved_path, tex)
		p.picture = scene.picture_intern(saved_path)
		scene.touch(s)
	}
	return all_ok
}

// Alias matching the meshio save entry point's wording.
save_scene :: paint_save_scene

// For a model export to `stem`.obj: each painted picture of the mesh not yet in a file is written
// as `stem`-groupG.png (replacing only a picture odinray wrote), and the image list to export
// with is returned (temp memory); the mesh itself is not changed. ok is false when a picture
// could not be written.
paint_export_images :: proc(m: scene.Mesh, stem: string) -> (images: [dynamic]string, ok: bool) {
	sync.mutex_lock(&paint_lock)
	defer sync.mutex_unlock(&paint_lock)
	images = make([dynamic]string, len(m.group_images), context.temp_allocator)
	ok = true
	for img, g in m.group_images {
		images[g] = img
		if img == "" || os.exists(img) || !texture.texture_is_painted(img) do continue
		tex := texture.texture_lookup(img)
		if tex == nil do continue
		path := fmt.tprintf("%s-group%d.png", stem, g)
		if os.exists(path) {
			old, rerr := os.read_entire_file(path, context.temp_allocator)
			if rerr != nil || !paint_png_is_ours(old) {
				ok = false
				continue
			}
		}
		png, pok := paint_png_encode(tex)
		if !pok || savefile.write(path, png) != nil {
			ok = false
			continue
		}
		abs, aerr := filepath.abs(path, context.temp_allocator)
		images[g] = abs if aerr == nil else path
	}
	return
}

// Whether a group's picture is a file odinray's paint wrote (it carries the mark).
@(private)
paint_file_is_ours :: proc(m: ^scene.Mesh, group: int) -> bool {
	path := texture.resolve_mesh_group_image(m, group)
	if path == "" || strings.has_prefix(path, "data:") do return false
	data, err := os.read_entire_file(path, context.temp_allocator)
	return err == nil && paint_png_is_ours(data)
}

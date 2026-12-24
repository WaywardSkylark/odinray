// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:fmt"
import "core:strings"

ATLAS_MAX_SIZE :: 2048
ATLAS_MAX_PADDING :: 16
ATLAS_MAX_PICTURES :: 256
ATLAS_HISTORY_LIMIT :: 32
ATLAS_DEFAULT_FIXED_SIZE :: 256
ATLAS_DEFAULT_PADDING :: 2

Atlas_Size_Mode :: enum {
	Auto,
	Fixed,
}

Atlas_Picture :: struct {
	name:       string,
	path:       string,
	width:      int,
	height:     int,
	pixels:     []u8,
	pixels_ref: ^int,
}

Atlas :: struct {
	pictures: [dynamic]Atlas_Picture,
	size_mode: Atlas_Size_Mode,
	fixed_size: int,
	padding: int,
}

Atlas_Placement :: struct {
	index: int,
	x, y, w, h: int,
}

Atlas_Pack :: struct {
	width, height: int,
	placements: [dynamic]Atlas_Placement,
}

@(private)
atlas_picture_adopt :: proc(pic: ^Atlas_Picture) {
	if pic == nil do return
	if pic.pixels != nil && pic.pixels_ref == nil {
		ref := new(int)
		ref^ = 1
		pic.pixels_ref = ref
	}
}

atlas_picture_refs :: proc(pic: ^Atlas_Picture) -> int {
	if pic == nil || pic.pixels_ref == nil do return 0
	return pic.pixels_ref^
}

@(private)
atlas_picture_destroy :: proc(pic: ^Atlas_Picture) {
	if pic == nil do return
	if len(pic.name) > 0 do delete(pic.name)
	if len(pic.path) > 0 do delete(pic.path)
	if pic.pixels_ref != nil {
		pic.pixels_ref^ -= 1
		if pic.pixels_ref^ <= 0 {
			if pic.pixels != nil do delete(pic.pixels)
			free(pic.pixels_ref)
		}
	} else if pic.pixels != nil {
		delete(pic.pixels)
	}
	pic^ = Atlas_Picture{}
}

@(private)
atlas_picture_clone :: proc(src: ^Atlas_Picture) -> Atlas_Picture {
	if src == nil do return Atlas_Picture{}
	out := Atlas_Picture{
		width  = src.width,
		height = src.height,
	}
	if len(src.name) > 0 do out.name = strings.clone(src.name)
	if len(src.path) > 0 do out.path = strings.clone(src.path)
	if src.pixels != nil {
		if src.pixels_ref != nil {
			out.pixels = src.pixels
			out.pixels_ref = src.pixels_ref
			src.pixels_ref^ += 1
		} else {
			out.pixels = make([]u8, len(src.pixels))
			copy(out.pixels, src.pixels)
		}
	}
	return out
}

atlas_init :: proc() -> Atlas {
	return Atlas{
		size_mode  = .Auto,
		fixed_size = ATLAS_DEFAULT_FIXED_SIZE,
		padding    = ATLAS_DEFAULT_PADDING,
	}
}

atlas_destroy :: proc(a: ^Atlas) {
	if a == nil do return
	for &pic in a.pictures {
		atlas_picture_destroy(&pic)
	}
	delete(a.pictures)
	a^ = Atlas{}
}

atlas_clone :: proc(a: ^Atlas) -> Atlas {
	if a == nil do return Atlas{}
	out := Atlas{
		size_mode  = a.size_mode,
		fixed_size = a.fixed_size,
		padding    = a.padding,
	}
	if len(a.pictures) > 0 {
		out.pictures = make([dynamic]Atlas_Picture, 0, len(a.pictures))
		for &pic in a.pictures {
			append(&out.pictures, atlas_picture_clone(&pic))
		}
	}
	return out
}

@(private)
atlas_bytes_equal :: proc(a, b: []u8) -> bool {
	if len(a) != len(b) do return false
	for i in 0 ..< len(a) {
		if a[i] != b[i] do return false
	}
	return true
}

atlas_equal :: proc(a, b: ^Atlas) -> bool {
	if a == b do return true
	if a == nil || b == nil do return false
	if a.size_mode != b.size_mode do return false
	if a.fixed_size != b.fixed_size do return false
	if a.padding != b.padding do return false
	if len(a.pictures) != len(b.pictures) do return false
	for i in 0 ..< len(a.pictures) {
		pa := a.pictures[i]
		pb := b.pictures[i]
		if pa.name != pb.name do return false
		if pa.path != pb.path do return false
		if pa.width != pb.width || pa.height != pb.height do return false
		if len(pa.pixels) != len(pb.pixels) do return false
		same_pixels := false
		if len(pa.pixels) == 0 {
			same_pixels = true
		} else if pa.pixels_ref != nil && pb.pixels_ref != nil && pa.pixels_ref == pb.pixels_ref {
			same_pixels = true
		} else if raw_data(pa.pixels) == raw_data(pb.pixels) {
			same_pixels = true
		}
		if !same_pixels && !atlas_bytes_equal(pa.pixels, pb.pixels) do return false
	}
	return true
}

atlas_clear :: proc(a: ^Atlas) {
	if a == nil do return
	for &pic in a.pictures {
		atlas_picture_destroy(&pic)
	}
	delete(a.pictures)
	a.pictures = nil
}

atlas_find_picture :: proc(a: ^Atlas, name: string) -> int {
	if a == nil do return -1
	for pic, i in a.pictures {
		if pic.name == name do return i
	}
	return -1
}

atlas_append_picture :: proc(a: ^Atlas, pic: Atlas_Picture) -> int {
	owned := pic
	if a == nil {
		atlas_picture_destroy(&owned)
		return -1
	}
	if len(a.pictures) >= ATLAS_MAX_PICTURES {
		atlas_picture_destroy(&owned)
		return -1
	}
	atlas_picture_adopt(&owned)
	if len(owned.name) == 0 {
		owned.name = strings.clone("picture")
	}
	if atlas_find_picture(a, owned.name) >= 0 {
		base := strings.clone(owned.name)
		suffix := 2
		for {
			candidate := fmt.aprintf("%s %d", base, suffix)
			if atlas_find_picture(a, candidate) < 0 {
				if len(owned.name) > 0 do delete(owned.name)
				owned.name = candidate
				break
			}
			delete(candidate)
			suffix += 1
		}
		delete(base)
	}
	append(&a.pictures, owned)
	return len(a.pictures) - 1
}

atlas_add_picture :: proc(a: ^Atlas, path: string) -> (index: int, ok: bool, message: string) {
	if a == nil do return -1, false, "no atlas"
	pic, pic_ok, pic_message := atlas_load_picture(path)
	if !pic_ok do return -1, false, pic_message
	idx := atlas_append_picture(a, pic)
	if idx < 0 do return -1, false, "the atlas has too many pictures"
	return idx, true, ""
}

atlas_remove_picture :: proc(a: ^Atlas, index: int) -> bool {
	if a == nil do return false
	if index < 0 || index >= len(a.pictures) do return false
	atlas_picture_destroy(&a.pictures[index])
	ordered_remove(&a.pictures, index)
	return true
}

atlas_rename_picture :: proc(a: ^Atlas, index: int, name: string) -> (ok: bool, message: string) {
	if a == nil || index < 0 || index >= len(a.pictures) do return false, "that picture does not exist"
	if strings.trim_space(name) == "" do return false, "the name is empty"
	for pic, i in a.pictures {
		if i != index && pic.name == name do return false, "that name is already used"
	}
	replacement := strings.clone(name)
	if len(a.pictures[index].name) > 0 do delete(a.pictures[index].name)
	a.pictures[index].name = replacement
	return true, ""
}

@(private)
Atlas_Rect :: struct {
	x, y, w, h: int,
}

@(private)
atlas_item_before :: proc(a: ^Atlas, lhs, rhs, padding: int) -> bool {
	lh := a.pictures[lhs].height + padding * 2
	rh := a.pictures[rhs].height + padding * 2
	if lh != rh do return lh > rh
	lw := a.pictures[lhs].width + padding * 2
	rw := a.pictures[rhs].width + padding * 2
	if lw != rw do return lw > rw
	return lhs < rhs
}

@(private)
atlas_rects_intersect :: proc(a, b: Atlas_Rect) -> bool {
	if a.x >= b.x + b.w do return false
	if b.x >= a.x + a.w do return false
	if a.y >= b.y + b.h do return false
	if b.y >= a.y + a.h do return false
	return true
}

@(private)
atlas_rect_contains :: proc(outer, inner: Atlas_Rect) -> bool {
	return outer.x <= inner.x &&
		outer.y <= inner.y &&
		inner.x + inner.w <= outer.x + outer.w &&
		inner.y + inner.h <= outer.y + outer.h
}

@(private)
atlas_pack_at_size :: proc(a: ^Atlas, order: []int, padding, size: int) -> (placements: [dynamic]Atlas_Placement, ok: bool, failed_item: int) {
	n := len(order)
	placements = make([dynamic]Atlas_Placement, n)
	free := make([dynamic]Atlas_Rect)
	append(&free, Atlas_Rect{x = 0, y = 0, w = size, h = size})
	for item in order {
		pic := a.pictures[item]
		iw := pic.width + padding * 2
		ih := pic.height + padding * 2
		best_index := -1
		best_short := 0
		best_long := 0
		best_y := 0
		best_x := 0
		for fr, index in free {
			if iw > fr.w || ih > fr.h do continue
			left_w := fr.w - iw
			left_h := fr.h - ih
			short_left := min(left_w, left_h)
			long_left := max(left_w, left_h)
			better := false
			if best_index < 0 {
				better = true
			} else if short_left < best_short {
				better = true
			} else if short_left == best_short {
				if long_left < best_long {
					better = true
				} else if long_left == best_long {
					if fr.y < best_y {
						better = true
					} else if fr.y == best_y && fr.x < best_x {
						better = true
					}
				}
			}
			if better {
				best_index = index
				best_short = short_left
				best_long = long_left
				best_y = fr.y
				best_x = fr.x
			}
		}
		if best_index < 0 {
			delete(free)
			delete(placements)
			placements = nil
			failed_item = item
			return
		}
		chosen := free[best_index]
		placed := Atlas_Rect{x = chosen.x, y = chosen.y, w = iw, h = ih}
		placements[item] = Atlas_Placement{
			index = item,
			x     = placed.x + padding,
			y     = placed.y + padding,
			w     = pic.width,
			h     = pic.height,
		}
		next_free := make([dynamic]Atlas_Rect, 0, len(free) + 4)
		for fr in free {
			if !atlas_rects_intersect(fr, placed) {
				append(&next_free, fr)
			} else {
				if placed.x > fr.x {
					append(&next_free, Atlas_Rect{x = fr.x, y = fr.y, w = placed.x - fr.x, h = fr.h})
				}
				if placed.x + placed.w < fr.x + fr.w {
					append(&next_free, Atlas_Rect{x = placed.x + placed.w, y = fr.y, w = fr.x + fr.w - (placed.x + placed.w), h = fr.h})
				}
				if placed.y > fr.y {
					append(&next_free, Atlas_Rect{x = fr.x, y = fr.y, w = fr.w, h = placed.y - fr.y})
				}
				if placed.y + placed.h < fr.y + fr.h {
					append(&next_free, Atlas_Rect{x = fr.x, y = placed.y + placed.h, w = fr.w, h = fr.y + fr.h - (placed.y + placed.h)})
				}
			}
		}
		pruned := make([dynamic]Atlas_Rect, 0, len(next_free))
		for i in 0 ..< len(next_free) {
			current := next_free[i]
			drop := false
			for j in 0 ..< len(next_free) {
				if i == j do continue
				other := next_free[j]
				if atlas_rect_contains(other, current) {
					if !atlas_rect_contains(current, other) || j < i {
						drop = true
						break
					}
				}
			}
			if !drop do append(&pruned, current)
		}
		delete(next_free)
		delete(free)
		free = pruned
	}
	delete(free)
	failed_item = -1
	ok = true
	return
}

@(private)
atlas_pack_failure_message :: proc(a: ^Atlas, failed_index, size: int) -> string {
	idx := failed_index
	if idx < 0 || idx >= len(a.pictures) do idx = 0
	pic := a.pictures[idx]
	return fmt.tprintf("picture '%s' (%d x %d) does not fit in the %d x %d atlas", pic.name, pic.width, pic.height, size, size)
}

atlas_pack :: proc(a: ^Atlas) -> (pack: Atlas_Pack, ok: bool, message: string) {
	if a == nil {
		message = "no atlas"
		return
	}
	n := len(a.pictures)
	if n == 0 {
		message = "the atlas has no pictures"
		return
	}
	if a.padding < 0 || a.padding > ATLAS_MAX_PADDING {
		message = "the padding must be between 0 and 16"
		return
	}
	if a.fixed_size < 1 || a.fixed_size > ATLAS_MAX_SIZE {
		message = "the fixed size must be between 1 and 2048"
		return
	}
	order := make([]int, n)
	defer delete(order)
	for i in 0 ..< n do order[i] = i
	for i in 1 ..< n {
		key := order[i]
		j := i - 1
		for j >= 0 && atlas_item_before(a, key, order[j], a.padding) {
			order[j + 1] = order[j]
			j -= 1
		}
		order[j + 1] = key
	}
	switch a.size_mode {
	case .Fixed:
		placements, pack_ok, failed := atlas_pack_at_size(a, order, a.padding, a.fixed_size)
		if !pack_ok {
			message = atlas_pack_failure_message(a, failed, a.fixed_size)
			return
		}
		pack = Atlas_Pack{width = a.fixed_size, height = a.fixed_size, placements = placements}
		return pack, true, ""
	case .Auto:
		size := 1
		failed_last := -1
		for size <= ATLAS_MAX_SIZE {
			placements, pack_ok, failed := atlas_pack_at_size(a, order, a.padding, size)
			if pack_ok {
				pack = Atlas_Pack{width = size, height = size, placements = placements}
				return pack, true, ""
			}
			failed_last = failed
			size *= 2
		}
		message = atlas_pack_failure_message(a, failed_last, ATLAS_MAX_SIZE)
		return
	}
	message = "the atlas has an invalid size mode"
	return
}

atlas_pack_destroy :: proc(p: ^Atlas_Pack) {
	if p == nil do return
	delete(p.placements)
	p^ = Atlas_Pack{}
}

atlas_render_with_pack :: proc(a: ^Atlas, pack: ^Atlas_Pack) -> []u8 {
	if a == nil || pack == nil do return nil
	if pack.width < 1 || pack.height < 1 do return nil
	width := pack.width
	height := pack.height
	out := make([]u8, width * height * 4)
	if out == nil do return nil
	padding := a.padding
	for pl in pack.placements {
		if pl.index < 0 || pl.index >= len(a.pictures) do continue
		if pl.w < 1 || pl.h < 1 do continue
		pic := a.pictures[pl.index]
		if len(pic.pixels) < pic.width * pic.height * 4 do continue
		src_max_x := min(pl.w, pic.width) - 1
		src_max_y := min(pl.h, pic.height) - 1
		if src_max_x < 0 || src_max_y < 0 do continue
		start_x := pl.x - padding
		start_y := pl.y - padding
		foot_w := pl.w + padding * 2
		foot_h := pl.h + padding * 2
		for local_y in 0 ..< foot_h {
			atlas_y := start_y + local_y
			if atlas_y < 0 || atlas_y >= height do continue
			sy := clamp(local_y - padding, 0, src_max_y)
			src_row := sy * pic.width
			dst_row := atlas_y * width
			for local_x in 0 ..< foot_w {
				atlas_x := start_x + local_x
				if atlas_x < 0 || atlas_x >= width do continue
				sx := clamp(local_x - padding, 0, src_max_x)
				si := (src_row + sx) * 4
				di := (dst_row + atlas_x) * 4
				out[di] = pic.pixels[si]
				out[di + 1] = pic.pixels[si + 1]
				out[di + 2] = pic.pixels[si + 2]
				out[di + 3] = pic.pixels[si + 3]
			}
		}
	}
	return out
}

atlas_render :: proc(a: ^Atlas) -> (pixels: []u8, width, height: int, ok: bool, message: string) {
	pack, pack_ok, pack_message := atlas_pack(a)
	if !pack_ok do return nil, 0, 0, false, pack_message
	width = pack.width
	height = pack.height
	pixels = atlas_render_with_pack(a, &pack)
	atlas_pack_destroy(&pack)
	if pixels == nil do return nil, 0, 0, false, "could not render the atlas"
	return pixels, width, height, true, ""
}

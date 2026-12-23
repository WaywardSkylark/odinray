// SPDX-License-Identifier: GPL-2.0-or-later
// Pictures that stay in a game's package: a mesh names one with a short data: URI that says where it
// is. The view shows a small size of it; the full one is read when a render or a save asks.
package texture

import "core:slice"
import "core:strings"
import "core:sync"

PACKAGE_PICTURE :: "data:image/x-unreal;"

// The longest side the view shows of a package's picture, when the package has a smaller size stored.
PACKAGE_VIEW_SIDE :: 256

// Reads the picture a PACKAGE_PICTURE URI names, at full size; the caller owns rgba. games/unreal
// sets it at start.
package_picture_read: proc(uri: string) -> (w, h: int, rgba: []u8, ok: bool)

@(private)
small_key :: proc(uri: string) -> string { return strings.concatenate({"small ", uri}, context.temp_allocator) }

// Keep the size of a package's picture that the view shows (rgba is copied). whole: the package
// has no bigger one.
package_picture_keep :: proc(uri: string, w, h: int, rgba: []u8, whole: bool) {
	context.allocator = cache_allocator()
	key := small_key(uri)
	if texture_lookup(key) != nil do return
	tex := new(Texture)
	tex.width, tex.height, tex.pixels = w, h, slice.clone(rgba)
	sync.mutex_lock(&texture_lock)
	defer sync.mutex_unlock(&texture_lock)
	texture_cache_ensure()
	texture_cache[strings.clone(key)] = tex
	if whole && uri not_in texture_cache do texture_cache[strings.clone(uri)] = tex
}

// texture_load for the view: the small size of a package's picture, anything else as it is.
texture_load_view :: proc(path: string) -> (tex: ^Texture, ok: bool, message: string) {
	if strings.has_prefix(path, PACKAGE_PICTURE) {
		if small := texture_lookup(small_key(path)); small != nil do return small, true, ""
	}
	return texture_load(path)
}

// The full picture out of its package, or the small one when the package is gone or has changed.
// Called with texture_lock held.
@(private)
package_picture_load :: proc(uri: string) -> (tex: ^Texture, ok: bool, message: string) {
	if package_picture_read != nil {
		if w, h, rgba, rok := package_picture_read(uri); rok {
			tex = new(Texture)
			tex.width, tex.height, tex.pixels = w, h, rgba
			tex = share_same(tex)
			texture_cache[strings.clone(uri)] = tex
			borrow_note(uri)
			return tex, true, ""
		}
	}
	if small, has := texture_cache[small_key(uri)]; has do return small, true, ""
	return nil, false, "the game package with this picture can't be read"
}

// A package's picture at full size as PNG bytes (temp memory), for a save: not kept in the cache.
package_picture_png :: proc(uri: string) -> (data: []u8, ok: bool) {
	if texture_lookup(uri) == nil && package_picture_read != nil {
		if w, h, rgba, rok := package_picture_read(uri); rok {
			defer delete(rgba)
			tex := Texture{width = w, height = h, pixels = rgba}
			return texture_png(&tex, quick = true)
		}
	}
	tex, tok, _ := texture_load(uri)
	if !tok do return nil, false
	return texture_png(tex, quick = true)
}

// SPDX-License-Identifier: GPL-2.0-or-later
// Pictures that stay in a game's package: a mesh names one with a short data: URI that says where it
// is. The view shows a small size of it; the full one is read when a render or a save asks.
package texture

import "core:slice"
import "core:strings"
import "core:sync"

PACKAGE_PICTURE :: "data:image/x-unreal;"

// What a scene keeps for a picture or model in a game's files: this, the game's code, a comma and the
// path inside the game's folder (see src/games). It starts with data: so that nothing takes it for a file.
GAME_FILE :: "data:image/x-game;"

@(private)
GAME_PICTURE_GONE :: "the game file with this picture can't be read"

// The longest side the view shows of a package's picture, when the package has a smaller size stored.
PACKAGE_VIEW_SIDE :: 256

// Reads the picture a PACKAGE_PICTURE URI names, at full size; the caller owns rgba. games/unreal
// sets it at start.
package_picture_read: proc(uri: string) -> (w, h: int, rgba: []u8, ok: bool)

// The same for a GAME_FILE name, at any size not over max_side when the game has one stored (0: full
// size); full_w and full_h are the picture's own. src/games sets it at start.
game_picture_read: proc(name: string, max_side: int) -> (w, h, full_w, full_h: int, rgba: []u8, ok: bool)

// A name for a picture that stays in a game's files, of either kind.
is_game_picture :: proc(name: string) -> bool {
	return strings.has_prefix(name, PACKAGE_PICTURE) || strings.has_prefix(name, GAME_FILE)
}

@(private)
read_game_picture :: proc(name: string) -> (w, h: int, rgba: []u8, ok: bool) {
	if strings.has_prefix(name, GAME_FILE) {
		if game_picture_read == nil do return
		w, h, _, _, rgba, ok = game_picture_read(name, 0)
		return
	}
	if package_picture_read == nil do return
	return package_picture_read(name)
}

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
	borrow_note(key)
	if whole && uri not_in texture_cache {
		texture_cache[strings.clone(uri)] = tex
		borrow_note(uri)
	}
}

// texture_load for the view: the small size of a package's picture, anything else as it is.
texture_load_view :: proc(path: string) -> (tex: ^Texture, ok: bool, message: string) {
	if is_game_picture(path) {
		if small := texture_lookup(small_key(path)); small != nil do return small, true, ""
	}
	if strings.has_prefix(path, GAME_FILE) && texture_lookup(path) == nil && game_picture_read != nil {
		context.allocator = cache_allocator()
		w, h, full_w, _, rgba, read := game_picture_read(path, PACKAGE_VIEW_SIDE)
		if !read do return nil, false, GAME_PICTURE_GONE
		defer delete(rgba)
		package_picture_keep(path, w, h, rgba, w == full_w)
		return texture_lookup(small_key(path)), true, ""
	}
	return texture_load(path)
}

// The full picture out of its package, or the small one when the package is gone or has changed.
// Called with texture_lock held.
@(private)
package_picture_load :: proc(uri: string) -> (tex: ^Texture, ok: bool, message: string) {
	if w, h, rgba, rok := read_game_picture(uri); rok {
		tex = new(Texture)
		tex.width, tex.height, tex.pixels = w, h, rgba
		tex = share_same(tex)
		texture_cache[strings.clone(uri)] = tex
		borrow_note(uri)
		return tex, true, ""
	}
	if small, has := texture_cache[small_key(uri)]; has do return small, true, ""
	return nil, false, GAME_PICTURE_GONE
}

// A package's picture at full size as PNG bytes (temp memory), for a save: not kept in the cache.
package_picture_png :: proc(uri: string) -> (data: []u8, ok: bool) {
	if texture_lookup(uri) == nil {
		if w, h, rgba, rok := read_game_picture(uri); rok {
			defer delete(rgba)
			tex := Texture{width = w, height = h, pixels = rgba}
			return texture_png(&tex, quick = true)
		}
	}
	tex, tok, _ := texture_load(uri)
	if !tok do return nil, false
	return texture_png(tex, quick = true)
}

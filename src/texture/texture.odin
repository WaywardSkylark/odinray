// SPDX-License-Identifier: GPL-2.0-or-later
// Texture loading, caching, UV sampling and model texture resolution. No renderer imports.
package texture

import "base:runtime"
import "core:encoding/base64"
import "core:fmt"
import "core:hash/xxhash"
import "core:image"
@(require) import "core:image/bmp"
@(require) import "core:image/jpeg"
import "core:image/png"
@(require) import "core:image/tga"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:sync"
import "src:scene"

// Larger than any of the games draws; the limits only keep a damaged file from taking all memory.
MAX_DIMENSION :: 8192
MAX_PIXELS :: MAX_DIMENSION * MAX_DIMENSION
MAX_FILE_BYTES :: MAX_PIXELS * 4 + 1 << 20   // an uncompressed picture of that size

// RGBA8 pixels in the file's sRGB encoding; sample() converts to linear light.
Texture :: struct {
	width:       int,
	height:      int,
	pixels:      []u8,
	version:     u64,    // bumped whenever pixels change (painting), so renderers' copies refresh
	painted:     bool,   // created or copied by the paint tools (odinray may overwrite its PNG)
	paint_dirty: bool,   // pixels changed since the last scene save
	owner_scene: ^scene.Scene,   // where a painted texture bump should mark its mesh changed
	owner_mesh:  scene.Mesh_ID,
	content:     u128,   // of a picture read in: what is in it, so that the same picture is held once
}

@(private)
texture_cache: map[string]^Texture
@(private)
texture_lock: sync.Mutex
@(private)
texture_retired: [dynamic]^Texture
@(private)
texture_generation: u64

// The cache is the whole program's, so what it holds never comes from the caller's allocator: that
// one may go before the cache does (each test has its own).
cache_allocator :: proc() -> runtime.Allocator { return runtime.heap_allocator() }

// True when any pixel has alpha below opaque; used to alpha-test model skins.
has_transparency :: proc(tex: ^Texture) -> bool {
	if tex == nil || len(tex.pixels) < tex.width * tex.height * 4 do return false
	for i := 3; i < len(tex.pixels); i += 4 do if tex.pixels[i] != 255 do return true
	return false
}

@(private)
texture_native_path :: proc(path: string) -> string {
	if path == "" do return path
	native, err := os.replace_path_separators(path, rune(filepath.SEPARATOR), context.temp_allocator)
	return native if err == nil else path
}

@(private)
texture_cache_ensure :: proc() {
	if texture_cache == nil do texture_cache = make(map[string]^Texture)
}

texture_cache_clear :: proc() {
	context.allocator = cache_allocator()
	sync.mutex_lock(&texture_lock)
	seen := make(map[^Texture]bool, context.temp_allocator)
	if texture_cache != nil {
		for key, tex in texture_cache {
			if tex != nil && !seen[tex] {
				seen[tex] = true
				delete(tex.pixels)
				free(tex)
			}
			delete(key)
		}
		delete(texture_cache)
		texture_cache = nil
	}
	for tex in texture_retired {
		if tex != nil && !seen[tex] {
			seen[tex] = true
			delete(tex.pixels)
			free(tex)
		}
	}
	delete(texture_retired)
	texture_retired = nil
	delete(seen)
	texture_generation += 1
	sync.mutex_unlock(&texture_lock)
}

// While a thumbnail is drawn: the names this thread puts in the cache, to let go of after. Only this
// thread's, since another one may be using what it loads.
@(private, thread_local)
borrowing: bool
@(private, thread_local)
borrowed: [dynamic]string

texture_borrow_begin :: proc() { borrowing = true }

// A picture went into the cache under this name. Its caller has set cache_allocator.
@(private)
borrow_note :: proc(name: string) {
	if !borrowing do return
	if borrowed == nil do borrowed = make([dynamic]string)
	append(&borrowed, strings.clone(name))
}

// Take the pictures loaded since texture_borrow_begin out of the cache again. One that has another
// name, or that is painted on, stays. Not while a render runs: its workers hold pictures.
texture_borrow_end :: proc() {
	sync.mutex_lock(&texture_lock)
	defer sync.mutex_unlock(&texture_lock)
	context.allocator = cache_allocator()
	borrowing = false
	for name in borrowed {
		defer delete(name)
		tex, has := texture_cache[name]
		if !has || tex.painted do continue
		key, _ := delete_key(&texture_cache, name)
		delete(key)
		held := false
		for _, other in texture_cache do if other == tex do held = true
		for old in texture_retired do if old == tex do held = true
		if !held {
			delete(tex.pixels)
			free(tex)
		}
		texture_generation += 1   // remembered pointers must look again
	}
	delete(borrowed)
	borrowed = nil
}

// A token that changes whenever the cache is cleared, so renderers can drop any pointers or
// copies they took from it rather than keep dangling ^Texture values.
texture_cache_generation :: proc() -> u64 {
	sync.mutex_lock(&texture_lock)
	defer sync.mutex_unlock(&texture_lock)
	return texture_generation
}

@(private)
texture_peek_le16 :: proc(data: []u8, at: int) -> int {
	return int(data[at]) | (int(data[at + 1]) << 8)
}

@(private)
texture_peek_le32 :: proc(data: []u8, at: int) -> u32 {
	return u32(data[at]) | (u32(data[at + 1]) << 8) | (u32(data[at + 2]) << 16) | (u32(data[at + 3]) << 24)
}

@(private)
texture_peek_be32 :: proc(data: []u8, at: int) -> int {
	return (int(data[at]) << 24) | (int(data[at + 1]) << 16) | (int(data[at + 2]) << 8) | int(data[at + 3])
}

@(private)
texture_peek_png :: proc(data: []u8) -> (width, height: int, known: bool) {
	if len(data) < 24 do return 0, 0, false
	if data[0] != 0x89 || data[1] != 'P' || data[2] != 'N' || data[3] != 'G' ||
	   data[4] != '\r' || data[5] != '\n' || data[6] != 0x1a || data[7] != '\n' {
		return 0, 0, false
	}
	if texture_peek_be32(data, 8) != 13 do return 0, 0, false
	if data[12] != 'I' || data[13] != 'H' || data[14] != 'D' || data[15] != 'R' do return 0, 0, false
	width = texture_peek_be32(data, 16)
	height = texture_peek_be32(data, 20)
	return width, height, true
}

@(private)
texture_peek_jpeg :: proc(data: []u8) -> (width, height: int, known: bool) {
	if len(data) < 4 do return 0, 0, false
	if data[0] != 0xFF || data[1] != 0xD8 do return 0, 0, false
	pos := 2
	for pos < len(data) {
		if data[pos] != 0xFF do return 0, 0, false
		for pos < len(data) && data[pos] == 0xFF do pos += 1
		if pos >= len(data) do return 0, 0, false
		marker := data[pos]
		pos += 1
		switch marker {
		case 0x00, 0xD9, 0xDA:
			return 0, 0, false
		case 0x01, 0xD0 ..= 0xD8:
			continue
		}
		if pos + 2 > len(data) do return 0, 0, false
		seg_len := (int(data[pos]) << 8) | int(data[pos + 1])
		if seg_len < 2 do return 0, 0, false
		is_sof := (marker >= 0xC0 && marker <= 0xC3) || (marker >= 0xC5 && marker <= 0xC7) ||
		          (marker >= 0xC9 && marker <= 0xCB) || (marker >= 0xCD && marker <= 0xCF)
		if is_sof {
			if seg_len < 7 || pos + 7 > len(data) do return 0, 0, false
			height = (int(data[pos + 3]) << 8) | int(data[pos + 4])
			width = (int(data[pos + 5]) << 8) | int(data[pos + 6])
			return width, height, true
		}
		if seg_len > len(data) - pos do return 0, 0, false
		pos += seg_len
	}
	return 0, 0, false
}

@(private)
texture_peek_bmp :: proc(data: []u8) -> (width, height: int, known: bool) {
	if len(data) < 18 do return 0, 0, false
	if data[0] != 'B' || data[1] != 'M' do return 0, 0, false
	dib := int(texture_peek_le32(data, 14))
	if dib == 12 {
		if len(data) < 22 do return 0, 0, false
		width = texture_peek_le16(data, 18)
		height = texture_peek_le16(data, 20)
		return width, height, true
	}
	if dib < 16 || len(data) < 26 do return 0, 0, false
	width = int(transmute(i32)texture_peek_le32(data, 18))
	height = abs(int(transmute(i32)texture_peek_le32(data, 22)))   // negative means rows run top to bottom
	return width, height, true
}

@(private)
texture_peek_tga :: proc(data: []u8) -> (width, height: int, known: bool) {
	if len(data) < 18 do return 0, 0, false
	image_type := data[2]
	if image_type != 1 && image_type != 2 && image_type != 3 &&
	   image_type != 9 && image_type != 10 && image_type != 11 {
		return 0, 0, false
	}
	width = texture_peek_le16(data, 12)
	height = texture_peek_le16(data, 14)
	return width, height, true
}

@(private)
texture_peek_dimensions :: proc(data: []u8) -> (width, height: int, known: bool) {
	if len(data) >= 8 && data[0] == 0x89 && data[1] == 'P' && data[2] == 'N' && data[3] == 'G' &&
	   data[4] == '\r' && data[5] == '\n' && data[6] == 0x1a && data[7] == '\n' {
		return texture_peek_png(data)
	}
	if len(data) >= 2 && data[0] == 0xFF && data[1] == 0xD8 do return texture_peek_jpeg(data)
	if len(data) >= 2 && data[0] == 'B' && data[1] == 'M' do return texture_peek_bmp(data)
	return texture_peek_tga(data)
}

@(private)
texture_decode :: proc(data: []u8, label: string) -> (tex: ^Texture, ok: bool, message: string) {
	if len(data) == 0 do return nil, false, fmt.tprintf("%s: the file is empty", label)
	if len(data) > MAX_FILE_BYTES do return nil, false, fmt.tprintf("%s: the image file is too large", label)
	if w, h, known := texture_peek_dimensions(data); known {
		if w <= 0 || h <= 0 || w > MAX_DIMENSION || h > MAX_DIMENSION || (i64(w) * i64(h)) > i64(MAX_PIXELS) {
			return nil, false, fmt.tprintf("%s: the image is too large (%dx%d)", label, w, h)
		}
	}
	img, err := image.load_from_bytes(data, {.alpha_add_if_missing}, context.allocator)
	if err != nil || img == nil do return nil, false, fmt.tprintf("%s: not a readable PNG, TGA, JPEG or BMP image", label)
	defer image.destroy(img)
	w, h := img.width, img.height
	if w <= 0 || h <= 0 do return nil, false, fmt.tprintf("%s: the image has no pixels", label)
	if w > MAX_DIMENSION || h > MAX_DIMENSION || w * h > MAX_PIXELS do return nil, false, fmt.tprintf("%s: the image is too large (%dx%d)", label, w, h)
	if img.depth != 8 do return nil, false, fmt.tprintf("%s: only 8-bit images are supported", label)
	if img.channels < 1 || img.channels > 4 do return nil, false, fmt.tprintf("%s: unsupported channel count", label)
	need := w * h * img.channels
	if len(img.pixels) < need do return nil, false, fmt.tprintf("%s: the image data is short", label)
	out := make([]u8, w * h * 4)
	for i in 0 ..< w * h {
		base := i * img.channels
		r, g, b, a := u8(0), u8(0), u8(0), u8(255)
		switch img.channels {
		case 1:
			r, g, b = img.pixels[base], img.pixels[base], img.pixels[base]
		case 2:
			r, g, b = img.pixels[base], img.pixels[base], img.pixels[base]
			a = img.pixels[base + 1]
		case 3:
			r, g, b = img.pixels[base], img.pixels[base + 1], img.pixels[base + 2]
		case 4:
			r, g, b, a = img.pixels[base], img.pixels[base + 1], img.pixels[base + 2], img.pixels[base + 3]
		}
		out[i * 4 + 0], out[i * 4 + 1], out[i * 4 + 2], out[i * 4 + 3] = r, g, b, a
	}
	tex = new(Texture)
	tex.width, tex.height, tex.pixels = w, h, out
	return tex, true, ""
}

// An image file's bytes as RGBA, for a picture inside a game's archive; the caller owns rgba.
decode_image :: proc(data: []u8, label: string) -> (w, h: int, rgba: []u8, ok: bool) {
	tex, dok, _ := texture_decode(data, label)
	if !dok do return
	defer free(tex)
	return tex.width, tex.height, tex.pixels, true
}

// The cache's name for a picture (temp memory): a file's whole path, or for a data: URI, which can be
// megabytes long, a short name made from what is in it.
@(private)
cache_key :: proc(path: string) -> string {
	if is_game_picture(path) do return path
	if strings.has_prefix(path, "data:") {
		return fmt.tprintf("embedded %d %x", len(path), u128(xxhash.XXH3_128(transmute([]u8)path)))
	}
	native := texture_native_path(path)
	abs, err := filepath.abs(native, context.temp_allocator)
	return abs if err == nil else strings.clone(native, context.temp_allocator)
}

// The picture already held with the same pixels, in place of `tex`, which is then freed; or tex. One that
// is painted on is not shared: it changes.
@(private)
share_same :: proc(tex: ^Texture) -> ^Texture {
	tex.content = u128(xxhash.XXH3_128(tex.pixels))
	for _, held in texture_cache {
		if held.painted || held.content != tex.content || held.width != tex.width || held.height != tex.height do continue
		if !slice.equal(held.pixels, tex.pixels) do continue
		delete(tex.pixels)
		free(tex)
		return held
	}
	return tex
}

// Load an image file (or a data: image URI) into RGBA8, cached by resolved path; the same picture
// under two names is held once.
// The returned texture stays owned by the cache until texture_cache_clear.
texture_load :: proc(path: string) -> (tex: ^Texture, ok: bool, message: string) {
	context.allocator = cache_allocator()
	is_data := strings.has_prefix(path, "data:")
	file_path := path if is_data else texture_native_path(path)
	key := cache_key(path)
	sync.mutex_lock(&texture_lock)
	defer sync.mutex_unlock(&texture_lock)
	texture_cache_ensure()
	if found, has := texture_cache[key]; has do return found, true, ""
	if !is_data do if found, has := texture_cache[file_path]; has do return found, true, ""
	if !is_data && file_path != path {
		if found, has := texture_cache[path]; has do return found, true, ""
	}
	if is_game_picture(path) do return package_picture_load(path)
	data: []u8
	label := file_path
	if is_data {
		comma := strings.index_byte(path, ',')
		if comma < 0 do return nil, false, "the image data URI has no comma"
		if !strings.has_suffix(path[:comma], ";base64") do return nil, false, "the image data URI is not base64"
		decoded, derr := base64.decode(path[comma + 1:], base64.DEC_TABLE, context.temp_allocator)
		if derr != nil do return nil, false, "the image data URI is damaged"
		data = decoded
		label = "embedded image"
	} else {
		file_data, ferr := os.read_entire_file(file_path, context.allocator)
		if ferr != nil do return nil, false, fmt.tprintf("could not read the image %s", path)
		data = file_data
	}
	decoded_tex, dok, dmsg := texture_decode(data, label)
	if !is_data do delete(data)
	if !dok do return nil, false, dmsg
	decoded_tex = share_same(decoded_tex)
	texture_cache[strings.clone(key)] = decoded_tex
	borrow_note(key)
	return decoded_tex, true, ""
}

// Register a paint-owned texture under a cache name. Ownership of pixels moves to the cache: use the
// texture's own from here on.
texture_register_painted :: proc(name: string, width, height: int, pixels: []u8) -> ^Texture {
	pixels := pixels
	if context.allocator != cache_allocator() {
		kept := slice.clone(pixels, cache_allocator())
		delete(pixels)
		pixels = kept
	}
	context.allocator = cache_allocator()
	sync.mutex_lock(&texture_lock)
	defer sync.mutex_unlock(&texture_lock)
	texture_cache_ensure()
	if old, has := texture_cache[name]; has {
		texture_generation += 1   // the old one may be freed: remembered pointers must look again
		shared := false
		for other, held in texture_cache do if held == old && other != name do shared = true
		if !shared {
			delete(old.pixels)
			free(old)
		}
	}
	tex := new(Texture)
	tex.width, tex.height, tex.pixels = width, height, pixels
	tex.painted = true
	tex.paint_dirty = true
	texture_cache[strings.clone(name)] = tex
	return tex
}

texture_is_painted :: proc(name: string) -> bool {
	sync.mutex_lock(&texture_lock)
	defer sync.mutex_unlock(&texture_lock)
	if texture_cache == nil do return false
	if tex, has := texture_cache[name]; has do return tex.painted
	return false
}

texture_lookup :: proc(name: string) -> ^Texture {
	sync.mutex_lock(&texture_lock)
	defer sync.mutex_unlock(&texture_lock)
	if texture_cache == nil do return nil
	if tex, has := texture_cache[name]; has do return tex
	return nil
}

// Register another cache name for the same texture (e.g. its saved file path); cache_clear
// frees each texture once.
texture_alias :: proc(name: string, tex: ^Texture) {
	context.allocator = cache_allocator()
	if tex == nil do return
	sync.mutex_lock(&texture_lock)
	defer sync.mutex_unlock(&texture_lock)
	texture_cache_ensure()
	if old, has := texture_cache[name]; has {
		if old == tex do return
		other_key := false
		for k, v in texture_cache do if k != name && v == old {
			other_key = true
			break
		}
		if !other_key && old != nil {
			retired := false
			for r in texture_retired do if r == old {
				retired = true
				break
			}
			if !retired do append(&texture_retired, old)
		}
		texture_cache[name] = tex
		texture_generation += 1
		return
	}
	texture_cache[strings.clone(name)] = tex
	texture_generation += 1
}

// Load a picture whose file is about to go, as if it had just been painted: the next save writes it.
// It is no longer shared with other names of the same picture, as it may be painted on.
texture_keep :: proc(path: string) -> bool {
	tex, ok, _ := texture_load(path)
	if !ok do return false
	context.allocator = cache_allocator()
	key := cache_key(path)
	sync.mutex_lock(&texture_lock)
	defer sync.mutex_unlock(&texture_lock)
	if key in texture_cache && texture_cache[key] == tex do for other, held in texture_cache {
		if held != tex || other == key do continue
		own := new_clone(tex^)
		own.pixels = slice.clone(tex.pixels)
		texture_cache[key] = own
		texture_generation += 1
		tex = own
		break
	}
	tex.painted, tex.paint_dirty = true, true
	return true
}

texture_mark_dirty :: proc(tex: ^Texture) {
	if tex != nil do tex.paint_dirty = true
}

texture_mark_clean :: proc(tex: ^Texture) {
	if tex != nil do tex.paint_dirty = false
}

// The texture as PNG bytes (temp memory), for files that only take PNG or JPEG, such as glTF.
// quick: about 3 times as fast, for 11% more bytes.
texture_png :: proc(tex: ^Texture, quick := false) -> (data: []u8, ok: bool) {
	img := image.Image{width = tex.width, height = tex.height, channels = 4, depth = 8}
	img.pixels = make([dynamic]byte, len(tex.pixels))
	defer delete(img.pixels)
	copy(img.pixels[:], tex.pixels)
	out := make([dynamic]u8)
	defer delete(out)
	err := png.save_to_buffer(&out, &img, level = .Fastest, filter = .Sub) if quick else png.save_to_buffer(&out, &img)
	if err != nil do return nil, false
	return slice.clone(out[:], context.temp_allocator), true
}

srgb_to_linear :: proc "contextless" (c: f32) -> f32 {
	x := clamp(c, 0, 1)
	return x / 12.92 if x <= 0.04045 else math.pow((x + 0.055) / 1.055, 2.4)
}

// srgb_to_linear of each byte: a pow() per colour is slow over a whole picture. Filled before main
// runs, then only read, so any thread may use it.
@(private = "file")
linear_of: [256]f32

@(init, private = "file")
fill_linear_of :: proc "contextless" () {
	for &v, i in linear_of do v = srgb_to_linear(f32(i) / 255)
}

@(private)
texture_texel_linear :: proc(tex: ^Texture, x, y: int) -> [4]f32 {
	w, h := tex.width, tex.height
	xx := ((x % w) + w) % w
	yy := ((y % h) + h) % h
	i := (yy * w + xx) * 4
	return {
		linear_of[tex.pixels[i]],
		linear_of[tex.pixels[i + 1]],
		linear_of[tex.pixels[i + 2]],
		f32(tex.pixels[i + 3]) / 255,
	}
}

// Bilinear sample with repeat wrapping, returned as linear RGBA (RGB linearised, alpha linear).
sample :: proc(tex: ^Texture, uv: [2]f32) -> [4]f32 { return sample_texels(tex, uv, false) }

// The same of a picture that holds numbers and not colours: its bytes as they are, from 0 to 1.
sample_raw :: proc(tex: ^Texture, uv: [2]f32) -> [4]f32 { return sample_texels(tex, uv, true) }

@(private = "file")
sample_texels :: #force_inline proc(tex: ^Texture, uv: [2]f32, $raw: bool) -> [4]f32 {
	texel :: #force_inline proc(tex: ^Texture, x, y: int) -> [4]f32 {
		when raw {
			i := (((y % tex.height) + tex.height) % tex.height * tex.width + ((x % tex.width) + tex.width) % tex.width) * 4
			return {f32(tex.pixels[i]), f32(tex.pixels[i + 1]), f32(tex.pixels[i + 2]), f32(tex.pixels[i + 3])} / 255
		} else do return texture_texel_linear(tex, x, y)
	}
	if tex == nil || tex.width <= 0 || tex.height <= 0 || len(tex.pixels) < tex.width * tex.height * 4 do return {0, 0, 0, 1}
	u := uv.x - math.floor(uv.x)
	v := uv.y - math.floor(uv.y)
	x := u * f32(tex.width) - 0.5
	y := v * f32(tex.height) - 0.5
	x0 := int(math.floor(x))
	y0 := int(math.floor(y))
	fx := x - f32(x0)
	fy := y - f32(y0)
	c00 := texel(tex, x0, y0)
	c10 := texel(tex, x0 + 1, y0)
	c01 := texel(tex, x0, y0 + 1)
	c11 := texel(tex, x0 + 1, y0 + 1)
	out: [4]f32
	for c in 0 ..< 4 {
		top := c00[c] * (1 - fx) + c10[c] * fx
		bot := c01[c] * (1 - fx) + c11[c] * fx
		out[c] = top * (1 - fy) + bot * fy
	}
	return out
}

@(private)
texture_hex :: proc(c: u8) -> int {
	switch c {
	case '0' ..= '9': return int(c - '0')
	case 'a' ..= 'f': return int(c - 'a') + 10
	case 'A' ..= 'F': return int(c - 'A') + 10
	}
	return -1
}

@(private)
texture_percent_decode :: proc(s: string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	i := 0
	for i < len(s) {
		if s[i] == '%' && i + 2 < len(s) {
			hi := texture_hex(s[i + 1]); lo := texture_hex(s[i + 2])
			if hi >= 0 && lo >= 0 {
				strings.write_byte(&b, u8(hi * 16 + lo))
				i += 3
				continue
			}
		}
		strings.write_byte(&b, s[i])
		i += 1
	}
	return strings.to_string(b)
}

@(private)
texture_dir_of :: proc(path: string) -> string {
	for i := len(path) - 1; i >= 0; i -= 1 {
		if path[i] == '/' || path[i] == '\\' do return path[:i + 1]
	}
	return ""
}

@(private)
texture_has_ext :: proc(path: string) -> bool {
	name := path
	for i := len(path) - 1; i >= 0; i -= 1 {
		if path[i] == '/' || path[i] == '\\' do name = path[i + 1:]
	}
	for i := len(name) - 1; i >= 0; i -= 1 {
		if name[i] == '.' do return true
	}
	return false
}

// Resolve one group image name as a plain image path relative to the model (temp memory), or "".
resolve_mesh_image :: proc(model_path, image_name: string) -> string {
	if image_name == "" do return ""
	if strings.has_prefix(image_name, "data:") || strings.has_prefix(image_name, "DATA:") do return image_name
	mp := texture_native_path(model_path)
	name := texture_native_path(texture_percent_decode(image_name))
	if os.exists(name) do return name
	model_dir := texture_dir_of(mp)
	direct := strings.concatenate({model_dir, name}, context.temp_allocator)
	if os.exists(direct) do return direct
	if !texture_has_ext(name) {
		for ext in ([3]string{".tga", ".jpg", ".png"}) {
			p := strings.concatenate({direct, ext}, context.temp_allocator)
			if os.exists(p) do return p
		}
	}
	return ""
}

// The plain image path for one mesh group (temp memory), or "". Uses the load-time resolved path
// when the loader provided one, otherwise resolves the stored image name relative to the model.
resolve_mesh_group_image :: proc(m: ^scene.Mesh, group: int) -> string {
	if m == nil || group < 0 || group >= len(m.groups) do return ""
	if group < len(m.group_texture_paths) && m.group_texture_paths[group] != "" do return m.group_texture_paths[group]
	img := m.group_images[group] if group < len(m.group_images) else ""
	return resolve_mesh_image(m.source, img)
}

// Resolve every mesh group image (temp slice, one per group). Unresolved entries are "".
resolve_mesh_images :: proc(m: ^scene.Mesh) -> []string {
	out := make([]string, len(m.groups), context.temp_allocator)
	for g in 0 ..< len(m.groups) do out[g] = resolve_mesh_group_image(m, g)
	return out
}

// Resolve and load one group's texture; for the view, a package's picture at a small size.
load_mesh_group :: proc(m: ^scene.Mesh, group: int, view := false) -> (tex: ^Texture, ok: bool, message: string) {
	if group < 0 || group >= len(m.groups) do return nil, false, "group index is out of range"
	img := m.group_images[group] if group < len(m.group_images) else ""
	path := resolve_mesh_group_image(m, group)
	if path == "" {
		if cached, cok, _ := texture_load(img); cok do return cached, true, ""
		return nil, false, fmt.tprintf("group %q has no texture file", m.groups[group])
	}
	load := texture_load_view if view else texture_load
	loaded, lok, lmsg := load(path)
	if !lok && path != img {
		if cached, cok, _ := texture_load(img); cok do return cached, true, ""
	}
	return loaded, lok, lmsg
}

// The picture of a group's painted finish, nil when it has none or its file is gone.
load_mesh_mask :: proc(m: ^scene.Mesh, group: int) -> ^Texture {
	name := scene.group_mask(m^, group)
	if name == "" do return nil
	tex, ok, _ := texture_load(name)
	return tex if ok else nil
}

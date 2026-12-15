// SPDX-License-Identifier: GPL-2.0-or-later
// Texture loading, caching, UV sampling and model texture resolution. No renderer imports.
package texture

import "core:encoding/base64"
import "core:fmt"
import "core:image"
@(require) import "core:image/bmp"
@(require) import "core:image/jpeg"
import "core:image/png"
@(require) import "core:image/tga"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "src:scene"

MAX_DIMENSION :: 2048
MAX_PIXELS :: 2048 * 2048
MAX_FILE_BYTES :: 64 << 20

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
}

@(private)
texture_cache: map[string]^Texture
@(private)
texture_lock: sync.Mutex
@(private)
texture_generation: u64

// True when any pixel has alpha below opaque; used to alpha-test Quake model skins.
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
	sync.mutex_lock(&texture_lock)
	if texture_cache != nil {
		seen := make(map[^Texture]bool, context.temp_allocator)
		for key, tex in texture_cache {
			if !seen[tex] {
				seen[tex] = true
				delete(tex.pixels)
				free(tex)
			}
			delete(key)
		}
		delete(seen)
		delete(texture_cache)
		texture_cache = nil
	}
	texture_generation += 1
	sync.mutex_unlock(&texture_lock)
}

// A token that changes whenever the cache is cleared, so renderers can drop any pointers or
// copies they took from it rather than keep dangling ^Texture values.
texture_cache_generation :: proc() -> u64 {
	sync.mutex_lock(&texture_lock)
	defer sync.mutex_unlock(&texture_lock)
	return texture_generation
}

@(private)
texture_decode :: proc(data: []u8, label: string) -> (tex: ^Texture, ok: bool, message: string) {
	if len(data) == 0 do return nil, false, fmt.tprintf("%s: the file is empty", label)
	if len(data) > MAX_FILE_BYTES do return nil, false, fmt.tprintf("%s: the image file is too large", label)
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

// Load an image file (or a data: image URI) into RGBA8, cached by resolved path.
// The returned texture stays owned by the cache until texture_cache_clear.
texture_load :: proc(path: string) -> (tex: ^Texture, ok: bool, message: string) {
	is_data := strings.has_prefix(path, "data:")
	file_path := path if is_data else texture_native_path(path)
	key: string
	if is_data {
		key = strings.clone(path, context.temp_allocator)
	} else {
		abs, aerr := filepath.abs(file_path, context.temp_allocator)
		key = abs if aerr == nil else strings.clone(file_path, context.temp_allocator)
	}
	sync.mutex_lock(&texture_lock)
	defer sync.mutex_unlock(&texture_lock)
	texture_cache_ensure()
	if found, has := texture_cache[key]; has do return found, true, ""
	if found, has := texture_cache[file_path]; has do return found, true, ""
	if !is_data && file_path != path {
		if found, has := texture_cache[path]; has do return found, true, ""
	}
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
	texture_cache[strings.clone(key)] = decoded_tex
	return decoded_tex, true, ""
}

// Register a paint-owned texture under a cache name. Ownership of pixels moves to the cache.
texture_register_painted :: proc(name: string, width, height: int, pixels: []u8) -> ^Texture {
	sync.mutex_lock(&texture_lock)
	defer sync.mutex_unlock(&texture_lock)
	texture_cache_ensure()
	if old, has := texture_cache[name]; has {
		delete(old.pixels)
		free(old)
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
		if !other_key {
			delete(old.pixels)
			free(old)
		}
		texture_cache[name] = tex
		return
	}
	texture_cache[strings.clone(name)] = tex
}

texture_mark_dirty :: proc(tex: ^Texture) {
	if tex != nil do tex.paint_dirty = true
}

texture_mark_clean :: proc(tex: ^Texture) {
	if tex != nil do tex.paint_dirty = false
}

// The texture as PNG bytes (temp memory), for files that only take PNG or JPEG, such as glTF.
texture_png :: proc(tex: ^Texture) -> (data: []u8, ok: bool) {
	img := image.Image{width = tex.width, height = tex.height, channels = 4, depth = 8}
	img.pixels = make([dynamic]byte, len(tex.pixels), context.temp_allocator)
	copy(img.pixels[:], tex.pixels)
	out := make([dynamic]u8, context.temp_allocator)
	if png.save_to_buffer(&out, &img, allocator = context.temp_allocator) != nil do return nil, false
	return out[:], true
}

srgb_to_linear :: proc(c: f32) -> f32 {
	x := clamp(c, 0, 1)
	return x / 12.92 if x <= 0.04045 else math.pow((x + 0.055) / 1.055, 2.4)
}

@(private)
texture_texel_linear :: proc(tex: ^Texture, x, y: int) -> [4]f32 {
	w, h := tex.width, tex.height
	xx := ((x % w) + w) % w
	yy := ((y % h) + h) % h
	i := (yy * w + xx) * 4
	return {
		srgb_to_linear(f32(tex.pixels[i]) / 255),
		srgb_to_linear(f32(tex.pixels[i + 1]) / 255),
		srgb_to_linear(f32(tex.pixels[i + 2]) / 255),
		f32(tex.pixels[i + 3]) / 255,
	}
}

// Bilinear sample with repeat wrapping, returned as linear RGBA (RGB linearised, alpha linear).
sample :: proc(tex: ^Texture, uv: [2]f32) -> [4]f32 {
	if tex == nil || tex.width <= 0 || tex.height <= 0 || len(tex.pixels) < tex.width * tex.height * 4 do return {0, 0, 0, 1}
	u := uv.x - math.floor(uv.x)
	v := uv.y - math.floor(uv.y)
	x := u * f32(tex.width) - 0.5
	y := v * f32(tex.height) - 0.5
	x0 := int(math.floor(x))
	y0 := int(math.floor(y))
	fx := x - f32(x0)
	fy := y - f32(y0)
	c00 := texture_texel_linear(tex, x0, y0)
	c10 := texture_texel_linear(tex, x0 + 1, y0)
	c01 := texture_texel_linear(tex, x0, y0 + 1)
	c11 := texture_texel_linear(tex, x0 + 1, y0 + 1)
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

@(private)
texture_game_root :: proc(model_path: string) -> string {
	lower := strings.to_lower(model_path, context.temp_allocator)
	idx := strings.index(lower, "models/")
	bs := strings.index(lower, "models\\")
	if idx < 0 || (bs >= 0 && bs < idx) do idx = bs
	if idx < 0 do return ""
	return model_path[:idx]
}

@(private)
texture_skin_override :: proc(model_path, group_name, image_name: string) -> string {
	lower := strings.to_lower(model_path, context.temp_allocator)
	if !strings.has_suffix(lower, ".md3") do return image_name
	// Quake 3 names the usual skin lower_default.skin; a plain lower.skin is tried first.
	skin_path := strings.concatenate({model_path[:len(model_path) - 4], ".skin"}, context.temp_allocator)
	if !os.exists(skin_path) do skin_path = strings.concatenate({model_path[:len(model_path) - 4], "_default.skin"}, context.temp_allocator)
	if !os.exists(skin_path) do return image_name
	data, err := os.read_entire_file(skin_path, context.temp_allocator)
	if err != nil do return image_name
	text := string(data)
	rest := text
	for line in strings.split_lines_iterator(&rest) {
		s := strings.trim_space(line)
		if s == "" || strings.has_prefix(s, "//") do continue
		comma := strings.index_byte(s, ',')
		if comma < 0 do continue
		surface := strings.trim_space(s[:comma])
		shader := strings.trim_space(s[comma + 1:])
		if surface == group_name && shader != "" do return shader
	}
	return image_name
}

// Quake 3 shader alpha tests (alphaFunc in a stage). None means opaque.
Quake_Alpha :: enum u8 { None, GT0, LT128, GE128 }

@(private)
quake_shader_lookup :: proc(data: string, want, want_stem: string) -> Quake_Alpha {
	tokens: [dynamic]string
	tokens.allocator = context.temp_allocator
	i := 0
	n := len(data)
	for i < n {
		c := data[i]
		if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
			i += 1
			continue
		}
		if c == '/' && i + 1 < n && data[i + 1] == '/' {
			for i < n && data[i] != '\n' do i += 1
			continue
		}
		if c == '/' && i + 1 < n && data[i + 1] == '*' {
			i += 2
			for i + 1 < n && !(data[i] == '*' && data[i + 1] == '/') do i += 1
			i = min(n, i + 2)
			continue
		}
		if c == '{' || c == '}' {
			append(&tokens, string(data[i:i + 1]))
			i += 1
			continue
		}
		if c == '"' {
			i += 1
			start := i
			for i < n && data[i] != '"' do i += 1
			append(&tokens, string(data[start:i]))
			if i < n do i += 1
			continue
		}
		start := i
		for i < n {
			ch := data[i]
			if ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' || ch == '{' || ch == '}' do break
			if ch == '/' && i + 1 < n && (data[i + 1] == '/' || data[i + 1] == '*') do break
			i += 1
		}
		if i > start do append(&tokens, string(data[start:i]))
	}
	ti := 0
	for ti < len(tokens) {
		if tokens[ti] == "{" || tokens[ti] == "}" {
			ti += 1
			continue
		}
		name := tokens[ti]
		ti += 1
		for ti < len(tokens) && tokens[ti] != "{" {
			if tokens[ti] == "}" {
				ti += 1
				break
			}
			ti += 1
		}
		if ti >= len(tokens) || tokens[ti] != "{" do break
		ti += 1
		depth := 1
		func := Quake_Alpha.None
		for ti < len(tokens) && depth > 0 {
			t := tokens[ti]
			ti += 1
			if t == "{" {
				depth += 1
				continue
			}
			if t == "}" {
				depth -= 1
				continue
			}
			if strings.equal_fold(t, "alphaFunc") && ti < len(tokens) {
				arg := strings.to_lower(tokens[ti], context.temp_allocator)
				ti += 1
				switch arg {
				case "ge128": func = .GE128
				case "gt0":   func = .GT0
				case "lt128": func = .LT128
				}
			}
		}
		if func != .None {
			norm := name
			if nn, nerr := os.replace_path_separators(name, '/', context.temp_allocator); nerr == nil do norm = nn
			low := strings.to_lower(norm, context.temp_allocator)
			low_stem := low
			for ext in ([4]string{".tga", ".jpg", ".jpeg", ".png"}) {
				if strings.has_suffix(low_stem, ext) {
					low_stem = low_stem[:len(low_stem) - len(ext)]
					break
				}
			}
			if low == want || low == want_stem || low_stem == want || low_stem == want_stem do return func
		}
	}
	return .None
}

// Look up the group's Quake 3 shader under the model's game root scripts/*.shader.
// A shader stage with alphaFunc GE128, GT0 or LT128 sets a cutout; no script means opaque.
quake_alpha_func :: proc(model_path, group_name, image_name: string) -> Quake_Alpha {
	mp := texture_native_path(model_path)
	shader := texture_skin_override(mp, group_name, image_name)
	if shader == "" do shader = image_name
	if shader == "" || strings.has_prefix(shader, "data:") || strings.has_prefix(shader, "DATA:") do return .None
	norm := shader
	if nn, nerr := os.replace_path_separators(shader, '/', context.temp_allocator); nerr == nil do norm = nn
	want := strings.to_lower(norm, context.temp_allocator)
	root := texture_game_root(mp)
	root_lower := strings.to_lower(root, context.temp_allocator)
	if root_lower != "" && strings.has_prefix(want, root_lower) do want = want[len(root_lower):]
	want_stem := want
	for ext in ([4]string{".tga", ".jpg", ".jpeg", ".png"}) {
		if strings.has_suffix(want_stem, ext) {
			want_stem = want_stem[:len(want_stem) - len(ext)]
			break
		}
	}
	scripts_dir := texture_native_path(strings.concatenate({root, "scripts"}, context.temp_allocator))
	entries, derr := os.read_all_directory_by_path(scripts_dir, context.temp_allocator)
	if derr != nil do return .None
	defer os.file_info_slice_delete(entries, context.temp_allocator)
	for entry in entries {
		if entry.type == .Directory do continue
		ename := strings.to_lower(entry.name, context.temp_allocator)
		if !strings.has_suffix(ename, ".shader") do continue
		data, rerr := os.read_entire_file(entry.fullpath, context.temp_allocator)
		if rerr != nil do continue
		func := quake_shader_lookup(string(data), want, want_stem)
		if func != .None do return func
	}
	return .None
}

// Resolve one group image name to an existing file path (temp memory), or "".
// Side files are relative to the model; Quake shader names try .tga/.jpg/.png under
// the model's game root; a matching .skin beside an MD3 overrides the shader.
resolve_mesh_image :: proc(model_path, group_name, image_name: string) -> string {
	mp := texture_native_path(model_path)
	name := texture_skin_override(mp, group_name, image_name)
	if name == "" do return ""
	if strings.has_prefix(name, "data:") || strings.has_prefix(name, "DATA:") do return name
	name = texture_native_path(texture_percent_decode(name))
	// Absolute path already on disk.
	if os.exists(name) do return name
	model_dir := texture_dir_of(mp)
	// Relative to the model file first.
	direct := strings.concatenate({model_dir, name}, context.temp_allocator)
	if os.exists(direct) do return direct
	if !texture_has_ext(name) {
		for ext in ([3]string{".tga", ".jpg", ".png"}) {
			p := strings.concatenate({direct, ext}, context.temp_allocator)
			if os.exists(p) do return p
		}
	}
	// Quake shader names: under the folder holding models/.
	root := texture_game_root(mp)
	if root != "" || strings.has_prefix(strings.to_lower(name, context.temp_allocator), "models/") || strings.has_prefix(strings.to_lower(name, context.temp_allocator), "models\\") {
		under := strings.concatenate({root, name}, context.temp_allocator)
		if os.exists(under) do return under
		if !texture_has_ext(name) {
			for ext in ([3]string{".tga", ".jpg", ".png"}) {
				p := strings.concatenate({under, ext}, context.temp_allocator)
				if os.exists(p) do return p
			}
		}
	}
	return ""
}

// Resolve every mesh group image (temp slice, one per group). Unresolved entries are "".
resolve_mesh_images :: proc(m: ^scene.Mesh) -> []string {
	out := make([]string, len(m.groups), context.temp_allocator)
	for g in 0 ..< len(m.groups) {
		group := m.groups[g]
		img := m.group_images[g] if g < len(m.group_images) else ""
		out[g] = resolve_mesh_image(m.source, group, img)
	}
	return out
}

// Resolve and load one group's texture.
load_mesh_group :: proc(m: ^scene.Mesh, group: int) -> (tex: ^Texture, ok: bool, message: string) {
	if group < 0 || group >= len(m.groups) do return nil, false, "group index is out of range"
	img := m.group_images[group] if group < len(m.group_images) else ""
	path := resolve_mesh_image(m.source, m.groups[group], img)
	if path == "" {
		if cached, cok, _ := texture_load(img); cok do return cached, true, ""
		return nil, false, fmt.tprintf("group %q has no texture file", m.groups[group])
	}
	loaded, lok, lmsg := texture_load(path)
	if !lok && path != img {
		if cached, cok, _ := texture_load(img); cok do return cached, true, ""
	}
	return loaded, lok, lmsg
}

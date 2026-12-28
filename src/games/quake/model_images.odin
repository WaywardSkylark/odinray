// SPDX-License-Identifier: GPL-2.0-or-later
// Resolve Quake model shader/skin names to plain image paths when a model loads, storing them on
// the mesh as plain settings so the core renderer knows nothing of Quake.
package quake

import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:scene"

@(private)
model_hex :: proc(c: u8) -> int {
	switch c {
	case '0' ..= '9': return int(c - '0')
	case 'a' ..= 'f': return int(c - 'a') + 10
	case 'A' ..= 'F': return int(c - 'A') + 10
	}
	return -1
}

@(private)
model_percent_decode :: proc(s: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	i := 0
	for i < len(s) {
		if s[i] == '%' && i + 2 < len(s) {
			hi := model_hex(s[i + 1]); lo := model_hex(s[i + 2])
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
model_dir_of :: proc(path: string) -> string {
	for i := len(path) - 1; i >= 0; i -= 1 {
		if path[i] == '/' || path[i] == '\\' do return path[:i + 1]
	}
	return ""
}

@(private)
model_has_ext :: proc(path: string) -> bool {
	name := path
	for i := len(path) - 1; i >= 0; i -= 1 {
		if path[i] == '/' || path[i] == '\\' do name = path[i + 1:]
	}
	for i := len(name) - 1; i >= 0; i -= 1 {
		if name[i] == '.' do return true
	}
	return false
}

// One group's resolved plain image path (temp memory), or "".
@(private)
model_resolve_image :: proc(model_path, group_name, image_name: string, shaders: map[string]string) -> string {
	mp := native_path(model_path)
	name := skin_override(mp, group_name, image_name)
	if name == "" do return ""
	if strings.has_prefix(name, "data:") || strings.has_prefix(name, "DATA:") do return name
	name = native_path(model_percent_decode(name))
	// Absolute path already on disk.
	if os.exists(name) do return name
	model_dir := model_dir_of(mp)
	// Relative to the model file first.
	direct := strings.concatenate({model_dir, name}, context.temp_allocator)
	if os.exists(direct) do return direct
	if !model_has_ext(name) {
		for ext in ([3]string{".tga", ".jpg", ".png"}) {
			p := strings.concatenate({direct, ext}, context.temp_allocator)
			if os.exists(p) do return p
		}
	}
	// Quake shader names: under the folder holding models/.
	root := game_root(mp)
	low := strings.to_lower(name, context.temp_allocator)
	if root != "" || strings.has_prefix(low, "models/") || strings.has_prefix(low, "models\\") {
		under := strings.concatenate({root, name}, context.temp_allocator)
		if os.exists(under) do return under
		if !model_has_ext(name) {
			for ext in ([3]string{".tga", ".jpg", ".png"}) {
				p := strings.concatenate({under, ext}, context.temp_allocator)
				if os.exists(p) do return p
			}
		}
	}
	// No file has the name: a shader may, and then its picture is meant. One that draws none is white.
	key, _ := strings.replace_all(low, "\\", "/", context.temp_allocator)
	picture, defined := shaders[key]
	if !defined do picture, defined = shaders[key[:len(key) - len(filepath.ext(key))]]
	if !defined do return ""
	if picture == "" {
		white := rgba_to_data_uri(1, 1, {255, 255, 255, 255})
		defer delete(white)
		return strings.clone(white, context.temp_allocator)
	}
	file := native_path(strings.concatenate({root, picture}, context.temp_allocator))
	if os.exists(file) do return file
	for ext in ([4]string{".tga", ".jpg", ".jpeg", ".png"}) {   // the game takes any of them, whatever the script says
		p := strings.concatenate({file[:len(file) - len(filepath.ext(file))], ext}, context.temp_allocator)
		if os.exists(p) do return p
	}
	return ""
}

// Fill m.group_texture_paths with one plain image path per group (padded parallel to m.groups,
// each owned by the mesh). m.group_images stays untouched: it holds the names the file stores.
resolve_model_images :: proc(m: ^scene.Mesh) {
	for p in m.group_texture_paths do delete(p)
	clear(&m.group_texture_paths)
	shaders := model_shaders(m.source)
	for g in 0 ..< len(m.groups) {
		img := m.group_images[g] if g < len(m.group_images) else ""
		resolved := model_resolve_image(m.source, m.groups[g], img, shaders)
		append(&m.group_texture_paths, strings.clone(resolved))
	}
}

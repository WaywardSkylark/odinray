// SPDX-License-Identifier: GPL-2.0-or-later
// Quake III shader scripts: a model part's cut-out (alphaFunc) is read from scripts/*.shader once,
// when the model loads, and stored as plain mesh settings, so the renderers know nothing of Quake.
package quake

import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:scene"

// Fill in each part's alpha cut-out from its shader script. Parts that already have one keep it.
mesh_shader_cutouts :: proc(m: ^scene.Mesh) {
	for len(m.group_alpha_cutoff) < len(m.groups) do append(&m.group_alpha_cutoff, 0)
	for len(m.group_alpha_invert) < len(m.groups) do append(&m.group_alpha_invert, false)
	for group, gi in m.groups {
		if m.group_alpha_cutoff[gi] != 0 || gi >= len(m.group_images) || m.group_images[gi] == "" do continue
		cutoff, invert := alpha_cutoff(shader_alpha_test(m.source, group, m.group_images[gi]))
		if cutoff > 0 do m.group_alpha_cutoff[gi], m.group_alpha_invert[gi] = cutoff, invert
	}
}

// A shader's alpha test as the mesh keeps it: cut below the cutoff, or at and above it when inverted.
alpha_cutoff :: proc(test: Alpha_Test) -> (cutoff: f32, invert: bool) {
	switch test {
	case .GE128: return 128.0 / 255.0, false
	case .GT0:   return 1.0 / 512.0, false
	case .LT128: return 128.0 / 255.0, true
	case .None:
	}
	return 0, false
}

@(private)
native_path :: proc(path: string) -> string {
	if path == "" do return path
	native, err := os.replace_path_separators(path, rune(filepath.SEPARATOR), context.temp_allocator)
	return native if err == nil else path
}

// The folder above "models/", where scripts/ lives.
@(private)
game_root :: proc(model_path: string) -> string {
	lower := strings.to_lower(model_path, context.temp_allocator)
	idx := strings.index(lower, "models/")
	bs := strings.index(lower, "models\\")
	if idx < 0 || (bs >= 0 && bs < idx) do idx = bs
	if idx < 0 do return ""
	return model_path[:idx]
}

// A .skin beside an MD3 names the shader for each surface.
@(private)
skin_override :: proc(model_path, group_name, image_name: string) -> string {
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

// Shader alpha tests (alphaFunc in a stage). None means opaque.
Alpha_Test :: enum u8 { None, GT0, LT128, GE128 }

shader_lookup :: proc(data: string, want, want_stem: string) -> Alpha_Test {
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
		func := Alpha_Test.None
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
@(private)
shader_alpha_test :: proc(model_path, group_name, image_name: string) -> Alpha_Test {
	mp := native_path(model_path)
	shader := skin_override(mp, group_name, image_name)
	if shader == "" do shader = image_name
	if shader == "" || strings.has_prefix(shader, "data:") || strings.has_prefix(shader, "DATA:") do return .None
	norm := shader
	if nn, nerr := os.replace_path_separators(shader, '/', context.temp_allocator); nerr == nil do norm = nn
	want := strings.to_lower(norm, context.temp_allocator)
	root := game_root(mp)
	root_lower := strings.to_lower(root, context.temp_allocator)
	if root_lower != "" && strings.has_prefix(want, root_lower) do want = want[len(root_lower):]
	want_stem := want
	for ext in ([4]string{".tga", ".jpg", ".jpeg", ".png"}) {
		if strings.has_suffix(want_stem, ext) {
			want_stem = want_stem[:len(want_stem) - len(ext)]
			break
		}
	}
	scripts_dir := native_path(strings.concatenate({root, "scripts"}, context.temp_allocator))
	entries, derr := os.read_all_directory_by_path(scripts_dir, context.temp_allocator)
	if derr != nil do return .None
	defer os.file_info_slice_delete(entries, context.temp_allocator)
	for entry in entries {
		if entry.type == .Directory do continue
		ename := strings.to_lower(entry.name, context.temp_allocator)
		if !strings.has_suffix(ename, ".shader") do continue
		data, rerr := os.read_entire_file(entry.fullpath, context.temp_allocator)
		if rerr != nil do continue
		func := shader_lookup(string(data), want, want_stem)
		if func != .None do return func
	}
	return .None
}

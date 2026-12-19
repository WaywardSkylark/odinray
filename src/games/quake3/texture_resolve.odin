// SPDX-License-Identifier: GPL-2.0-or-later
// Resolve Quake III shader names to loose images or PK3 entries, reusing one archive index per
// import so a level with many shaders does not re-read every PK3 central directory.
package quake3

import "core:encoding/base64"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "src:games/quake"

@(private)
Q3_IMAGE_EXTS :: [4]string{".tga", ".jpg", ".jpeg", ".png"}

@(private)
q3_data_uri :: proc(data: []u8, mime: string) -> string {
	if len(data) == 0 do return ""
	prefix := strings.concatenate({"data:", mime, ";base64,"}, context.temp_allocator)
	n := len(prefix) + base64.encoded_len(data)
	out := make([]u8, n, context.allocator)
	copy(out[:len(prefix)], prefix)
	_, err := base64.encode_into_buf(out[len(prefix):], data)
	if err != nil {
		delete(out)
		return ""
	}
	return string(out)
}

@(private)
q3_has_prefix_fold :: proc(s, prefix: string) -> bool {
	if len(s) < len(prefix) do return false
	return strings.equal_fold(s[:len(prefix)], prefix)
}

@(private)
q3_mime_for_ext :: proc(ext: string) -> string {
	if strings.equal_fold(ext, ".tga") do return "image/tga"
	if strings.equal_fold(ext, ".jpg") || strings.equal_fold(ext, ".jpeg") do return "image/jpeg"
	if strings.equal_fold(ext, ".png") do return "image/png"
	return "application/octet-stream"
}

@(private="package")
Q3_Shader_Image :: struct {
	editor:    string,
	stage_map: string,
}

@(private="package")
Q3_Texture_Resolver :: struct {
	roots:          [dynamic]string,
	pk3s:           [dynamic]string,
	indices:        map[string]^Zip_Index,
	shader_images:  map[string]Q3_Shader_Image,
	shaders_loaded: bool,
}

@(private)
q3_shader_image_destroy :: proc(img: Q3_Shader_Image) {
	if img.editor != "" do delete(img.editor)
	if img.stage_map != "" do delete(img.stage_map)
}

@(private="package")
q3_resolver_destroy :: proc(r: ^Q3_Texture_Resolver) {
	for _, idx in r.indices do if idx != nil do zip_index_destroy(idx)
	delete(r.indices)
	for key, img in r.shader_images {
		delete(key)
		q3_shader_image_destroy(img)
	}
	delete(r.shader_images)
	for p in r.pk3s do delete(p)
	delete(r.pk3s)
	for root in r.roots do delete(root)
	delete(r.roots)
	r^ = {}
}

@(private)
q3_resolver_add_root :: proc(r: ^Q3_Texture_Resolver, root: string) {
	if root == "" do return
	for existing in r.roots do if existing == root do return
	append(&r.roots, strings.clone(root, context.allocator))
	if !os.is_dir(root) do return
	files, derr := os.read_all_directory_by_path(root, context.temp_allocator)
	if derr != nil do return
	paths: [dynamic]string
	paths.allocator = context.temp_allocator
	for fi in files {
		if fi.type == .Directory do continue
		if !strings.has_suffix(strings.to_lower(fi.name, context.temp_allocator), ".pk3") do continue
		full, jerr := filepath.join({root, fi.name}, context.temp_allocator)
		if jerr == .None do append(&paths, full)
	}
	os.file_info_slice_delete(files, context.temp_allocator)
	slice.sort(paths[:])
	for p in paths do append(&r.pk3s, strings.clone(p, context.allocator))
}

@(private="package")
q3_resolver_init :: proc(r: ^Q3_Texture_Resolver, game_dir: string) {
	r.roots.allocator = context.allocator
	r.pk3s.allocator = context.allocator
	r.indices = make(map[string]^Zip_Index, context.allocator)
	r.shader_images = make(map[string]Q3_Shader_Image, context.allocator)
	q3_resolver_add_root(r, game_dir)
	for sub in ([2]string{"baseq3", "baseoa"}) {
		joined, jerr := filepath.join({game_dir, sub}, context.temp_allocator)
		if jerr == .None do q3_resolver_add_root(r, joined)
	}
}

@(private)
q3_resolver_archive :: proc(r: ^Q3_Texture_Resolver, path: string) -> ^Zip_Index {
	if idx, has := r.indices[path]; has do return idx
	idx, ok := zip_index_open(path)
	if !ok do idx = nil
	r.indices[path] = idx
	return idx
}

@(private)
q3_resolver_is_image_ext :: proc(ext: string) -> bool {
	for e in Q3_IMAGE_EXTS do if strings.equal_fold(ext, e) do return true
	return false
}

// Lower-case shader key: no leading `textures/`, no image extension, forward slashes.
@(private)
q3_resolver_shader_key :: proc(name: string, allocator := context.temp_allocator) -> string {
	s := strings.trim_space(name)
	if s == "" do return ""
	s, _ = strings.replace_all(s, "\\", "/", context.temp_allocator)
	for strings.has_prefix(s, "/") do s = s[1:]
	ext := filepath.ext(s)
	if ext != "" && q3_resolver_is_image_ext(ext) do s = s[:len(s) - len(ext)]
	if q3_has_prefix_fold(s, "textures/") do s = s[len("textures/"):]
	if s == "" do return ""
	return strings.to_lower(s, allocator)
}

@(private)
q3_resolver_next_token :: proc(rest: ^string) -> (tok: string, ok: bool) {
	for {
		s := strings.trim_left_space(rest^)
		if strings.has_prefix(s, "//") {
			nl := strings.index_byte(s, '\n')
			rest^ = s[nl + 1:] if nl >= 0 else ""
			continue
		}
		if strings.has_prefix(s, "/*") {
			end := strings.index(s[2:], "*/")
			rest^ = s[end + 4:] if end >= 0 else ""
			continue
		}
		if s == "" do return "", false
		if s[0] == '{' || s[0] == '}' {
			rest^ = s[1:]
			return s[:1], true
		}
		if s[0] == '"' {
			end := 1
			for end < len(s) && s[end] != '"' do end += 1
			tok = s[1:end]
			if end < len(s) do end += 1
			rest^ = s[end:]
			return tok, true
		}
		end := 0
		for end < len(s) && !strings.is_space(rune(s[end])) && s[end] != '{' && s[end] != '}' do end += 1
		rest^ = s[end:]
		return s[:end], true
	}
}

// Read each shader's qer_editorimage and first non-$ stage map image into out, keyed by the
// lower-case name without `textures/` or image extension. A later definition overrides an earlier one.
@(private)
q3_resolver_parse_shaders :: proc(text: string, out: ^map[string]Q3_Shader_Image) {
	rest := text
	depth := 0
	name := ""
	editor := ""
	first_map := ""
	for tok in q3_resolver_next_token(&rest) {
		switch {
		case tok == "{":
			if depth == 0 {
				editor = ""
				first_map = ""
			}
			depth += 1
		case tok == "}":
			if depth == 0 do continue
			depth -= 1
			if depth == 0 {
				key := q3_resolver_shader_key(name, context.temp_allocator)
				if key != "" && (editor != "" || first_map != "") {
					val: Q3_Shader_Image
					if editor != "" do val.editor = strings.clone(editor, context.allocator)
					if first_map != "" do val.stage_map = strings.clone(first_map, context.allocator)
					if old, exists := out[key]; exists {
						q3_shader_image_destroy(old)
						// Reassign through the stored key so the map keeps ownership of it.
						stored_key := ""
						for stored, _ in out do if stored == key { stored_key = stored; break }
						if stored_key != "" do out[stored_key] = val
					} else {
						key_owned := strings.clone(key, context.allocator)
						out[key_owned] = val
					}
				}
				name = ""
				editor = ""
				first_map = ""
			}
		case depth == 0:
			name = tok
		case depth == 1:
			if strings.equal_fold(tok, "qer_editorimage") {
				img, ok := q3_resolver_next_token(&rest)
				if ok && img != "" && !strings.has_prefix(img, "$") do editor = img
			}
		case depth >= 2:
			if first_map == "" && strings.equal_fold(tok, "map") {
				img, ok := q3_resolver_next_token(&rest)
				if ok && img != "" && !strings.has_prefix(img, "$") do first_map = img
			}
		}
	}
}

// Read all loose scripts/*.shader below the resolver roots, then those inside its PK3s.
@(private)
q3_resolver_load_shaders :: proc(r: ^Q3_Texture_Resolver) {
	if r.shaders_loaded do return
	r.shaders_loaded = true
	if r.shader_images == nil do r.shader_images = make(map[string]Q3_Shader_Image, context.allocator)
	for root in r.roots {
		dir, jerr := filepath.join({root, "scripts"}, context.temp_allocator)
		if jerr != .None || !os.is_dir(dir) do continue
		files, derr := os.read_all_directory_by_path(dir, context.temp_allocator)
		if derr != nil do continue
		for fi in files {
			if fi.type == .Directory do continue
			if !strings.has_suffix(strings.to_lower(fi.name, context.temp_allocator), ".shader") do continue
			if data, err := os.read_entire_file(fi.fullpath, context.temp_allocator); err == nil {
				q3_resolver_parse_shaders(string(data), &r.shader_images)
			}
		}
		os.file_info_slice_delete(files, context.temp_allocator)
	}
	for pk3 in r.pk3s {
		idx := q3_resolver_archive(r, pk3)
		if idx == nil || !idx.have_central do continue
		for e in idx.entries {
			lower := strings.to_lower(e.name, context.temp_allocator)
			if !strings.has_prefix(lower, "scripts/") || !strings.has_suffix(lower, ".shader") do continue
			data, ok := zip_read_central_entry(idx.file, idx.size, e)
			if !ok do continue
			q3_resolver_parse_shaders(string(data), &r.shader_images)
			delete(data)
		}
	}
}

@(private)
q3_resolver_find_loose_fold :: proc(root, rel: string) -> (string, bool) {
	cur := strings.clone(root, context.allocator)
	parts := strings.split(rel, "/", context.temp_allocator)
	for part in parts {
		if part == "" || part == "." do continue
		next: string
		candidate, jerr := filepath.join({cur, part}, context.temp_allocator)
		if jerr == .None && os.exists(candidate) {
			next = strings.clone(candidate, context.allocator)
		} else {
			files, derr := os.read_all_directory_by_path(cur, context.temp_allocator)
			if derr != nil {
				delete(cur)
				return "", false
			}
			matched := ""
			for fi in files {
				if strings.equal_fold(fi.name, part) {
					if m, me := filepath.join({cur, fi.name}, context.temp_allocator); me == .None do matched = m
					break
				}
			}
			os.file_info_slice_delete(files, context.temp_allocator)
			if matched == "" {
				delete(cur)
				return "", false
			}
			next = strings.clone(matched, context.allocator)
		}
		delete(cur)
		cur = next
	}
	if cur == "" || !os.exists(cur) || os.is_dir(cur) {
		delete(cur)
		return "", false
	}
	return cur, true
}

@(private)
q3_resolver_find_image_fold :: proc(roots, variants: []string) -> string {
	for root in roots {
		if root == "" || !os.is_dir(root) do continue
		for base in variants {
			for ext in Q3_IMAGE_EXTS {
				rel := strings.concatenate({base, ext}, context.temp_allocator)
				if found, ok := q3_resolver_find_loose_fold(root, rel); ok do return found
			}
		}
	}
	return ""
}

// Direct image lookup: loose files first, then PK3 entries, in the original root/name/extension
// order. Handles names with/without `textures/` or an image extension, case-insensitively.
@(private)
q3_resolver_lookup_image :: proc(r: ^Q3_Texture_Resolver, raw_name: string) -> string {
	shader := strings.trim_space(raw_name)
	if shader == "" do return ""
	shader, _ = strings.replace_all(shader, "\\", "/", context.temp_allocator)
	for strings.has_prefix(shader, "/") do shader = shader[1:]
	if shader == "" do return ""
	ext := filepath.ext(shader)
	if ext != "" && q3_resolver_is_image_ext(ext) do shader = shader[:len(shader) - len(ext)]
	if shader == "" do return ""

	variants: [dynamic]string
	variants.allocator = context.temp_allocator
	append(&variants, shader)
	if q3_has_prefix_fold(shader, "textures/") {
		rest := shader[len("textures/"):]
		if rest != "" do append(&variants, rest)
	} else {
		append(&variants, strings.concatenate({"textures/", shader}, context.temp_allocator))
	}
	base_count := len(variants)
	for i in 0 ..< base_count {
		low := strings.to_lower(variants[i], context.temp_allocator)
		if low != variants[i] do append(&variants, low)
	}

	// Loose files first, in the same root/name/extension order as before.
	if found := quake.find_image_file(r.roots[:], variants[:]); found != "" do return found
	if found := q3_resolver_find_image_fold(r.roots[:], variants[:]); found != "" do return found

	wanted: [dynamic]Zip_Name
	wanted.allocator = context.temp_allocator
	for rel_base in variants {
		for e in Q3_IMAGE_EXTS {
			append(&wanted, Zip_Name{
				path = strings.concatenate({rel_base, e}, context.temp_allocator),
				mime = q3_mime_for_ext(e),
			})
		}
	}
	for pk3 in r.pk3s {
		idx := q3_resolver_archive(r, pk3)
		if idx == nil do continue
		mime, data, found := zip_index_find(idx, wanted[:])
		if !found do continue
		uri := q3_data_uri(data, mime)
		delete(data)
		if uri != "" do return uri
	}
	return ""
}

@(private)
q3_resolver_resolve_depth :: proc(r: ^Q3_Texture_Resolver, raw_name: string, visited: ^map[string]bool, depth: int) -> string {
	if direct := q3_resolver_lookup_image(r, raw_name); direct != "" do return direct
	if depth <= 0 do return ""
	q3_resolver_load_shaders(r)
	if len(r.shader_images) == 0 do return ""
	key := q3_resolver_shader_key(raw_name, context.temp_allocator)
	if key == "" do return ""
	if key in visited^ do return ""
	visited^[key] = true
	img, has := r.shader_images[key]
	if !has do return ""
	for cand in ([2]string{img.editor, img.stage_map}) {
		if cand == "" do continue
		trimmed := strings.trim_space(cand)
		if trimmed == "" || strings.has_prefix(trimmed, "$") do continue
		if found := q3_resolver_resolve_depth(r, cand, visited, depth - 1); found != "" do return found
	}
	return ""
}

// Resolve a shader name to a loose image path or an image data URI from a PK3 entry, or "".
// When no image has the shader's name, its shader definition's qer_editorimage or first stage
// map image is used instead. The returned string is owned by the caller.
@(private="package")
q3_resolver_resolve :: proc(r: ^Q3_Texture_Resolver, shader_name: string) -> string {
	if r == nil do return ""
	visited := make(map[string]bool, context.temp_allocator)
	defer delete(visited)
	return q3_resolver_resolve_depth(r, shader_name, &visited, 4)
}

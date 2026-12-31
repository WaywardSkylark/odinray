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
import "src:lib/archive"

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
Q3_Texture_Resolver :: struct {
	roots:   [dynamic]string,
	pk3s:    [dynamic]string,
	indices: map[string]^Zip_Index,
}

@(private="package")
q3_resolver_destroy :: proc(r: ^Q3_Texture_Resolver) {
	for _, idx in r.indices do if idx != nil do zip_index_destroy(idx)
	delete(r.indices)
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
q3_resolver_init :: proc(r: ^Q3_Texture_Resolver, game_dir: string, packages: []string = nil) {
	r.roots.allocator = context.allocator
	r.pk3s.allocator = context.allocator
	r.indices = make(map[string]^Zip_Index, context.allocator)
	for p in packages do append(&r.pk3s, strings.clone(p, context.allocator))
	if os.is_file(game_dir) && archive.is_game(game_dir) {
		if !slice.contains(packages, game_dir) do append(&r.pk3s, strings.clone(game_dir))
		return
	}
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

// Resolve a shader name to a loose image path or an image data URI from a PK3 entry, or "".
// The returned string is owned by the caller.
@(private="package")
q3_resolver_resolve :: proc(r: ^Q3_Texture_Resolver, shader_name: string) -> string {
	shader := strings.trim_space(shader_name)
	if shader == "" do return ""
	shader, _ = strings.replace_all(shader, "\\", "/", context.temp_allocator)
	for strings.has_prefix(shader, "/") do shader = shader[1:]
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

	// Loose files first, in the same root/name/extension order as before.
	if found := quake.find_image_file(r.roots[:], variants[:]); found != "" do return found

	wanted: [dynamic]Zip_Name
	wanted.allocator = context.temp_allocator
	for rel_base in variants {
		for ext in Q3_IMAGE_EXTS {
			append(&wanted, Zip_Name{
				path = strings.concatenate({rel_base, ext}, context.temp_allocator),
				mime = q3_mime_for_ext(ext),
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
	// A game-surface variant (matN_water and so on) has no picture of its own: it shows its material's.
	for suffix in ([3]string{"_water", "_slick", "_nonsolid"}) {
		if strings.has_suffix(shader, suffix) do return q3_resolver_resolve(r, shader[:len(shader) - len(suffix)])
	}
	return ""
}

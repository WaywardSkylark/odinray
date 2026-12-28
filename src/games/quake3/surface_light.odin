// SPDX-License-Identifier: GPL-2.0-or-later
// Quake III surface lights: a shader with q3map_surfacelight makes its surfaces give off light
// when q3map2 lights the level (lava, light panels). An imported level's groups using such a
// shader glow in odinray's raytracer, in the shader's q3map_lightRGB or its picture's colour.
package quake3

import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "src:levels"
import "src:scene"
import "src:texture"

// Glow per q3map_surfacelight unit: lava's usual 600 glows at 2. Chosen by eye in the render,
// not measured against q3map2.
SURFACE_LIGHT_GLOW :: f32(1.0 / 300)

Q3_Surface_Light :: struct {
	page:    string,       // external light stage of an exported wall
	value:   f32,          // q3map_surfacelight
	rgb:     scene.Vec3,   // q3map_lightRGB, when has_rgb
	has_rgb: bool,
	image:   string,       // qer_editorimage, else the first stage's map: the shader's picture
	alpha:   f32,          // a stage's alphaGen const: how opaque a blended (see-through) shader draws; 0 when none
}

// Read every shader with q3map_surfacelight or alphaGen const in `text` into `out`, keyed by
// lower-case name.
// Names and images live in temp memory.
q3_parse_surface_lights :: proc(text: string, out: ^map[string]Q3_Surface_Light) {
	rest := text
	depth := 0
	name := ""
	current: Q3_Surface_Light
	next :: proc(rest: ^string) -> (tok: string, ok: bool) {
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
			end := 0
			for end < len(s) && !strings.is_space(rune(s[end])) && s[end] != '{' && s[end] != '}' do end += 1
			rest^ = s[end:]
			return s[:end], true
		}
	}
	number :: proc(rest: ^string) -> f32 {
		tok, _ := next(rest)
		v, _ := strconv.parse_f32(tok)
		return v
	}
	for tok in next(&rest) {
		switch {
		case tok == "{":
			if depth == 0 do current = {}
			depth += 1
		case tok == "}":
			depth = max(depth - 1, 0)
			if depth == 0 && (current.value > 0 || current.alpha > 0 || current.page != "") && name != "" {
				// A script extracted from an archive is freed as soon as it is parsed.
				current.image = strings.clone(current.image, context.temp_allocator)
				current.page = strings.clone(current.page, context.temp_allocator)
				out[strings.to_lower(name, context.temp_allocator)] = current
			}
		case depth == 0:
			name = tok
		case depth == 1 && strings.equal_fold(tok, "q3map_surfacelight"):
			current.value = number(&rest)
		case depth == 1 && strings.equal_fold(tok, "q3map_lightrgb"):
			current.rgb = {number(&rest), number(&rest), number(&rest)}
			current.has_rgb = true
		case depth == 1 && strings.equal_fold(tok, "qer_editorimage"):
			current.image, _ = next(&rest)
		case depth == 2 && strings.equal_fold(tok, "alphagen"):
			if kind, _ := next(&rest); strings.equal_fold(kind, "const") do current.alpha = number(&rest)
		case depth == 2 && strings.equal_fold(tok, "map"):
			img, _ := next(&rest)
			if is_page_name(img) {
				current.page = img
			} else if current.image == "" && !strings.has_prefix(img, "$") {
				current.image = img
			}
		}
	}
}

// The surface lights in every shader script the resolver can see: loose scripts/*.shader under
// its folders, then those in its PK3s (a later one overrides an earlier one, as in the game).
@(private="package")
q3_resolver_surface_lights :: proc(r: ^Q3_Texture_Resolver) -> map[string]Q3_Surface_Light {
	out := make(map[string]Q3_Surface_Light, context.temp_allocator)
	for root in r.roots {
		dir, jerr := filepath.join({root, "scripts"}, context.temp_allocator)
		if jerr != .None || !os.is_dir(dir) do continue
		files, derr := os.read_all_directory_by_path(dir, context.temp_allocator)
		if derr != nil do continue
		for fi in files do if fi.type != .Directory && strings.has_suffix(strings.to_lower(fi.name, context.temp_allocator), ".shader") {
			if data, err := os.read_entire_file(fi.fullpath, context.temp_allocator); err == nil do q3_parse_surface_lights(string(data), &out)
		}
	}
	for pk3 in r.pk3s {
		idx := q3_resolver_archive(r, pk3)
		if idx == nil || idx.fallback != "" do continue
		for e, i in idx.source.entries {
			if !zip_visible(e) do continue
			lower := strings.to_lower(e.name, context.temp_allocator)
			if !strings.has_prefix(lower, "scripts/") || !strings.has_suffix(lower, ".shader") do continue
			data, ok := zip_read(idx, i)
			if !ok do continue
			q3_parse_surface_lights(string(data), &out)
			delete(data)
		}
	}
	return out
}

// Give each imported see-through texture its shader's alphaGen const, and each texture whose
// shader is a surface light its glow: the light's colour (its
// q3map_lightRGB, else the average of its picture, else its flat colour) times its strength.
@(private="package")
q3_apply_surface_lights :: proc(r: ^Q3_Texture_Resolver, textures: []levels.Imported_Texture, lights: map[string]Q3_Surface_Light) {
	if len(lights) == 0 do return
	for &tex in textures {
		sl, has := lights[strings.to_lower(tex.name, context.temp_allocator)]
		if !has do continue
		if tex.opacity > 0 && sl.alpha > 0 do tex.opacity = clamp(sl.alpha, 0.01, 1)   // see-through: its own blend
		if sl.value <= 0 do continue
		color := tex.color
		if sl.has_rgb {
			color = sl.rgb
		} else {
			path, owned := tex.image_path, ""
			if path == "" && sl.image != "" {   // the shader's picture has another name than the shader
				owned = q3_resolver_resolve(r, sl.image[:len(sl.image) - len(filepath.ext(sl.image))])
				path = owned
			}
			color = image_average(path, color)
			delete(owned)
		}
		tex.glow = color * (sl.value * SURFACE_LIGHT_GLOW)
	}
}

// The average linear colour of a picture, or `fallback` when it cannot be read.
@(private)
image_average :: proc(path: string, fallback: scene.Vec3) -> scene.Vec3 {
	if path == "" do return fallback
	tex, ok, _ := texture.texture_load(path)
	if !ok || tex == nil || tex.width <= 0 || tex.height <= 0 do return fallback
	sum := scene.Vec3{}
	N :: 16
	for y in 0 ..< N do for x in 0 ..< N {
		c := texture.sample(tex, {(f32(x) + 0.5) / N, (f32(y) + 0.5) / N})
		sum += {c.x, c.y, c.z}
	}
	return sum / (N * N)
}

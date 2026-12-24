// SPDX-License-Identifier: GPL-2.0-or-later
// Textures out of Unreal packages: read a Texture export's stored pictures, follow UT2004's
// materials down to the texture they show, and find the package a map names in the game folder.
package unreal

import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:slice"
import "core:strconv"
import "core:strings"
import "src:games/quake"
import "src:texture"

Picture :: struct {
	width, height: int,   // the texture's full size, which its mapping counts in
	w, h:          int,   // the size of rgba
	rgba:          []u8,  // temp allocator
	smaller:       bool,  // the package has a bigger one than this
	path:          string,   // the package file it is in ("" for the map itself), and which export it is
	export:        int,
}

// The 256 RGBA colours of a Palette export, or nil.
@(private)
read_palette :: proc(p: ^Package, ref: int) -> []u8 {
	e := export_of(p, ref)
	if e == nil do return nil
	_, r := export_props(p, e)
	n := r_index(&r)
	if r.bad || n < 256 do return nil
	return r_take(&r, 256 * 4)
}

// Read a Texture export as RGBA: the largest of its stored sizes that can be read, or the largest
// with no side over max_side (its smallest, when all are bigger). masked: its first colour is
// see-through, even if it doesn't say so.
read_texture :: proc(p: ^Package, e: ^Export, max_side := 0, masked := false) -> (pic: Picture, ok: bool) {
	props, r := export_props(p, e)
	format := Texture_Format(prop_byte(props, "Format", 0))
	palette: []u8
	if format == .P8 {
		palette = read_palette(p, prop_object(props, "Palette"))
		if palette == nil do return {}, false
	}
	count := r_index(&r)
	if r.bad || count < 0 || count > 16 do count = 0
	for i in 0 ..< count {
		if p.version >= 63 do r_u32(&r)   // where this picture's bytes end
		size := r_index(&r)
		bytes := r_take(&r, size)
		w, h := r_i32(&r), r_i32(&r)
		r_take(&r, 2)   // the sizes again, as powers of two
		if r.bad do break
		if i == 0 do pic.width, pic.height = w, h
		if max_side > 0 && max(w, h) > max_side && i < count - 1 {
			pic.smaller = true
			continue
		}
		rgba := decode_pixels(format, w, h, bytes, palette)
		if rgba == nil do continue   // this size can't be read: the next smaller one may
		pic.w, pic.h, pic.rgba = w, h, rgba
		// a masked 8-bit texture is see-through where it uses its first colour
		if format == .P8 && (masked || prop_bool(props, "bMasked")) {
			for k in 0 ..< w * h do if bytes[k] == 0 do rgba[k * 4 + 3] = 0
		}
		return pic, pic.width > 0 && pic.height > 0
	}
	if pic.smaller do return read_texture(p, e, 0, masked)   // no small size can be read
	// Fire and other textures the game paints as it runs store no picture, only their palette,
	// which runs from dark to bright: one of its brighter colours stands in.
	if palette != nil {
		rgba := make([]u8, 4, context.temp_allocator)
		copy(rgba, palette[160 * 4:][:3])
		rgba[3] = 255
		return {width = max(prop_int(props, "USize", 1), 1), height = max(prop_int(props, "VSize", 1), 1), w = 1, h = 1, rgba = rgba}, true
	}
	return {}, false
}

// Properties through which a UT2004 material (a shader, a panner, a blend...) names the picture
// it mostly shows, in the order tried; SourceTexture is how UT99's wet and icy textures name theirs,
// and Faces a box of six pictures, whose first stands for it.
MATERIAL_LINKS :: [8]string{"Diffuse", "Material", "Material1", "FallbackMaterial", "Material2", "SelfIllumination", "SourceTexture", "Faces"}

// Finds textures for a map: in the map's own package, or in a package of the game folder. One
// other package is kept open at a time, so ask for textures package by package.
Texture_Finder :: struct {
	index:      Package_Index,
	map_pkg:    ^Package,
	open_name:  string,   // lower case; "" when none is open
	open_path:  string,   // the index's
	open_data:  []u8,
	open_pkg:   Package,
	open_ok:    bool,
}

texture_finder_destroy :: proc(f: ^Texture_Finder) {
	finder_close(f)
	package_index_destroy(&f.index)
	f^ = {}
}

@(private)
finder_close :: proc(f: ^Texture_Finder) {
	destroy_package(&f.open_pkg)
	virtual.unmap_file(f.open_data)
	delete(f.open_name)
	f.open_data, f.open_name, f.open_ok = nil, "", false
}

// The package of that name ("" for the map itself), or nil when the game folder has none.
@(private)
finder_package :: proc(f: ^Texture_Finder, name: string) -> ^Package {
	if name == "" do return f.map_pkg
	lower := strings.to_lower(name, context.temp_allocator)
	if lower != f.open_name {
		finder_close(f)
		f.open_name = strings.clone(lower)
		path := package_index_find(f.index, lower)
		if path == "" do return nil
		// mapped, not read: a texture package is many megabytes and a map uses a few pictures of it
		data, err := virtual.map_file(path, {.Read})
		if err != nil do return nil
		f.open_data, f.open_path = data, path
		pkg, ok, message := read_package(data)
		delete(message)
		f.open_pkg, f.open_ok = pkg, ok
	}
	return &f.open_pkg if f.open_ok else nil
}

// The picture an object reference of package pkg_name shows. A Texture is read; any other
// material is followed through MATERIAL_LINKS, across packages when it must, until one leads to a
// picture. max_side: see read_texture.
texture_finder_read :: proc(f: ^Texture_Finder, pkg_name: string, ref: int, max_side := 0) -> (pic: Picture, ok: bool) {
	left := 40   // materials to look at: they can name each other in a circle
	return finder_follow(f, pkg_name, ref, max_side, &left)
}

// Where the thing a reference names is kept: its package, that one's name, and its place there; p is
// nil when it isn't to be found.
@(private = "file")
finder_resolve :: proc(f: ^Texture_Finder, pkg_name: string, ref: int) -> (p: ^Package, home: string, at: int) {
	p = finder_package(f, pkg_name)
	if p == nil do return
	if im := import_of(p, ref); im != nil {
		// it lives in another package: find it there by name
		// (copied: opening the other package may close this one, and its names with it)
		other := strings.clone(ref_package(p, ref), context.temp_allocator)
		name := strings.clone(im.name, context.temp_allocator)
		class := strings.clone(im.class_name, context.temp_allocator)
		q := finder_package(f, other)
		if q == nil do return nil, "", 0
		// by name and class: a texture and its palette often share a name
		for &e, i in q.exports {
			if e.class != 0 && strings.equal_fold(e.name, name) && strings.equal_fold(export_class(q, &e), class) {
				return q, other, i + 1
			}
		}
		return nil, "", 0
	}
	if export_of(p, ref) == nil do return nil, "", 0
	return p, pkg_name, ref
}

// How a UT2004 material is laid over what is behind it, as its shader or final blend says: 0 for solid,
// 1 for added as light, a half for blended by its see-through part.
@(private)
texture_finder_blend :: proc(f: ^Texture_Finder, pkg_name: string, ref: int) -> f32 {
	home, at := pkg_name, ref
	for _ in 0 ..< 10 {
		p: ^Package
		p, home, at = finder_resolve(f, home, at)
		if p == nil do return 0
		e := export_of(p, at)
		props, _ := export_props(p, e)
		switch strings.to_lower(export_class(p, e), context.temp_allocator) {
		case "finalblend":
			switch prop_byte(props, "FrameBufferBlending", 0) {
			case 3:    return 0.5
			case 4, 6: return 1   // translucent, brighten
			}
			return 0
		case "shader":
			how := prop_byte(props, "OutputBlending", 0)
			return 1 if how == 3 || how == 5 else 0   // translucent, brighten
		}
		at = prop_object(props, "Material")
	}
	return 0
}

@(private = "file")
finder_follow :: proc(f: ^Texture_Finder, pkg_name: string, ref, max_side: int, left: ^int) -> (pic: Picture, ok: bool) {
	if left^ <= 0 do return {}, false
	left^ -= 1
	p, pkg_name, ref := finder_resolve(f, pkg_name, ref)
	if p == nil do return {}, false
	e := export_of(p, ref)
	// Texture, and the moving kinds stored the same way (FireTexture, WaveTexture...), which
	// show here as the one picture saved with them
	class := strings.to_lower(export_class(p, e), context.temp_allocator)
	if strings.has_suffix(class, "texture") {
		if pic, ok = read_texture(p, e, max_side); ok {
			pic.path, pic.export = "" if p == f.map_pkg else f.open_path, ref - 1
			return
		}
	}
	props, _ := export_props(p, e)
	next: [len(MATERIAL_LINKS)]int   // read before another package is opened
	for link, i in MATERIAL_LINKS do next[i] = prop_object(props, link)
	if class == "combiner" {   // two in one: the finer picture is the thing's own, the other a tint or a shine
		first, second := prop_object(props, "Material1"), prop_object(props, "Material2")
		if first != 0 do pic, ok = finder_follow(f, pkg_name, first, max_side, left)
		if second != 0 do if other, got := finder_follow(f, pkg_name, second, max_side, left); got && (!ok || other.width * other.height > pic.width * pic.height) do pic, ok = other, true
		if ok do return
	}
	for to in next do if to != 0 {
		if pic, ok = finder_follow(f, pkg_name, to, max_side, left); ok do return
	}
	return {}, false
}

// The picture as an image the scene can hold; owned by the caller, "" on failure.
picture_uri :: proc(pic: Picture) -> string {
	return quake.rgba_to_data_uri(pic.w, pic.h, pic.rgba)
}

// The name of a picture that stays in its package (see texture.PACKAGE_PICTURE), its small size kept
// for the view; owned by the caller. The size is in it so that a changed package is noticed.
@(private)
picture_ref :: proc(pic: Picture) -> string {
	uri := fmt.aprintf("%s%d,%d,%d,%s", texture.PACKAGE_PICTURE, pic.export, pic.width, pic.height, pic.path)
	texture.package_picture_keep(uri, pic.w, pic.h, pic.rgba, !pic.smaller)
	return uri
}

@(init, private = "file")
picture_ref_install :: proc "contextless" () { texture.package_picture_read = picture_ref_read }

@(private = "file")
picture_ref_read :: proc(uri: string) -> (w, h: int, rgba: []u8, ok: bool) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	parts := strings.split_n(uri[len(texture.PACKAGE_PICTURE):], ",", 4, context.temp_allocator)
	if len(parts) != 4 do return
	export := strconv.parse_int(parts[0], 10) or_return
	width := strconv.parse_int(parts[1], 10) or_return
	height := strconv.parse_int(parts[2], 10) or_return
	data, err := virtual.map_file(parts[3], {.Read})
	if err != nil do return
	defer virtual.unmap_file(data)
	p, pok, message := read_package(data)
	defer destroy_package(&p)
	delete(message)
	if !pok || export < 0 || export >= len(p.exports) do return
	pic := read_texture(&p, &p.exports[export]) or_return
	if pic.width != width || pic.height != height do return
	return pic.w, pic.h, slice.clone(pic.rgba), true
}

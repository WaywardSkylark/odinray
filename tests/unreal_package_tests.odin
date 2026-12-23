// SPDX-License-Identifier: GPL-2.0-or-later
// The Unreal package reader, tried on small packages built here byte by byte: no game data.
package tests

import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:games/unreal"
import "src:levels"
import "src:meshio"
import "src:scene"
import "src:texture"

UP_UT99 :: 69
UP_UT2004 :: 128

// A package under construction. Object references are as in the file: n > 0 export n-1,
// n < 0 import -n-1.
@(private)
Up :: struct {
	version: int,
	names:   [dynamic]string,
	imports: [dynamic][4]int,   // class package name, class name, outer reference, name
	exports: [dynamic]Up_Export,
}

@(private)
Up_Export :: struct {
	class, outer, name: int,
	flags: u32,
	data:  []u8,
}

@(private)
up_u32 :: proc(o: ^[dynamic]u8, v: u32) {
	append(o, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))
}

@(private)
up_f32 :: proc(o: ^[dynamic]u8, v: f32) {
	up_u32(o, transmute(u32)v)
}

@(private)
up_vec :: proc(o: ^[dynamic]u8, v: [3]f32) {
	for c in v do up_f32(o, c)
}

// Unreal's compact index, written the way the engine does.
@(private)
up_index :: proc(o: ^[dynamic]u8, value: int) {
	v := u32(abs(value))
	b0 := u8(v & 0x3f)
	if value < 0 do b0 |= 0x80
	v >>= 6
	if v != 0 do b0 |= 0x40
	append(o, b0)
	for i := 0; v != 0; i += 1 {
		b := u8(v & 0x7f)
		v >>= 7
		if v != 0 && i < 3 do b |= 0x80
		append(o, b)
	}
}

@(private)
up_name :: proc(u: ^Up, s: string) -> int {
	for n, i in u.names do if n == s do return i
	append(&u.names, s)
	return len(u.names) - 1
}

// An import of class `class` (from the engine) called name, inside outer; returns its reference.
@(private)
up_import :: proc(u: ^Up, class, name: string, outer := 0) -> int {
	append(&u.imports, [4]int{up_name(u, "Core"), up_name(u, class), outer, up_name(u, name)})
	return -len(u.imports)
}

@(private)
up_export :: proc(u: ^Up, class: int, name: string, data: []u8, flags := u32(0)) -> int {
	append(&u.exports, Up_Export{class = class, name = up_name(u, name), flags = flags, data = data})
	return len(u.exports)
}

// One tagged property. kind is the type number; struct_name only for structs (kind 10).
@(private)
up_prop :: proc(u: ^Up, o: ^[dynamic]u8, name: string, kind: u8, data: []u8, struct_name := "", index := 0) {
	up_index(o, up_name(u, name))
	info := kind
	extra := -1
	switch len(data) {
	case 1:  info |= 0x00
	case 2:  info |= 0x10
	case 4:  info |= 0x20
	case 12: info |= 0x30
	case 16: info |= 0x40
	case:
		info |= 0x50
		extra = len(data)
	}
	if index > 0 do info |= 0x80
	append(o, info)
	if kind == 10 do up_index(o, up_name(u, struct_name))
	if extra >= 0 do append(o, u8(extra))
	if index > 0 do append(o, u8(index))
	append(o, ..data)
}

@(private)
up_prop_bool :: proc(u: ^Up, o: ^[dynamic]u8, name: string, value: bool) {
	up_index(o, up_name(u, name))
	append(o, u8(3 | 0x50 | (0x80 if value else 0)), 0)
}

@(private)
up_prop_byte :: proc(u: ^Up, o: ^[dynamic]u8, name: string, value: u8) {
	up_prop(u, o, name, 1, {value})
}

@(private)
up_prop_object :: proc(u: ^Up, o: ^[dynamic]u8, name: string, ref: int) {
	d := make([dynamic]u8, context.temp_allocator)
	up_index(&d, ref)
	up_prop(u, o, name, 5, d[:])
}

@(private)
up_prop_vec :: proc(u: ^Up, o: ^[dynamic]u8, name: string, v: [3]f32) {
	d := make([dynamic]u8, context.temp_allocator)
	up_vec(&d, v)
	up_prop(u, o, name, 10, d[:], "Vector")
}

@(private)
up_prop_rot :: proc(u: ^Up, o: ^[dynamic]u8, name: string, pitch, yaw, roll: i32) {
	d := make([dynamic]u8, context.temp_allocator)
	up_u32(&d, u32(pitch))
	up_u32(&d, u32(yaw))
	up_u32(&d, u32(roll))
	up_prop(u, o, name, 10, d[:], "Rotator")
}

@(private)
up_prop_end :: proc(u: ^Up, o: ^[dynamic]u8) {
	up_index(o, up_name(u, "None"))
}

@(private)
up_string :: proc(o: ^[dynamic]u8, s: string, wide := false) {
	if wide {
		up_index(o, -(len(s) + 1))
		for i in 0 ..< len(s) do append(o, s[i], 0)
		append(o, 0, 0)
		return
	}
	up_index(o, len(s) + 1)
	append(o, s)
	append(o, 0)
}

// The whole file: header, each export's bytes, then the three tables.
@(private)
up_bytes :: proc(u: ^Up, wide_names := false) -> []u8 {
	HEADER :: 64
	o := make([dynamic]u8, HEADER, context.temp_allocator)
	offsets := make([]int, len(u.exports), context.temp_allocator)
	for e, i in u.exports {
		offsets[i] = len(o)
		append(&o, ..e.data)
	}
	name_at := len(o)
	for n in u.names {
		up_string(&o, n, wide_names)
		up_u32(&o, 0)
	}
	import_at := len(o)
	for im in u.imports {
		up_index(&o, im[0])
		up_index(&o, im[1])
		up_u32(&o, u32(i32(im[2])))
		up_index(&o, im[3])
	}
	export_at := len(o)
	for e, i in u.exports {
		up_index(&o, e.class)
		up_index(&o, 0)
		up_u32(&o, u32(i32(e.outer)))
		up_index(&o, e.name)
		up_u32(&o, e.flags)
		up_index(&o, len(e.data))
		if len(e.data) > 0 do up_index(&o, offsets[i])
	}
	h := make([dynamic]u8, context.temp_allocator)
	up_u32(&h, unreal.PACKAGE_TAG)
	append(&h, u8(u.version), u8(u.version >> 8), 0, 0)
	up_u32(&h, 0)
	for v in ([6]int{len(u.names), name_at, len(u.exports), export_at, len(u.imports), import_at}) do up_u32(&h, u32(v))
	for _ in 0 ..< 16 do append(&h, 0)   // the package's id
	up_u32(&h, 1)                         // one generation
	up_u32(&h, u32(len(u.exports)))
	up_u32(&h, u32(len(u.names)))
	copy(o[:HEADER], h[:])
	return o[:]
}

@(test)
unreal_compact_index_round_trip :: proc(t: ^testing.T) {
	values := [?]int{0, 1, -1, 63, 64, -64, 8191, 8192, -8192, 1 << 20, (1 << 27) - 1, 1 << 27, -(1 << 30), 0x7fffffff}
	sizes := [?]int{1, 1, 1, 1, 2, 2, 2, 3, 3, 4, 4, 5, 5, 5}
	for v, i in values {
		o := make([dynamic]u8, context.temp_allocator)
		up_index(&o, v)
		testing.expectf(t, len(o) == sizes[i], "%d takes %d bytes, expected %d", v, len(o), sizes[i])
		r := unreal.Reader{data = o[:]}
		got := unreal.r_index(&r)
		testing.expectf(t, got == v && r.at == len(o) && !r.bad, "%d read back as %d", v, got)
	}
	// running off the end is an error, not a crash
	r := unreal.Reader{data = {0x40}}
	unreal.r_index(&r)
	testing.expect(t, r.bad)
}

@(test)
unreal_package_tables_read_back_for_both_engines :: proc(t: ^testing.T) {
	for version in ([2]int{UP_UT99, UP_UT2004}) {
		u := Up{version = version}
		u.names.allocator, u.imports.allocator, u.exports.allocator = context.temp_allocator, context.temp_allocator, context.temp_allocator
		pkg := up_import(&u, "Package", "Ancient")
		tex_class := up_import(&u, "Class", "Texture")
		wall := up_import(&u, "Texture", "Wall", pkg)
		body := make([dynamic]u8, context.temp_allocator)
		up_prop_object(&u, &body, "Texture", wall)
		up_prop_end(&u, &body)
		thing := up_export(&u, tex_class, "Thing", body[:])
		empty := up_export(&u, 0, "Nothing", nil)
		data := up_bytes(&u, wide_names = version == UP_UT2004)

		p, ok, message := unreal.read_package(data)
		defer unreal.destroy_package(&p)
		defer delete(message)
		if !testing.expectf(t, ok, "version %d: %s", version, message) do continue
		testing.expect_value(t, p.version, version)
		testing.expect_value(t, unreal.is_ue2(&p), version == UP_UT2004)
		testing.expect_value(t, len(p.names), len(u.names))
		testing.expect_value(t, len(p.imports), 3)
		testing.expect_value(t, len(p.exports), 2)
		testing.expect_value(t, unreal.ref_name(&p, wall), "Wall")
		testing.expect_value(t, unreal.ref_package(&p, wall), "Ancient")
		testing.expect_value(t, unreal.ref_package(&p, thing), "")
		e := unreal.find_export(&p, "texture", "thing")
		if !testing.expect(t, e != nil) do continue
		testing.expect_value(t, unreal.export_class(&p, e), "Texture")
		props, r := unreal.export_props(&p, e)
		testing.expect(t, !r.bad)
		testing.expect_value(t, unreal.prop_object(props, "Texture"), wall)
		testing.expect_value(t, unreal.export_class(&p, unreal.export_of(&p, empty)), "Class")
		testing.expect(t, unreal.export_data(&p, unreal.export_of(&p, empty)) == nil)
	}
}

@(test)
unreal_package_rejects_broken_files :: proc(t: ^testing.T) {
	u := Up{version = UP_UT99}
	u.names.allocator, u.imports.allocator, u.exports.allocator = context.temp_allocator, context.temp_allocator, context.temp_allocator
	up_export(&u, up_import(&u, "Class", "Texture"), "Thing", {1, 2, 3})
	good := up_bytes(&u)
	// every shorter file fails cleanly or reads tables that still lie inside it
	for cut in 0 ..< len(good) {
		p, ok, message := unreal.read_package(good[:cut])
		testing.expectf(t, !ok, "a file cut to %d bytes was accepted", cut)
		testing.expect(t, message != "")
		delete(message)
		unreal.destroy_package(&p)
	}
	// a huge table count is refused, not allocated
	bad := make([]u8, len(good), context.temp_allocator)
	copy(bad, good)
	bad[12], bad[13], bad[14], bad[15] = 0xff, 0xff, 0xff, 0x7f
	_, ok, message := unreal.read_package(bad)
	testing.expect(t, !ok)
	delete(message)
	_, ok, message = unreal.read_package({'I', 'B', 'S', 'P', 0, 0, 0, 0})
	testing.expect(t, !ok)
	testing.expect_value(t, message, "not an Unreal package")
	delete(message)
}

@(test)
unreal_properties_of_every_kind_used :: proc(t: ^testing.T) {
	u := Up{version = UP_UT99}
	u.names.allocator, u.imports.allocator, u.exports.allocator = context.temp_allocator, context.temp_allocator, context.temp_allocator
	body := make([dynamic]u8, context.temp_allocator)
	// a stateful actor keeps a state frame before its properties
	up_index(&body, 5)      // node
	up_index(&body, 5)      // state node
	for _ in 0 ..< 12 do append(&body, 0xee)   // probe mask and latent action
	up_index(&body, 300)    // code offset, there because node is set
	up_prop_vec(&u, &body, "Location", {1, 2, 3})
	up_prop_rot(&u, &body, "Rotation", 0, 16384, -5)
	up_prop_byte(&u, &body, "LightHue", 170)
	up_prop_bool(&u, &body, "bMasked", true)
	up_prop_bool(&u, &body, "bHidden", false)
	fl := make([dynamic]u8, context.temp_allocator)
	up_f32(&fl, 2.5)
	up_prop(&u, &body, "DrawScale", 4, fl[:])
	up_prop(&u, &body, "Count", 2, {0x39, 0x30, 0, 0})
	up_prop(&u, &body, "Count", 2, {7, 0, 0, 0}, index = 3)
	long := make([]u8, 40, context.temp_allocator)
	up_prop(&u, &body, "Unknown", 13, long)   // a kind not used: skipped by its size
	up_prop_byte(&u, &body, "After", 9)
	up_prop_end(&u, &body)
	append(&body, 0xAB)   // the object's own data starts here
	actor := up_export(&u, up_import(&u, "Class", "Light"), "Light0", body[:], unreal.RF_HAS_STACK)
	data := up_bytes(&u)

	p, ok, message := unreal.read_package(data)
	defer unreal.destroy_package(&p)
	defer delete(message)
	if !testing.expect(t, ok) do return
	props, r := unreal.export_props(&p, unreal.export_of(&p, actor))
	testing.expect(t, !r.bad)
	testing.expect_value(t, unreal.r_u8(&r), u8(0xAB))
	testing.expect_value(t, unreal.prop_vec(props, "Location"), [3]f32{1, 2, 3})
	testing.expect_value(t, unreal.prop_rot(props, "Rotation"), [3]int{0, 16384, -5})
	testing.expect_value(t, unreal.prop_byte(props, "LightHue"), 170)
	testing.expect_value(t, unreal.prop_bool(props, "bMasked"), true)
	testing.expect_value(t, unreal.prop_bool(props, "bHidden", true), false)
	testing.expect_value(t, unreal.prop_float(props, "DrawScale"), f32(2.5))
	testing.expect_value(t, unreal.prop_int(props, "Count"), 12345)
	testing.expect_value(t, unreal.prop_find(props, "Count", 3) != nil, true)
	testing.expect_value(t, unreal.prop_byte(props, "After"), 9)
	testing.expect_value(t, unreal.prop_byte(props, "Missing", 64), 64)
}

@(test)
unreal_pixel_formats_decode :: proc(t: ^testing.T) {
	// 8-bit with a palette
	palette := make([]u8, 256 * 4, context.temp_allocator)
	palette[4 * 7 + 0], palette[4 * 7 + 1], palette[4 * 7 + 2] = 10, 20, 30
	out := unreal.decode_pixels(.P8, 2, 1, {7, 0}, palette)
	if testing.expect(t, len(out) == 8) {
		testing.expect_value(t, [4]u8{out[0], out[1], out[2], out[3]}, [4]u8{10, 20, 30, 255})
		testing.expect_value(t, [4]u8{out[4], out[5], out[6], out[7]}, [4]u8{0, 0, 0, 255})
	}
	testing.expect(t, unreal.decode_pixels(.P8, 2, 1, {7, 0}) == nil)   // no palette
	// raw 32-bit is stored blue first
	out = unreal.decode_pixels(.RGBA8, 1, 1, {1, 2, 3, 4})
	if testing.expect(t, len(out) == 4) do testing.expect_value(t, [4]u8{out[0], out[1], out[2], out[3]}, [4]u8{3, 2, 1, 4})
	// DXT1: pure red and pure blue ends; the four pixels of the first row use each of the
	// block's colours in turn (0, 1, 2, 3)
	dxt1 := [8]u8{0x00, 0xF8, 0x1F, 0x00, 0b11100100, 0, 0, 0}
	out = unreal.decode_pixels(.DXT1, 4, 4, dxt1[:])
	if testing.expect(t, len(out) == 64) {
		testing.expect_value(t, [4]u8{out[0], out[1], out[2], out[3]}, [4]u8{255, 0, 0, 255})
		testing.expect_value(t, [4]u8{out[4], out[5], out[6], out[7]}, [4]u8{0, 0, 255, 255})
		testing.expect_value(t, [4]u8{out[8], out[9], out[10], out[11]}, [4]u8{170, 0, 85, 255})
		testing.expect_value(t, [4]u8{out[12], out[13], out[14], out[15]}, [4]u8{85, 0, 170, 255})
	}
	// DXT1 with the smaller colour first: the fourth colour is see-through
	punch := [8]u8{0x1F, 0x00, 0x00, 0xF8, 0b11100100, 0, 0, 0}
	out = unreal.decode_pixels(.DXT1, 4, 4, punch[:])
	if testing.expect(t, len(out) == 64) {
		testing.expect_value(t, [4]u8{out[8], out[9], out[10], out[11]}, [4]u8{127, 0, 127, 255})
		testing.expect_value(t, out[15], u8(0))
	}
	// DXT3: four bits of alpha a pixel before the colours
	dxt3: [16]u8
	dxt3[0] = 0xF0   // pixel 0 clear, pixel 1 solid
	copy(dxt3[8:], dxt1[:])
	out = unreal.decode_pixels(.DXT3, 4, 4, dxt3[:])
	if testing.expect(t, len(out) == 64) {
		testing.expect_value(t, [4]u8{out[0], out[1], out[2], out[3]}, [4]u8{255, 0, 0, 0})
		testing.expect_value(t, out[7], u8(255))
	}
	// DXT5: two alpha ends and three bits a pixel choosing between them
	dxt5: [16]u8
	dxt5[0], dxt5[1] = 255, 0
	dxt5[2] = 0b00_001_000   // pixel 0 the first end (255), pixel 1 the second (0)
	copy(dxt5[8:], dxt1[:])
	out = unreal.decode_pixels(.DXT5, 4, 4, dxt5[:])
	if testing.expect(t, len(out) == 64) {
		testing.expect_value(t, out[3], u8(255))
		testing.expect_value(t, out[7], u8(0))
		testing.expect_value(t, out[0], u8(255))
	}
	// a picture that is not a whole number of blocks, and one with too few bytes
	out = unreal.decode_pixels(.DXT1, 2, 2, dxt1[:])
	testing.expect_value(t, len(out), 16)
	testing.expect(t, unreal.decode_pixels(.DXT1, 8, 8, dxt1[:]) == nil)
	testing.expect(t, unreal.decode_pixels(unreal.Texture_Format(2), 1, 1, {0, 0, 0, 0}) == nil)
}

@(private)
up_new :: proc(version: int) -> Up {
	u := Up{version = version}
	u.names.allocator, u.imports.allocator, u.exports.allocator = context.temp_allocator, context.temp_allocator, context.temp_allocator
	return u
}

// A Palette export whose colour i is (i, 255 - i, 7).
@(private)
up_palette :: proc(u: ^Up) -> int {
	o := make([dynamic]u8, context.temp_allocator)
	up_prop_end(u, &o)
	up_index(&o, 256)
	for i in 0 ..< 256 do append(&o, u8(i), u8(255 - i), 7, 255)
	return up_export(u, up_import(u, "Class", "Palette"), "Palette0", o[:])
}

// A Texture export holding the given pictures, largest first: each is {width, height} with every
// pixel byte set to fill. format 0 needs a palette.
@(private)
up_texture :: proc(u: ^Up, name: string, format: u8, sizes: [][2]int, fill: u8, palette := 0) -> int {
	o := make([dynamic]u8, context.temp_allocator)
	if format != 0 do up_prop_byte(u, &o, "Format", format)
	if palette != 0 do up_prop_object(u, &o, "Palette", palette)
	up_prop_end(u, &o)
	up_index(&o, len(sizes))
	for sz in sizes {
		n := unreal.format_bytes(unreal.Texture_Format(format), sz[0], sz[1])
		up_u32(&o, 0)   // where the bytes end; not needed to read them
		up_index(&o, n)
		for _ in 0 ..< n do append(&o, fill)
		up_u32(&o, u32(sz[0]))
		up_u32(&o, u32(sz[1]))
		append(&o, 0, 0)
	}
	return up_export(u, up_import(u, "Class", "Texture"), name, o[:])
}

@(private)
Up_Poly :: struct {
	base, normal, tu, tv: [3]f32,
	verts:   [][3]f32,
	flags:   u32,
	texture: int,
	pan:     [2]i16,
}

@(private)
up_polys :: proc(u: ^Up, polys: []Up_Poly) -> int {
	o := make([dynamic]u8, context.temp_allocator)
	up_prop_end(u, &o)
	up_u32(&o, u32(len(polys)))
	up_u32(&o, u32(len(polys)))
	for po in polys {
		up_index(&o, len(po.verts))
		up_vec(&o, po.base)
		up_vec(&o, po.normal)
		up_vec(&o, po.tu)
		up_vec(&o, po.tv)
		for v in po.verts do up_vec(&o, v)
		up_u32(&o, po.flags)
		up_index(&o, 0)   // actor
		up_index(&o, po.texture)
		up_index(&o, up_name(u, "None"))
		up_index(&o, 0)   // link
		up_index(&o, 0)   // brush polygon
		if u.version < 100 {
			append(&o, u8(po.pan[0]), u8(u16(po.pan[0]) >> 8), u8(po.pan[1]), u8(u16(po.pan[1]) >> 8))
		} else {
			up_f32(&o, 32)   // lightmap scale
		}
	}
	return up_export(u, up_import(u, "Class", "Polys"), "Polys0", o[:])
}

@(private)
Up_Surf :: struct {
	texture: int,
	flags:   u32,
	base, normal, tu, tv: int,
	pan:     [2]i16,
}

// One compiled face: which surface, its first entry in verts and how many.
@(private)
Up_Node :: struct {
	surf, first, count: int,
}

// A Model export: a brush's holder (only polys set) or a compiled level.
@(private)
up_model :: proc(u: ^Up, name: string, polys: int, vectors: [][3]f32 = nil, points: [][3]f32 = nil, nodes: []Up_Node = nil, surfs: []Up_Surf = nil, verts: []int = nil) -> int {
	o := make([dynamic]u8, context.temp_allocator)
	up_prop_end(u, &o)
	for _ in 0 ..< 25 + 16 do append(&o, 0)   // bounding box and sphere
	up_index(&o, len(vectors))
	for v in vectors do up_vec(&o, v)
	up_index(&o, len(points))
	for v in points do up_vec(&o, v)
	up_index(&o, len(nodes))
	for n in nodes {
		for _ in 0 ..< 16 + 8 + 1 do append(&o, 0)   // plane, zone mask, flags
		up_index(&o, n.first)
		up_index(&o, n.surf)
		for _ in 0 ..< 5 do up_index(&o, -1)   // children and bounds: none
		// one bounding sphere from version 126 on, two before; filled, as are the leaves, so
		// that a reader taking the wrong number of bytes lands on nonsense
		if u.version >= 100 do for _ in 0 ..< (16 if u.version >= 126 else 32) do append(&o, 0x44)
		append(&o, 0, 0, u8(n.count))
		for _ in 0 ..< 8 do append(&o, 0xff)   // leaves: none
		if u.version >= 100 do for _ in 0 ..< 12 do append(&o, 0)
	}
	up_index(&o, len(surfs))
	for sf in surfs {
		up_index(&o, sf.texture)
		up_u32(&o, sf.flags)
		up_index(&o, sf.base)
		up_index(&o, sf.normal)
		up_index(&o, sf.tu)
		up_index(&o, sf.tv)
		if u.version < 100 {
			up_index(&o, -1)   // lightmap
			up_index(&o, 0)    // brush polygon
			append(&o, u8(sf.pan[0]), u8(u16(sf.pan[0]) >> 8), u8(sf.pan[1]), u8(u16(sf.pan[1]) >> 8))
			up_index(&o, 0)    // actor
		} else {
			up_index(&o, 0)
			up_index(&o, 0)
			for _ in 0 ..< 16 + 4 do append(&o, 0)
		}
	}
	up_index(&o, len(verts))
	for v in verts {
		up_index(&o, v)
		up_index(&o, 0)
	}
	up_u32(&o, 0)   // shared sides
	up_u32(&o, 0)   // zones
	up_index(&o, polys)
	return up_export(u, up_import(u, "Class", "Model"), name, o[:])
}

@(private)
up_near :: proc(a, b: scene.Vec3, eps: f32 = 1e-4) -> bool {
	return abs(a.x - b.x) <= eps && abs(a.y - b.y) <= eps && abs(a.z - b.z) <= eps
}

// The way a face of an imported model looks from: its corners' anticlockwise side.
@(private)
up_face_normal :: proc(m: ^levels.Imported_Model, f: levels.Imported_Face) -> scene.Vec3 {
	a := m.positions[m.corners[f.first].vertex]
	b := m.positions[m.corners[f.first + 1].vertex]
	c := m.positions[m.corners[f.first + 2].vertex]
	e1, e2 := b - a, c - a
	return {e1.y * e2.z - e1.z * e2.y, e1.z * e2.x - e1.x * e2.z, e1.x * e2.y - e1.y * e2.x}
}

// A small Unreal Tournament map: a 96 x 48 floor seen from above with a texture of the map's
// own, a sky face and an unseen face that must not show, a door (a mover), a carving brush that
// is data only, a blue light, a start facing Unreal's +Y, and a pickup.
@(private)
up_ut99_map :: proc(u: ^Up) {
	pal := up_palette(u)
	floor_tex := up_texture(u, "Floor", 0, {{64, 32}}, 200, pal)
	vectors := [][3]f32{{0, 0, 1}, {1, 0, 0}, {0, 1, 0}}
	points := [][3]f32{{0, 0, 0}, {96, 0, 0}, {96, 48, 0}, {0, 48, 0}}
	surfs := []Up_Surf{
		{texture = floor_tex, base = 0, normal = 0, tu = 1, tv = 2, pan = {16, 0}},
		{texture = floor_tex, flags = unreal.PF_FAKE_BACKDROP, base = 0, normal = 0, tu = 1, tv = 2},
		{texture = floor_tex, flags = unreal.PF_INVISIBLE, base = 0, normal = 0, tu = 1, tv = 2},
	}
	nodes := []Up_Node{{surf = 0, first = 0, count = 4}, {surf = 1, first = 0, count = 4}, {surf = 2, first = 0, count = 4}, {surf = 0, first = 0, count = 0}}
	up_model(u, "Model0", 0, vectors, points, nodes, surfs, {0, 1, 2, 3})

	// one square of 48, facing Unreal's -X, used by the door and by the carving brush
	square := []Up_Poly{{
		base = {0, 0, 0}, normal = {-1, 0, 0}, tu = {0, 1, 0}, tv = {0, 0, -1},
		verts = {{0, 0, 0}, {0, 48, 0}, {0, 48, 48}, {0, 0, 48}},
		texture = floor_tex,
	}}
	door_model := up_model(u, "Model1", up_polys(u, square))
	o := make([dynamic]u8, context.temp_allocator)
	up_prop_vec(u, &o, "Location", {480, 0, 96})
	up_prop_object(u, &o, "Brush", door_model)
	up_prop_end(u, &o)
	up_export(u, up_import(u, "Class", "Mover"), "Mover0", o[:])

	carve_model := up_model(u, "Model2", up_polys(u, square))
	o = make([dynamic]u8, context.temp_allocator)
	up_prop_byte(u, &o, "CsgOper", 2)
	up_prop_object(u, &o, "Brush", carve_model)
	up_prop_end(u, &o)
	up_export(u, up_import(u, "Class", "Brush"), "Brush7", o[:])

	o = make([dynamic]u8, context.temp_allocator)
	up_prop_vec(u, &o, "Location", {48, 96, 144})
	up_prop_byte(u, &o, "LightHue", 170)
	up_prop_byte(u, &o, "LightSaturation", 0)
	up_prop_end(u, &o)
	up_export(u, up_import(u, "Class", "Light"), "Light0", o[:])

	o = make([dynamic]u8, context.temp_allocator)
	up_prop_vec(u, &o, "Location", {96, 48, 24})
	up_prop_rot(u, &o, "Rotation", 0, 16384, 0)
	up_prop_end(u, &o)
	up_export(u, up_import(u, "Class", "PlayerStart"), "PlayerStart0", o[:], unreal.RF_HAS_STACK if false else 0)

	o = make([dynamic]u8, context.temp_allocator)
	up_prop_vec(u, &o, "Location", {144, 0, 48})
	up_prop_end(u, &o)
	up_export(u, up_import(u, "Class", "MedBox"), "MedBox0", o[:])
}

@(test)
unreal_ut99_map_becomes_a_level :: proc(t: ^testing.T) {
	u := up_new(UP_UT99)
	up_ut99_map(&u)
	imp, ok, message := unreal.read_map_level(up_bytes(&u))
	defer levels.destroy_imported_level(&imp)
	defer delete(message)
	if !testing.expectf(t, ok, "%s", message) do return
	testing.expect_value(t, message, "")

	// the world: only the floor, 96 x 48 Unreal units = 2 x 1 odinray units, seen from above
	if !testing.expect_value(t, len(imp.models), 2) do return
	world := &imp.models[0]
	testing.expect_value(t, world.name, "world")
	if !testing.expect_value(t, len(world.faces), 1) do return
	f := world.faces[0]
	testing.expect_value(t, int(f.count), 4)
	n := up_face_normal(world, f)
	testing.expectf(t, n.y > 0 && abs(n.x) < 1e-5 && abs(n.z) < 1e-5, "the floor looks %v, not up", n)
	lo, hi := scene.Vec3{9, 9, 9}, scene.Vec3{-9, -9, -9}
	for k in 0 ..< 4 {
		c := world.corners[int(f.first) + k]
		pos := world.positions[c.vertex]
		lo = {min(lo.x, pos.x), min(lo.y, pos.y), min(lo.z, pos.z)}
		hi = {max(hi.x, pos.x), max(hi.y, pos.y), max(hi.z, pos.z)}
		// the texture is 64 x 32 and panned 16 along: texel (x + 16, y) of Unreal's point
		want := [2]f32{(pos.x * 48 + 16) / 64, 1 - pos.z * 48 / 32}
		testing.expectf(t, abs(c.uv.x - want.x) < 1e-5 && abs(c.uv.y - want.y) < 1e-5, "corner %d maps to %v, expected %v", k, c.uv, want)
	}
	testing.expect(t, up_near(lo, {0, 0, 0}) && up_near(hi, {2, 0, 1}))

	// its texture comes out of the map itself: palette colour 200 everywhere
	tex := imp.textures[f.texture]
	testing.expect_value(t, tex.name, "MyLevel.Floor")
	testing.expect(t, strings.has_prefix(tex.image_path, "data:image/png;base64,"))

	// the door stands where its actor does and looks along Unreal's -X
	door := &imp.models[1]
	testing.expect_value(t, door.name, "Mover0")
	if testing.expect_value(t, len(door.faces), 1) {
		dn := up_face_normal(door, door.faces[0])
		testing.expectf(t, dn.x < 0 && abs(dn.y) < 1e-5 && abs(dn.z) < 1e-5, "the door looks %v, not along -x", dn)
		for c in door.corners[:4] {
			pos := door.positions[c.vertex]
			testing.expectf(t, abs(pos.x - 10) < 1e-4 && pos.y >= 2 - 1e-4 && pos.y <= 3 + 1e-4, "door corner at %v", pos)
		}
	}

	if testing.expect_value(t, len(imp.lights), 1) {
		l := imp.lights[0]
		testing.expect(t, up_near(l.position, {1, 3, 2}))
		testing.expect(t, up_near(l.color, {0, 0, 1}, 0.02))
		testing.expect(t, l.brightness > 0 && l.spot == 0)
	}
	if testing.expect_value(t, len(imp.spawns), 1) {
		testing.expect(t, up_near(imp.spawns[0].position, {2, 20.0 / 48, 1}))
		testing.expect(t, up_near(imp.spawns[0].forward, {0, 0, 1}))
	}
	if testing.expect_value(t, len(imp.items), 1) {
		testing.expect_value(t, imp.items[0].kind, scene.Item_Kind.Health)
		testing.expect(t, up_near(imp.items[0].position, {3, 1, 0}))
	}
}

@(test)
unreal_brushes_are_kept_as_data :: proc(t: ^testing.T) {
	u := up_new(UP_UT99)
	up_ut99_map(&u)
	p, ok, message := unreal.read_package(up_bytes(&u))
	defer unreal.destroy_package(&p)
	defer delete(message)
	if !testing.expect(t, ok) do return
	brushes := unreal.read_brushes(&p)
	if !testing.expect_value(t, len(brushes), 2) do return
	testing.expect_value(t, brushes[0].class, "Mover")
	testing.expect_value(t, brushes[0].placement.location, [3]f32{480, 0, 96})
	carve := brushes[1]
	testing.expect_value(t, carve.name, "Brush7")
	testing.expect_value(t, carve.oper, unreal.Csg_Oper.Subtract)
	if testing.expect_value(t, len(carve.polys), 1) {
		testing.expect_value(t, len(carve.polys[0].vertices), 4)
		testing.expect_value(t, carve.polys[0].normal, [3]f32{-1, 0, 0})
		testing.expect_value(t, carve.polys[0].vertices[2], [3]f32{0, 48, 48})
	}
}

@(test)
unreal_texture_is_read_at_its_full_size :: proc(t: ^testing.T) {
	u := up_new(UP_UT2004)
	// DXT1 at 1024, 512, 256 and 128: the biggest is read
	big := up_texture(&u, "Big", 3, {{1024, 512}, {512, 256}, {256, 128}, {128, 64}}, 0)
	only := up_texture(&u, "Only", 5, {{512, 4}}, 9)
	// one whose biggest size can't be read (wider than any limit) shows the next, laid as the full one
	next := up_texture(&u, "Next", 3, {{16384, 4}, {8192, 4}, {4096, 4}}, 0)
	p, ok, message := unreal.read_package(up_bytes(&u))
	defer unreal.destroy_package(&p)
	defer delete(message)
	if !testing.expect(t, ok) do return
	pic, pok := unreal.read_texture(&p, unreal.export_of(&p, big))
	testing.expect(t, pok)
	testing.expect_value(t, [4]int{pic.width, pic.height, pic.w, pic.h}, [4]int{1024, 512, 1024, 512})
	testing.expect_value(t, len(pic.rgba), 1024 * 512 * 4)
	pic, pok = unreal.read_texture(&p, unreal.export_of(&p, only))
	testing.expect(t, pok)
	testing.expect_value(t, [2]int{pic.w, pic.h}, [2]int{512, 4})
	testing.expect_value(t, pic.rgba[3], u8(9))   // its alpha kept
	pic, pok = unreal.read_texture(&p, unreal.export_of(&p, next))
	testing.expect(t, pok)
	testing.expect_value(t, [4]int{pic.width, pic.height, pic.w, pic.h}, [4]int{16384, 4, 8192, 4})
}

// A map whose floor names a texture of another package, Ancient.Wall; in UT2004's way when
// shader is set: the floor shows a Shader of that package whose Diffuse is the texture.
@(private)
up_map_with_outside_texture :: proc(version: int, shader: bool) -> (map_bytes, texture_bytes: []u8) {
	tp := up_new(version)
	wall := up_texture(&tp, "Wall", 5, {{8, 8}}, 255)
	if shader {
		o := make([dynamic]u8, context.temp_allocator)
		up_prop_object(&tp, &o, "Diffuse", wall)
		up_prop_end(&tp, &o)
		up_export(&tp, up_import(&tp, "Class", "Shader"), "WallShader", o[:])
	}
	u := up_new(version)
	pkg := up_import(&u, "Package", "Ancient")
	ref := up_import(&u, "Shader", "WallShader", pkg) if shader else up_import(&u, "Texture", "Wall", pkg)
	up_model(&u, "Model0", 0, {{0, 0, 1}, {1, 0, 0}, {0, 1, 0}}, {{0, 0, 0}, {8, 0, 0}, {8, 8, 0}, {0, 8, 0}},
		{{surf = 0, first = 0, count = 4}}, {{texture = ref, base = 0, normal = 0, tu = 1, tv = 2}}, {0, 1, 2, 3})
	return up_bytes(&u), up_bytes(&tp)
}

@(test)
unreal_textures_are_found_in_the_game_folder :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	root :: "odinray_test_unreal_folder"
	_ = os.remove_all(root)
	defer os.remove_all(root)
	// folder and file names in the game's own mixed case, the map asking in another
	_ = os.make_directory_all(root + "/game/textures")
	_ = os.make_directory_all(root + "/game/Maps")
	_ = os.make_directory_all(root + "/elsewhere")
	for version in ([2]int{UP_UT99, UP_UT2004}) {
		map_bytes, tex_bytes := up_map_with_outside_texture(version, version == UP_UT2004)
		testing.expect(t, os.write_entire_file(root + "/game/textures/ANCIENT.UTX", tex_bytes) == nil)
		testing.expect(t, os.write_entire_file(root + "/game/Maps/DM-Test.unr", map_bytes) == nil)
		testing.expect(t, os.write_entire_file(root + "/elsewhere/DM-Test.unr", map_bytes) == nil)

		// opened from the game's Maps folder: found with no setting
		imp, ok, message := unreal.load_map_level(root + "/game/Maps/DM-Test.unr")
		testing.expectf(t, ok && message == "", "version %d: %s", version, message)
		if ok && testing.expect_value(t, len(imp.textures), 1) {
			testing.expect_value(t, imp.textures[0].name, "Ancient.WallShader" if version == UP_UT2004 else "Ancient.Wall")
			testing.expect(t, strings.has_prefix(imp.textures[0].image_path, texture.PACKAGE_PICTURE))
			// an 8 x 8 texture on an 8 x 8 face: the mapping runs from 0 to 1
			for c in imp.models[0].corners do testing.expect(t, c.uv.x >= -1e-5 && c.uv.x <= 1 + 1e-5)
		}
		delete(message)
		levels.destroy_imported_level(&imp)

		// opened from elsewhere: found through the chosen game folder
		imp, ok, message = unreal.load_map_level(root + "/elsewhere/DM-Test.unr", root + "/game")
		testing.expectf(t, ok && message == "", "version %d with a game folder: %s", version, message)
		if ok do testing.expect(t, imp.textures[0].image_path != "")
		delete(message)
		levels.destroy_imported_level(&imp)

		// no game folder: the map still opens, flat coloured, and says what is missing
		imp, ok, message = unreal.load_map_level(root + "/elsewhere/DM-Test.unr")
		testing.expect(t, ok)
		testing.expect_value(t, message, "1 textures not found (choose the game folder in Level)")
		if ok {
			testing.expect_value(t, imp.textures[0].image_path, "")
			testing.expect_value(t, len(imp.models[0].faces), 1)
		}
		delete(message)
		levels.destroy_imported_level(&imp)
	}
}

// A texture of the game's own package stays there: the view has its small size, a render and a
// save the full one; without the package they make do with the small one.
@(test)
unreal_textures_stay_in_their_package :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root :: "odinray_test_unreal_stay"
	_ = os.remove_all(root)
	defer os.remove_all(root)
	_ = os.make_directory_all(root + "/Textures")
	_ = os.make_directory_all(root + "/Maps")
	map_bytes, _ := up_map_with_outside_texture(UP_UT2004, false)
	tp := up_new(UP_UT2004)
	up_texture(&tp, "Wall", 5, {{1024, 512}, {512, 256}, {256, 128}, {128, 64}}, 255)
	utx :: root + "/Textures/Ancient.utx"
	testing.expect(t, os.write_entire_file(utx, up_bytes(&tp)) == nil)
	testing.expect(t, os.write_entire_file(root + "/Maps/DM-Test.ut2", map_bytes) == nil)
	imp, ok, message := unreal.load_map_level(root + "/Maps/DM-Test.ut2")
	defer delete(message)
	defer levels.destroy_imported_level(&imp)
	if !testing.expectf(t, ok && message == "", "%s", message) do return
	uri := imp.textures[0].image_path
	testing.expectf(t, strings.has_prefix(uri, texture.PACKAGE_PICTURE) && len(uri) < 200, "the scene only names it: %d bytes", len(uri))
	size :: proc(tex: ^texture.Texture) -> [2]int { return {tex.width, tex.height} if tex != nil else {} }
	small, _, _ := texture.texture_load_view(uri)
	testing.expect_value(t, size(small), [2]int{256, 128})
	testing.expect(t, texture.texture_lookup(uri) == nil, "the view has not read the full one")

	// a save has it at full size, and does not keep it
	m := scene.mesh_box({1, 1, 1})
	defer scene.mesh_destroy(&m)
	clear(&m.group_images)
	for _ in m.groups do append(&m.group_images, strings.clone(uri))
	saved_side :: proc(t: ^testing.T, m: scene.Mesh) -> [2]int {
		bytes, wok, why := meshio.write_glb(m)
		defer delete(bytes)
		testing.expectf(t, wok, "%s", why)
		at := strings.index(string(bytes), "\x89PNG")   // width and height are 16 bytes on
		if !testing.expect(t, at >= 0, "the file has a picture in it") do return {}
		b := bytes[at + 16:]
		return {int(b[2]) << 8 | int(b[3]), int(b[6]) << 8 | int(b[7])}
	}
	testing.expect_value(t, saved_side(t, m), [2]int{1024, 512})
	testing.expect(t, texture.texture_lookup(uri) == nil, "nor has the save kept it")

	// the package gone, or another in its place: the small one
	changed := up_new(UP_UT2004)
	up_texture(&changed, "Wall", 5, {{64, 64}}, 255)
	testing.expect(t, os.write_entire_file(utx, up_bytes(&changed)) == nil)
	other, _, _ := texture.texture_load(uri)
	testing.expect(t, other == small)
	testing.expect_value(t, saved_side(t, m), [2]int{256, 128})
	testing.expect(t, os.write_entire_file(utx, up_bytes(&tp)) == nil)

	// and a render reads it whole
	full, fok, _ := texture.texture_load(uri)
	testing.expect(t, fok)
	testing.expect_value(t, size(full), [2]int{1024, 512})
	small_still, _, _ := texture.texture_load_view(uri)
	testing.expect(t, small_still == small, "the view keeps its own")
}

@(test)
unreal_map_reader_survives_damage :: proc(t: ^testing.T) {
	u := up_new(UP_UT99)
	up_ut99_map(&u)
	good := up_bytes(&u)
	// a package that is no map
	tp := up_new(UP_UT99)
	up_texture(&tp, "Wall", 5, {{2, 2}}, 1)
	imp, ok, message := unreal.read_map_level(up_bytes(&tp))
	testing.expect(t, !ok)
	testing.expect_value(t, message, "this Unreal package holds no level (is it a map?)")
	delete(message)
	// every byte of the objects in turn set to 0xff: whatever comes out, it must not crash or
	// index outside its own lists
	bad := make([]u8, len(good), context.temp_allocator)
	for i in 64 ..< len(good) {
		copy(bad, good)
		bad[i] = 0xff
		imp, ok, message = unreal.read_map_level(bad)
		delete(message)
		if ok {
			for &m in imp.models {
				for f in m.faces do testing.expect(t, int(f.first) + int(f.count) <= len(m.corners) && f.texture < len(imp.textures))
				for c in m.corners do testing.expect(t, int(c.vertex) < len(m.positions))
			}
		}
		levels.destroy_imported_level(&imp)
		free_all(context.temp_allocator)
		bad = make([]u8, len(good), context.temp_allocator)
	}
}

// A StaticMesh export of one triangle lying flat, 60 units a side, seen from above, with its
// one section showing material.
@(private)
up_static_mesh :: proc(u: ^Up, name: string, material: int) -> int {
	o := make([dynamic]u8, context.temp_allocator)
	entry := make([dynamic]u8, context.temp_allocator)
	up_index(&entry, 1)   // one element, a property list of its own
	up_prop_bool(u, &entry, "EnableCollision", true)
	up_prop_object(u, &entry, "Material", material)
	up_prop_end(u, &entry)
	up_prop(u, &o, "Materials", 9, entry[:])
	up_prop_end(u, &o)
	for _ in 0 ..< 25 + 16 do append(&o, 0)   // bounding box and sphere
	up_index(&o, 1)   // sections
	up_u32(&o, 0)
	append(&o, 0, 0, 0, 0, 2, 0, 1, 0, 1, 0)   // first index 0, vertices 0..2, one triangle
	for _ in 0 ..< 25 do append(&o, 0)
	up_index(&o, 3)
	for v in ([3][3]f32{{0, 0, 0}, {60, 0, 0}, {0, 60, 0}}) {
		up_vec(&o, v)
		up_vec(&o, {0, 0, 1})
	}
	up_u32(&o, 0)
	for _ in 0 ..< 2 {
		up_index(&o, 3)   // colours
		for _ in 0 ..< 12 do append(&o, 0x80)
		up_u32(&o, 0)
	}
	up_index(&o, 1)   // one set of texture coordinates
	up_index(&o, 3)
	for uv in ([3][2]f32{{0, 0}, {1, 0}, {0, 1}}) {
		up_f32(&o, uv.x)
		up_f32(&o, uv.y)
	}
	up_u32(&o, 0)
	up_u32(&o, 0)
	up_index(&o, 3)
	append(&o, 0, 0, 1, 0, 2, 0)
	up_u32(&o, 0)
	up_index(&o, 0)   // no wireframe list
	up_u32(&o, 0)
	up_index(&o, 0)
	return up_export(u, up_import(u, "Class", "StaticMesh"), name, o[:])
}

// A UT2004 "Scale" property: a property list of its own inside the property.
@(private)
up_prop_scale_ut2004 :: proc(u: ^Up, o: ^[dynamic]u8, name: string, scale: [3]f32) {
	d := make([dynamic]u8, context.temp_allocator)
	up_prop_vec(u, &d, "Scale", scale)
	up_prop_end(u, &d)
	up_prop(u, o, name, 10, d[:], "Scale")
}

// UT2004's own maps are versions 126, 127 and 128 and share one layout of the compiled walls;
// 123 stands for the older packages, which keep a second sphere in every node.
@(test)
unreal_ut2004_walls_read_at_each_version :: proc(t: ^testing.T) {
	for version in ([4]int{123, 126, 127, 128}) {
		u := up_new(version)
		wall := up_texture(&u, "Wall", 5, {{4, 4}}, 255)
		// two faces, so that the second node is found only where the first one really ends
		up_model(&u, "Model0", 0, {{0, 0, 1}, {1, 0, 0}, {0, 1, 0}},
			{{0, 0, 0}, {120, 0, 0}, {120, 60, 0}, {0, 60, 0}, {240, 0, 0}, {240, 60, 0}},
			{{surf = 0, first = 0, count = 4}, {surf = 1, first = 4, count = 4}},
			{{texture = wall, base = 0, normal = 0, tu = 1, tv = 2}, {texture = wall, base = 1, normal = 0, tu = 1, tv = 2}},
			{0, 1, 2, 3, 1, 4, 5, 2})
		imp, ok, message := unreal.read_map_level(up_bytes(&u, wide_names = true))
		defer levels.destroy_imported_level(&imp)
		defer delete(message)
		if !testing.expectf(t, ok && message == "", "version %d: %s", version, message) do continue
		if !testing.expectf(t, len(imp.models) == 1, "version %d: %d models", version, len(imp.models)) do continue
		testing.expectf(t, len(imp.models[0].faces) == 2, "version %d: %d faces", version, len(imp.models[0].faces))
	}
}

@(test)
unreal_ut2004_map_with_static_meshes :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	root :: "odinray_test_unreal_ut2004"
	_ = os.remove_all(root)
	defer os.remove_all(root)
	_ = os.make_directory_all(root + "/StaticMeshes")
	_ = os.make_directory_all(root + "/Maps")

	// the mesh package: a texture and the mesh that shows it
	sp := up_new(UP_UT2004)
	up_static_mesh(&sp, "Box", up_texture(&sp, "Crate", 5, {{4, 4}}, 255))
	testing.expect(t, os.write_entire_file(root + "/StaticMeshes/Stuff.usx", up_bytes(&sp)) == nil)

	u := up_new(UP_UT2004)
	pkg := up_import(&u, "Package", "Stuff")
	box := up_import(&u, "StaticMesh", "Box", pkg)
	crate := up_import(&u, "Texture", "Crate", pkg)
	// a floor in UT2004's layout, 120 x 60 units = 2 x 1 odinray units
	up_model(&u, "Model0", 0, {{0, 0, 1}, {1, 0, 0}, {0, 1, 0}}, {{0, 0, 0}, {120, 0, 0}, {120, 60, 0}, {0, 60, 0}},
		{{surf = 0, first = 0, count = 4}}, {{texture = crate, base = 0, normal = 0, tu = 1, tv = 2}}, {0, 1, 2, 3})
	// the mesh twice: as it is, and far along x, twice the size and turned upside down
	o := make([dynamic]u8, context.temp_allocator)
	up_prop_object(&u, &o, "StaticMesh", box)
	up_prop_end(&u, &o)
	up_export(&u, up_import(&u, "Class", "StaticMeshActor"), "StaticMeshActor0", o[:])
	o = make([dynamic]u8, context.temp_allocator)
	up_prop_object(&u, &o, "StaticMesh", box)
	up_prop_vec(&u, &o, "Location", {600, 0, 0})
	fl := make([dynamic]u8, context.temp_allocator)
	up_f32(&fl, 2)
	up_prop(&u, &o, "DrawScale", 4, fl[:])
	up_prop_vec(&u, &o, "DrawScale3D", {1, 1, -1})
	up_prop_end(&u, &o)
	up_export(&u, up_import(&u, "Class", "StaticMeshActor"), "StaticMeshActor1", o[:])
	// a door stretched to twice its width by a UT2004 scale
	door := up_model(&u, "Model1", up_polys(&u, {{
		base = {0, 0, 0}, normal = {-1, 0, 0}, tu = {0, 1, 0}, tv = {0, 0, -1},
		verts = {{0, 0, 0}, {0, 60, 0}, {0, 60, 60}, {0, 0, 60}}, texture = crate,
	}}))
	o = make([dynamic]u8, context.temp_allocator)
	up_prop_object(&u, &o, "Brush", door)
	up_prop_scale_ut2004(&u, &o, "MainScale", {1, 2, 1})
	up_prop_end(&u, &o)
	up_export(&u, up_import(&u, "Class", "Mover"), "Mover0", o[:])
	// pickups the UT2004 way: a weapon base naming its weapon, a charger, and a pickup itself
	o = make([dynamic]u8, context.temp_allocator)
	up_prop_object(&u, &o, "WeaponType", up_import(&u, "Class", "RocketLauncher"))
	up_prop_end(&u, &o)
	up_export(&u, up_import(&u, "Class", "xWeaponBase"), "xWeaponBase0", o[:])
	o = make([dynamic]u8, context.temp_allocator)
	up_prop_vec(&u, &o, "Location", {60, 0, 0})
	up_prop_end(&u, &o)
	up_export(&u, up_import(&u, "Class", "SuperHealthCharger"), "SuperHealthCharger0", o[:])
	up_export(&u, up_import(&u, "Class", "MiniHealthPack"), "MiniHealthPack0", o[:])
	// terrain is left out and said so
	up_export(&u, up_import(&u, "Class", "TerrainInfo"), "TerrainInfo0", o[:])
	testing.expect(t, os.write_entire_file(root + "/Maps/DM-Test.ut2", up_bytes(&u)) == nil)

	imp, ok, message := unreal.load_map_level(root + "/Maps/DM-Test.ut2")
	defer levels.destroy_imported_level(&imp)
	defer delete(message)
	if !testing.expectf(t, ok, "%s", message) do return
	testing.expect_value(t, message, "1 terrain left out")
	if !testing.expect_value(t, len(imp.models), 3) do return

	world := &imp.models[0]
	testing.expect_value(t, world.name, "world")
	if testing.expect_value(t, len(world.faces), 1) {
		n := up_face_normal(world, world.faces[0])
		testing.expect(t, n.y > 0)
		hi: scene.Vec3
		for pos in world.positions do hi = {max(hi.x, pos.x), max(hi.y, pos.y), max(hi.z, pos.z)}
		testing.expect(t, up_near(hi, {2, 0, 1}))
	}

	door_model := &imp.models[1]
	testing.expect_value(t, door_model.name, "Mover0")
	far := f32(0)
	for pos in door_model.positions do far = max(far, pos.z)
	testing.expectf(t, abs(far - 2) < 1e-4, "the stretched door reaches %v, expected 2", far)

	// both places of the mesh in one model named after it
	mesh := &imp.models[2]
	testing.expect_value(t, mesh.name, "Box")
	if testing.expect_value(t, len(mesh.faces), 2) {
		near_face, far_face := mesh.faces[0], mesh.faces[1]
		if mesh.positions[mesh.corners[near_face.first].vertex].x > 5 do near_face, far_face = far_face, near_face
		testing.expect(t, up_face_normal(mesh, near_face).y > 0)
		testing.expect(t, up_face_normal(mesh, far_face).y < 0)   // turned upside down
		lo, hi := scene.Vec3{99, 99, 99}, scene.Vec3{-99, -99, -99}
		for k in 0 ..< 3 {
			pos := mesh.positions[mesh.corners[int(far_face.first) + k].vertex]
			lo = {min(lo.x, pos.x), min(lo.y, pos.y), min(lo.z, pos.z)}
			hi = {max(hi.x, pos.x), max(hi.y, pos.y), max(hi.z, pos.z)}
		}
		testing.expect(t, up_near(lo, {10, 0, 0}) && up_near(hi, {12, 0, 2}))
		// the mesh's own mapping, v turned to run upwards: the corner at the mesh's origin has (0, 1)
		for k in 0 ..< 3 {
			c := mesh.corners[int(near_face.first) + k]
			pos := mesh.positions[c.vertex]
			want := [2]f32{pos.x, 1 - pos.z}
			testing.expectf(t, abs(c.uv.x - want.x) < 1e-5 && abs(c.uv.y - want.y) < 1e-5, "mesh corner at %v maps to %v", pos, c.uv)
		}
		testing.expect_value(t, imp.textures[near_face.texture].name, "Stuff.Crate")
	}
	// one texture for the floor, the door and the mesh, found in the mesh package
	testing.expect_value(t, len(imp.textures), 1)
	testing.expect(t, strings.has_prefix(imp.textures[0].image_path, texture.PACKAGE_PICTURE))

	if testing.expect_value(t, len(imp.items), 3) {
		testing.expect_value(t, imp.items[0].kind, scene.Item_Kind.Rocket_Launcher)
		testing.expect_value(t, imp.items[1].kind, scene.Item_Kind.Mega_Health)
		testing.expect(t, up_near(imp.items[1].position, {1, 0, 0}))
		testing.expect_value(t, imp.items[2].kind, scene.Item_Kind.Small_Health)
	}
}

@(test)
unreal_ut2004_missing_mesh_package_is_said :: proc(t: ^testing.T) {
	u := up_new(UP_UT2004)
	box := up_import(&u, "StaticMesh", "Box", up_import(&u, "Package", "Stuff"))
	o := make([dynamic]u8, context.temp_allocator)
	up_prop_object(&u, &o, "StaticMesh", box)
	up_prop_end(&u, &o)
	up_export(&u, up_import(&u, "Class", "StaticMeshActor"), "StaticMeshActor0", o[:])
	up_export(&u, up_import(&u, "Class", "PlayerStart"), "PlayerStart0", o[:])
	imp, ok, message := unreal.read_map_level(up_bytes(&u))
	defer levels.destroy_imported_level(&imp)
	defer delete(message)
	testing.expect(t, ok)
	testing.expect_value(t, message, "no walls found; 1 meshes not found")
	testing.expect_value(t, len(imp.spawns), 1)
}

@(test)
unreal_masked_texture_and_unreadable_walls :: proc(t: ^testing.T) {
	// a masked 8-bit texture is see-through where it uses its first colour
	u := up_new(UP_UT99)
	o := make([dynamic]u8, context.temp_allocator)
	up_prop_object(&u, &o, "Palette", up_palette(&u))
	up_prop_bool(&u, &o, "bMasked", true)
	up_prop_end(&u, &o)
	up_index(&o, 1)
	up_u32(&o, 0)
	up_index(&o, 2)
	append(&o, 0, 5)
	up_u32(&o, 2)
	up_u32(&o, 1)
	append(&o, 1, 0)
	tex := up_export(&u, up_import(&u, "Class", "Texture"), "Grate", o[:])
	// and a compiled model whose face names a surface that is not there
	up_model(&u, "Model0", 0, {{0, 0, 1}}, {{0, 0, 0}, {1, 0, 0}, {0, 1, 0}}, {{surf = 5, first = 0, count = 3}}, {}, {0, 1, 2})
	start := make([dynamic]u8, context.temp_allocator)
	up_prop_vec(&u, &start, "Location", {48, 0, 0})
	up_prop_end(&u, &start)
	up_export(&u, up_import(&u, "Class", "PlayerStart"), "PlayerStart0", start[:])
	data := up_bytes(&u)

	p, ok, message := unreal.read_package(data)
	defer unreal.destroy_package(&p)
	delete(message)
	if !testing.expect(t, ok) do return
	pic, pok := unreal.read_texture(&p, unreal.export_of(&p, tex))
	if testing.expect(t, pok && len(pic.rgba) == 8) {
		testing.expect_value(t, pic.rgba[3], u8(0))
		testing.expect_value(t, [4]u8{pic.rgba[4], pic.rgba[5], pic.rgba[6], pic.rgba[7]}, [4]u8{5, 250, 7, 255})
	}

	imp, lok, note := unreal.read_map_level(data)
	defer levels.destroy_imported_level(&imp)
	defer delete(note)
	testing.expect(t, lok)
	testing.expect_value(t, len(imp.models), 0)
	testing.expect_value(t, len(imp.spawns), 1)
	testing.expect_value(t, note, "the walls could not be read (package version 69 is laid out differently)")
}

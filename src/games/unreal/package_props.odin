// SPDX-License-Identifier: GPL-2.0-or-later
// The tagged property list every Unreal object starts with: "Location = (x, y, z)", "Brush =
// that model" and so on, each with a name, a type and its size, closed by the name "None".
package unreal

import "core:strings"

Prop_Type :: enum u8 {
	None        = 0,
	Byte        = 1,
	Int         = 2,
	Bool        = 3,
	Float       = 4,
	Object      = 5,
	Name        = 6,
	String      = 7,
	Class       = 8,
	Array       = 9,
	Struct      = 10,
	Vector      = 11,
	Rotator     = 12,
	Str         = 13,
	Map         = 14,
	Fixed_Array = 15,
}

Prop :: struct {
	name:        string,
	type:        Prop_Type,
	struct_name: string,   // for a Struct: "Vector", "Rotator", "Scale"...
	index:       int,      // place in a fixed-size array, usually 0
	flag:        bool,     // a Bool's value
	data:        []u8,
}

// Skip the state frame a stateful object (most actors) keeps before its properties.
@(private)
skip_state_frame :: proc(r: ^Reader) {
	node := r_index(r)
	r_index(r)      // state node
	r_take(r, 8)    // probe mask
	r_u32(r)        // latent action
	if node != 0 do r_index(r)   // code offset
}

// Read a property list at the reader, leaving it just past the closing "None". The list is
// allocated with the temp allocator and its data are slices of the package.
read_props :: proc(p: ^Package, r: ^Reader) -> []Prop {
	out := make([dynamic]Prop, 0, 16, context.temp_allocator)
	for !r.bad {
		name := pkg_name(p, r_index(r))
		if r.bad || name == "" || strings.equal_fold(name, "None") do break
		info := r_u8(r)
		pr := Prop{name = name, type = Prop_Type(info & 0x0f)}
		if pr.type == .Struct do pr.struct_name = pkg_name(p, r_index(r))
		size := 0
		switch (info >> 4) & 7 {
		case 0: size = 1
		case 1: size = 2
		case 2: size = 4
		case 3: size = 12
		case 4: size = 16
		case 5: size = int(r_u8(r))
		case 6: size = int(r_u16(r))
		case 7: size = r_i32(r)
		}
		if pr.type == .Bool {
			pr.flag = info & 0x80 != 0   // the value sits in the array bit; no bytes follow
		} else {
			if info & 0x80 != 0 {
				b := int(r_u8(r))
				switch {
				case b < 0x80:         pr.index = b
				case b & 0xC0 == 0x80: pr.index = (b & 0x7f) << 8 | int(r_u8(r))
				case:
					pr.index = (b & 0x3f) << 24 | int(r_u8(r)) << 16
					pr.index |= int(r_u8(r)) << 8
					pr.index |= int(r_u8(r))
				}
			}
			pr.data = r_take(r, size)
		}
		if r.bad do break
		append(&out, pr)
	}
	return out[:]
}

// The reader placed after an export's state frame, and its properties.
export_props :: proc(p: ^Package, e: ^Export) -> (props: []Prop, r: Reader) {
	r = Reader{data = p.data, at = e.offset}
	if e.size <= 0 || e.offset <= 0 || e.offset >= len(p.data) {
		r.bad = true
		return nil, r
	}
	if e.flags & RF_HAS_STACK != 0 do skip_state_frame(&r)
	if e.class != 0 do props = read_props(p, &r)
	return props, r
}

prop_find :: proc(props: []Prop, name: string, index := 0) -> ^Prop {
	for &pr in props {
		if pr.index == index && strings.equal_fold(pr.name, name) do return &pr
	}
	return nil
}

prop_vec :: proc(props: []Prop, name: string, fallback := [3]f32{}) -> [3]f32 {
	pr := prop_find(props, name)
	if pr == nil || len(pr.data) < 12 do return fallback
	r := Reader{data = pr.data}
	return r_vec(&r)
}

// A rotator's pitch, yaw and roll, in Unreal's 65536 units a turn.
prop_rot :: proc(props: []Prop, name: string) -> [3]int {
	pr := prop_find(props, name)
	if pr == nil || len(pr.data) < 12 do return {}
	r := Reader{data = pr.data}
	a := r_i32(&r)
	b := r_i32(&r)
	c := r_i32(&r)
	return {a, b, c}
}

prop_float :: proc(props: []Prop, name: string, fallback := f32(0)) -> f32 {
	pr := prop_find(props, name)
	if pr == nil || pr.type != .Float || len(pr.data) < 4 do return fallback
	r := Reader{data = pr.data}
	return r_f32(&r)
}

prop_byte :: proc(props: []Prop, name: string, fallback := 0) -> int {
	pr := prop_find(props, name)
	if pr == nil || pr.type != .Byte || len(pr.data) < 1 do return fallback
	return int(pr.data[0])
}

prop_int :: proc(props: []Prop, name: string, fallback := 0) -> int {
	pr := prop_find(props, name)
	if pr == nil || pr.type != .Int || len(pr.data) < 4 do return fallback
	r := Reader{data = pr.data}
	return r_i32(&r)
}

prop_bool :: proc(props: []Prop, name: string, fallback := false) -> bool {
	pr := prop_find(props, name)
	if pr == nil || pr.type != .Bool do return fallback
	return pr.flag
}

// An object reference property (0 when missing).
prop_object :: proc(props: []Prop, name: string) -> int {
	pr := prop_find(props, name)
	if pr == nil || (pr.type != .Object && pr.type != .Class) do return 0
	r := Reader{data = pr.data}
	ref := r_index(&r)
	return 0 if r.bad else ref
}

// SPDX-License-Identifier: GPL-2.0-or-later
// Shared id Tech .map text writing and face-line reading.
package quake

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import "src:maths"
import "src:scene"

Map_Face_Read :: struct {
	p1, p2, p3: scene.Vec3,
	texture:    string,
	has_extras: bool,
	contents:   int,
	surface:    int,
	value:      int,
	u_offset, v_offset, rotation, scale_u, scale_v: f32,
	valve:          bool,
	u_axis, v_axis: scene.Vec3,   // raw Quake-space bracket axes for Valve 220; zero otherwise
}

// Read one .map brush face line (three points, texture name, projection and optional trailing ints).
read_map_face :: proc(line: string) -> (face: Map_Face_Read, ok: bool) {
	fields := strings.fields(line, context.temp_allocator)
	if len(fields) < 21 do return
	num :: proc(f: []string, at: int) -> (f32, bool) {
		return strconv.parse_f32(f[at])
	}
	x1, a := num(fields, 1); y1, b := num(fields, 2); z1, c := num(fields, 3)
	x2, d := num(fields, 6); y2, e := num(fields, 7); z2, f := num(fields, 8)
	x3, g := num(fields, 11); y3, h := num(fields, 12); z3, i := num(fields, 13)
	if !(a && b && c && d && e && f && g && h && i) do return
	result := Map_Face_Read{
		p1 = {x1, y1, z1},
		p2 = {x2, y2, z2},
		p3 = {x3, y3, z3},
		texture = fields[15],
	}
	if fields[16] == "[" {
		// Valve 220: tex [ u_axis u_offset ] [ v_axis v_offset ] rotation scale_u scale_v
		if len(fields) < 31 || fields[21] != "]" || fields[27] != "]" do return
		ux, ux_ok := num(fields, 17); uy, uy_ok := num(fields, 18); uz, uz_ok := num(fields, 19)
		uoff, uoff_ok := num(fields, 20)
		vx, vx_ok := num(fields, 23); vy, vy_ok := num(fields, 24); vz, vz_ok := num(fields, 25)
		voff, voff_ok := num(fields, 26)
		rot, rot_ok := num(fields, 28); sx, sx_ok := num(fields, 29); sy, sy_ok := num(fields, 30)
		if !(ux_ok && uy_ok && uz_ok && uoff_ok && vx_ok && vy_ok && vz_ok && voff_ok && rot_ok && sx_ok && sy_ok) do return
		result.valve = true
		result.u_axis = {ux, uy, uz}
		result.v_axis = {vx, vy, vz}
		result.u_offset, result.v_offset = uoff, voff
		result.rotation, result.scale_u, result.scale_v = rot, sx, sy
		if len(fields) >= 34 {
			contents, ok_contents := strconv.parse_int(fields[31])
			surface, ok_surface := strconv.parse_int(fields[32])
			value, ok_value := strconv.parse_int(fields[33])
			if !(ok_contents && ok_surface && ok_value) do return
			result.has_extras = true
			result.contents, result.surface, result.value = contents, surface, value
		}
		return result, true
	}
	uoff, uoff_ok := num(fields, 16); voff, voff_ok := num(fields, 17)
	rot, rot_ok := num(fields, 18); sx, sx_ok := num(fields, 19); sy, sy_ok := num(fields, 20)
	if !(uoff_ok && voff_ok && rot_ok && sx_ok && sy_ok) do return
	result.u_offset, result.v_offset = uoff, voff
	result.rotation, result.scale_u, result.scale_v = rot, sx, sy
	if len(fields) >= 24 {
		contents, ok_contents := strconv.parse_int(fields[21])
		surface, ok_surface := strconv.parse_int(fields[22])
		value, ok_value := strconv.parse_int(fields[23])
		if !(ok_contents && ok_surface && ok_value) do return
		result.has_extras = true
		result.contents = contents
		result.surface = surface
		result.value = value
	}
	return result, true
}

wfloat :: proc(b: ^strings.Builder, v: f32) {
	buf: [64]byte
	val := v
	if val == 0 do val = 0
	r, ok := strconv.write_float(buf[:], f64(val), 'g', -1, 32, nil)
	strings.write_string(b, r if ok else "0")
}

wvec3 :: proc(b: ^strings.Builder, v: scene.Vec3) {
	wfloat(b, v.x)
	strings.write_byte(b, ' ')
	wfloat(b, v.y)
	strings.write_byte(b, ' ')
	wfloat(b, v.z)
}

wpoint :: proc(b: ^strings.Builder, p: scene.Vec3) {
	strings.write_string(b, "( ")
	wvec3(b, p)
	strings.write_string(b, " )")
}

// The world axes a face's texture lies along when it says nothing else, in Quake space: the compilers' own table.
base_axes :: proc(n: scene.Vec3) -> (u, v: scene.Vec3) {
	Base_Axis :: struct { normal, u, v: scene.Vec3 }
	base := [6]Base_Axis{
		{{0, 0, 1}, {1, 0, 0}, {0, -1, 0}},
		{{0, 0, -1}, {1, 0, 0}, {0, -1, 0}},
		{{1, 0, 0}, {0, 1, 0}, {0, 0, -1}},
		{{-1, 0, 0}, {0, 1, 0}, {0, 0, -1}},
		{{0, 1, 0}, {1, 0, 0}, {0, 0, -1}},
		{{0, -1, 0}, {1, 0, 0}, {0, 0, -1}},
	}
	best := 0
	best_dot := maths.dot(n, base[0].normal)
	for i in 1 ..< len(base) {
		if d := maths.dot(n, base[i].normal); d > best_dot {
			best_dot, best = d, i
		}
	}
	return base[best].u, base[best].v
}

write_brush :: proc(b: ^strings.Builder, brush: Map_Brush, format: Map_Format) {
	strings.write_string(b, "{\n")
	for i in 0 ..< brush.face_count {
		f := brush.faces[i]
		n := f.normal
		u: scene.Vec3
		if abs(n.z) < 0.9 {
			u = maths.cross(n, scene.Vec3{0, 0, 1})
		} else {
			u = maths.cross(n, scene.Vec3{1, 0, 0})
		}
		ul := maths.length(u)
		if ul < 1e-9 do continue
		u /= ul
		v := maths.cross(u, n)
		p1 := f.point
		p2 := p1 + u * 32
		p3 := p1 + v * 32
		wpoint(b, p1)
		strings.write_byte(b, ' ')
		wpoint(b, p2)
		strings.write_byte(b, ' ')
		wpoint(b, p3)
		strings.write_byte(b, ' ')
		if f.laid do format.write_texture_name(f.material, brush.surface, format.texture_dir, b)
		else if brush.texture != "" do strings.write_string(b, brush.texture)
		else do format.write_texture_name(brush.material, brush.surface, format.texture_dir, b)
		tex_shift := brush.texture_shift
		tex_scale := brush.texture_scale if brush.texture_scale.x > 0 else 1
		strings.write_byte(b, ' ')
		across, down := base_axes(n)
		if brush.start != {} {
			from := [2]f32{maths.dot(brush.start, across), maths.dot(brush.start, down)} / tex_scale
			for &x, k in tex_shift do x = math.mod(x - from[k], 2 * x)   // twice the shift is a whole tile
		}
		if format.valve {
			if f.laid {
				tex_shift, tex_scale = f.shift, 1 / [2]f32{maths.length(f.u), maths.length(f.v)}
				across, down = f.u * tex_scale.x, f.v * tex_scale.y
			}
			for axis, k in ([2]scene.Vec3{across, down}) {
				strings.write_string(b, "[ ")
				wvec3(b, axis)
				strings.write_byte(b, ' ')
				wfloat(b, tex_shift[k])
				strings.write_string(b, " ] ")
			}
			strings.write_string(b, "0 ")
		} else {
			wfloat(b, tex_shift.x)
			strings.write_byte(b, ' ')
			wfloat(b, tex_shift.y)
			strings.write_string(b, " 0 ")
		}
		wfloat(b, tex_scale.x)
		strings.write_byte(b, ' ')
		wfloat(b, tex_scale.y)
		format.write_face_tail(brush.material, brush.transmission, brush.surface, brush.detail, b)
	}
	strings.write_string(b, "}\n")
}

write_player_entity :: proc(b: ^strings.Builder, class: string, p: Map_Player) {
	strings.write_string(b, "{\n\"classname\" \"")
	strings.write_string(b, class)
	strings.write_string(b, "\"\n\"origin\" \"")
	wvec3(b, p.origin)
	strings.write_string(b, "\"\n\"angle\" \"")
	wfloat(b, p.angle)
	strings.write_string(b, "\"\n}\n")
}

write_point_entity :: proc(b: ^strings.Builder, class: string, origin: scene.Vec3) {
	strings.write_string(b, "{\n\"classname\" \"")
	strings.write_string(b, class)
	strings.write_string(b, "\"\n\"origin\" \"")
	wvec3(b, origin)
	strings.write_string(b, "\"\n}\n")
}

// The entity a brush goes into, "" for the world.
@(private)
brush_class :: proc(brush: Map_Brush, format: Map_Format) -> string {
	if brush.surface == .No_Collision && format.decoration_class != "" do return format.decoration_class
	return format.detail_class if brush.detail else ""
}

write_entities :: proc(b: ^strings.Builder, bld: ^Map_Builder, wad_name: string = "") {
	strings.write_string(b, "{\n\"classname\" \"")
	strings.write_string(b, bld.format.worldspawn_class)
	strings.write_string(b, "\"\n")
	bld.format.write_worldspawn_keys(b, wad_name)
	if bld.format.valve do strings.write_string(b, "\"mapversion\" \"220\"\n")   // editors read it
	strings.write_string(b, "\"_generator\" \"odinray\"\n")   // compiled into the .bsp: Play can tell its own copies
	if bld.have_sun {
		if bld.format.write_worldspawn_sun != nil {
			bld.format.write_worldspawn_sun(b, bld.sun)
		} else {
			l := bld.sun
			mx := max(l.color.x, max(l.color.y, l.color.z))
			dl := maths.length(l.dir)
			if mx > 0 && dl > 1e-9 {
				dir := l.dir / dl
				t := -to_quake_dir(dir)
				tx, ty := t.x, t.y
				if abs(tx) < 1e-9 do tx = 0
				if abs(ty) < 1e-9 do ty = 0
				yaw := f32(0)
				if math.hypot(tx, ty) >= 1e-9 do yaw = math.to_degrees(math.atan2(ty, tx))
				pitch := math.to_degrees(math.asin(clamp(t.z, -1, 1)))
				if yaw < 0 do yaw += 360
				if yaw >= 360 do yaw -= 360
				strings.write_string(b, "\"_sunlight\" \"200\"\n")
				strings.write_string(b, "\"_sunlight_mangle\" \"")
				wfloat(b, yaw)
				strings.write_byte(b, ' ')
				wfloat(b, pitch)
				strings.write_string(b, " 0\"\n")
				strings.write_string(b, "\"_sunlight_color\" \"")
				fmt.sbprintf(b, "%d %d %d", int(clamp(l.color.x, 0, 1) * 255 + 0.5), int(clamp(l.color.y, 0, 1) * 255 + 0.5), int(clamp(l.color.z, 0, 1) * 255 + 0.5))
				strings.write_string(b, "\"\n")
			}
		}
	}
	for brush in bld.brushes do if brush_class(brush, bld.format) == "" do write_brush(b, brush, bld.format)
	if bld.format.write_worldspawn_extra != nil do bld.format.write_worldspawn_extra(b, bld, bld.format.user_data)
	strings.write_string(b, "}\n")
	for class in ([]string{bld.format.decoration_class, bld.format.detail_class}) {
		opened := false
		for brush in bld.brushes do if class != "" && brush_class(brush, bld.format) == class {
			if !opened do fmt.sbprintf(b, "{{\n\"classname\" \"%s\"\n", class)
			opened = true
			write_brush(b, brush, bld.format)
		}
		if opened do strings.write_string(b, "}\n")
	}
	for p in bld.players {
		write_player_entity(b, bld.format.player_start_class, p)
		if bld.format.secondary_player_class != "" do write_player_entity(b, bld.format.secondary_player_class, p)
	}
	if bld.format.item_classname != nil {
		for it in bld.items {
			class := bld.format.item_classname(it.kind)
			if class == "" do continue
			write_point_entity(b, class, it.origin)
		}
	}
	write_link_entities(b, bld)
	for l in bld.lights {
		if bld.format.write_light != nil {
			bld.format.write_light(b, l)
			continue
		}
		mx := max(l.color.x, max(l.color.y, l.color.z))
		if mx <= 0 do continue
		strings.write_string(b, "{\n\"classname\" \"")
		strings.write_string(b, bld.format.light_class)
		strings.write_string(b, "\"\n\"origin\" \"")
		wvec3(b, l.origin)
		strings.write_string(b, "\"\n\"light\" \"")
		wfloat(b, l.brightness)
		// delay 2: fades with the square of the distance, as in the render; without it the light ends after
		// `light` units. wait: a little faster, so a room is as bright as in Quake III and the render.
		strings.write_string(b, "\"\n\"delay\" \"2\"\n\"wait\" \"1.083\"\n\"_color\" \"")
		fmt.sbprintf(b, "%d %d %d", int(clamp(l.color.x / mx, 0, 1) * 255 + 0.5), int(clamp(l.color.y / mx, 0, 1) * 255 + 0.5), int(clamp(l.color.z / mx, 0, 1) * 255 + 0.5))
		strings.write_string(b, "\"\n}\n")
	}
}

write_map :: proc(bld: ^Map_Builder, wad_name: string = "") -> string {
	b := strings.builder_make(context.allocator)
	strings.write_string(&b, MAP_MARK)
	write_entities(&b, bld, wad_name)
	return strings.to_string(b)
}

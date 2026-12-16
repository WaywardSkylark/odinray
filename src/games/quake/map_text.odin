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
}

// Read one .map brush face line (three points, texture name and optional Q2 trailing ints).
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
		format.write_texture_name(brush.material, b)
		strings.write_string(b, " 0 0 0 1 1")
		format.write_face_tail(brush.material, b)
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

write_entities :: proc(b: ^strings.Builder, bld: ^Map_Builder, wad_name: string = "") {
	strings.write_string(b, "{\n\"classname\" \"")
	strings.write_string(b, bld.format.worldspawn_class)
	strings.write_string(b, "\"\n")
	bld.format.write_worldspawn_keys(b, wad_name)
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
	for brush in bld.brushes do write_brush(b, brush, bld.format)
	if bld.format.write_worldspawn_extra != nil do bld.format.write_worldspawn_extra(b, bld, bld.format.user_data)
	strings.write_string(b, "}\n")
	for p in bld.players {
		write_player_entity(b, bld.format.player_start_class, p)
		if bld.format.secondary_player_class != "" do write_player_entity(b, bld.format.secondary_player_class, p)
	}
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
		strings.write_string(b, "\"\n\"_color\" \"")
		fmt.sbprintf(b, "%d %d %d", int(clamp(l.color.x / mx, 0, 1) * 255 + 0.5), int(clamp(l.color.y / mx, 0, 1) * 255 + 0.5), int(clamp(l.color.z / mx, 0, 1) * 255 + 0.5))
		strings.write_string(b, "\"\n}\n")
	}
}

write_map :: proc(bld: ^Map_Builder, wad_name: string = "") -> string {
	b := strings.builder_make(context.allocator)
	write_entities(&b, bld, wad_name)
	return strings.to_string(b)
}

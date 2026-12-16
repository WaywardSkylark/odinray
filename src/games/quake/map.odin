// SPDX-License-Identifier: GPL-2.0-or-later
// Write a Quake 1 .map from a plain level description: brushes, seal, entities and reading
// face lines back for checks.
package quake

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import "src:maths"
import "src:scene"
import "src:levels"

// Quake units between the level and the seal's inner faces, and thickness of the sky brush.
Q1_SEAL_MARGIN :: f32(32)
Q1_SEAL_THICKNESS :: f32(32)
// Original Quake BSP29 engine limits: 4096 brushes, 32767 planes/nodes/clipnodes,
// 8192 leafs, 4096 texinfo, 65535 faces/verts/marksurfaces, 256000 edges, 1 MiB lightdata.
Q1_MAX_BRUSHES :: 4096
Q1_MAX_FACES :: 65535
Q1_MAX_VERTS :: 65535
Q1_MAX_LEAFS :: 8192
Q1_MAX_TEXINFO :: 4096
Q1_MAX_LIGHTING :: 1024 * 1024

// Quake entity class names used by the level exporter.
ENTITY_WORLDSPAWN :: "worldspawn"
ENTITY_PLAYER_START :: "info_player_start"
ENTITY_LIGHT :: "light"

Map_Result :: struct {
	text:           string,
	brushes:        int,
	terrain_prisms: int,
	seal_brushes:   int,
	player_starts:  int,
	lights:         int,
}

Map_Brush :: struct {
	faces:      [20]Map_Face,
	face_count: int,
	material:   int,   // material number, or -1 for the seal's sky texture
}

Map_Face :: struct {
	normal: scene.Vec3,
	point:  scene.Vec3,
}

Q1_Light :: struct {
	origin:     scene.Vec3,
	color:      scene.Vec3,
	brightness: f32,
}

Q1_Player :: struct {
	origin: scene.Vec3,
	angle:  f32,
}

Map_Builder :: struct {
	brushes:        [dynamic]Map_Brush,
	lights:         [dynamic]Q1_Light,
	players:        [dynamic]Q1_Player,
	terrain_prisms: int,
	seal_brushes:   int,
	sun:            levels.Sun,
	have_sun:       bool,
	have_bounds:    bool,
	have_geometry:  bool,
	lo, hi:         scene.Vec3,   // Quake units of the exported content
}

@(private)
include_point :: proc(b: ^Map_Builder, p: scene.Vec3) {
	if !b.have_bounds {
		b.lo, b.hi, b.have_bounds = p, p, true
		return
	}
	b.lo = {min(b.lo.x, p.x), min(b.lo.y, p.y), min(b.lo.z, p.z)}
	b.hi = {max(b.hi.x, p.x), max(b.hi.y, p.y), max(b.hi.z, p.z)}
}

@(private)
quake_bounds :: proc(lo, hi: scene.Vec3) -> (qlo, qhi: scene.Vec3) {
	first := true
	for mask in 0 ..< 8 {
		p := scene.Vec3{
			hi.x if mask & 1 != 0 else lo.x,
			hi.y if mask & 2 != 0 else lo.y,
			hi.z if mask & 4 != 0 else lo.z,
		}
		q := to_quake(p)
		if first {
			qlo, qhi, first = q, q, false
		} else {
			qlo = {min(qlo.x, q.x), min(qlo.y, q.y), min(qlo.z, q.z)}
			qhi = {max(qhi.x, q.x), max(qhi.y, q.y), max(qhi.z, q.z)}
		}
	}
	return
}

@(private)
add_axis_box_q :: proc(b: ^Map_Builder, lo, hi: scene.Vec3, material: int) {
	brush: Map_Brush
	brush.material = material
	centroid := (lo + hi) * 0.5
	faces := [6][4]scene.Vec3{
		{{hi.x, lo.y, lo.z}, {hi.x, hi.y, lo.z}, {hi.x, hi.y, hi.z}, {hi.x, lo.y, hi.z}},
		{{lo.x, lo.y, lo.z}, {lo.x, lo.y, hi.z}, {lo.x, hi.y, hi.z}, {lo.x, hi.y, lo.z}},
		{{lo.x, hi.y, lo.z}, {lo.x, hi.y, hi.z}, {hi.x, hi.y, hi.z}, {hi.x, hi.y, lo.z}},
		{{lo.x, lo.y, lo.z}, {hi.x, lo.y, lo.z}, {hi.x, lo.y, hi.z}, {lo.x, lo.y, hi.z}},
		{{lo.x, lo.y, hi.z}, {hi.x, lo.y, hi.z}, {hi.x, hi.y, hi.z}, {lo.x, hi.y, hi.z}},
		{{lo.x, lo.y, lo.z}, {lo.x, hi.y, lo.z}, {hi.x, hi.y, lo.z}, {hi.x, lo.y, lo.z}},
	}
	for &f in faces {
		n: scene.Vec3
		fc: scene.Vec3
		for p in f {
			include_point(b, p)
			fc += p
		}
		fc /= 4
		for i in 0 ..< 4 {
			a := f[i]
			c := f[(i + 1) % 4]
			n.x += (a.y - c.y) * (a.z + c.z)
			n.y += (a.z - c.z) * (a.x + c.x)
			n.z += (a.x - c.x) * (a.y + c.y)
		}
		if maths.dot(n, fc - centroid) < 0 do n = -n
		l := maths.length(n)
		if l < 1e-9 do continue
		n /= l
		if brush.face_count < len(brush.faces) {
			brush.faces[brush.face_count] = Map_Face{normal = n, point = fc}
			brush.face_count += 1
		}
	}
	if brush.face_count > 0 do append(&b.brushes, brush)
}

@(private)
add_seal :: proc(b: ^Map_Builder) {
	lo, hi := b.lo, b.hi
	have := b.have_bounds
	if !have {
		for p in b.players {
			if !have {
				lo, hi, have = p.origin, p.origin, true
			} else {
				lo = {min(lo.x, p.origin.x), min(lo.y, p.origin.y), min(lo.z, p.origin.z)}
				hi = {max(hi.x, p.origin.x), max(hi.y, p.origin.y), max(hi.z, p.origin.z)}
			}
		}
		for l in b.lights {
			if !have {
				lo, hi, have = l.origin, l.origin, true
			} else {
				lo = {min(lo.x, l.origin.x), min(lo.y, l.origin.y), min(lo.z, l.origin.z)}
				hi = {max(hi.x, l.origin.x), max(hi.y, l.origin.y), max(hi.z, l.origin.z)}
			}
		}
	}
	ilo, ihi: scene.Vec3
	if have {
		ilo = lo - {Q1_SEAL_MARGIN, Q1_SEAL_MARGIN, Q1_SEAL_MARGIN}
		ihi = hi + {Q1_SEAL_MARGIN, Q1_SEAL_MARGIN, Q1_SEAL_MARGIN}
		if !b.have_geometry {
			// A marker or light alone still gets a room a player can stand in.
			c := (ilo + ihi) * 0.5
			if ihi.x - ilo.x < 256 { ilo.x, ihi.x = c.x - 128, c.x + 128 }
			if ihi.y - ilo.y < 256 { ilo.y, ihi.y = c.y - 128, c.y + 128 }
			if ihi.z - ilo.z < 192 { ihi.z = ilo.z + 192 }
		}
	} else {
		ilo = {-256, -256, -32}
		ihi = {256, 256, 256}
	}
	t := Q1_SEAL_THICKNESS
	olo := ilo - {t, t, t}
	ohi := ihi + {t, t, t}
	add_axis_box_q(b, {olo.x, olo.y, olo.z}, {ohi.x, ohi.y, ilo.z}, -1)
	add_axis_box_q(b, {olo.x, olo.y, ihi.z}, {ohi.x, ohi.y, ohi.z}, -1)
	add_axis_box_q(b, {olo.x, olo.y, ilo.z}, {ilo.x, ohi.y, ihi.z}, -1)
	add_axis_box_q(b, {ihi.x, olo.y, ilo.z}, {ohi.x, ohi.y, ihi.z}, -1)
	add_axis_box_q(b, {ilo.x, olo.y, ilo.z}, {ihi.x, ilo.y, ihi.z}, -1)
	add_axis_box_q(b, {ilo.x, ihi.y, ilo.z}, {ihi.x, ohi.y, ihi.z}, -1)
	b.seal_brushes = 6
}

// Build the Quake map text from a plain level description.  The caller owns the returned text.
build_map :: proc(lvl: ^levels.Level, wad_name: string) -> Map_Result {
	b: Map_Builder
	b.brushes.allocator = context.allocator
	b.lights.allocator = context.allocator
	b.players.allocator = context.allocator

	for s in lvl.solids {
		brush: Map_Brush
		brush.material = s.material
		for fi in 0 ..< s.face_count {
			f := s.faces[fi]
			n := maths.normalize(to_quake_dir(f.normal))
			if maths.length(n) < 1e-9 do continue
			if brush.face_count >= len(brush.faces) do break
			brush.faces[brush.face_count] = Map_Face{normal = n, point = to_quake(f.point)}
			brush.face_count += 1
		}
		if brush.face_count > 0 do append(&b.brushes, brush)
	}
	for l in lvl.lights {
		append(&b.lights, Q1_Light{
			origin = to_quake(l.position),
			color = l.color,
			brightness = clamp(l.brightness * 300, 50, 1000),
		})
	}
	for sp in lvl.spawns {
		q := to_quake_dir(sp.forward)
		a := f32(0)
		if math.hypot(q.x, q.y) >= 1e-5 {
			a = math.to_degrees(math.atan2(q.y, q.x))
			if a < 0 do a += 360
			if a >= 360 do a -= 360
		}
		append(&b.players, Q1_Player{origin = to_quake(sp.position), angle = a})
	}
	b.have_geometry = lvl.have_geometry
	b.terrain_prisms = lvl.terrain_prisms
	b.have_sun = lvl.have_sun
	b.sun = lvl.sun
	if lvl.have_bounds {
		qlo, qhi := quake_bounds(lvl.lo, lvl.hi)
		b.lo, b.hi, b.have_bounds = qlo, qhi, true
	}
	for p in b.players do include_point(&b, p.origin)
	for l in b.lights do include_point(&b, l.origin)
	add_seal(&b)

	text := write_map(&b, wad_name)
	res := Map_Result{
		text = text,
		brushes = len(b.brushes),
		terrain_prisms = b.terrain_prisms,
		seal_brushes = b.seal_brushes,
		player_starts = len(b.players),
		lights = len(b.lights),
	}
	delete(b.brushes)
	delete(b.lights)
	delete(b.players)
	return res
}

Map_Face_Read :: struct {
	p1, p2, p3: scene.Vec3,
	texture:    string,
}

// Read one .map brush face line (three points and a texture name).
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
	return Map_Face_Read{
		p1 = {x1, y1, z1},
		p2 = {x2, y2, z2},
		p3 = {x3, y3, z3},
		texture = fields[15],
	}, true
}

@(private)
wfloat :: proc(b: ^strings.Builder, v: f32) {
	buf: [64]byte
	val := v
	if val == 0 do val = 0
	r, ok := strconv.write_float(buf[:], f64(val), 'g', -1, 32, nil)
	strings.write_string(b, r if ok else "0")
}

@(private)
wvec3 :: proc(b: ^strings.Builder, v: scene.Vec3) {
	wfloat(b, v.x)
	strings.write_byte(b, ' ')
	wfloat(b, v.y)
	strings.write_byte(b, ' ')
	wfloat(b, v.z)
}

@(private)
wpoint :: proc(b: ^strings.Builder, p: scene.Vec3) {
	strings.write_string(b, "( ")
	wvec3(b, p)
	strings.write_string(b, " )")
}

@(private)
write_texture_name :: proc(b: ^strings.Builder, material: int) {
	if material < 0 {
		strings.write_string(b, "sky")
	} else {
		strings.write_string(b, "mat")
		fmt.sbprintf(b, "%d", material)
	}
}

@(private)
write_brush :: proc(b: ^strings.Builder, brush: Map_Brush) {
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
		write_texture_name(b, brush.material)
		strings.write_string(b, " 0 0 0 1 1\n")
	}
	strings.write_string(b, "}\n")
}

@(private)
write_entities :: proc(b: ^strings.Builder, bld: ^Map_Builder, wad_name: string) {
	strings.write_string(b, "{\n\"classname\" \"")
	strings.write_string(b, ENTITY_WORLDSPAWN)
	strings.write_string(b, "\"\n\"wad\" \"")
	for ci in 0 ..< len(wad_name) {
		c := wad_name[ci]
		if c == '"' || c == '\\' do strings.write_byte(b, '\\')
		strings.write_byte(b, c)
	}
	strings.write_string(b, "\"\n")
	if bld.have_sun {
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
	for brush in bld.brushes do write_brush(b, brush)
	strings.write_string(b, "}\n")
	for p in bld.players {
		strings.write_string(b, "{\n\"classname\" \"")
		strings.write_string(b, ENTITY_PLAYER_START)
		strings.write_string(b, "\"\n\"origin\" \"")
		wvec3(b, p.origin)
		strings.write_string(b, "\"\n\"angle\" \"")
		wfloat(b, p.angle)
		strings.write_string(b, "\"\n}\n")
	}
	for l in bld.lights {
		mx := max(l.color.x, max(l.color.y, l.color.z))
		if mx <= 0 do continue
		strings.write_string(b, "{\n\"classname\" \"")
		strings.write_string(b, ENTITY_LIGHT)
		strings.write_string(b, "\"\n\"origin\" \"")
		wvec3(b, l.origin)
		strings.write_string(b, "\"\n\"light\" \"")
		wfloat(b, l.brightness)
		strings.write_string(b, "\"\n\"_color\" \"")
		fmt.sbprintf(b, "%d %d %d", int(clamp(l.color.x / mx, 0, 1) * 255 + 0.5), int(clamp(l.color.y / mx, 0, 1) * 255 + 0.5), int(clamp(l.color.z / mx, 0, 1) * 255 + 0.5))
		strings.write_string(b, "\"\n}\n")
	}
}

@(private)
write_map :: proc(bld: ^Map_Builder, wad_name: string) -> string {
	b := strings.builder_make(context.allocator)
	write_entities(&b, bld, wad_name)
	return strings.to_string(b)
}

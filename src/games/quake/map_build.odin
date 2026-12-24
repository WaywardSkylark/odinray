// SPDX-License-Identifier: GPL-2.0-or-later
// Shared id Tech .map brush, seal and entity-description builder.
package quake

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"
import "src:levels"

include_point :: proc(b: ^Map_Builder, p: scene.Vec3) {
	if !b.have_bounds {
		b.lo, b.hi, b.have_bounds = p, p, true
		return
	}
	b.lo = {min(b.lo.x, p.x), min(b.lo.y, p.y), min(b.lo.z, p.z)}
	b.hi = {max(b.hi.x, p.x), max(b.hi.y, p.y), max(b.hi.z, p.z)}
}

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

add_axis_box_q :: proc(b: ^Map_Builder, lo, hi: scene.Vec3, material: int, surface := scene.Game_Surface.Solid) {
	include_point(b, lo)
	include_point(b, hi)
	brush := axis_box_brush(lo, hi, material, surface)
	if brush.face_count > 0 do append(&b.brushes, brush)
}

// An axis-aligned box brush from lo to hi, in Quake units.
axis_box_brush :: proc(lo, hi: scene.Vec3, material: int, surface := scene.Game_Surface.Solid) -> Map_Brush {
	brush: Map_Brush
	brush.material = material
	brush.surface = surface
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
		for p in f do fc += p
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
	return brush
}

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
		for it in b.items {
			if !have {
				lo, hi, have = it.origin, it.origin, true
			} else {
				lo = {min(lo.x, it.origin.x), min(lo.y, it.origin.y), min(lo.z, it.origin.z)}
				hi = {max(hi.x, it.origin.x), max(hi.y, it.origin.y), max(hi.z, it.origin.z)}
			}
		}
	}
	ilo, ihi: scene.Vec3
	if have {
		ilo = lo - {SEAL_MARGIN, SEAL_MARGIN, SEAL_MARGIN}
		ihi = hi + {SEAL_MARGIN, SEAL_MARGIN, SEAL_HEADROOM}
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
	// On whole units: q3map2's sun does not pass a sky ceiling at a fractional height (260.8),
	// which left everything the sun reaches through the ceiling black
	ilo = {math.floor(ilo.x), math.floor(ilo.y), math.floor(ilo.z)}
	ihi = {math.ceil(ihi.x), math.ceil(ihi.y), math.ceil(ihi.z)}
	t := SEAL_THICKNESS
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

// Build the .map text from a plain level description using the supplied game format.
// The caller owns the returned text.
build_map_with_format :: proc(lvl: ^levels.Level, format: Map_Format, wad_name: string = "") -> Map_Result {
	levels.use_skins(lvl)
	b: Map_Builder
	b.format = format
	b.format.texture_dir = levels.asset_dir(lvl)
	b.brushes.allocator = context.allocator
	b.lights.allocator = context.allocator
	b.players.allocator = context.allocator
	b.items.allocator = context.allocator
	b.jumps.allocator = context.allocator
	b.teleports.allocator = context.allocator

	for &s, si in lvl.solids {
		if format.keep_solid != nil && !format.keep_solid(si, format.user_data) do continue
		brush: Map_Brush
		brush.material = s.material
		brush.surface = s.surface
		brush.detail = s.detail && s.surface != .Water
		if s.material >= 0 && s.material < len(lvl.materials) {
			m := lvl.materials[s.material]
			brush.transmission = m.transmission
			if levels.patterned(m) {
				size := levels.tile_size(m, format.tiles)
				if format.names_own_textures && m.own.name != "" {
					brush.texture = m.own.name
					size = {max(m.own.size.x, 1), max(m.own.size.y, 1)}
				}
				// Half a tile over, a tile's middle is at the start; a finer tile covers as much.
				brush.texture_shift = {f32(size.x), f32(size.y)} / 2
				brush.start = to_quake(s.start)
				brush.texture_scale = levels.material_texture_scale(m) * levels.MATERIAL_TILE_SIZE / [2]f32{f32(size.x), f32(size.y)}
			}
		}
		for fi in 0 ..< s.face_count {
			f := s.faces[fi]
			n := maths.normalize(to_quake_dir(f.normal))
			if maths.length(n) < 1e-9 do continue
			if brush.face_count >= len(brush.faces) do break
			face := Map_Face{normal = n, point = to_quake(f.point)}
			if f.skin != 0 {
				skin := lvl.skins[f.skin - 1]
				face.laid, face.material = true, levels.face_material(lvl, &s, f)
				size := levels.tile_size(lvl.materials[face.material], format.tiles)
				face.u, face.v = to_quake_dir(skin.u) * f32(size.x) / Q1_SCALE, to_quake_dir(skin.v) * f32(size.y) / Q1_SCALE
				start := -[2]f32{linalg.dot(to_quake(skin.origin), face.u), linalg.dot(to_quake(skin.origin), face.v)}
				face.shift = {math.mod(start.x, f32(size.x)), math.mod(start.y, f32(size.y))}   // whole pictures are the same
				b.format.valve = true   // q3map2 takes one form for the whole map
			}
			brush.faces[brush.face_count] = face
			brush.face_count += 1
		}
		if brush.face_count > 0 do append(&b.brushes, brush)
	}
	for l in lvl.lights {
		aim := to_quake(l.position + l.aim) - to_quake(l.position)
		append(&b.lights, Map_Light{
			origin = to_quake(l.position),
			color = l.color,
			brightness = math.round(clamp(l.brightness * 300, 50, 1000)),   // Quake light values are whole numbers
			aim = linalg.normalize0(aim),
			spot = l.spot,
			index = len(b.lights),
		})
	}
	for sp in lvl.spawns do append(&b.players, Map_Player{origin = to_quake(sp.position), angle = quake_yaw(sp.forward)})
	for it in lvl.items {
		append(&b.items, Map_Item{origin = to_quake(it.position), kind = it.kind})
	}
	for j in lvl.jumps do append(&b.jumps, Map_Jump{origin = to_quake(j.position), landing = to_quake(j.landing)})
	for t in lvl.teleports {
		append(&b.teleports, Map_Teleport{origin = to_quake(t.position), destination = to_quake(t.destination), angle = quake_yaw(t.forward)})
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
	for it in b.items do include_point(&b, it.origin)
	include_links(&b)
	for l in b.lights do include_point(&b, l.origin)
	if format.before_seal != nil do format.before_seal(&b, format.user_data)
	add_seal(&b)

	text := write_map(&b, wad_name)
	res := Map_Result{
		text = text,
		brushes = len(b.brushes),
		terrain_prisms = b.terrain_prisms,
		seal_brushes = b.seal_brushes,
		player_starts = len(b.players),
		items = len(b.items),
		jump_pads = len(b.jumps),
		teleporters = len(b.teleports),
		lights = len(b.lights),
		patches = b.patches,
		clip_brushes = b.clip_brushes,
	}
	delete(b.brushes)
	delete(b.lights)
	delete(b.players)
	delete(b.items)
	delete(b.jumps)
	delete(b.teleports)
	return res
}

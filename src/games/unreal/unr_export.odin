// SPDX-License-Identifier: GPL-2.0-or-later
// Write a levels.Level as an Unreal Tournament map (.unr) the game plays as it is, without
// UnrealEd: the level (MyLevel) with its actors, LevelInfo and a LevelSummary, the compiled level
// (a BSP built by unr_bsp.odin, two zones: rock and air) and every brush the T3D export would
// give, so UnrealEd opens the map and can rebuild it. Each material's picture is a texture of the
// map itself (unr_texture.odin), named and laid on the faces as in the T3D export, and surfaces
// are lit by the level's lamps, with shadows baked here (unr_light.odin).
package unreal

import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:games/quake"
import "src:games/quake3"
import "src:levels"
import "src:maths"
import "src:scene"

UNR_MARK :: "odinray_unr"   // a name in maps written here: such a file may be written over
UNR_VERSION :: 68           // as the game's own Entry.unr
CSG_ADD :: 1
CSG_SUBTRACT :: 2
PF_NOT_SOLID :: u32(0x08)   // seen, but nothing touches it
PF_SEMISOLID :: u32(0x20)   // solid, but cuts no other brush
ROOM_SLAB :: f64(256)       // Unreal units: thickness of the rock around the room, for the CSG

@(private)
unr_path :: proc(out_dir, stem, ext: string) -> string {
	path, _ := filepath.join({out_dir, strings.concatenate({stem, ext}, context.temp_allocator)}, context.temp_allocator)
	return path
}

// Whether a .unr or .ut2 file was written here (and may be written over).
@(private)
unr_written_here :: proc(path: string) -> bool {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil do return false
	defer delete(data)
	p, ok, msg := read_package(data)
	delete(msg)
	if !ok do return false
	defer destroy_package(&p)
	for n in p.names do if n == UNR_MARK do return true
	return false
}

@(private)
to_v3 :: proc(v: scene.Vec3) -> V3 { return {f64(v.x), f64(v.y), f64(v.z)} }

@(private)
to_f32 :: proc(v: V3) -> [3]f32 { return {f32(v.x), f32(v.y), f32(v.z)} }

// One surface of the compiled level: a face of a brush.
@(private)
Unr_Surf :: struct {
	actor:      int,   // the brush actor
	brush_poly: int,   // its place in the brush's Polys
	base:       V3,
	normal:     V3,
	u, v:       V3,    // texels per unit along each axis
	size:       [2]int,   // texels of its texture
	tex:        int,
	flags:      u32,
	lumel:      f64,   // Unreal units between lumels; 0: LUMEL_TEXELS of the texture
	solid:      int,   // the level's solid it belongs to, -1 for the room
}

// A brush actor of the map and the polygons UnrealEd keeps for it (world space, outward).
@(private)
Unr_Brush :: struct {
	name:  string,
	oper:  int,
	polys: []Csg_Poly,
	flags: u32,
	metal: bool,
	size:  [2]int,   // its texture's, in texels; 0 is a tile's
	start: V3,       // where its pattern starts
	laid:  []Unr_Laid,   // each face's own picture, when it has any
}

// A picture laid on a face as a model has it; size 0 for none.
@(private)
Unr_Laid :: struct {
	base, u, v: V3,   // where it starts, and its axes in texels to a unit
	size:       [2]int,
	material:   int,
}

@(private)
unr_laid :: proc(lvl: ^levels.Level, solid: ^levels.Solid, f: levels.Face, game: quake.Item_Game) -> Unr_Laid {
	if f.skin == 0 do return {}
	material := levels.face_material(lvl, solid, f)
	size, skin := texture_size(lvl.materials[material], game), lvl.skins[f.skin - 1]
	return {
		base = to_v3(to_unreal(skin.origin - f.normal * maths.dot(skin.origin - f.point, f.normal), game)),   // on the face's own plane
		u    = to_v3(to_unreal_dir(skin.u)) * f64(size.x) / f64(unreal_scale(game)),
		v    = to_v3(to_unreal_dir(skin.v)) * f64(size.y) / f64(unreal_scale(game)),
		size = size, material = material,
	}
}

@(private)
Unr :: struct {
	w:          Package_Writer,
	info:       int,   // LevelInfo0
	textures:   []int, // by material
	world_tex:  int,   // the room's walls and solids without a material
	surfs:      [dynamic]Unr_Surf,
	tree:       Bsp_Tree,
	rock:       Bsp_Tree,   // the same without glass, for the lamps' shadows
	actors:     [dynamic]int,
	lights:     [dynamic]Unr_Light,
	pool:       Weld_Pool,   // every corner written, so one shared by two brushes is one point
	class_brush, class_model, class_polys: int,
	game:       quake.Item_Game,
	volume:     int,           // UT2004: the DefaultPhysicsVolume every actor names
	brushes:    []Csg_Brush,   // the rock round the room and every solid, in the game's units
	starts, items, pads, landings, tele_in, tele_out: [dynamic]int,   // actors, in the level's order (0: none)
}

// An empty map for a game: the writer, with the mark that says who wrote it, and the lists.
@(private)
unr_begin :: proc(lvl: ^levels.Level, game: quake.Item_Game) -> Unr {
	u := Unr{game = game, w = package_writer(game == .UT2004), pool = make(Weld_Pool, context.temp_allocator)}
	w := &u.w
	pw_name(w, UNR_MARK)
	u.surfs = make([dynamic]Unr_Surf, 0, 256, context.temp_allocator)
	u.actors = make([dynamic]int, 0, 64, context.temp_allocator)
	u.lights = make([dynamic]Unr_Light, 0, len(lvl.lights), context.temp_allocator)
	for list in ([]^[dynamic]int{&u.starts, &u.items, &u.pads, &u.landings, &u.tele_in, &u.tele_out}) do list^ = make([dynamic]int, context.temp_allocator)
	u.class_brush = pw_class(w, "Engine", "Brush")
	u.class_model = pw_class(w, "Engine", "Model")
	u.class_polys = pw_class(w, "Engine", "Polys")
	return u
}

// Every material's picture as a texture inside the map, and one for the room's walls.
@(private)
unr_textures :: proc(u: ^Unr, lvl: ^levels.Level, title: string) {
	levels.use_skins(lvl)
	tex_base := levels.asset_dir_for_stem(title)
	sky := lvl.background_color
	if sky == {} do sky = {0.4, 0.55, 0.85}
	u.textures = make([]int, len(lvl.materials), context.temp_allocator)
	u.world_tex = unr_material_texture(&u.w, tex_name(tex_base, -1, .UT99), levels.Material{color = sky})
	for m, i in lvl.materials do u.textures[i] = unr_material_texture(&u.w, tex_name(tex_base, i, .UT99), m)
}

// The world both games are given: the builder brush, the room carved out of the rock and every
// solid, as brush actors and surfaces, and the BSP tree of the faces between rock and air.
@(private)
unr_world :: proc(u: ^Unr, lvl: ^levels.Level) {
	game := u.game
	// The builder brush, UnrealEd's red brush, is always the level's second actor.
	builder := box_polys({-128, -128, -128}, {128, 128, 128})
	append(&u.actors, unr_brush(u, Unr_Brush{name = "Brush", polys = builder}, 0, 0))

	// The room around the level and the solids, as brushes and as the faces of the CSG.
	lo, hi := scene.Vec3{-8, 0, -8}, scene.Vec3{8, 8, 8}
	if lvl.have_bounds do lo, hi = lvl.lo, lvl.hi
	a, c := to_unreal(lo - WORLD_MARGIN, game), to_unreal(hi + WORLD_MARGIN, game)
	room_lo := V3{f64(min(a.x, c.x)), f64(min(a.y, c.y)), f64(min(a.z, c.z))}
	room_hi := V3{f64(max(a.x, c.x)), f64(max(a.y, c.y)), f64(max(a.z, c.z))}
	brushes := make([dynamic]Csg_Brush, 0, len(lvl.solids) + 6, context.temp_allocator)
	decors := make([dynamic]Csg_Poly, 0, context.temp_allocator)   // faces seen but not touched: part of no brush that cuts or stops
	room := box_polys(room_lo, room_hi)
	// UT2004 shows the room's walls as they are, for they stand for the sky.
	sky := PF_UNLIT if game == .UT2004 else 0
	room_actor := unr_brush(u, Unr_Brush{name = "Brush1", oper = CSG_SUBTRACT, polys = room, flags = sky}, texels_per_unit(1, game), u.world_tex)
	append(&u.actors, room_actor)
	for k in 0 ..< 6 {
		slab := room_slab(room_lo, room_hi, k)
		// the room brush's own corner as the texture's origin, as UnrealEd takes it from the brush
		slab.polys[0].surf = unr_surf(u, room_actor, k, Csg_Poly{pts = room[k].pts, plane = slab.polys[0].plane, surf = -1}, texels_per_unit(1, game), u.world_tex, levels.MATERIAL_TILE_SIZE, sky)
		append(&brushes, slab)
	}

	for &solid, si in lvl.solids {
		planes := make([dynamic]Bsp_Plane, 0, solid.face_count, context.temp_allocator)
		for f in solid.faces[:solid.face_count] {
			n := to_v3(maths.normalize(to_unreal_dir(f.normal)))
			append(&planes, Bsp_Plane{n, dot3(n, to_v3(to_unreal(f.point, game)))})
		}
		polys := make([dynamic]Csg_Poly, 0, len(planes), context.temp_allocator)
		laid := make([dynamic]Unr_Laid, 0, len(planes), context.temp_allocator)
		for pl, i in planes {
			if pts := unr_weld(&u.pool, brush_face(planes[:], i)); len(pts) >= 3 {
				append(&polys, Csg_Poly{pts = pts, plane = pl, surf = -1})
				append(&laid, unr_laid(lvl, &solid, solid.faces[i], game))
			}
		}
		if len(polys) < 4 do continue
		tex := u.world_tex
		if solid.material >= 0 && solid.material < len(lvl.materials) do tex = u.textures[solid.material]
		material := lvl.materials[solid.material] if solid.material >= 0 && solid.material < len(lvl.materials) else levels.Material{}
		flags := unr_flags(material, game)
		decor := solid.surface == .No_Collision
		if decor do flags = flags &~ PF_SEMISOLID | PF_NOT_SOLID
		texels, size := material_texels(material, game), texture_size(material, game)
		actor := unr_brush(u, Unr_Brush{name = fmt.tprintf("Brush%d", si + 2), oper = CSG_ADD, polys = polys[:], flags = flags, metal = unr_shines(material), size = size, start = to_v3(to_unreal(solid.start, game)), laid = laid[:]}, texels, tex)
		append(&u.actors, actor)
		b := Csg_Brush{planes = planes[:], polys = polys[:], lo = polys[0].pts[0], hi = polys[0].pts[0], glass = flags & PF_SEMISOLID != 0}
		for &p, i in b.polys {
			p.surf = unr_surf(u, actor, i, p, texels, tex, size, flags, to_v3(to_unreal(solid.start, game)))
			u.surfs[p.surf].solid = si
			if size != levels.MATERIAL_TILE_SIZE do u.surfs[p.surf].lumel = LUMEL_TEXELS / f64(texels_per_unit(levels.material_texture_scale(material), game))   // as fine as on a 64-texel tile
			if on := laid[i]; on.size != {} {
				s := &u.surfs[p.surf]
				s.base, s.u, s.v, s.size, s.tex = on.base, on.u, on.v, on.size, u.textures[on.material]
				s.lumel = LUMEL_TEXELS / f64(texels_per_unit(1, game))   // as on a plain wall
			}
			for q in p.pts do b.lo, b.hi = {min(b.lo.x, q.x), min(b.lo.y, q.y), min(b.lo.z, q.z)}, {max(b.hi.x, q.x), max(b.hi.y, q.y), max(b.hi.z, q.z)}
		}
		if unr_shines(material) do for p, i in b.polys {
			if laid[i].size != {} do continue
			s := &u.surfs[p.surf]
			s.base, s.u, s.v = unr_metal_axes(p.plane, b.lo, b.hi)
			s.lumel = LUMEL_TEXELS / f64(texels.x)
		}
		if decor {
			append(&decors, ..b.polys)
			continue
		}
		append(&brushes, b)
	}
	u.brushes = brushes[:]
	faces := csg_faces(u.brushes)
	// The slabs' walls reach past the room's corners into the next slab; what is left outside the
	// room is rock on both sides.
	kept := make([dynamic]Csg_Poly, 0, len(faces), context.temp_allocator)
	for f in faces {
		mid: V3
		for p in f.pts do mid += p
		mid /= f64(len(f.pts))
		outside := false
		for k in 0 ..< 3 do if mid[k] < room_lo[k] - ON_EPS || mid[k] > room_hi[k] + ON_EPS do outside = true
		if !outside do append(&kept, f)
	}
	glass := make([dynamic]Csg_Brush, 0, 8, context.temp_allocator)
	for &b in u.brushes do if b.glass {
		s := u.surfs[b.polys[0].surf]
		s.flags = PF_INVISIBLE | PF_SEMISOLID
		b.unseen = len(u.surfs)
		append(&u.surfs, s)
		append(&glass, b)
	}
	if len(glass) == 0 {
		u.tree = bsp_build(kept[:], nil, decors[:])
		u.rock = u.tree if len(decors) == 0 else bsp_build(kept[:])
	} else {
		u.tree = bsp_build(kept[:], glass[:], decors[:])
		rock := make([dynamic]Csg_Poly, 0, len(kept), context.temp_allocator)
		for f in kept do if !f.glass do append(&rock, f)
		u.rock = bsp_build(rock[:])
	}
}

// The map's bytes (temp allocator); title names it in the game's map list.
write_unr :: proc(lvl: ^levels.Level, title: string) -> []u8 {
	game := quake.Item_Game.UT99
	u := unr_begin(lvl, game)
	w := &u.w
	class_info := pw_class(w, "Engine", "LevelInfo")
	class_level := pw_class(w, "Engine", "Level")
	unr_textures(&u, lvl, title)

	u.info = pw_export(w, class_info, "LevelInfo0", RF_LOAD_ALL | RF_TRANSACTIONAL | RF_HAS_STACK)
	summary := pw_export(w, pw_class(w, "Engine", "LevelSummary"), "LevelSummary", RF_LOAD_ALL | RF_PUBLIC)
	level := pw_export(w, class_level, "MyLevel", RF_LOAD_ALL | RF_TRANSACTIONAL)
	world := pw_export(w, u.class_model, "Model0", RF_LOAD_ALL | RF_TRANSACTIONAL)
	world_polys := pw_export(w, u.class_polys, "Polys0", RF_LOAD_ALL | RF_TRANSACTIONAL)
	append(&u.actors, u.info)

	unr_world(&u, lvl)

	for l, i in lvl.lights {
		bright, radius := unreal_light(l.brightness, game)
		hue, sat := light_hue(l.color)
		class := "Spotlight" if l.spot > 0 else "Light"
		o, actor := unr_actor(&u, class, fmt.tprintf("%s%d", class, i), to_unreal(l.position, game))
		ul := Unr_Light{actor = actor, at = to_v3(to_unreal(l.position, game)), reach = 25 * (f64(radius) + 1), cone = -2}
		if l.spot > 0 do ul.aim, ul.cone = norm3(to_v3(to_unreal_dir(l.aim))), math.cos(f64(l.spot))
		append(&u.lights, ul)
		put_byte(w, o, "LightBrightness", int(bright))
		put_byte(w, o, "LightHue", hue)
		put_byte(w, o, "LightSaturation", sat)
		put_byte(w, o, "LightRadius", int(radius))
		if l.spot > 0 {
			d := to_unreal_dir(l.aim)
			yaw := math.atan2(d.y, d.x) / math.TAU * TURN
			pitch := math.atan2(d.z, math.sqrt(d.x * d.x + d.y * d.y)) / math.TAU * TURN
			put_byte(w, o, "LightCone", int(clamp(math.round(256 * (1 - math.cos(l.spot))), 1, 255)))
			put_rotator(w, o, "Rotation", int(math.round(pitch)), int(math.round(yaw)), 0)
		}
		put_end(w, o)
		append(&u.actors, actor)
	}
	for sp, i in lvl.spawns {
		o, actor := unr_actor(&u, "PlayerStart", fmt.tprintf("PlayerStart%d", i), to_unreal(sp.position, game) + start_lift(game))
		put_rotator(w, o, "Rotation", 0, int(unreal_yaw(sp.forward)), 0)
		put_end(w, o)
		append(&u.actors, actor)
		append(&u.starts, actor)
	}
	// Jump pads and teleporters as the T3D export writes them (see there).
	half := player_half_height(game)
	for j, i in lvl.jumps {
		from := to_unreal(j.position, game) + {0, 0, half}
		to := to_unreal(j.landing, game)
		v, _ := quake.jump_arc(from, to, UNREAL_GRAVITY, pad_rise(game))
		o, actor := unr_actor(&u, "Kicker", fmt.tprintf("Kicker%d", i), from, "Botpack")
		put_name(w, o, "Event", fmt.tprintf("odinray_land%d", i))
		put_vector(w, o, "KickVelocity", v)
		put_bool(w, o, "bKillVelocity", true)
		put_float(w, o, "CollisionRadius", unreal_scale(game))
		put_float(w, o, "CollisionHeight", half)
		put_end(w, o)
		append(&u.actors, actor)
		append(&u.pads, actor)
		o, actor = unr_actor(&u, "JumpSpot", fmt.tprintf("JumpSpot%d", i), to, "Botpack", fmt.tprintf("odinray_land%d", i))
		put_end(w, o)
		append(&u.actors, actor)
		append(&u.landings, actor)
	}
	for t, i in lvl.teleports {
		o, actor := unr_actor(&u, "Teleporter", fmt.tprintf("Teleporter%d", 2 * i), to_unreal(t.position, game) + {0, 0, half}, tag = fmt.tprintf("odinray_from%d", i))
		put_str(w, o, "URL", fmt.tprintf("odinray_to%d", i))
		put_float(w, o, "CollisionRadius", unreal_scale(game))
		put_float(w, o, "CollisionHeight", half)
		put_end(w, o)
		append(&u.actors, actor)
		append(&u.tele_in, actor)
		o, actor = unr_actor(&u, "Teleporter", fmt.tprintf("Teleporter%d", 2 * i + 1), to_unreal(t.destination, game) + start_lift(game), tag = fmt.tprintf("odinray_to%d", i))
		put_rotator(w, o, "Rotation", 0, int(unreal_yaw(t.forward)), 0)
		put_end(w, o)
		append(&u.actors, actor)
		append(&u.tele_out, actor)
	}
	for it, i in lvl.items {
		class := item_class(game, it.kind)
		if class == "" {
			append(&u.items, 0)
			continue
		}
		o, actor := unr_actor(&u, class, fmt.tprintf("%s%d", class, i), to_unreal(it.position, game), "Botpack")
		put_end(w, o)
		append(&u.actors, actor)
		append(&u.items, actor)
	}
	nav := nav_build(lvl, u.brushes, game)
	points, first_point := unr_paths(&u, nav)

	o := pw_data(w, u.info)
	put_state_frame(o, class_info)
	put_object(w, o, "Summary", summary)
	put_str(w, o, "Title", title)
	put_str(w, o, "Author", "odinray")
	if first_point != 0 do put_object(w, o, "NavigationPointList", first_point)
	put_object(w, o, "Level", u.info)
	put_name(w, o, "Tag", "LevelInfo")
	put_region(w, o, "Region", u.info, -1, 0)
	// The level's zone: the sun and sky as an even light everywhere, so a sunlit scene is not black.
	if bright, hue, sat := unr_ambient(lvl); bright > 0 {
		put_byte(w, o, "AmbientBrightness", bright)
		put_byte(w, o, "AmbientHue", hue)
		put_byte(w, o, "AmbientSaturation", sat)
	}
	put_end(w, o)

	o = pw_data(w, summary)
	put_str(w, o, "Title", title)
	put_str(w, o, "Author", "odinray")
	put_end(w, o)

	o = pw_data(w, world_polys)
	put_end(w, o)
	w_i32(o, 0)
	w_i32(o, 0)

	write_world_model(&u, world, world_polys)

	o = pw_data(w, level)
	put_end(w, o)
	w_i32(o, len(u.actors))
	w_i32(o, len(u.actors))
	for a in u.actors do w_index(o, a)
	w_string(o, "unreal")   // URL: protocol, host, map, portal, options, port, valid
	w_string(o, "")
	w_string(o, strings.concatenate({title, ".unr"}, context.temp_allocator))
	w_string(o, "")
	w_index(o, 0)
	w_i32(o, 7777)
	w_i32(o, 1)
	w_index(o, world)
	w_index(o, len(nav.links))   // the paths for bots
	for l in nav.links {
		w_i32(o, l.distance)
		w_index(o, points[l.from])
		w_index(o, points[l.to])
		w_i32(o, l.radius)
		w_i32(o, l.height)
		w_i32(o, UNR_SPECIAL if l.special else UNR_WALK | UNR_JUMP if l.jump else UNR_WALK)
		w_u8(o, 0)   // not pruned
	}
	w_f32(o, 0)     // approximate time
	w_index(o, 0)   // first deleted actor
	for _ in 0 ..< 16 do w_index(o, 0)   // text blocks
	w_index(o, 0)   // travel info
	return pw_bytes(w, UNR_VERSION)
}

SUN_AMBIENT :: f32(0.35)   // the share of the sun's light that becomes the map's even light
SKY_AMBIENT :: f32(0.5)    // and of the sky's colour
AMBIENT_MAX :: 64          // AmbientBrightness at full sun: the game's own maps keep near or under this

// The zone's ambient light for a scene lit by the sun: the sun's colour with some sky; none
// without a sun (lamps alone light their own rooms).
unr_ambient :: proc(lvl: ^levels.Level) -> (bright, hue, sat: int) {
	if !lvl.have_sun do return 0, 0, 0
	c := lvl.sun.color * SUN_AMBIENT + (lvl.background_color + lvl.background_horizon) * (SKY_AMBIENT / 2)
	mx := max(c.x, c.y, c.z)
	if mx <= 0 do return 0, 0, 0
	hue, sat = light_hue(c / mx)
	return clamp(int(math.round(mx * AMBIENT_MAX)), 1, 255), hue, sat
}

// Glass is solid as a semisolid brush. UT99 sees through it by a flag of the surface, UT2004 by
// its material (see unr_material_texture).
@(private)
unr_flags :: proc(m: levels.Material, game: quake.Item_Game) -> u32 {
	if m.transmission <= 0 do return 0
	return PF_SEMISOLID if game == .UT2004 else PF_TRANSLUCENT | PF_SEMISOLID
}

// Whether a material is drawn as shining metal; a patterned one keeps its pattern instead.
@(private)
unr_shines :: proc(m: levels.Material) -> bool {
	return m.metal > 0 && m.transmission <= 0 && !levels.patterned(m)
}

// UT99 draws no environment maps on walls (only on meshes) and its mirrors redraw the whole view
// for every face, so metal gets a picture of what it would reflect: across it the way round, down
// it from straight up to straight down. A light ceiling with two lamps, a dark horizon, a floor.
@(private)
unr_metal_tile :: proc(tile: []u8, size: int) {
	for y in 0 ..< size do for x in 0 ..< size {
		down := (f32(y) + 0.5) / f32(size)
		round := (f32(x) + 0.5) / f32(size) * math.TAU
		light := 1.15 - 0.5 * down / 0.5 if down < 0.5 else 0.35 + 0.45 * (down - 0.5) / 0.5
		lamp := math.pow(max(math.cos(round - 1), math.cos(round - 3.6), 0), 12) * math.exp(-math.pow((down - 0.36) / 0.16, 2))
		for c in 0 ..< 3 {
			b := &tile[(y * size + x) * 4 + c]
			lit := f32(b^) * light
			b^ = u8(clamp(lit + (255 - lit) * 0.75 * lamp, 0, 255))
		}
	}
}

// How that picture lies on a face of a metal solid (its box lo to hi): each point shows what a
// round thing of the solid's size would reflect there, so the picture goes on from face to face.
@(private)
unr_metal_axes :: proc(plane: Bsp_Plane, lo, hi: V3) -> (base, u, v: V3) {
	T :: f64(levels.MATERIAL_TILE_SIZE)
	n := plane.n
	mid := (lo + hi) / 2
	d := max(plane.d - dot3(n, mid), 1)   // Unreal units from the middle out to the face
	across := norm3(cross3({0, 0, 1}, n)) if abs(n.z) < 0.99 else V3{1, 0, 0}
	up := cross3(n, across)
	size := hi - lo
	tall := abs(up.x) * size.x + abs(up.y) * size.y + abs(up.z) * size.z
	u = across * (T / (math.TAU * d))
	v = -up * min(T / (math.PI * d), 0.75 * T / max(tall, 1))   // a tall one shows the picture once
	at := [2]f64{math.atan2(n.y, n.x) / math.TAU * T, (0.5 - math.asin(clamp(n.z, -1, 1)) / math.PI) * T}
	base = mid + n * (plane.d - dot3(n, mid)) - u * (at.x / dot3(u, u)) - v * (at.y / dot3(v, v))
	return
}

// A material's picture, or its flat colour, as a texture of the map. UT99 adds glass to
// what is behind it, so its picture is darkened to how opaque the glass is. UT2004 blends it by the
// picture's alpha, for a Shader that names it as its opacity, as the game's own glass does.
@(private)
unr_material_texture :: proc(w: ^Package_Writer, name: string, m: levels.Material) -> int {
	if m.own.name != "" && !(w.ue2 && m.transmission > 0) do return unr_own_texture(w, m.own.name)
	size := levels.tile_size(m, UT2004_TILES if w.ue2 else UT99_TILES)
	tile := levels.render_material_tile(m, size)
	defer delete(tile)
	if m.transmission > 0 {
		opacity := quake3.q3_glass_opacity(m.transmission)
		if w.ue2 {
			for i := 3; i < len(tile); i += 4 do tile[i] = u8(math.round(255 * opacity))
			pic := unr_texture(w, fmt.tprintf("%sPic", name), size, tile, alpha = true)
			shader := pw_export(w, pw_class(w, "Engine", "Shader"), name, RF_LOAD_ALL | RF_PUBLIC | RF_STANDALONE)
			o := pw_data(w, shader)
			put_object(w, o, "Diffuse", unr_own_texture(w, m.own.name) if m.own.name != "" else pic)
			put_object(w, o, "Opacity", pic)
			put_end(w, o)
			return shader
		}
		for &b, i in tile do if i % 4 != 3 do b = u8(f32(b) * opacity)
	}
	if unr_shines(m) do unr_metal_tile(tile, levels.MATERIAL_TILE_SIZE)
	return unr_texture(w, name, size, tile)
}

// "Package.Group.Name" as a texture of another package.
@(private)
unr_own_texture :: proc(w: ^Package_Writer, name: string) -> int {
	parts := strings.split(name, ".", context.temp_allocator)
	at := pw_package(w, parts[0])
	for part, i in parts[1:] do at = pw_import(w, "Engine", "Texture", part, at) if i == len(parts) - 2 else pw_import(w, "Core", "Package", part, at)
	return at
}

// A brush face's corners welded to those written before, without repeats (temp allocator).
@(private)
unr_weld :: proc(pool: ^Weld_Pool, pts: []V3) -> []V3 {
	if pts == nil do return nil
	f := make([]scene.Vec3, len(pts), context.temp_allocator)
	for p, i in pts do f[i] = weld_point(pool, to_f32(p))
	welded := weld_polygon(f)
	out := make([]V3, len(welded), context.temp_allocator)
	for p, i in welded do out[i] = to_v3(p)
	return out
}

// A box's six faces, outward, each wound anticlockwise about its normal.
@(private)
box_polys :: proc(lo, hi: V3) -> []Csg_Poly {
	planes := []Bsp_Plane{
		{{-1, 0, 0}, -lo.x}, {{1, 0, 0}, hi.x},
		{{0, -1, 0}, -lo.y}, {{0, 1, 0}, hi.y},
		{{0, 0, -1}, -lo.z}, {{0, 0, 1}, hi.z},
	}
	out := make([]Csg_Poly, 6, context.temp_allocator)
	for pl, i in planes do out[i] = Csg_Poly{pts = brush_face(planes, i), plane = pl, surf = -1}
	return out
}

// The rock past wall k of the room (the order of box_polys), as a solid whose one face that can
// face air is the room's wall k, seen from inside.
@(private)
room_slab :: proc(lo, hi: V3, k: int) -> Csg_Brush {
	axis, upper := k / 2, k % 2 == 1
	slo, shi := lo - ROOM_SLAB, hi + ROOM_SLAB
	if upper {
		slo[axis] = hi[axis]
	} else {
		shi[axis] = lo[axis]
	}
	b := Csg_Brush{lo = slo, hi = shi}
	b.planes = make([]Bsp_Plane, 6, context.temp_allocator)
	for i in 0 ..< 6 {
		n: V3
		n[i / 2] = 1 if i % 2 == 1 else -1
		b.planes[i] = Bsp_Plane{n, shi[i / 2] if i % 2 == 1 else -slo[i / 2]}
	}
	inner := k + 1 if !upper else k - 1   // the slab's face toward the room
	pts := brush_face(b.planes, inner)
	b.polys = make([]Csg_Poly, 1, context.temp_allocator)
	b.polys[0] = Csg_Poly{pts = pts, plane = b.planes[inner], surf = -1}
	return b
}

// A surface for face i of a brush actor, p being the face as seen from the air.
@(private)
unr_surf :: proc(u: ^Unr, actor, i: int, p: Csg_Poly, texels: [2]f32, tex: int, size: [2]int, flags := u32(0), start := V3{}) -> int {
	n := p.plane.n
	tu, tv := texture_axes(scene.Vec3{f32(n.x), f32(n.y), f32(n.z)})
	au, av := to_v3(tu) * f64(texels.x), to_v3(tv) * f64(texels.y)
	append(&u.surfs, Unr_Surf{
		actor = actor, brush_poly = i, base = pattern_origin(n, au, av, p.pts[0], size, start), normal = n,
		u = au, v = av, tex = tex, flags = flags, solid = -1,
		size = size,
	})
	return len(u.surfs) - 1
}

// A brush actor, its Model and its Polys; returns the actor.
@(private)
unr_brush :: proc(u: ^Unr, b: Unr_Brush, texels: [2]f32, tex: int) -> int {
	w := &u.w
	suffix := strings.trim_prefix(b.name, "Brush")
	actor := pw_export(w, u.class_brush, b.name if b.name != "Brush" else "Brush0", RF_EDITOR_ONLY | RF_TRANSACTIONAL | RF_HAS_STACK)
	model := pw_export(w, u.class_model, b.name if b.name == "Brush" else fmt.tprintf("Model%s", suffix), RF_EDITOR_ONLY | RF_TRANSACTIONAL)
	polys := pw_export(w, u.class_polys, fmt.tprintf("Polys%s", suffix if suffix != "" else "Builder"), RF_EDITOR_ONLY | RF_TRANSACTIONAL)

	o := pw_data(w, actor)
	put_state_frame(o, u.class_brush)
	if b.oper != 0 do put_byte(w, o, "CsgOper", b.oper)
	if b.flags != 0 do put_int(w, o, "PolyFlags", int(b.flags))
	put_scale(w, o, "MainScale")
	put_scale(w, o, "PostScale")
	put_object(w, o, "Level", u.info)
	put_name(w, o, "Tag", "Brush")
	put_region(w, o, "Region", u.info, -1, 0)
	if w.ue2 do put_object(w, o, "PhysicsVolume", u.volume)
	put_object(w, o, "Brush", model)
	put_end(w, o)

	lo, hi := b.polys[0].pts[0], b.polys[0].pts[0]
	for p in b.polys {
		for q in p.pts {
			lo = {min(lo.x, q.x), min(lo.y, q.y), min(lo.z, q.z)}
			hi = {max(hi.x, q.x), max(hi.y, q.y), max(hi.z, q.z)}
		}
	}
	o = pw_data(w, model)
	put_end(w, o)
	w_vec(o, to_f32(lo))
	w_vec(o, to_f32(hi))
	w_u8(o, 1)
	w_vec(o, to_f32((lo + hi) / 2))
	w_f32(o, f32(math.sqrt(dot3(hi - lo, hi - lo)) / 2))
	for _ in 0 ..< 5 do w_index(o, 0)   // vectors, points, nodes, surfaces, vertices
	w_i32(o, 0)        // shared sides
	w_i32(o, 0)        // zones
	w_index(o, polys)
	// lightmaps, their bits (these two not in UT2004), bounds, hulls, leaves, lights
	for _ in 0 ..< (4 if w.ue2 else 6) do w_index(o, 0)
	w_i32(o, 1)        // the root is outside
	w_i32(o, 0)        // not linked
	if w.ue2 do for _ in 0 ..< 3 do w_index(o, 0)   // sections, lightmaps, their pages

	o = pw_data(w, polys)
	put_end(w, o)
	w_i32(o, len(b.polys))
	w_i32(o, len(b.polys))
	for p, i in b.polys {
		tu, tv := texture_axes(scene.Vec3{f32(p.plane.n.x), f32(p.plane.n.y), f32(p.plane.n.z)})
		au, av := to_v3(tu * texels.x), to_v3(tv * texels.y)
		base := p.pts[0]
		if texels.x > 0 && texels.y > 0 do base = pattern_origin(p.plane.n, au, av, base, b.size if b.size.x > 0 else levels.MATERIAL_TILE_SIZE, b.start)
		if b.metal do base, au, av = unr_metal_axes(p.plane, lo, hi)
		tex := tex
		if len(b.laid) > 0 && b.laid[i].size != {} do base, au, av, tex = b.laid[i].base, b.laid[i].u, b.laid[i].v, u.textures[b.laid[i].material]
		w_index(o, len(p.pts))
		w_vec(o, to_f32(base))
		w_vec(o, to_f32(p.plane.n))
		w_vec(o, to_f32(au))
		w_vec(o, to_f32(av))
		for q in p.pts do w_vec(o, to_f32(q))
		w_u32(o, b.flags)
		w_index(o, 0)      // actor
		w_index(o, tex)
		w_index(o, pw_name(w, "OUTSIDE"))
		w_index(o, i)      // link
		w_index(o, -1)     // brush polygon
		if w.ue2 {
			w_f32(o, UT2_LUMEL)
			continue
		}
		w_u16(o, 0)
		w_u16(o, 0)
	}
	return actor
}

// A Scale of one with UnrealEd's shear axis, as every brush of the game's maps has.
@(private)
put_scale :: proc(w: ^Package_Writer, o: ^[dynamic]u8, name: string) {
	if w.ue2 {
		in_struct := make([dynamic]u8, 0, 40, context.temp_allocator)
		put_vector(w, &in_struct, "Scale", {1, 1, 1})
		put_float(w, &in_struct, "SheerRate", 0)
		put_byte(w, &in_struct, "SheerAxis", 5)   // SHEER_ZX
		put_struct(w, o, name, "Scale", &in_struct)
		return
	}
	prop_head(w, o, name, .Struct, 17, "Scale")
	w_vec(o, {1, 1, 1})
	w_f32(o, 0)
	w_u8(o, 5)   // SHEER_ZX
}

// An actor at an Unreal point: state frame and the properties all actors have, then the caller's
// own; the caller ends them with put_end.
@(private)
unr_actor :: proc(u: ^Unr, class, name: string, at: scene.Vec3, pkg := "Engine", tag := "") -> (o: ^[dynamic]u8, actor: int) {
	w := &u.w
	class_ref := pw_class(w, pkg, class)
	actor = pw_export(w, class_ref, name, RF_LOAD_ALL | RF_TRANSACTIONAL | RF_HAS_STACK)
	o = pw_data(w, actor)
	put_state_frame(o, class_ref)
	put_object(w, o, "Level", u.info)
	put_name(w, o, "Tag", tag if tag != "" else class)
	leaf := bsp_leaf_at(&u.tree, to_v3(at))
	put_region(w, o, "Region", u.info, leaf, 1 if leaf >= 0 else 0)
	if w.ue2 do put_object(w, o, "PhysicsVolume", u.volume)
	put_vector(w, o, "Location", at)
	return
}

// The compiled level: points, vectors, nodes, surfaces and the two zones, rock (0) and air (1).
@(private)
write_world_model :: proc(u: ^Unr, world, world_polys: int) {
	w := &u.w
	points := make([dynamic][3]f32, 0, 1024, context.temp_allocator)
	point_at := make(map[[3]f32]int, 1024, context.temp_allocator)
	vectors := make([dynamic][3]f32, 0, 256, context.temp_allocator)
	vector_at := make(map[[3]f32]int, 256, context.temp_allocator)
	add :: proc(list: ^[dynamic][3]f32, at: ^map[[3]f32]int, v: V3) -> int {
		key := to_f32(v)
		if i, ok := at[key]; ok do return i
		at[key] = len(list)
		append(list, key)
		return len(list) - 1
	}
	Surf_Out :: struct { base, normal, tu, tv: int }
	surfs := make([]Surf_Out, len(u.surfs), context.temp_allocator)
	for s, i in u.surfs {
		surfs[i] = {add(&points, &point_at, s.base), add(&vectors, &vector_at, s.normal), add(&vectors, &vector_at, s.u), add(&vectors, &vector_at, s.v)}
	}
	verts := make([dynamic]int, 0, len(u.tree.nodes) * 5, context.temp_allocator)
	pools := make([]int, len(u.tree.nodes), context.temp_allocator)
	for n, i in u.tree.nodes {
		pools[i] = len(verts)
		for p in n.pts do append(&verts, add(&points, &point_at, to_v3(weld_point(&u.pool, to_f32(p)))))
	}

	o := pw_data(w, world)
	put_end(w, o)
	for _ in 0 ..< 25 + 16 do w_u8(o, 0)   // bounding box (not valid) and sphere, as the game's maps have
	w_index(o, len(vectors))
	for v in vectors do w_vec(o, v)
	w_index(o, len(points))
	for p in points do w_vec(o, p)
	w_index(o, len(u.tree.nodes))
	for n, i in u.tree.nodes {
		w_vec(o, to_f32(n.plane.n))
		w_f32(o, f32(n.plane.d))
		w_u32(o, 2)   // zone mask: air
		w_u32(o, 0)
		w_u8(o, 1 if n.decor else 0)    // node flags: 1 cuts no space, as the game's maps have
		w_index(o, pools[i])
		w_index(o, n.surf)
		w_index(o, n.back)
		w_index(o, n.front)
		w_index(o, n.coplanar)
		w_index(o, n.hull)   // collision hull
		w_index(o, -1)   // render bound
		w_u8(o, 1 if n.decor else 0)   // zone behind: rock, or air
		w_u8(o, 1)       // zone in front: air
		w_u8(o, u8(len(n.pts)))
		w_i32(o, n.leaf[0])
		w_i32(o, n.leaf[1])
	}
	lit := unr_bake_lighting(&u.tree, &u.rock, u.surfs[:], u.lights[:])
	w_index(o, len(u.surfs))
	for s, i in u.surfs {
		w_index(o, s.tex)
		w_u32(o, s.flags)
		w_index(o, surfs[i].base)
		w_index(o, surfs[i].normal)
		w_index(o, surfs[i].tu)
		w_index(o, surfs[i].tv)
		w_index(o, lit.surf_map[i])
		w_index(o, s.brush_poly)
		w_u16(o, 0)
		w_u16(o, 0)
		w_index(o, s.actor)
	}
	w_index(o, len(verts))
	for v in verts {
		w_index(o, v)
		w_index(o, -1)   // side
	}
	w_i32(o, 0)   // shared sides
	w_i32(o, 2)   // zones: actor (none: the LevelInfo), connectivity, visibility
	for z in 0 ..< 2 {
		w_index(o, 0)
		w_u32(o, u32(1) << uint(z))
		w_u32(o, 0)
		w_u32(o, 0xffffffff)
		w_u32(o, 0xffffffff)
	}
	w_index(o, world_polys)
	w_index(o, len(lit.maps))
	for m in lit.maps {
		w_i32(o, m.offset)
		w_vec(o, {f32(m.pan.x), f32(m.pan.y), 0})
		w_index(o, m.size.x)
		w_index(o, m.size.y)
		w_f32(o, f32(m.scale.x))
		w_f32(o, f32(m.scale.y))
		w_i32(o, m.light_actors)
	}
	w_index(o, len(lit.bits))
	for b in lit.bits do w_u8(o, b)
	w_index(o, 0)   // bounds
	w_index(o, len(u.tree.hulls))
	for h in u.tree.hulls do w_i32(o, int(h))
	w_index(o, u.tree.leaves)
	for li in 0 ..< u.tree.leaves {
		w_index(o, 1)    // zone
		w_index(o, lit.leaf_lights[li])
		w_index(o, -1)   // no volumetric lights
		w_u32(o, 0xffffffff)
		w_u32(o, 0xffffffff)
	}
	w_index(o, len(lit.lights))
	for a in lit.lights do w_index(o, a)
	w_i32(o, 0)     // the root is not outside
	w_i32(o, 0)     // not linked
}

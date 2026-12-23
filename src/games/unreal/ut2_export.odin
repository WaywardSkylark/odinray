// SPDX-License-Identifier: GPL-2.0-or-later
// Write a levels.Level as a UT2004 map (.ut2) the game plays as it is, without UnrealEd: the same
// room, solids and BSP tree as the .unr (unr_export.odin), in UT2004's own layout. What differs:
// structs are property lists, the compiled level carries the triangles the game draws (sections)
// and each surface's baked light (ut2_light.odin), and every actor names a DefaultPhysicsVolume.
// The layout was worked out from the maps the game ships, versions 126 to 128.
package unreal

import "core:fmt"
import "core:math"
import "core:strings"
import "src:games/quake"
import "src:levels"
import "src:maths"
import "src:scene"

UT2_VERSION :: 127
UT2_SECTION_MAX :: 60000   // points to a section: the game counts them in 16 bits
UT2_LIGHT_SPOT :: 8        // LightEffect of the game's own spotlights
UT2_SUN_BRIGHT :: f32(160) // LightBrightness of a sun of strength 1, on players and pickups

// The map's bytes (temp allocator); title names it in the game's map list. False when the baker
// was stopped; without a baker the walls are evenly lit.
write_ut2 :: proc(lvl: ^levels.Level, title: string, baker := levels.Lightmap_Baker{}) -> (data: []u8, ok: bool) {
	game := quake.Item_Game.UT2004
	u := unr_begin(lvl, game)
	w := &u.w
	class_info := pw_class(w, "Engine", "LevelInfo")
	class_volume := pw_class(w, "Engine", "DefaultPhysicsVolume")
	for &p in lvl.props do _ = levels.prop_materials(lvl, &p)   // the pictures of models become materials, for the textures
	unr_textures(&u, lvl, title)

	u.info = pw_export(w, class_info, "LevelInfo0", RF_LOAD_ALL | RF_TRANSACTIONAL | RF_HAS_STACK)
	summary := pw_export(w, pw_class(w, "Engine", "LevelSummary"), "LevelSummary", RF_LOAD_ALL | RF_PUBLIC)
	level := pw_export(w, pw_class(w, "Engine", "Level"), "myLevel", RF_LOAD_ALL | RF_TRANSACTIONAL)
	world := pw_export(w, u.class_model, "Model0", RF_LOAD_ALL | RF_TRANSACTIONAL)
	world_polys := pw_export(w, u.class_polys, "Polys0", RF_LOAD_ALL | RF_TRANSACTIONAL)
	u.volume = pw_export(w, class_volume, "DefaultPhysicsVolume0", RF_LOAD_ALL | RF_TRANSACTIONAL | RF_HAS_STACK)
	append(&u.actors, u.info)
	unr_world(&u, lvl)
	append(&u.actors, u.volume)

	o := pw_data(w, u.volume)
	put_state_frame(o, class_volume)
	put_int(w, o, "Priority", -1000000)
	put_object(w, o, "Level", u.info)
	put_region(w, o, "Region", u.info, -1, 0)
	put_name(w, o, "Tag", "DefaultPhysicsVolume")
	put_object(w, o, "PhysicsVolume", u.volume)
	put_end(w, o)

	ut2_lights(&u, lvl)
	ut2_points(&u, lvl)
	for it, i in lvl.items {
		class := item_class(game, it.kind)
		if class == "" {
			append(&u.items, 0)
			continue
		}
		o, actor := unr_actor(&u, class, fmt.tprintf("%s%d", class, i), to_unreal(it.position, game), ut2_item_package(class))
		put_end(w, o)
		append(&u.actors, actor)
		append(&u.items, actor)
	}

	left_out := ut2_props(&u, lvl, baker) or_return
	lvl.props_written = len(lvl.props) - len(left_out)
	levels.name_models_left_out(lvl, left_out)

	first_point := ut2_paths(&u, nav_build(lvl, u.brushes, game))
	o = pw_data(w, u.info)
	put_state_frame(o, class_info)
	put_str(w, o, "Title", title)
	put_str(w, o, "Author", "odinray")
	put_object(w, o, "Summary", summary)
	put_bool(w, o, "bPathsRebuilt", true)   // else the game says so on the screen
	put_object(w, o, "NavigationPointList", first_point)
	put_bool(w, o, "bHasPathNodes", true)
	put_object(w, o, "Level", u.info)
	put_region(w, o, "Region", u.info, -1, 0)
	put_name(w, o, "Tag", "LevelInfo")
	put_object(w, o, "PhysicsVolume", u.volume)
	// Even light for players and pickups under a sun; the walls have theirs baked.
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

	lit := ut2_bake_lighting(&u, lvl, baker) or_return
	write_ut2_model(&u, world, world_polys, level, &lit, title)

	o = pw_data(w, level)
	put_end(w, o)
	w_i32(o, len(u.actors))
	w_i32(o, len(u.actors))
	for a in u.actors do w_index(o, a)
	w_string(o, "unreal")   // URL: protocol, host, map, portal, options, port, valid
	w_index(o, 0)
	w_string(o, strings.concatenate({title, ".ut2"}, context.temp_allocator))
	w_index(o, 0)
	w_index(o, 0)
	w_i32(o, 7777)
	w_i32(o, 1)
	w_index(o, world)
	w_f32(o, 0)     // time
	for _ in 0 ..< 18 do w_index(o, 0)   // first deleted actor, text blocks, travel info
	return pw_bytes(w, UT2_VERSION), true
}

// The package a pickup's class comes from.
@(private)
ut2_item_package :: proc(class: string) -> string {
	return "XPickups" if strings.has_suffix(class, "Pack") || class == "AdrenalinePickup" else "XWeapons"
}

// The lamps, and the sun: they light players and pickups; the walls have their light baked.
@(private)
ut2_lights :: proc(u: ^Unr, lvl: ^levels.Level) {
	w := &u.w
	aim :: proc(w: ^Package_Writer, o: ^[dynamic]u8, way: scene.Vec3) {
		d := to_unreal_dir(way)
		yaw := math.atan2(d.y, d.x) / math.TAU * TURN
		pitch := math.atan2(d.z, math.sqrt(d.x * d.x + d.y * d.y)) / math.TAU * TURN
		put_rotator(w, o, "Rotation", int(math.round(pitch)), int(math.round(yaw)), 0)
	}
	for l, i in lvl.lights {
		bright, radius := unreal_light(l.brightness, u.game)
		hue, sat := light_hue(l.color)
		at := to_unreal(l.position, u.game)
		o, actor := unr_actor(u, "Light", fmt.tprintf("Light%d", i), at)
		append(&u.lights, Unr_Light{actor = actor, at = to_v3(at), reach = 25 * (f64(radius) + 1), bright = f64(bright), cone = -2})
		put_byte(w, o, "LightHue", hue)
		put_byte(w, o, "LightSaturation", sat)
		put_float(w, o, "LightBrightness", bright)
		put_float(w, o, "LightRadius", radius)
		if l.spot > 0 {
			put_byte(w, o, "LightEffect", UT2_LIGHT_SPOT)
			put_byte(w, o, "LightCone", int(clamp(math.round(256 * (1 - math.cos(l.spot))), 1, 255)))
			put_bool(w, o, "bDirectional", true)
			aim(w, o, l.aim)
		}
		put_end(w, o)
		append(&u.actors, actor)
	}
	if !lvl.have_sun do return
	c := lvl.sun.color
	top := max(c.x, c.y, c.z)
	if top <= 0 do return
	hue, sat := light_hue(c / top)
	lo, hi := lvl.lo, lvl.hi
	at := to_unreal({(lo.x + hi.x) / 2, hi.y + WORLD_MARGIN / 2, (lo.z + hi.z) / 2}, u.game)
	o, actor := unr_actor(u, "Sunlight", "Sunlight0", at, "Gameplay")
	bright := clamp(math.round(top * UT2_SUN_BRIGHT), 1, 255)
	append(&u.lights, Unr_Light{actor = actor, at = to_v3(at), reach = 4 * HALF_WORLD, bright = f64(bright), cone = -2, sun = to_v3(maths.normalize(to_unreal_dir(lvl.sun.dir)))})   // reaches everywhere
	put_byte(w, o, "LightHue", hue)
	put_byte(w, o, "LightSaturation", sat)
	put_float(w, o, "LightBrightness", bright)
	aim(w, o, -lvl.sun.dir)
	put_end(w, o)
	append(&u.actors, actor)
}

// Player starts, jump pads and teleporters, as the T3D export writes them (see there).
@(private)
ut2_points :: proc(u: ^Unr, lvl: ^levels.Level) {
	w := &u.w
	game := u.game
	half := player_half_height(game)
	add :: proc(u: ^Unr, list: ^[dynamic]int, o: ^[dynamic]u8, actor: int) {
		put_end(&u.w, o)
		append(&u.actors, actor)
		append(list, actor)
	}
	for sp, i in lvl.spawns {
		o, actor := unr_actor(u, "PlayerStart", fmt.tprintf("PlayerStart%d", i), to_unreal(sp.position, game) + start_lift(game))
		put_rotator(w, o, "Rotation", 0, int(unreal_yaw(sp.forward)), 0)
		add(u, &u.starts, o, actor)
	}
	for j, i in lvl.jumps {
		from := to_unreal(j.position, game) + {0, 0, half}
		to := to_unreal(j.landing, game)
		v, _ := quake.jump_arc(from, to, UNREAL_GRAVITY, pad_rise(game))
		o, spot := unr_actor(u, "JumpSpot", fmt.tprintf("JumpSpot%d", i), to, "UnrealGame")
		add(u, &u.landings, o, spot)
		actor: int
		o, actor = unr_actor(u, "UTJumppad", fmt.tprintf("UTJumppad%d", i), from, "UnrealGame")
		put_vector(w, o, "JumpVelocity", v)
		put_object(w, o, "JumpTarget", spot)
		put_float(w, o, "CollisionRadius", unreal_scale(game))
		put_float(w, o, "CollisionHeight", half)
		add(u, &u.pads, o, actor)
	}
	for t, i in lvl.teleports {
		o, actor := unr_actor(u, "Teleporter", fmt.tprintf("Teleporter%d", 2 * i), to_unreal(t.position, game) + {0, 0, half}, tag = fmt.tprintf("odinray_from%d", i))
		put_str(w, o, "URL", fmt.tprintf("odinray_to%d", i))
		put_float(w, o, "CollisionRadius", unreal_scale(game))
		put_float(w, o, "CollisionHeight", half)
		add(u, &u.tele_in, o, actor)
		o, actor = unr_actor(u, "Teleporter", fmt.tprintf("Teleporter%d", 2 * i + 1), to_unreal(t.destination, game) + start_lift(game), tag = fmt.tprintf("odinray_to%d", i))
		put_rotator(w, o, "Rotation", 0, int(unreal_yaw(t.forward)), 0)
		add(u, &u.tele_out, o, actor)
	}
}

// The compiled level in UT2004's layout: the tree, its surfaces, the sections the game draws and
// the lightmaps. Zones as in the .unr: rock (0) and air (1).
@(private)
write_ut2_model :: proc(u: ^Unr, world, world_polys, level: int, lit: ^Ut2_Lighting, title: string) {
	w := &u.w
	points, vectors := v3_list(), v3_list()
	Surf_Out :: struct { base, normal, tu, tv: int }
	surfs := make([]Surf_Out, len(u.surfs), context.temp_allocator)
	for s, i in u.surfs do surfs[i] = {v3_add(&points, s.base), v3_add(&vectors, s.normal), v3_add(&vectors, s.u), v3_add(&vectors, s.v)}

	// Nodes with the same texture, flags and lightmap page are drawn together, as one section.
	Section :: struct {
		tex, page: int,
		flags:     u32,
		verts:     [dynamic][10]f32,   // position, texture place, place on the page, normal
		nodes:     int,
	}
	Place :: struct { pool, section, first: int }
	sections := make([dynamic]Section, 0, 16, context.temp_allocator)
	open := make(map[[3]int]int, 16, context.temp_allocator)
	verts := make([dynamic]int, 0, len(u.tree.nodes) * 5, context.temp_allocator)
	places := make([]Place, len(u.tree.nodes), context.temp_allocator)
	for n, i in u.tree.nodes {
		s := u.surfs[n.surf]
		m := Ut2_Lightmap{page = -1}   // unlit: none
		if mi := lit.surf_map[n.surf]; mi >= 0 do m = lit.maps[mi]
		flags := s.flags & PF_UNLIT   // all a section keeps of them
		key := [3]int{s.tex, m.page, int(flags)}
		si, have := open[key]
		if !have || len(sections[si].verts) + len(n.pts) > UT2_SECTION_MAX {
			si = len(sections)
			open[key] = si
			append(&sections, Section{tex = s.tex, page = m.page, flags = flags, verts = make([dynamic][10]f32, 0, 256, context.temp_allocator)})
		}
		sec := &sections[si]
		places[i] = {len(verts), si, len(sec.verts)}
		sec.nodes += 1
		nf := to_f32(s.normal)
		// Whole tiles are left out of the texture's place, so far walls keep their fractions.
		tile := [2]f64{math.floor(dot3(n.pts[0] - s.base, s.u) / f64(s.size.x)), math.floor(dot3(n.pts[0] - s.base, s.v) / f64(s.size.y))}
		for p in n.pts {
			q := to_v3(weld_point(&u.pool, to_f32(p)))
			append(&verts, v3_add(&points, q))
			pf := to_f32(q)
			append(&sec.verts, [10]f32{
				pf.x, pf.y, pf.z,
				f32(dot3(q - s.base, s.u) / f64(s.size.x) - tile.x), f32(dot3(q - s.base, s.v) / f64(s.size.y) - tile.y),
				f32((f64(m.x) + dot3(q, m.ax) + m.at.x) / UT2_PAGE), f32((f64(m.y) + dot3(q, m.ay) + m.at.y) / UT2_PAGE),
				nf.x, nf.y, nf.z,
			})
		}
	}
	bounds, bound_of := ut2_bounds(&u.tree)

	o := pw_data(w, world)
	put_end(w, o)
	for _ in 0 ..< 25 + 16 do w_u8(o, 0)   // bounding box (not valid) and sphere, as the game's maps have
	w_index(o, len(vectors.list))
	for v in vectors.list do w_vec(o, v)
	w_index(o, len(points.list))
	for p in points.list do w_vec(o, p)
	w_index(o, len(u.tree.nodes))
	for n, i in u.tree.nodes {
		w_vec(o, to_f32(n.plane.n))
		w_f32(o, f32(n.plane.d))
		w_u32(o, 2)   // zone mask: air
		w_u32(o, 0)
		w_u8(o, (4 if u.surfs[n.surf].flags & PF_INVISIBLE != 0 else 0) | (1 if n.decor else 0))   // node flags, as the game's maps have
		w_index(o, places[i].pool)
		w_index(o, n.surf)
		w_index(o, n.back)
		w_index(o, n.front)
		w_index(o, n.coplanar)
		w_index(o, n.hull)
		w_index(o, bound_of[i])
		lo, hi := box_of(n.pts)
		mid := (lo + hi) / 2
		far := f64(0)
		for p in n.pts do far = max(far, dot3(p - mid, p - mid))
		w_vec(o, to_f32(mid))
		w_f32(o, f32(math.sqrt(far) * 1.001))
		w_index(o, 1 if n.decor else 0)   // zone behind: rock, or air
		w_index(o, 1)   // zone in front: air
		w_u8(o, u8(len(n.pts)))
		w_i32(o, n.leaf[0])
		w_i32(o, n.leaf[1])
		w_i32(o, places[i].section)
		w_i32(o, places[i].first)
		w_i32(o, lit.surf_map[n.surf])
	}
	w_index(o, len(u.surfs))
	for s, i in u.surfs {
		w_index(o, s.tex)
		w_u32(o, s.flags)
		w_index(o, surfs[i].base)
		w_index(o, surfs[i].normal)
		w_index(o, surfs[i].tu)
		w_index(o, surfs[i].tv)
		w_index(o, s.brush_poly)
		w_index(o, s.actor)
		w_vec(o, to_f32(s.normal))
		w_f32(o, f32(dot3(s.normal, s.base)))
		w_f32(o, UT2_LUMEL)
	}
	w_index(o, len(verts))
	for v in verts {
		w_index(o, v)
		w_index(o, -1)   // side
	}
	w_i32(o, 0)   // shared sides
	w_i32(o, 2)   // zones: actor (none: the LevelInfo), connectivity, visibility, last drawn
	for z in 0 ..< 2 {
		w_index(o, 0)
		w_u32(o, u32(1) << uint(z))
		w_u32(o, 0)
		w_u32(o, 0xffffffff)
		w_u32(o, 0xffffffff)
		w_f32(o, 0)
	}
	w_index(o, world_polys)
	w_index(o, len(bounds))
	for b in bounds {
		w_vec(o, to_f32(b[0]))
		w_vec(o, to_f32(b[1]))
		w_u8(o, 1)
	}
	w_index(o, len(u.tree.hulls))
	for h in u.tree.hulls do w_i32(o, int(h))
	lists := make([dynamic]int, 0, 64, context.temp_allocator)
	append(&lists, 0)   // the empty list
	first := make([]int, u.tree.leaves, context.temp_allocator)
	leaf_lights(&u.tree, u.lights[:], &lists, first)
	w_index(o, u.tree.leaves)
	for f in first {
		w_index(o, 1)    // zone
		w_index(o, f)
		w_index(o, -1)   // no volumetric lights
		w_u32(o, 0xffffffff)
		w_u32(o, 0xffffffff)
	}
	w_index(o, len(lists))
	for a in lists do w_index(o, a)
	w_i32(o, 0)     // the root is not outside
	w_i32(o, 0)     // not linked

	w_index(o, len(sections))
	for s in sections {
		w_index(o, len(s.verts))
		for v in s.verts do for c in v do w_f32(o, c)
		w_i32(o, s.nodes)
		w_index(o, s.tex)
		w_i32(o, s.nodes)
		w_u32(o, s.flags)
		w_i32(o, s.page)
	}
	w_index(o, len(lit.maps))
	for m in lit.maps {
		n := to_f32(u.surfs[m.surf].normal)
		ax, ay := to_f32(m.ax), to_f32(m.ay)
		w_index(o, m.page)
		w_index(o, m.surf)
		w_index(o, 1)   // zone
		w_index(o, m.x)
		w_index(o, m.y)
		w_index(o, m.size.x)
		w_index(o, m.size.y)
		// From the world to the lumels, for row vectors: across, down, out of the wall.
		for k in 0 ..< 3 do for c in ([4]f32{ax[k], ay[k], -n[k], 0}) do w_f32(o, c)
		for c in ([4]f32{f32(m.at.x), f32(m.at.y), 0, 1}) do w_f32(o, c)
		w_vec(o, to_f32(m.corner))
		w_vec(o, to_f32(m.dx))
		w_vec(o, to_f32(m.dy))
		w_index(o, 0)   // no shadow bits by light: the page has the light itself
		w_index(o, level)
		w_i32(o, 1)     // revision
	}
	w_index(o, len(lit.pages))
	id := fnv64(transmute([]u8)title, 0xcbf29ce484222325) & 0xffffffff
	for page, pi in lit.pages {
		w_index(o, level)
		count := 0
		for m in lit.maps do if m.page == pi do count += 1
		w_index(o, count)
		for m, i in lit.maps do if m.page == pi do w_i32(o, i)
		cache := (id + u64(pi)) << 8 | 0xe0   // the renderer's number for it, 0xe0 being its kind
		w_u32(o, u32(cache))
		w_u32(o, u32(cache >> 32))
		w_i32(o, 1)     // revision
		for blocks in ([2][]u8{dxt1_encode(page, UT2_PAGE, UT2_PAGE, keep_hue = true), dxt1_encode(half_rgb(page, UT2_PAGE), UT2_PAGE / 2, UT2_PAGE / 2, keep_hue = true)}) {
			// where these bytes end: the game skips to it without reading them
			append(&w.exports[world - 1].fixups, len(o))
			w_u32(o, u32(len(o) + 4 + index_size(len(blocks)) + len(blocks)))
			w_index(o, len(blocks))
			append(o, ..blocks)
		}
		w_u8(o, u8(Texture_Format.DXT1))
		w_i32(o, UT2_PAGE)
		w_i32(o, UT2_PAGE)
		w_i32(o, 1)
	}
}

@(private)
V3_List :: struct {
	list: [dynamic][3]f32,
	at:   map[[3]f32]int,
}

@(private)
v3_list :: proc() -> V3_List {
	return {make([dynamic][3]f32, 0, 256, context.temp_allocator), make(map[[3]f32]int, 256, context.temp_allocator)}
}

// The place of a point or a vector in its list, added when new.
@(private)
v3_add :: proc(l: ^V3_List, v: V3) -> int {
	key := to_f32(v)
	if i, ok := l.at[key]; ok do return i
	l.at[key] = len(l.list)
	append(&l.list, key)
	return len(l.list) - 1
}

@(private)
box_of :: proc(pts: []V3) -> (lo, hi: V3) {
	lo, hi = pts[0], pts[0]
	for p in pts do lo, hi = {min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)}, {max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)}
	return
}

// The box of everything below each node that has children: its faces, theirs, and their air (so
// a player standing there is never thought out of sight). -1 for the other nodes, as in the
// game's own maps.
@(private)
ut2_bounds :: proc(t: ^Bsp_Tree) -> (bounds: [][2]V3, of: []int) {
	boxes := make([][2]V3, len(t.nodes), context.temp_allocator)
	join :: proc(a: ^[2]V3, b: [2]V3) {
		for k in 0 ..< 3 do a[0][k], a[1][k] = min(a[0][k], b[0][k]), max(a[1][k], b[1][k])
	}
	of = make([]int, len(t.nodes), context.temp_allocator)
	out := make([dynamic][2]V3, 0, len(t.nodes) / 2, context.temp_allocator)
	// Children and coplanar faces come after their node, so from the last to the first.
	#reverse for n, i in t.nodes {
		lo, hi := box_of(n.pts)
		b := [2]V3{lo, hi}
		if n.coplanar >= 0 do join(&b, boxes[n.coplanar])
		if n.front >= 0 do join(&b, boxes[n.front])
		if n.back >= 0 do join(&b, boxes[n.back])
		for leaf in n.leaf do if leaf >= 0 do join(&b, t.leaf_box[leaf])
		boxes[i] = b
		of[i] = -1
		if n.front < 0 && n.back < 0 do continue
		of[i] = len(out)
		append(&out, b)
	}
	return out[:], of
}

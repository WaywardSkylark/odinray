// SPDX-License-Identifier: GPL-2.0-or-later
// The software viewport: tessellates simple shapes, clips them at the near plane and fills them.
package raster

import "core:math"
import "core:math/linalg"
import "core:time"
import "src:maths"
import "src:scene"
import "src:texture"

// Draw the scene as its camera sees it.  An optional profile records the phases; the cache keeps
// world triangles across camera-only moves (vertex colours here do not depend on the eye).
// `hover` gets a thin ring: the thing a click would pick.
draw :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID = 0, hover: scene.Node_ID = 0) {
	draw_impl(t, s, selected, nil, hover)
}

draw_profile :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID = 0) -> Profile {
	p: Profile
	draw_impl(t, s, selected, &p)
	return p
}

@(private)
raster_node_visible :: proc(s: ^scene.Scene, n: ^scene.Node) -> bool {
	if n.hidden do return false
	cur := n.parent
	for _ in 0 ..< len(s.nodes) {
		if cur == 0 do break
		p := scene.find_node(s, cur)
		if p == nil do break
		if p.hidden do return false
		cur = p.parent
	}
	return true
}

// A depth-tested line; wide draws it two pixels thick. The part behind the eye is cut off.
@(private)
draw_line_3d :: proc(t: ^Target, vp: maths.Mat4, a_in, b_in: maths.Vec3, color: u32, wide := false) {
	a, b := a_in, b_in
	NEAR_W :: f32(1e-3)
	wa := linalg.matrix_mul_vector(vp, [4]f32{a.x, a.y, a.z, 1}).w
	wb := linalg.matrix_mul_vector(vp, [4]f32{b.x, b.y, b.z, 1}).w
	if wa <= NEAR_W && wb <= NEAR_W do return
	if wa < NEAR_W do a = a + (b - a) * ((NEAR_W - wa) / (wb - wa))
	if wb < NEAR_W do b = b + (a - b) * ((NEAR_W - wb) / (wa - wb))
	pa, wa2, oka := project(vp, a, t.w, t.h)
	pb, wb2, okb := project(vp, b, t.w, t.h)
	if !oka || !okb do return
	dx := pb.x - pa.x
	dy := pb.y - pa.y
	steps := int(max(abs(dx), abs(dy))) + 1
	steps = clamp(steps, 1, 2000)
	ia, ib := 1 / wa2, 1 / wb2   // 1/w is what runs straight across the screen
	for k in 0 ..= steps {
		f := f32(k) / f32(steps)
		x := int(math.floor(pa.x + dx * f + 0.5))
		y := int(math.floor(pa.y + dy * f + 0.5))
		inv := ia + (ib - ia) * f
		for d in 0 ..< (2 if wide else 1) {
			px, py := x + d * int(abs(dy) >= abs(dx)), y + d * int(abs(dy) < abs(dx))
			if px < 0 || px >= t.w || py < 0 || py >= t.h do continue
			i := py * t.w + px
			if inv >= t.depth[i] - 0.0001 do t.color[i] = color
		}
	}
}

// The viewport colour of a game item: health green, armor blue, weapons orange, ammo yellow and
// powerups violet.
// A selected marker is brighter than the same item unselected.
item_marker_color :: proc(kind: scene.Item_Kind, selected: bool) -> u32 {
	base: u32
	switch kind {
	case .Health, .Mega_Health, .Small_Health, .Large_Health, .Medkit:
		base = 0x0038E070
	case .Armor, .Heavy_Armor, .Armor_Shard:
		base = 0x003890FF
	case .Shotgun, .Machine_Gun, .Grenade_Launcher, .Rocket_Launcher,
	     .Lightning_Gun, .Railgun, .Plasma_Gun, .BFG:
		base = 0x00FF7828
	case .Shells, .Bullets, .Grenades, .Rockets, .Cells, .Slugs, .Lightning_Ammo, .BFG_Ammo:
		base = 0x00E8D038
	case .Quad_Damage, .Haste, .Regeneration, .Invisibility, .Battle_Suit, .Flight, .Personal_Teleporter:
		base = 0x00C060FF
	}
	if !selected do return base
	brighten :: proc(c: u32) -> u32 { return min(u32(255), c + (255 - c) / 2 + 32) }
	r := brighten((base >> 16) & 0xff)
	g := brighten((base >> 8) & 0xff)
	b := brighten(base & 0xff)
	return (r << 16) | (g << 8) | b
}

// A marker for a reference node is dimmed like its working-view surface, so a reference item,
// link, player start or lamp still reads as a reference.
@(private)
dim_marker_color :: proc(c: u32) -> u32 {
	r := u32(f32((c >> 16) & 0xff) * REFERENCE_DIM)
	g := u32(f32((c >> 8) & 0xff) * REFERENCE_DIM)
	b := u32(f32(c & 0xff) * REFERENCE_DIM)
	return (r << 16) | (g << 8) | b
}

// A small diamond-shaped box around each game item. Viewport-only, like the player start marker:
// the raytracer's flattening only accepts Shape nodes, so Item never enters its scene.
draw_game_items :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID) {
	aspect := f32(t.w) / f32(t.h)
	vp := viewport_matrix(s, aspect)
	for &n in s.nodes {
		item, is_item := n.kind.(scene.Item)
		if !is_item do continue
		if !raster_node_visible(s, &n) do continue
		origin := scene.node_world_xform(s, &n).position
		col := item_marker_color(item.kind, n.id == selected)
		if n.reference do col = dim_marker_color(col)
		r: f32 = 0.22
		top := origin + scene.Vec3{0, r, 0}
		bottom := origin - scene.Vec3{0, r, 0}
		pts := [4]scene.Vec3{
			origin + scene.Vec3{r, 0, 0},
			origin - scene.Vec3{r, 0, 0},
			origin + scene.Vec3{0, 0, r},
			origin - scene.Vec3{0, 0, r},
		}
		for p in pts {
			draw_line_3d(t, vp, top, p, col)
			draw_line_3d(t, vp, bottom, p, col)
		}
	}
}

// Jump pads, teleporters and their arrivals, viewport-only like the markers above, drawn two
// pixels wide: a pad is a green square on the floor with an arc to its landing, a teleporter a
// violet doorway frame on its floor square, facing its destination with a line to it, and an
// arrival a standing post on a ring with an arrow the way it faces. Floor lines sit a little
// above the floor so the floor does not hide them.
draw_level_links :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID) {
	aspect := f32(t.w) / f32(t.h)
	vp := viewport_matrix(s, aspect)
	LIFT :: scene.Vec3{0, 0.03, 0}
	square :: proc(t: ^Target, vp: maths.Mat4, c: scene.Vec3, r: f32, col: u32) {
		p := [4]scene.Vec3{c + {r, 0, r}, c + {-r, 0, r}, c + {-r, 0, -r}, c + {r, 0, -r}}
		for i in 0 ..< 4 do draw_line_3d(t, vp, p[i], p[(i + 1) % 4], col, true)
	}
	for &n in s.nodes {
		if !scene.is_level_marker(&n) do continue
		if _, is_player := n.kind.(scene.Player_Start); is_player do continue
		if !raster_node_visible(s, &n) do continue
		xf := scene.node_world_xform(s, &n)
		at := xf.position
		facing := linalg.quaternion_mul_vector3(linalg.normalize(xf.rotation), scene.Vec3{1, 0, 0})
		lit := n.id == selected
		target: ^scene.Node
		if id := scene.link_target(n); id != 0 {
			if m := scene.find_node(s, id); m != nil && raster_node_visible(s, m) do target = m
		}
		switch _ in n.kind {
		case scene.Jump_Pad:
			col := u32(0x0080FF60) if lit else u32(0x0040C040)
			if n.reference do col = dim_marker_color(col)
			square(t, vp, at + LIFT, 1, col)
			square(t, vp, at + LIFT, 0.6, col)
			if target == nil do break
			// The jump's arc, peaking above the higher end.
			to := scene.node_world_xform(s, target).position
			from := at + {0, 0.75, 0}
			top := max(from.y, to.y) + 2 + 0.2 * maths.length(scene.Vec3{to.x - from.x, 0, to.z - from.z})
			prev := from
			for i in 1 ..= 16 {
				u := f32(i) / 16
				// a parabola through from, the top and to: rises then falls, like the throw
				h := from.y + (to.y - from.y) * u + 4 * (top - (from.y + to.y) / 2) * u * (1 - u)
				p := scene.Vec3{from.x + (to.x - from.x) * u, h, from.z + (to.z - from.z) * u}
				draw_line_3d(t, vp, prev, p, col, true)
				prev = p
			}
		case scene.Teleporter:
			col := u32(0x00E0A0FF) if lit else u32(0x00A060E0)
			if n.reference do col = dim_marker_color(col)
			to: scene.Vec3
			if target != nil {
				to = scene.node_world_xform(s, target).position
				facing = to - at
			}
			// The frame spans across the way through, which points at the destination.
			side := maths.cross(scene.Vec3{facing.x, 0, facing.z}, scene.Vec3{0, 1, 0})
			side = maths.normalize(side) if maths.length(side) > 1e-4 else scene.Vec3{0, 0, 1}
			base := at + LIFT
			square(t, vp, base, 0.75, col)   // the part of the floor that sends the player, seen from above
			for r, i in ([2]f32{0.75, 0.6}) {   // outer and inner edge of the frame
				top := 2.1 - f32(i) * 0.15
				c := [4]scene.Vec3{base - side * r, base - side * r + {0, top, 0}, base + side * r + {0, top, 0}, base + side * r}
				for k in 0 ..< 4 do draw_line_3d(t, vp, c[k], c[(k + 1) % 4], col, true)
			}
			if target != nil do draw_line_3d(t, vp, at + {0, 1, 0}, to, col, true)
		case scene.Arrival:
			col := u32(0x00FFC060) if lit else u32(0x00E09030)
			if n.reference do col = dim_marker_color(col)
			feet := at - {0, 0.75, 0} + LIFT
			head := at + {0, 0.75, 0}
			prev := feet + {0.4, 0, 0}
			for i in 1 ..= 12 {   // a ring where the player's feet land
				a := f32(i) * math.TAU / 12
				p := feet + {0.4 * math.cos(a), 0, 0.4 * math.sin(a)}
				draw_line_3d(t, vp, prev, p, col, true)
				prev = p
			}
			draw_line_3d(t, vp, feet, head, col, true)
			// an arrow at chest height the way the player will face
			fwd := maths.normalize(scene.Vec3{facing.x, 0, facing.z}) if abs(facing.x) + abs(facing.z) > 1e-4 else scene.Vec3{1, 0, 0}
			side := scene.Vec3{-fwd.z, 0, fwd.x}
			mid := at + {0, 0.3, 0}
			tip := mid + fwd * 0.5
			draw_line_3d(t, vp, mid, tip, col, true)
			draw_line_3d(t, vp, tip, tip - fwd * 0.18 + side * 0.14, col, true)
			draw_line_3d(t, vp, tip, tip - fwd * 0.18 - side * 0.14, col, true)
		case scene.Shape, scene.CSG_Op, scene.Group, scene.Player_Start, scene.Item, scene.Lamp:
		}
	}
}

// Each lamp as a wire bulb its own size (never too small to see) in its colour, drawn two pixels
// wide, and a spot's cone two units long. Viewport-only: a lamp has no surface to render.
draw_lamps :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID) {
	vp := viewport_matrix(s, f32(t.w) / f32(t.h))
	for &n in s.nodes {
		lamp, is_lamp := n.kind.(scene.Lamp)
		if !is_lamp || !raster_node_visible(s, &n) do continue
		xf := scene.node_world_xform(s, &n)
		at := xf.position
		tint := lamp.color / max(lamp.color.x, lamp.color.y, lamp.color.z, 1e-6)
		if n.id != selected do tint = tint * 0.8
		col := maths.pack_rgb(tint * 0.7 + 0.3)   // pale, so a dark-coloured lamp still shows
		if n.reference do col = dim_marker_color(col)
		r := max(lamp.radius, 0.15)
		ring :: proc(t: ^Target, vp: maths.Mat4, c, a, b: scene.Vec3, r: f32, col: u32) {
			prev := c + a * r
			for i in 1 ..= 16 {
				ang := f32(i) * math.TAU / 16
				p := c + (a * math.cos(ang) + b * math.sin(ang)) * r
				draw_line_3d(t, vp, prev, p, col, true)
				prev = p
			}
		}
		ring(t, vp, at, {1, 0, 0}, {0, 0, 1}, r, col)
		ring(t, vp, at, {1, 0, 0}, {0, 1, 0}, r, col)
		ring(t, vp, at, {0, 0, 1}, {0, 1, 0}, r, col)
		if lamp.spot <= 0 do continue
		aim := scene.lamp_aim(xf.rotation)
		side := maths.cross(aim, scene.Vec3{0, 1, 0} if abs(aim.y) < 0.99 else scene.Vec3{1, 0, 0})
		side = maths.normalize(side)
		up := maths.cross(side, aim)
		LONG :: f32(2)
		spread := LONG * math.tan(min(lamp.spot, 1.5))
		end := at + aim * LONG
		ring(t, vp, end, side, up, spread, col)
		for k in 0 ..< 4 {
			ang := f32(k) * math.TAU / 4
			draw_line_3d(t, vp, at, end + (side * math.cos(ang) + up * math.sin(ang)) * spread, col, true)
		}
	}
}

// A small upright marker for each Player start.  It is viewport-only: the raytracer's flattening
// only accepts Shape nodes, so Player_Start never enters its scene.
draw_player_starts :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID) {
	aspect := f32(t.w) / f32(t.h)
	vp := viewport_matrix(s, aspect)
	for &n in s.nodes {
		if _, is_player := n.kind.(scene.Player_Start); !is_player do continue
		if !raster_node_visible(s, &n) do continue
		xf := scene.node_world_xform(s, &n)
		q := linalg.normalize(xf.rotation)
		origin := xf.position
		feet := origin - scene.Vec3{0, 0.75, 0}
		head := origin + scene.Vec3{0, 0.75, 0}
		fwd := linalg.quaternion_mul_vector3(q, scene.Vec3{1, 0, 0})
		mid := origin + scene.Vec3{0, 0.15, 0}
		tip := mid + fwd * 0.38
		back := mid + fwd * 0.24
		side := maths.normalize(maths.cross(fwd, scene.Vec3{0, 1, 0}))
		if maths.length(side) < 1e-4 do side = scene.Vec3{0, 0, 1}
		col := u32(0x00FFE040) if n.id == selected else u32(0x00E0B840)
		if n.reference do col = dim_marker_color(col)
		draw_line_3d(t, vp, feet, head, col)
		draw_line_3d(t, vp, mid, tip, col)
		draw_line_3d(t, vp, tip, back + side * 0.12, col)
		draw_line_3d(t, vp, tip, back - side * 0.12, col)
	}
}

// Picture exposure is a post pass over the finished preview: decode the sRGB bytes back to
// linear, apply the same tone curve as the raytracer, and repack. Exposure 0 skips this whole
// pass, so the preview stays byte-identical.
@(private)
apply_exposure :: proc(t: ^Target, stops: f32) {
	if stops == 0 do return
	for p, i in t.color {
		c := maths.Vec3{
			SRGB_INV[int((p >> 16) & 0xff)],
			SRGB_INV[int((p >> 8) & 0xff)],
			SRGB_INV[int(p & 0xff)],
		}
		t.color[i] = pack_rgb_fast(scene.exposure_color(c, stops))
	}
}

draw_impl :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID, profile: ^Profile, hover: scene.Node_ID = 0) {
	t0: time.Tick
	if profile != nil do t0 = time.tick_now()
	t.point_lights = collect_point_lights(s)
	sky_table_build(t, s)
	tex_generation := texture.texture_cache_generation()
	if t.tex_generation != tex_generation {
		// The texture package may have freed every Texture; drop cached pointers/copies and
		// rebuild triangles next so they cannot refer to old Mesh_Group_Tex values.
		t.tex_generation = tex_generation
		t.cache_ready = false
		t.cache_partial_ok = false
		hf_cache_clear(t)
		for set in t.tex_cache { delete(set.groups); delete(set.bright) }
		clear(&t.tex_cache)
		for g in t.tex_groups {
			delete(g.linear)
			free(g)
		}
		clear(&t.tex_groups)
		t.tex_side = 0
	}
	aspect := f32(t.w) / f32(t.h)
	vp := viewport_matrix(s, aspect)
	view := scene.camera_view(s.camera)
	key := camera_key(t, s)
	if !t.sky_valid || key != t.sky_key {
		cf := camera_frame(s.camera, aspect)
		parallel_sky(t, s, cf)
		draw_sun(t, s, cf)
		copy(t.sky, t.color)
		t.sky_key = key
		t.sky_valid = true
	} else {
		copy(t.color, t.sky)
	}
	if profile != nil {
		now := time.tick_now()
		profile.sky = time.duration_milliseconds(time.tick_diff(t0, now))
		t0 = now
	}
	for &d in t.depth do d = 1 / scene.FAR
	for &id in t.ids do id = 0
	build_csg_cache(t, s)
	sig := scene_signature(s)
	metal := scene_has_metal(s)
	dirty_terrain := scene_has_dirty_terrain(s)
	reuse := t.cache_ready && t.cache_sig == sig && !dirty_terrain && !metal
	count := 0
	if reuse {
		count = t.cache_count
	} else {
		partial_done := false
		static_sig := scene_static_signature(s)
		if t.cache_ready && !metal && t.cache_partial_ok && t.cache_static_sig == static_sig {
			if partial_heightfield_update(t, s, t.point_lights) {
				count = t.cache_count
				t.cache_sig = sig
				partial_done = true
			}
		}
		if !partial_done {
			count = rebuild_scene_cache(t, s, sig, static_sig, t.point_lights)
		}
	}
	t.triangles_submitted = count
	if profile != nil {
		now := time.tick_now()
		profile.tessellate = time.duration_milliseconds(time.tick_diff(t0, now))
		t0 = now
	}
	t.triangles_drawn = 0
	for i in 0 ..< count {
		if !t.tris[i].ghost && !t.tris[i].transmissive && !csg_skips_fill(t, t.tris[i].node) do draw_triangle(t, vp, t.tris[i], s, view, t.point_lights)
	}
	for i in 0 ..< count {
		if !t.tris[i].transmissive || t.tris[i].ghost do continue
		copy(t.behind, t.color)
		copy(t.behind_depth, t.depth)
		break
	}
	for i in 0 ..< count {
		if t.tris[i].transmissive && !t.tris[i].ghost && !csg_skips_fill(t, t.tris[i].node) do draw_triangle(t, vp, t.tris[i], s, view, t.point_lights)
	}
	for i in 0 ..< count {
		if t.tris[i].ghost && !csg_skips_fill(t, t.tris[i].node) do draw_triangle(t, vp, t.tris[i], s, view, t.point_lights)
	}
	draw_csg_ops(t, s, vp, view, t.point_lights)
	if profile != nil {
		now := time.tick_now()
		profile.fill = time.duration_milliseconds(time.tick_diff(t0, now))
		t0 = now
	}
	parallel_haze(t, s.sky.haze, s.sky.horizon)
	if profile != nil {
		now := time.tick_now()
		profile.haze = time.duration_milliseconds(time.tick_diff(t0, now))
		t0 = now
	}
	if s.sky.exposure != 0 do apply_exposure(t, s.sky.exposure)
	if s.sky.outline do scene.draw_outline(t.color, t.w, t.h, t.ids, t.w, t.h)
	t.sel_visible = false
	if hover != 0 && hover != selected do hover_ring(t, hover, s)
	if selected != 0 do outline(t, selected, s)
	// Game light is a look at the game, not the working view: no editing markers
	if s.render_mode != .Game_Light {
		draw_player_starts(t, s, selected)
		draw_game_items(t, s, selected)
		draw_level_links(t, s, selected)
		draw_lamps(t, s, selected)
	}
	if profile != nil {
		profile.outline = time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
	}
}

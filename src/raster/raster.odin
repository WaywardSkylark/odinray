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

@(private)
draw_line_3d :: proc(t: ^Target, vp: maths.Mat4, a, b: maths.Vec3, color: u32) {
	pa, wa, oka := project(vp, a, t.w, t.h)
	pb, wb, okb := project(vp, b, t.w, t.h)
	if !oka || !okb || wa <= 1e-4 || wb <= 1e-4 do return
	dx := pb.x - pa.x
	dy := pb.y - pa.y
	steps := int(max(abs(dx), abs(dy))) + 1
	steps = clamp(steps, 1, 2000)
	for k in 0 ..= steps {
		f := f32(k) / f32(steps)
		x := int(math.floor(pa.x + dx * f + 0.5))
		y := int(math.floor(pa.y + dy * f + 0.5))
		if x < 0 || x >= t.w || y < 0 || y >= t.h do continue
		w := wa + (wb - wa) * f
		inv := 1 / max(w, 1e-4)
		i := y * t.w + x
		if inv >= t.depth[i] - 0.0001 do t.color[i] = color
	}
}

// The viewport colour of a game item: health green, armor blue, weapons orange and ammo yellow.
// A selected marker is brighter than the same item unselected.
item_marker_color :: proc(kind: scene.Item_Kind, selected: bool) -> u32 {
	base: u32
	switch kind {
	case .Health, .Mega_Health:
		base = 0x0038E070
	case .Armor, .Heavy_Armor:
		base = 0x003890FF
	case .Shotgun, .Machine_Gun, .Grenade_Launcher, .Rocket_Launcher,
	     .Lightning_Gun, .Railgun, .Plasma_Gun:
		base = 0x00FF7828
	case .Shells, .Bullets, .Grenades, .Rockets, .Cells, .Slugs:
		base = 0x00E8D038
	}
	if !selected do return base
	brighten :: proc(c: u32) -> u32 { return min(u32(255), c + (255 - c) / 2 + 32) }
	r := brighten((base >> 16) & 0xff)
	g := brighten((base >> 8) & 0xff)
	b := brighten(base & 0xff)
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

// Jump pads, teleporters and their arrivals, viewport-only like the markers above: a pad is a
// green square on the floor with an arc to its landing, a teleporter a violet doorway with a
// line to its destination, and an arrival a ring with an arrow pointing down onto it.
draw_level_links :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID) {
	aspect := f32(t.w) / f32(t.h)
	vp := viewport_matrix(s, aspect)
	square :: proc(t: ^Target, vp: maths.Mat4, c: scene.Vec3, r: f32, col: u32) {
		p := [4]scene.Vec3{c + {r, 0, r}, c + {-r, 0, r}, c + {-r, 0, -r}, c + {r, 0, -r}}
		for i in 0 ..< 4 do draw_line_3d(t, vp, p[i], p[(i + 1) % 4], col)
	}
	for &n in s.nodes {
		if !scene.is_level_marker(&n) do continue
		if _, is_player := n.kind.(scene.Player_Start); is_player do continue
		if !raster_node_visible(s, &n) do continue
		at := scene.node_world_xform(s, &n).position
		lit := n.id == selected
		target: ^scene.Node
		if id := scene.link_target(n); id != 0 {
			if m := scene.find_node(s, id); m != nil && raster_node_visible(s, m) do target = m
		}
		switch _ in n.kind {
		case scene.Jump_Pad:
			col := u32(0x0080FF60) if lit else u32(0x0040C040)
			square(t, vp, at, 1, col)
			square(t, vp, at + {0, 0.05, 0}, 0.6, col)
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
				draw_line_3d(t, vp, prev, p, col)
				prev = p
			}
		case scene.Teleporter:
			col := u32(0x00E0A0FF) if lit else u32(0x00A060E0)
			square(t, vp, at, 0.75, col)
			for c in ([4]scene.Vec3{{0.75, 0, 0.75}, {-0.75, 0, 0.75}, {-0.75, 0, -0.75}, {0.75, 0, -0.75}}) {
				draw_line_3d(t, vp, at + c, at + c + {0, 2, 0}, col)
			}
			if target != nil do draw_line_3d(t, vp, at + {0, 1, 0}, scene.node_world_xform(s, target).position, col)
		case scene.Arrival:
			col := u32(0x00FFC060) if lit else u32(0x00E09030)
			feet := at - {0, 0.75, 0}
			square(t, vp, feet, 0.4, col)
			draw_line_3d(t, vp, at + {0, 0.6, 0}, feet, col)
			draw_line_3d(t, vp, feet, feet + {0.2, 0.25, 0}, col)
			draw_line_3d(t, vp, feet, feet + {-0.2, 0.25, 0}, col)
		case scene.Shape, scene.CSG_Op, scene.Group, scene.Player_Start, scene.Item:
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
		draw_line_3d(t, vp, feet, head, col)
		draw_line_3d(t, vp, mid, tip, col)
		draw_line_3d(t, vp, tip, back + side * 0.12, col)
		draw_line_3d(t, vp, tip, back - side * 0.12, col)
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
		for set in t.tex_cache do delete(set.groups)
		clear(&t.tex_cache)
		for g in t.tex_groups {
			delete(g.linear)
			free(g)
		}
		clear(&t.tex_groups)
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
	t.sel_visible = false
	if hover != 0 && hover != selected do hover_ring(t, hover, s)
	if selected != 0 do outline(t, selected, s)
	draw_player_starts(t, s, selected)
	draw_game_items(t, s, selected)
	draw_level_links(t, s, selected)
	if profile != nil {
		profile.outline = time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
	}
}

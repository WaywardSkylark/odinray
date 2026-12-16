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
draw :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID = 0) {
	draw_impl(t, s, selected, nil)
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

draw_impl :: proc(t: ^Target, s: ^scene.Scene, selected: scene.Node_ID, profile: ^Profile) {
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
	if selected != 0 do outline(t, selected, s)
	draw_player_starts(t, s, selected)
	if profile != nil {
		profile.outline = time.duration_milliseconds(time.tick_diff(t0, time.tick_now()))
	}
}

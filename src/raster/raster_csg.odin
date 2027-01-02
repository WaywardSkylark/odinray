// SPDX-License-Identifier: GPL-2.0-or-later
package raster

import "core:math"
import "src:maths"
import "src:scene"

Csg_Ancestor :: struct { id: u32, kind: scene.CSG_Op }

csg_ancestor :: proc(s: ^scene.Scene, node: u32) -> Csg_Ancestor {
	cur := scene.Node_ID(node)
	for _ in 0 ..< len(s.nodes) {
		found := false
		for n in s.nodes do if n.id == cur {
			if op, is_op := n.kind.(scene.CSG_Op); is_op do return {u32(n.id), op}
			if n.parent == 0 do return {}
			cur = n.parent
			found = true
			break
		}
		if !found do return {}
	}
	return {}
}

csg_skips_fill :: proc(t: ^Target, node: u32) -> bool {
	if int(node) >= len(t.csg_of) do return false
	a := t.csg_of[node]
	return a.id != 0 && a.kind != .Union
}

build_csg_cache :: proc(t: ^Target, s: ^scene.Scene) {
	if len(t.csg_of) != len(s.nodes) + 1 {
		delete(t.csg_of)
		t.csg_of = make([]Csg_Ancestor, len(s.nodes) + 1)
	}
	for n in s.nodes do t.csg_of[int(n.id)] = csg_ancestor(s, u32(n.id))
}

Csg_Hit :: struct { t, u, v: f32, tri: int }
Csg_Screen :: struct { tri: int, x0, x1, y0, y1: int }

ray_triangle :: proc(origin, dir, a, b, c: maths.Vec3) -> (f32, f32, f32, bool) {
	e1 := b - a
	e2 := c - a
	h := maths.cross(dir, e2)
	det := maths.dot(e1, h)
	if math.abs(det) < 1e-7 do return 0, 0, 0, false
	inv := 1 / det
	s := origin - a
	u := inv * maths.dot(s, h)
	if u < 0 || u > 1 do return 0, 0, 0, false
	q := maths.cross(s, e1)
	v := inv * maths.dot(dir, q)
	if v < 0 || u + v > 1 do return 0, 0, 0, false
	t := inv * maths.dot(e2, q)
	if t <= 1e-4 do return 0, 0, 0, false
	return t, u, v, true
}

csg_node :: proc(s: ^scene.Scene, id: scene.Node_ID) -> ^scene.Node {
	for i in 0 ..< len(s.nodes) do if s.nodes[i].id == id do return &s.nodes[i]
	return nil
}

// If the leaf is under a subtractor child of a Difference, return that Difference's node id.
csg_cut_owner :: proc(s: ^scene.Scene, leaf: u32) -> scene.Node_ID {
	cur := scene.Node_ID(leaf)
	for _ in 0 ..< len(s.nodes) {
		n := csg_node(s, cur)
		if n == nil || n.parent == 0 do return 0
		parent := csg_node(s, n.parent)
		if parent == nil do return 0
		if op, is_op := parent.kind.(scene.CSG_Op); is_op && op == .Difference {
			// Find which direct child of the parent contains the leaf.
			direct := cur
			for _ in 0 ..< len(s.nodes) {
				d := csg_node(s, direct)
				if d == nil || d.parent == parent.id do break
				direct = d.parent
			}
			index := 0
			for ch in s.nodes {
				if ch.parent != parent.id || ch.hidden do continue
				if ch.id == direct do break
				index += 1
			}
			if index > 0 do return parent.id
		}
		cur = parent.id
	}
	return 0
}

csg_first_shape :: proc(s: ^scene.Scene, op_id: scene.Node_ID) -> ^scene.Node {
	for ch in s.nodes {
		if ch.parent != op_id || ch.hidden do continue
		if _, is_shape := ch.kind.(scene.Shape); is_shape do return csg_node(s, ch.id)
		if _, is_group := ch.kind.(scene.Group); is_group {
			found := csg_first_shape(s, ch.id)
			if found != nil do return found
		}
	}
	return nil
}

draw_csg_ops :: proc(t: ^Target, s: ^scene.Scene, vp: maths.Mat4, view: maths.Mat4, lights: Point_Lights) {
	_ = view
	for op_node in s.nodes {
		if op_node.hidden do continue
		kind, is_op := op_node.kind.(scene.CSG_Op)
		if !is_op || kind == .Union do continue
		child_ids: [32]u32
		child_count := 0
		for ch in s.nodes {
			if !ch.hidden && ch.parent == op_node.id && child_count < len(child_ids) {
				child_ids[child_count] = u32(ch.id)
				child_count += 1
			}
		}
		if child_count == 0 do continue
		// Triangles directly belonging to this op, with screen bounds so each pixel
		// tests only the triangles that cover it.
		idx: [4096]Csg_Screen
		idx_count := 0
		minx, miny := t.w, t.h
		maxx, maxy := -1, -1
		for tri, i in t.tris {
			if int(tri.node) >= len(t.csg_of) do continue
			a := t.csg_of[tri.node]
			if a.id != u32(op_node.id) do continue
			if idx_count >= len(idx) do break
			sp_minx, sp_miny := t.w, t.h
			sp_maxx, sp_maxy := -1, -1
			behind := false
			pts: [3]maths.Vec3 = {tri.a, tri.b, tri.c}
			for p in pts {
				sp, _, ok := project(vp, p, t.w, t.h)
				if !ok { behind = true; break }
				sp_minx = min(sp_minx, int(math.floor(sp.x)))
				sp_maxx = max(sp_maxx, int(math.ceil(sp.x)))
				sp_miny = min(sp_miny, int(math.floor(sp.y)))
				sp_maxy = max(sp_maxy, int(math.ceil(sp.y)))
			}
			if behind do continue
			idx[idx_count] = {i, sp_minx, sp_maxx, sp_miny, sp_maxy}
			idx_count += 1
			minx = min(minx, sp_minx); maxx = max(maxx, sp_maxx)
			miny = min(miny, sp_miny); maxy = max(maxy, sp_maxy)
		}
		if idx_count == 0 || maxx < minx || maxy < miny do continue
		minx = max(minx, 0); maxx = min(maxx, t.w - 1)
		miny = max(miny, 0); maxy = min(maxy, t.h - 1)
		// Bin the screen-bounded triangles into 32-pixel tiles.  Each pixel then sees
		// only its tile's short list instead of every triangle in the boolean.
		TS :: 32
		tw := (t.w + TS - 1) / TS
		th := (t.h + TS - 1) / TS
		tile_counts: [2048]int
		tile_start: [2049]int
		tile_items: [16384]int
		if tw * th > 2048 do continue
		for i in 0 ..< idx_count {
			si := idx[i]
			tx0 := max(si.x0 / TS, 0); tx1 := min(si.x1 / TS, tw - 1)
			ty0 := max(si.y0 / TS, 0); ty1 := min(si.y1 / TS, th - 1)
			for ty in ty0 ..= ty1 do for tx in tx0 ..= tx1 do tile_counts[ty * tw + tx] += 1
		}
		acc := 0
		for i in 0 ..< tw * th {
			tile_start[i] = acc
			acc += tile_counts[i]
		}
		tile_start[tw * th] = acc
		fillpos: [2048]int
		for i in 0 ..< idx_count {
			si := idx[i]
			tx0 := max(si.x0 / TS, 0); tx1 := min(si.x1 / TS, tw - 1)
			ty0 := max(si.y0 / TS, 0); ty1 := min(si.y1 / TS, th - 1)
			for ty in ty0 ..= ty1 do for tx in tx0 ..= tx1 {
				ti := ty * tw + tx
				if tile_start[ti] + fillpos[ti] < len(tile_items) {
					tile_items[tile_start[ti] + fillpos[ti]] = i
					fillpos[ti] += 1
				}
			}
		}
		step := 2 if t.w >= 640 else 1
		for y in miny ..= maxy {
			for x in minx ..= maxx {
				if step > 1 && (x - minx) % step != 0 do continue
				if step > 1 && (y - miny) % step != 0 do continue
				tile := (y / TS) * tw + x / TS
				if tile_counts[tile] == 0 do continue
				ray := scene.camera_ray(s.camera, (f32(x) + .5) / f32(t.w), (f32(y) + .5) / f32(t.h), f32(t.w) / f32(t.h))
				hits: [512]Csg_Hit = ---   // not cleared: only the first hn are read
				hn := 0
				for k in tile_start[tile] ..< tile_start[tile] + tile_counts[tile] {
					si := idx[tile_items[k]]
					tri := t.tris[si.tri]
					tt, uu, vv, ok := ray_triangle(ray.origin, ray.dir, tri.a, tri.b, tri.c)
					if !ok do continue
					if hn < len(hits) {
						hits[hn] = {tt, uu, vv, si.tri}
						hn += 1
					}
				}
				if hn == 0 do continue
				// insertion sort by distance
				for i in 1 ..< hn {
					h := hits[i]
					j := i
					for j > 0 && hits[j - 1].t > h.t {
						hits[j] = hits[j - 1]
						j -= 1
					}
					hits[j] = h
				}
				inside: [32]bool
				entered := false
				for hi in 0 ..< hn {
					node := t.tris[hits[hi].tri].node
					ci := -1
					for k in 0 ..< child_count do if child_ids[k] == node { ci = k; break }
					if ci < 0 do continue
					inside[ci] = !inside[ci]
					ok := true
					if kind == .Difference {
						ok = inside[0]
						for k in 1 ..< child_count do if inside[k] do ok = false
					} else {
						for k in 0 ..< child_count do if !inside[k] do ok = false
					}
					if ok && !entered {
						entered = true
						iw := 1 / max(hits[hi].t, 1e-6)
						tri := t.tris[hits[hi].tri]
						w0 := 1 - hits[hi].u - hits[hi].v
						c := tri.c0 * w0 + tri.c1 * hits[hi].u + tri.c2 * hits[hi].v
						owner := csg_cut_owner(s, tri.node)
						if owner != 0 {
							if first := csg_first_shape(s, owner); first != nil {
								point := ray.origin + ray.dir * hits[hi].t
								c = shade_node_lit(s, lights, first, -tri.normal, point)
							}
						}
						packed := maths.pack_rgb(c)
						for yy in y ..< min(y + step, t.h) {
							for xx in x ..< min(x + step, t.w) {
								i := yy * t.w + xx
								if iw > t.depth[i] {
									t.color[i] = packed
									t.depth[i] = iw
									if len(t.facing) > 0 do t.facing[i] = tri.normal
									t.ids[i] = tri.node
								}
							}
						}
					}
				}
			}
		}
	}
}

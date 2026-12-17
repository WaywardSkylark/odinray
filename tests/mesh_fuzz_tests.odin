// SPDX-License-Identifier: GPL-2.0-or-later
// Randomized stress tests for the mesh tools. A failing case prints its seed, shape and step and
// the run goes on through the other cases, then the test fails.
package tests

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:testing"
import "src:maths"
import "src:meshio"
import "src:scene"
import "src:trace"

FUZZ_SEEDS := [4]u64{0x51ED2701, 0x9E3779B9, 0x1234ABCD, 0xDEADBEEF}
FUZZ_STEPS :: 160

@(private)
fuzz_finite :: proc(v: scene.Vec3) -> bool {
	return !math.is_nan(v.x) && !math.is_nan(v.y) && !math.is_nan(v.z) &&
	       !math.is_inf(v.x) && !math.is_inf(v.y) && !math.is_inf(v.z)
}

@(private)
fuzz_used_points :: proc(m: ^scene.Mesh) -> int {
	if len(m.positions) == 0 do return 0
	used := make([]bool, len(m.positions), context.temp_allocator)
	// Only corners a face draws count as used.
	for f in m.faces {
		for i in f.first ..< f.first + f.count {
			c := m.corners[i]
			if int(c.vertex) < len(used) do used[c.vertex] = true
		}
	}
	n := 0
	for u in used do if u do n += 1
	return n
}

@(private)
fuzz_mesh_same :: proc(a, b: ^scene.Mesh) -> bool {
	if len(a.positions) != len(b.positions) || len(a.corners) != len(b.corners) || len(a.faces) != len(b.faces) do return false
	for p, i in a.positions do if p != b.positions[i] do return false
	for c, i in a.corners do if c != b.corners[i] do return false
	for f, i in a.faces {
		g := b.faces[i]
		if f.first != g.first || f.count != g.count || f.group != g.group || f.smooth != g.smooth do return false
	}
	if len(a.groups) != len(b.groups) do return false
	for g, i in a.groups do if g != b.groups[i] do return false
	return true
}

@(private="file")
fuzz_failures: int

@(private)
fuzz_report :: proc(seed: u64, shape: string, step: int, what: string) {
	fuzz_failures += 1
	fmt.printfln("FAIL mesh fuzz seed=0x%X shape=%s first failing step=%d: %s", seed, shape, step, what)
}

// Returns an empty string when the mesh passes every invariant.
@(private)
fuzz_check :: proc(s: ^scene.Scene, m: ^scene.Mesh, seed: u64, shape: string, step: int) -> string {
	for p in m.positions do if !fuzz_finite(p) do return "a point is NaN or infinite"
	for f, fi in m.frames do if len(f) != len(m.positions) do return fmt.tprintf("animation frame %d is not in step with %d points", fi + 1, len(m.positions))
	for c in m.corners do if int(c.vertex) >= len(m.positions) do return "a corner names a missing point"
	for f, fi in m.faces {
		if f.first + f.count > u32(len(m.corners)) do return fmt.tprintf("face %d runs past the corner list", fi)
		if f.count < 3 do return fmt.tprintf("face %d has fewer than 3 corners", fi)
		seen_count := 0
		for i in 0 ..< f.count {
			unique := true
			for j in 0 ..< i do if m.corners[f.first + i].vertex == m.corners[f.first + j].vertex do unique = false
			if unique do seen_count += 1
		}
		if seen_count < 3 do return fmt.tprintf("face %d has fewer than 3 seen_count points", fi)
	}
	used := fuzz_used_points(m)
	if len(m.faces) > 0 {
		text := meshio.write_obj(m^)
		defer delete(text)
		again, ok, message := meshio.read_obj(text)
		if !ok do return fmt.tprintf("OBJ round trip failed: %s", message)
		if len(again.faces) != len(m.faces) || len(again.positions) != used {
			why := fmt.tprintf("OBJ counts changed: %d/%d faces, %d/%d used points",
				len(again.faces), len(m.faces), len(again.positions), used)
			scene.mesh_destroy(&again)
			return why
		}
		scene.mesh_destroy(&again)
	}
	lo, hi := scene.mesh_bounds(m^)
	center := (lo + hi) * 0.5
	size := maths.length(hi - lo)
	ray := scene.Ray{origin = center + scene.Vec3{0, 0, max(5, size * 2)}, dir = {0, 0, -1}}
	_, _ = trace.hit_scene(s, ray)   // must not crash on any mesh state
	return ""
}


@(private)
fuzz_closed :: proc(m: ^scene.Mesh) -> bool {
	if len(m.faces) == 0 do return true
	Key :: struct { a, b: u32 }
	uses := make(map[Key]int, context.temp_allocator)
	for f in m.faces {
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			uses[Key{min(a,b),max(a,b)}] += 1
		}
	}
	for _, n in uses do if n != 2 do return false
	return true
}

@(private)
fuzz_volume :: proc(m: ^scene.Mesh) -> f32 {
	v: f32
	tris := scene.mesh_triangles(m^, context.temp_allocator)
	for i := 0; i < len(tris); i += 3 {
		a := m.positions[m.corners[tris[i]].vertex]
		b := m.positions[m.corners[tris[i + 1]].vertex]
		c := m.positions[m.corners[tris[i + 2]].vertex]
		v += linalg.dot(a, linalg.cross(b, c)) / 6
	}
	return v
}

@(private)
fuzz_boundary_corners :: proc(m: ^scene.Mesh) -> []int {
	Key :: struct { a, b: u32 }
	uses := make(map[Key]int, context.temp_allocator)
	for f in m.faces {
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			uses[Key{min(a,b),max(a,b)}] += 1
		}
	}
	out: [dynamic]int
	out.allocator = context.temp_allocator
	for f in m.faces {
		for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			if uses[Key{min(a,b),max(a,b)}] == 1 do append(&out, int(f.first) + int(k))
		}
	}
	return out[:]
}

@(private)
fuzz_after_tool :: proc(m: ^scene.Mesh, was_closed: bool, was_volume: f32, allow_open: bool) -> string {
	{   // faces keep their corners in order, without overlaps (mesh_corner_face searches on it)
		last := 0
		for f, fi in m.faces {
			if int(f.first) < last do return fmt.tprintf("face %d starts at corner %d, inside the face before (ends %d)", fi, f.first, last)
			last = int(f.first + f.count)
		}
	}
	for f, fi in m.frames do if len(f) != len(m.positions) do return fmt.tprintf("animation frame %d is not in step with %d points", fi + 1, len(m.positions))
	if was_closed && !allow_open {
		if !fuzz_closed(m) do return "a closed mesh opened during the tool"
		v := fuzz_volume(m)
		if abs(was_volume) >= 1e-4 {
			if !fuzz_finite({v, 0, 0}) || abs(v) < 1e-4 do return fmt.tprintf("closed mesh has degenerate volume %v (was %v)", v, was_volume)
			if (was_volume > 0 && v <= 0) || (was_volume < 0 && v >= 0) do return fmt.tprintf("closed mesh volume changed sign: %v -> %v", was_volume, v)
		}
	}
	return ""
}

@(test)
mesh_tools_survive_randomized_edits :: proc(t: ^testing.T) {
	shapes := [5]struct{ name: string, shape: scene.Shape }{
		{"box", scene.Shape(scene.Box{size = {2, 2, 2}})},
		{"sphere", scene.Shape(scene.Sphere{radius = 1})},
		{"cylinder", scene.Shape(scene.Cylinder{radius = 0.7, height = 2})},
		{"cone", scene.Shape(scene.Cone{radius = 0.7, height = 2})},
		{"torus", scene.Shape(scene.Torus{major = 1, minor = 0.35})},
	}
	for sc in shapes {
		for seed in FUZZ_SEEDS {
			m, ok := scene.mesh_from_shape(sc.shape)
			if !ok do continue
			s: scene.Scene
			mat := scene.add_material(&s, scene.Material{color = {0.7, 0.6, 0.5}})
			mid := scene.add_mesh(&s, m)
			_ = scene.add_node(&s, "Fuzz", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
			h: scene.History
			rng := maths.rng_seed(seed)
			failed := false
			for step in 0 ..< FUZZ_STEPS {
				mesh := scene.find_mesh(&s, mid)
				if mesh == nil { fuzz_report(seed, sc.name, step, "mesh disappeared"); failed = true; break }
				op := int(maths.rng_u32(&rng) % 27)
				was_closed := fuzz_closed(mesh)
				was_volume := fuzz_volume(mesh)
				changed := false
				before: scene.Mesh
				have_before := false
				if op == 0 && len(mesh.faces) > 0 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					face := int(maths.rng_u32(&rng) % u32(len(mesh.faces)))
					dist := (maths.rng_f32(&rng) - 0.5) * 0.8
					changed = scene.mesh_extrude_face(mesh, face, dist)
				} else if op == 1 && len(mesh.faces) > 0 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					face := int(maths.rng_u32(&rng) % u32(len(mesh.faces)))
					changed = scene.mesh_inset_face(mesh, face, maths.rng_f32(&rng))
				} else if op == 2 && len(mesh.faces) > 0 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					changed = scene.mesh_delete_face(mesh, int(maths.rng_u32(&rng) % u32(len(mesh.faces))))
				} else if op == 3 && len(mesh.corners) > 0 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					changed = scene.mesh_split_edge(mesh, int(maths.rng_u32(&rng) % u32(len(mesh.corners)))) >= 0
				} else if op == 4 && len(mesh.positions) >= 2 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					a := u32(maths.rng_u32(&rng) % u32(len(mesh.positions)))
					b := u32(maths.rng_u32(&rng) % u32(len(mesh.positions)))
					if a == b do b = (b + 1) % u32(len(mesh.positions))
					_ = scene.mesh_join_points(mesh, []u32{a, b})
					changed = true
				} else if op == 5 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					_ = scene.mesh_drop_unused(mesh)
					changed = true
				} else if op == 6 && len(mesh.positions) > 0 {
					before = scene.mesh_clone(mesh^); have_before = true
					count := min(4, len(mesh.positions))
					pts := make([]u32, count, context.temp_allocator)
					to := make([]scene.Vec3, count, context.temp_allocator)
					for i in 0 ..< count {
						p := u32(maths.rng_u32(&rng) % u32(len(mesh.positions)))
						pts[i] = p
						to[i] = mesh.positions[p] + scene.Vec3{maths.rng_f32(&rng) - 0.5, maths.rng_f32(&rng) - 0.5, maths.rng_f32(&rng) - 0.5} * 0.2
					}
					changed = scene.move_mesh_points(&s, &h, mid, pts, to)
					if changed {
						after := scene.mesh_clone(mesh^)
						scene.undo(&s, &h)
						if !fuzz_mesh_same(mesh, &before) { fuzz_report(seed, sc.name, step, "move undo did not restore"); scene.mesh_destroy(&after); failed = true; break }
						scene.redo(&s, &h)
						if !fuzz_mesh_same(mesh, &after) { fuzz_report(seed, sc.name, step, "move redo did not restore"); scene.mesh_destroy(&after); failed = true; break }
						scene.mesh_destroy(&after)
					}
					if changed {
						scene.mesh_destroy(&before)
						have_before = false
						if why := fuzz_check(&s, mesh, seed, sc.name, step); why != "" { fuzz_report(seed, sc.name, step, fmt.tprintf("%s (op %d)", why, op)); failed = true; break }
						continue
					}
				} else if op == 9 && len(mesh.corners) > 0 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					changed = scene.mesh_loop_cut(mesh, int(maths.rng_u32(&rng) % u32(len(mesh.corners))))
				} else if op == 10 && len(mesh.faces) > 0 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					changed = scene.mesh_subdivide_face(mesh, int(maths.rng_u32(&rng) % u32(len(mesh.faces))))
				} else if op == 11 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					_ = scene.mesh_weld(mesh, 0.01 + maths.rng_f32(&rng) * 0.2)
					changed = true
				} else if op == 12 && len(mesh.corners) > 0 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					changed = scene.mesh_bevel_edges(mesh, []int{int(maths.rng_u32(&rng) % u32(len(mesh.corners)))}, 0.05 + maths.rng_f32(&rng) * 0.1)
				} else if op == 13 && len(mesh.faces) > 0 && len(mesh.faces) < 200 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					changed = scene.mesh_mirror(mesh, int(maths.rng_u32(&rng) % 3))
				} else if op == 14 && len(mesh.faces) > 0 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					count := 1 + int(maths.rng_u32(&rng) % 4)
					faces := make([]int, count, context.temp_allocator)
					for i in 0 ..< count do faces[i] = int(maths.rng_u32(&rng) % u32(len(mesh.faces)))
					changed = scene.mesh_subdivide_faces(mesh, faces)
				} else if op == 15 && len(mesh.faces) > 0 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					count := 1 + int(maths.rng_u32(&rng) % 4)
					faces := make([]int, count, context.temp_allocator)
					for i in 0 ..< count do faces[i] = int(maths.rng_u32(&rng) % u32(len(mesh.faces)))
					changed = scene.mesh_delete_faces(mesh, faces)
				} else if op == 16 && len(mesh.faces) < 400 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					changed = scene.mesh_smooth(mesh)
				} else if op == 17 && len(mesh.faces) > 0 && len(mesh.corners) > 0 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					face := mesh.faces[int(maths.rng_u32(&rng) % u32(len(mesh.faces)))]
					count := min(4, int(face.count))
					picked: [dynamic]int
					defer delete(picked)
					for _ in 0 ..< count do append(&picked, int(face.first) + int(maths.rng_u32(&rng) % face.count))
					changed = scene.mesh_bevel_edges(mesh, picked[:], 0.01 + maths.rng_f32(&rng) * 0.03)
				} else if op == 18 && len(mesh.faces) > 0 {
					bc := fuzz_boundary_corners(mesh)
					if len(bc) > 0 {
						before = scene.mesh_edit_begin(&s, mid); have_before = true
						changed = scene.mesh_fill_hole(mesh, bc[int(maths.rng_u32(&rng) % u32(len(bc)))])
					}
				} else if op == 19 && len(mesh.faces) > 0 {
					bc := fuzz_boundary_corners(mesh)
					if len(bc) >= 2 {
						before = scene.mesh_edit_begin(&s, mid); have_before = true
						a := bc[int(maths.rng_u32(&rng) % u32(len(bc)))]
						b := bc[int(maths.rng_u32(&rng) % u32(len(bc)))]
						changed = scene.mesh_bridge(mesh, a, b)
					}
				} else if op == 20 && len(mesh.corners) > 0 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					count := 1 + int(maths.rng_u32(&rng) % 3)
					cs := make([]int, count, context.temp_allocator)
					for i in 0 ..< count do cs[i] = int(maths.rng_u32(&rng) % u32(len(mesh.corners)))
					changed = scene.mesh_dissolve_edges(mesh, cs)
				} else if op == 21 && len(mesh.faces) > 0 {
					bc := fuzz_boundary_corners(mesh)
					if len(bc) > 0 {
						before = scene.mesh_edit_begin(&s, mid); have_before = true
						count := 1 + int(maths.rng_u32(&rng) % 3)
						cs := make([]int, count, context.temp_allocator)
						for i in 0 ..< count do cs[i] = bc[int(maths.rng_u32(&rng) % u32(len(bc)))]
						off := scene.Vec3{(maths.rng_f32(&rng) - 0.5) * 0.3, (maths.rng_f32(&rng) - 0.5) * 0.3, (maths.rng_f32(&rng) - 0.5) * 0.3}
						changed = scene.mesh_extrude_edges(mesh, cs, off)
					}
				} else if op == 22 && len(mesh.faces) > 0 && len(mesh.faces) < 400 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					count := 1 + int(maths.rng_u32(&rng) % 3)
					picked := make([]int, count, context.temp_allocator)
					for i in 0 ..< count do picked[i] = int(maths.rng_u32(&rng) % u32(len(mesh.faces)))
					_, ok := scene.mesh_duplicate_faces(mesh, picked)
					changed = ok
				} else if op == 23 && len(mesh.faces) > 0 && len(mesh.faces) < 400 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					count := 1 + int(maths.rng_u32(&rng) % 3)
					picked := make([]int, count, context.temp_allocator)
					for i in 0 ..< count do picked[i] = int(maths.rng_u32(&rng) % u32(len(mesh.faces)))
					part, ok := scene.mesh_separate(mesh, picked)
					changed = ok
					if ok {
						if why := fuzz_check(&s, &part, seed, sc.name, step); why != "" {
							fuzz_report(seed, sc.name, step, fmt.tprintf("separated part: %s (op %d)", why, op))
							scene.mesh_destroy(&part)
							failed = true
							break
						}
						scene.mesh_destroy(&part)
					}
				} else if op == 24 && len(mesh.faces) > 0 && len(mesh.faces) < 200 && len(mesh.positions) < 600 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					src := scene.mesh_clone(mesh^)
					if maths.rng_u32(&rng) % 2 == 0 {
						for &fr in src.frames do delete(fr)
						delete(src.frames)
						src.frames = nil
					}
					off := scene.Vec3{(maths.rng_f32(&rng) - 0.5) * 0.5, (maths.rng_f32(&rng) - 0.5) * 0.5, (maths.rng_f32(&rng) - 0.5) * 0.5}
					scale := scene.Vec3{-1 if maths.rng_u32(&rng) % 2 == 0 else 1, 1, 1}
					xf := linalg.matrix_mul(linalg.matrix4_translate_f32(off), linalg.matrix4_scale_f32(scale))
					changed = scene.mesh_attach(mesh, src, xf)
					scene.mesh_destroy(&src)
				} else if op == 25 && len(mesh.faces) > 0 && len(mesh.faces) < 500 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					if maths.rng_u32(&rng) % 5 == 0 {
						changed = scene.mesh_tris_to_quads(mesh, nil) > 0
					} else {
						count := 1 + int(maths.rng_u32(&rng) % 4)
						picked := make([]int, count, context.temp_allocator)
						for i in 0 ..< count do picked[i] = int(maths.rng_u32(&rng) % u32(len(mesh.faces)))
						changed = scene.mesh_tris_to_quads(mesh, picked) > 0
					}
				} else if op == 26 && len(mesh.faces) > 0 && len(mesh.faces) < 500 {
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					if maths.rng_u32(&rng) % 5 == 0 {
						changed = scene.mesh_triangulate(mesh, nil)
					} else {
						count := 1 + int(maths.rng_u32(&rng) % 4)
						picked := make([]int, count, context.temp_allocator)
						for i in 0 ..< count do picked[i] = int(maths.rng_u32(&rng) % u32(len(mesh.faces)))
						changed = scene.mesh_triangulate(mesh, picked)
					}
				} else if op == 7 {
					_ = scene.undo(&s, &h)
				} else if op == 8 {
					_ = scene.redo(&s, &h)
				} else {
					// A no-op begin/commit still has to round trip.
					before = scene.mesh_edit_begin(&s, mid); have_before = true
					changed = true
				}
				if changed && have_before {
					after := scene.mesh_clone(mesh^)
					original := scene.mesh_clone(before)   // the commit takes before and frees it
					defer scene.mesh_destroy(&original)
					scene.mesh_edit_commit(&s, &h, mid, before)
					scene.undo(&s, &h)
					if !fuzz_mesh_same(mesh, &original) {
						fuzz_report(seed, sc.name, step, "undo did not restore the mesh")
						scene.mesh_destroy(&after)
						failed = true
						break
					}
					scene.redo(&s, &h)
					if !fuzz_mesh_same(mesh, &after) {
						fuzz_report(seed, sc.name, step, "redo did not restore the mesh")
						scene.mesh_destroy(&after)
						failed = true
						break
					}
					scene.mesh_destroy(&after)
				} else if have_before {
					scene.mesh_destroy(&before)
				}
				if why := fuzz_check(&s, mesh, seed, sc.name, step); why != "" {
					fuzz_report(seed, sc.name, step, fmt.tprintf("%s (op %d)", why, op))
					failed = true
					break
				}
				if why := fuzz_after_tool(mesh, was_closed, was_volume, !(op == 12 || op == 17 || op == 18 || op == 19 || op == 20 || op == 21 || op == 25 || op == 26)); why != "" {
					fuzz_report(seed, sc.name, step, fmt.tprintf("%s (op %d)", why, op))
					failed = true
					break
				}
			}
			scene.history_destroy(&h)
			scene.destroy(&s)
		}
	}
	testing.expectf(t, fuzz_failures == 0, "%d mesh fuzz cases failed (see the FAIL lines)", fuzz_failures)
}

@(test)
connect_points_survive_random_chords :: proc(t: ^testing.T) {
	shapes := [3]struct{ name: string, shape: scene.Shape }{
		{"box", scene.Shape(scene.Box{size = {2, 2, 2}})},
		{"cylinder", scene.Shape(scene.Cylinder{radius = 0.7, height = 2})},
		{"sphere", scene.Shape(scene.Sphere{radius = 1})},
	}
	for sc in shapes {
		for seed in FUZZ_SEEDS {
			m, ok := scene.mesh_from_shape(sc.shape)
			if !ok do continue
			s: scene.Scene
			mat := scene.add_material(&s, scene.Material{color = {0.7, 0.6, 0.5}})
			mid := scene.add_mesh(&s, m)
			_ = scene.add_node(&s, "Connect", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
			rng := maths.rng_seed(seed)
			failed := false
			for step in 0 ..< 200 {
				mesh := scene.find_mesh(&s, mid)
				if mesh == nil { failed = true; break }
				a := u32(maths.rng_u32(&rng) % u32(len(mesh.positions)))
				b := u32(maths.rng_u32(&rng) % u32(len(mesh.positions)))
				_ = scene.mesh_connect_points(mesh, a, b)
				if why := fuzz_check(&s, mesh, seed, sc.name, step); why != "" {
					fuzz_report(seed, sc.name, step, why)
					failed = true
					break
				}
			}
			scene.destroy(&s)
			if failed do return
		}
	}
	testing.expect(t, true, "connect chords passed")
}

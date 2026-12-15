// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:scene"

@(private)
FRAME_SHIFT :: scene.Vec3{1, 0, 0}

@(private)
frame_shift_add :: proc(m: ^scene.Mesh) {
	for k in 1 ..= 2 {
		f: [dynamic]scene.Vec3
		for p in m.positions do append(&f, p + FRAME_SHIFT * f32(k))
		append(&m.frames, f)
	}
}

@(private)
frame_shift_ok :: proc(m: ^scene.Mesh) -> (bool, string) {
	if len(m.frames) != 2 do return false, "expected two animation frames"
	for k in 1 ..= 2 {
		f := m.frames[k - 1]
		if len(f) != len(m.positions) do return false, "frame length differs from points"
		for p, i in m.positions {
			want := p + FRAME_SHIFT * f32(k)
			if linalg.length(f[i] - want) > 1e-4 do return false, "frame is not frame 0 moved by the shift"
		}
	}
	return true, ""
}

@(private)
frame_two_quads :: proc() -> scene.Mesh {
	m: scene.Mesh
	append(&m.positions, {-1,0,-1}, {0,0,-1}, {0,0,0}, {-1,0,0}, {1,0,0}, {2,0,0}, {2,0,1}, {1,0,1})
	_ = scene.mesh_add_face(&m, {0,1,2,3})
	_ = scene.mesh_add_face(&m, {4,5,6,7})
	return m
}

@(private)
frame_weld_mesh :: proc() -> scene.Mesh {
	m: scene.Mesh
	append(&m.positions, {0,0,0}, {1,0,0}, {1,0,1}, {0,0,1}, {1,0,0}, {2,0,0}, {2,0,1}, {1,0,1})
	_ = scene.mesh_add_face(&m, {0,1,2,3})
	_ = scene.mesh_add_face(&m, {4,5,6,7})
	return m
}

@(private)
frame_grid_2x2 :: proc() -> scene.Mesh {
	m: scene.Mesh
	for z in 0 ..< 3 do for x in 0 ..< 3 do append(&m.positions, {f32(x), 0, f32(z)})
	for z in 0 ..< 2 do for x in 0 ..< 2 {
		a := u32(z * 3 + x); b := a + 1; c := a + 4; d := a + 3
		_ = scene.mesh_add_face(&m, {a, d, c, b})
	}
	return m
}

@(private)
frame_tri_grid :: proc() -> scene.Mesh {
	m: scene.Mesh
	append(&m.positions, {0,0,0}, {1,0,0}, {1,0,1}, {0,0,1})
	_ = scene.mesh_add_face(&m, {0,3,2})
	_ = scene.mesh_add_face(&m, {0,2,1})
	return m
}

@(private)
frame_open_box :: proc() -> scene.Mesh {
	m := scene.mesh_box({2, 2, 2})
	for f, fi in m.faces {
		all := true
		for k in 0 ..< f.count do if m.positions[m.corners[f.first + k].vertex].x < 0.99 do all = false
		if all {
			_ = scene.mesh_delete_face(&m, fi)
			break
		}
	}
	return m
}

@(private)
frame_open_box_corner :: proc(m: ^scene.Mesh) -> int {
	Key :: struct { a, b: u32 }
	uses := make(map[Key]int, context.temp_allocator)
	for f in m.faces do for k in 0 ..< f.count {
		a := m.corners[f.first + k].vertex; b := m.corners[f.first + (k + 1) % f.count].vertex
		uses[Key{min(a,b),max(a,b)}] += 1
	}
	for f in m.faces do for k in 0 ..< f.count {
		a := m.corners[f.first + k].vertex; b := m.corners[f.first + (k + 1) % f.count].vertex
		if uses[Key{min(a,b),max(a,b)}] == 1 do return int(f.first) + int(k)
	}
	return -1
}

@(private)
frame_tool_base :: proc(tool: string) -> scene.Mesh {
	switch tool {
	case "extrude_edges", "fill_hole": return frame_open_box()
	case "extrude_edges_quad", "bridge": return frame_two_quads()
	case "weld": return frame_weld_mesh()
	case "smooth_open": return frame_grid_2x2()
	case "tris_to_quads": return frame_tri_grid()
	case "drop_unused":
		m := scene.mesh_box({2, 2, 2})
		append(&m.positions, {9, 9, 9})
		return m
	case: return scene.mesh_box({2, 2, 2})
	}
}

@(private)
frame_tool_run :: proc(tool: string, m: ^scene.Mesh) -> bool {
	switch tool {
	case "extrude": return scene.mesh_extrude_face(m, 0, 0.1)
	case "inset": return scene.mesh_inset_face(m, 0, 0.2)
	case "delete_face": return scene.mesh_delete_face(m, 0)
	case "delete_faces": return scene.mesh_delete_faces(m, {0, 1})
	case "flip": return scene.mesh_flip_face(m, 0)
	case "subdivide_face": return scene.mesh_subdivide_face(m, 0)
	case "subdivide_faces": return scene.mesh_subdivide_faces(m, {0, 1})
	case "smooth": return scene.mesh_smooth(m)
	case "smooth_open": return scene.mesh_smooth(m)
	case "split_edge": return scene.mesh_split_edge(m, 0) >= 0
	case "split_edges": return scene.mesh_split_edges(m, {0, 1})
	case "loop_cut": return scene.mesh_loop_cut(m, 0)
	case "bevel": return scene.mesh_bevel_edges(m, {0}, 0.15)
	case "bevel_touch":
		top := -1
		for f, fi in m.faces {
			all := true
			for k in 0 ..< f.count do if m.positions[m.corners[f.first + k].vertex].y < 0.99 do all = false
			if all do top = fi
		}
		if top < 0 do return false
		f := m.faces[top]
		cs := [4]int{int(f.first), int(f.first) + 1, int(f.first) + 2, int(f.first) + 3}
		return scene.mesh_bevel_edges(m, cs[:], 0.25)
	case "weld": return scene.mesh_weld(m, 0.01) > 0
	case "join": _ = scene.mesh_join_points(m, {0, 1}); return true
	case "connect":
		f := m.faces[0]
		return scene.mesh_connect_points(m, m.corners[f.first].vertex, m.corners[f.first + 2].vertex)
	case "mirror_y": return scene.mesh_mirror(m, 1)
	case "mirror_z": return scene.mesh_mirror(m, 2)
	case "fill_hole":
		c := frame_open_box_corner(m)
		return c >= 0 && scene.mesh_fill_hole(m, c)
	case "bridge":
		// two separate quads: corner 0 and corner 4 are boundary edges of two loops
		return scene.mesh_bridge(m, 0, 4)
	case "dissolve": return scene.mesh_dissolve_edges(m, {0})
	case "extrude_edges":
		Key :: struct { a, b: u32 }
		uses := make(map[Key]int, context.temp_allocator)
		for f in m.faces do for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex; b := m.corners[f.first + (k + 1) % f.count].vertex
			uses[Key{min(a,b),max(a,b)}] += 1
		}
		cs: [dynamic]int
		defer delete(cs)
		for f in m.faces do for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex; b := m.corners[f.first + (k + 1) % f.count].vertex
			if uses[Key{min(a,b),max(a,b)}] == 1 do append(&cs, int(f.first) + int(k))
		}
		return len(cs) > 0 && scene.mesh_extrude_edges(m, cs[:], {0, 1, 0})
	case "extrude_edges_quad":
		return scene.mesh_extrude_edges(m, {0, 1}, {0, 1, 0})
	case "duplicate":
		_, ok := scene.mesh_duplicate_faces(m, {0})
		return ok
	case "attach":
		src := scene.mesh_clone(m^)
		ok := scene.mesh_attach(m, src, linalg.matrix4_translate_f32({2, 0, 0}))
		scene.mesh_destroy(&src)
		return ok
	case "tris_to_quads": return scene.mesh_tris_to_quads(m, nil) > 0
	case "triangulate": return scene.mesh_triangulate(m, nil)
	case "drop_unused": _ = scene.mesh_drop_unused(m); return true
	}
	return false
}

@(test)
frames_shift_along_x_with_every_tool :: proc(t: ^testing.T) {
	// Mirror x=0 reflects across a plane normal to the shift, so moving frames along x is not
	// preserved by that reflection; the mirror axes parallel to the shift are covered here.
	tools := []string{
		"extrude", "inset", "delete_face", "delete_faces", "flip",
		"subdivide_face", "subdivide_faces", "smooth", "split_edge", "split_edges",
		"smooth_open", "loop_cut", "bevel", "bevel_touch", "weld", "join", "connect",
		"mirror_y", "mirror_z", "fill_hole", "bridge", "dissolve", "extrude_edges",
		"extrude_edges_quad", "duplicate", "attach", "tris_to_quads", "triangulate",
		"drop_unused",
	}
	for tool in tools {
		m := frame_tool_base(tool)
		frame_shift_add(&m)
		ok := frame_tool_run(tool, &m)
		testing.expectf(t, ok, "%s: tool should succeed", tool)
		good, why := frame_shift_ok(&m)
		if !good && tool == "attach" {

		}
		testing.expectf(t, good, "%s: %s", tool, why)
		scene.mesh_destroy(&m)
	}
}

@(test)
frames_shift_with_separate_and_clone :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	frame_shift_add(&m)
	part, ok := scene.mesh_separate(&m, {0, 1})
	testing.expect(t, ok, "separate succeeds")
	if ok {
		good, why := frame_shift_ok(&part)
		testing.expectf(t, good, "part: %s", why)
		scene.mesh_destroy(&part)
	}
	good, why := frame_shift_ok(&m)
	testing.expectf(t, good, "remaining mesh: %s", why)

	c := scene.mesh_clone(m)
	good, why = frame_shift_ok(&c)
	testing.expectf(t, good, "clone: %s", why)
	scene.mesh_destroy(&c)
	scene.mesh_destroy(&m)
}

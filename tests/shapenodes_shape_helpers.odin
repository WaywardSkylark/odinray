// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "core:math"
import "core:strings"
import "core:strconv"
import "core:fmt"
import "src:shapenodes"

shape_test_empty_points :: proc() -> []shapenodes.Point3 {
	buf := make([]shapenodes.Point3, 1)
	return buf[:0]
}

shape_test_empty_faces :: proc() -> []shapenodes.Face {
	buf := make([]shapenodes.Face, 1)
	return buf[:0]
}

// ---------------------------------------------------------------------------
// Shape test helpers: node inputs, geometry checks and a small OBJ reader.

shape_defaults :: proc(kind: string, allocator := context.allocator) -> (inputs: []shapenodes.Value, ok: bool) {
	entry := shapenodes.get_node_type(kind)
	if entry == nil do return nil, false
	inputs = make([]shapenodes.Value, len(entry.inputs), allocator)
	for port, i in entry.inputs {
		inputs[i] = port.default
	}
	return inputs, true
}

shape_set_num :: proc(inputs: []shapenodes.Value, kind, port_name: string, v: f64) -> bool {
	entry := shapenodes.get_node_type(kind)
	if entry == nil do return false
	for port, i in entry.inputs {
		if port.name == port_name {
			inputs[i] = shapenodes.value_number(v)
			return true
		}
	}
	return false
}

shape_set_shape :: proc(inputs: []shapenodes.Value, kind, port_name: string, shape: shapenodes.Shape) -> bool {
	entry := shapenodes.get_node_type(kind)
	if entry == nil do return false
	for port, i in entry.inputs {
		if port.name == port_name {
			inputs[i] = shapenodes.value_shape_take(shape.points, shape.faces)
			return true
		}
	}
	return false
}

// Compute a shape node with defaults, then override numeric input ports or the shape input.
// Text overrides set node parameters (Bend's formula); numeric overrides set both the
// node parameter map (harmless) and the matching input port.
shape_compute_vals :: proc(
	t: ^testing.T, kind: string,
	overrides: []TParam = nil,
	shape_inputs: []shapenodes.Shape = nil,
	time := 0.0,
) -> shapenodes.Value {
	node, entry := make_test_node(kind)
	defer delete(node.params)
	if entry == nil {
		testing.expectf(t, false, "unknown shape node kind %q", kind)
		return {}
	}
	eff, _ := shape_defaults(kind)
	defer delete(eff)
	if len(shape_inputs) > 0 {
		si := 0
		for port, i in entry.inputs {
			if port.type == .Shape && si < len(shape_inputs) {
				eff[i] = shapenodes.value_shape_take(shape_inputs[si].points, shape_inputs[si].faces)
				si += 1
			}
		}
	}
	for p in overrides {
		if p.is_text {
			test_node_set_text(&node, p.name, p.text)
		} else {
			test_node_set_number(&node, p.name, p.num)
			for port, i in entry.inputs {
				if port.name == p.name do eff[i] = shapenodes.value_number(p.num)
			}
		}
	}
	err: shapenodes.Error
	v, cok := entry.compute(eff[:], &node, shapenodes.Compute_Context{time = time}, &err)
	testing.expectf(t, cok, "%s compute failed: %s", kind, shapenodes.err_text(&err))
	return v
}

shape_compute_ok :: proc(t: ^testing.T, kind: string, overrides: []TParam = nil, shape_inputs: []shapenodes.Shape = nil, time := 0.0) -> shapenodes.Shape {
	v := shape_compute_vals(t, kind, overrides, shape_inputs, time)
	testing.expectf(t, v.kind == .Shape, "%s returned kind %v, want shape", kind, v.kind)
	if v.kind != .Shape {
		shapenodes.value_destroy(&v)
		return {}
	}
	out := shapenodes.shape_clone(v.shape)
	shapenodes.value_destroy(&v)
	return out
}

shape_points_close :: proc(a, b: shapenodes.Point3, eps := 1e-12) -> bool {
	return math.abs(a.x - b.x) <= eps && math.abs(a.y - b.y) <= eps && math.abs(a.z - b.z) <= eps
}

shape_points_equal :: proc(a: []shapenodes.Point3, b: []shapenodes.Point3) -> bool {
	if len(a) != len(b) do return false
	for i in 0..<len(a) {
		if a[i].x != b[i].x || a[i].y != b[i].y || a[i].z != b[i].z do return false
	}
	return true
}

shape_faces_equal :: proc(a: []shapenodes.Face, b: []shapenodes.Face) -> bool {
	if len(a) != len(b) do return false
	for i in 0..<len(a) {
		if a[i].count != b[i].count do return false
		for c in 0..<a[i].count {
			if a[i].corner[c] != b[i].corner[c] || a[i].uv[c] != b[i].uv[c] do return false
		}
	}
	return true
}

shape_all_finite :: proc(s: shapenodes.Shape) -> bool {
	for p in s.points {
		if !finite_f64(p.x) || !finite_f64(p.y) || !finite_f64(p.z) do return false
	}
	return true
}

shape_centroid :: proc(s: shapenodes.Shape) -> shapenodes.Point3 {
	if len(s.points) == 0 do return {}
	x, y, z: f64
	for p in s.points {
		x += p.x
		y += p.y
		z += p.z
	}
	n := f64(len(s.points))
	return shapenodes.Point3{x / n, y / n, z / n}
}

shape_tri_normal :: proc(p0, p1, p2: shapenodes.Point3) -> shapenodes.Point3 {
	ux, uy, uz := p1.x - p0.x, p1.y - p0.y, p1.z - p0.z
	vx, vy, vz := p2.x - p0.x, p2.y - p0.y, p2.z - p0.z
	return shapenodes.Point3{uy*vz - uz*vy, uz*vx - ux*vz, ux*vy - uy*vx}
}

shape_signed_volume :: proc(s: shapenodes.Shape) -> f64 {
	total: f64 = 0
	for f in s.faces {
		if f.count != 3 && f.count != 4 do continue
		p0 := s.points[f.corner[0]]
		p1 := s.points[f.corner[1]]
		p2 := s.points[f.corner[2]]
		n := shape_tri_normal(p0, p1, p2)
		total += (p0.x*n.x + p0.y*n.y + p0.z*n.z) / 6.0
		if f.count == 4 {
			p3 := s.points[f.corner[3]]
			n2 := shape_tri_normal(p0, p2, p3)
			total += (p0.x*n2.x + p0.y*n2.y + p0.z*n2.z) / 6.0
		}
	}
	return total
}

shape_normals_outward :: proc(s: shapenodes.Shape, label: string) -> bool {
	c := shape_centroid(s)
	bad := 0
	for f in s.faces {
		if f.count != 3 && f.count != 4 do continue
		p0 := s.points[f.corner[0]]
		p1 := s.points[f.corner[1]]
		p2 := s.points[f.corner[2]]
		n := shape_tri_normal(p0, p1, p2)
		fx := (p0.x + p1.x + p2.x) / 3.0
		fy := (p0.y + p1.y + p2.y) / 3.0
		fz := (p0.z + p1.z + p2.z) / 3.0
		dx, dy, dz := fx - c.x, fy - c.y, fz - c.z
		if n.x*dx + n.y*dy + n.z*dz <= 0 do bad += 1
	}
	return bad == 0
}

// Check that every face is valid, every directed edge appears exactly once, its reverse
// appears exactly once, and (when requested) the closed surface has Euler characteristic 2.
shape_check_closed :: proc(t: ^testing.T, s: shapenodes.Shape, label: string, expect_euler := true) {
	npts := len(s.points)
	testing.expectf(t, npts > 0 && len(s.faces) > 0, "%s is non-empty", label)
	seen := make(map[u64]int)
	defer delete(seen)
	bad_face := 0
	bad_corner := 0
	repeat_corner := 0
	for f in s.faces {
		if f.count != 3 && f.count != 4 {
			bad_face += 1
			continue
		}
		for c in 0..<f.count {
			ci := f.corner[c]
			if ci < 0 || ci >= npts do bad_corner += 1
			for d in 0..<c {
				if f.corner[d] == ci do repeat_corner += 1
			}
		}
		for c in 0..<f.count {
			a := f.corner[c]
			b := f.corner[(c + 1) % f.count]
			if a < 0 || a >= npts || b < 0 || b >= npts do continue
			key := (u64(u32(a)) << 32) | u64(u32(b))
			prev, _ := seen[key]
			seen[key] = prev + 1
		}
	}
	testing.expectf(t, bad_face == 0, "%s has only 3 or 4 corner faces: %d bad", label, bad_face)
	testing.expectf(t, bad_corner == 0, "%s has all corners in range: %d bad", label, bad_corner)
	testing.expectf(t, repeat_corner == 0, "%s faces have no repeated corners: %d bad", label, repeat_corner)

	bad_forward := 0
	bad_reverse := 0
	for key, count in seen {
		if count != 1 do bad_forward += 1
		a := u32(key >> 32)
		b := u32(key & 0xffffffff)
		rev := (u64(b) << 32) | u64(a)
		rc, has := seen[rev]
		if !has || rc != 1 do bad_reverse += 1
	}
	testing.expectf(t, bad_forward == 0, "%s every directed edge appears exactly once: %d bad", label, bad_forward)
	testing.expectf(t, bad_reverse == 0, "%s every reverse edge appears exactly once: %d bad", label, bad_reverse)
	directed := len(seen)
	testing.expectf(t, directed % 2 == 0, "%s directed edge count is even: %d", label, directed)
	edges := directed / 2
	if expect_euler {
		euler := npts - edges + len(s.faces)
		testing.expectf(t, euler == 2, "%s closed Euler V-E+F=2: %d-%d+%d=%d", label, npts, edges, len(s.faces), euler)
	}
}

// ---------------------------------------------------------------------------
// Small OBJ reader used to prove exported files round-trip.

obj_trim :: proc(s: string) -> string {
	start := 0
	end := len(s)
	for start < end && (s[start] == ' ' || s[start] == '\t' || s[start] == '\r') do start += 1
	for end > start && (s[end-1] == ' ' || s[end-1] == '\t' || s[end-1] == '\r') do end -= 1
	return s[start:end]
}

obj_next_token :: proc(s: string, pos: ^int) -> string {
	for pos^ < len(s) && (s[pos^] == ' ' || s[pos^] == '\t') do pos^ += 1
	start := pos^
	for pos^ < len(s) && s[pos^] != ' ' && s[pos^] != '\t' do pos^ += 1
	return s[start:pos^]
}

obj_parse_positive_int :: proc(tok: string) -> (int, bool) {
	if len(tok) == 0 do return 0, false
	v := 0
	for i in 0..<len(tok) {
		c := tok[i]
		if c < '0' || c > '9' do return 0, false
		v = v*10 + int(c - '0')
		if v > 100000000 do return 0, false
	}
	return v, true
}

// Parses plain Wavefront OBJ text: comments, v x y z and vt u v lines, and f lines with 3 or 4
// corners p/t, both 1-based. Other records are rejected so the exported text stays simple.
obj_parse_shape :: proc(text: string, err: ^shapenodes.Error) -> (shape: shapenodes.Shape, ok: bool) {
	points := make([dynamic]shapenodes.Point3)
	uvs := make([dynamic]shapenodes.UV)
	defer delete(uvs)
	faces := make([dynamic]shapenodes.Face)
	defer {
		if !ok {
			delete(points)
			delete(faces)
		}
	}
	line_start := 0
	line_no := 0
	for line_start <= len(text) {
		line_end := line_start
		for line_end < len(text) && text[line_end] != '\n' do line_end += 1
		line := obj_trim(text[line_start:line_end])
		line_no += 1
		if len(line) > 0 && line[0] != '#' {
			pos := 0
			tag := obj_next_token(line, &pos)
			if tag == "v" || tag == "vt" {
				vals: [3]f64
				good := true
				for k in 0..<(3 if tag == "v" else 2) {
					tok := obj_next_token(line, &pos)
					v, vok := strconv.parse_f64(tok)
					if !vok || !finite_f64(v) {
						good = false
						break
					}
					vals[k] = v
				}
				if !good {
					shapenodes.err_set(err, "bad vertex at line %d.", line_no)
					return {}, false
				}
				if obj_next_token(line, &pos) != "" {
					shapenodes.err_set(err, "extra value on vertex line %d.", line_no)
					return {}, false
				}
				if tag == "v" do append(&points, shapenodes.Point3{vals[0], vals[1], vals[2]})
				else do append(&uvs, shapenodes.UV{vals[0], vals[1]})
			} else if tag == "f" {
				idx: [4]int
				uv: [4]shapenodes.UV
				count := 0
				for {
					tok := obj_next_token(line, &pos)
					if tok == "" do break
					ptok, _, ttok := strings.partition(tok, "/")
					iv, iok := obj_parse_positive_int(ptok)
					tv, tok_ok := obj_parse_positive_int(ttok)
					if !iok || iv < 1 || !tok_ok || tv < 1 || tv > len(uvs) {
						shapenodes.err_set(err, "bad face index at line %d.", line_no)
						return {}, false
					}
					if count >= 4 {
						shapenodes.err_set(err, "too many corners at line %d.", line_no)
						return {}, false
					}
					idx[count] = iv - 1
					uv[count] = uvs[tv - 1]
					count += 1
				}
				if count != 3 && count != 4 {
					shapenodes.err_set(err, "face must have 3 or 4 corners at line %d.", line_no)
					return {}, false
				}
				append(&faces, shapenodes.Face{count = count, corner = idx, uv = uv})
			} else {
				shapenodes.err_set(err, "unexpected OBJ record %q at line %d.", tag, line_no)
				return {}, false
			}
		}
		if line_end >= len(text) do break
		line_start = line_end + 1
	}
	if len(points) == 0 || len(faces) == 0 {
		shapenodes.err_set(err, "OBJ file has no shape.")
		return {}, false
	}
	for f in faces {
		for c in 0..<f.count {
			if f.corner[c] < 0 || f.corner[c] >= len(points) {
				shapenodes.err_set(err, "face index out of range.")
				return {}, false
			}
		}
	}
	ok = true
	return shapenodes.Shape{points = points[:], faces = faces[:]}, true
}

shape_obj_from_text :: proc(t: ^testing.T, text: string) -> shapenodes.Shape {
	err: shapenodes.Error
	s, ok := obj_parse_shape(text, &err)
	testing.expectf(t, ok, "OBJ text parses: %s", shapenodes.err_text(&err))
	return s
}

shape_obj_indices_valid :: proc(t: ^testing.T, text: string, label: string) -> (tri_count, quad_count: int) {
	v_count := 0
	line_start := 0
	for line_start <= len(text) {
		line_end := line_start
		for line_end < len(text) && text[line_end] != '\n' do line_end += 1
		trimmed := obj_trim(text[line_start:line_end])
		if strings.has_prefix(trimmed, "v ") do v_count += 1
		if line_end >= len(text) do break
		line_start = line_end + 1
	}
	testing.expectf(t, v_count > 0, "%s has vertices", label)
	line_start = 0
	for line_start <= len(text) {
		line_end := line_start
		for line_end < len(text) && text[line_end] != '\n' do line_end += 1
		trimmed := obj_trim(text[line_start:line_end])
		if strings.has_prefix(trimmed, "f ") {
			pos := 0
			_ = obj_next_token(trimmed, &pos)
			count := 0
			for {
				tok := obj_next_token(trimmed, &pos)
				if tok == "" do break
				ptok, _, _ := strings.partition(tok, "/")
				iv, iok := obj_parse_positive_int(ptok)
				testing.expectf(t, iok && iv >= 1 && iv <= v_count,
					"%s face index %q is a positive 1-based index within %d points", label, tok, v_count)
				count += 1
			}
			if count == 3 do tri_count += 1
			if count == 4 do quad_count += 1
			testing.expectf(t, count == 3 || count == 4, "%s face has 3 or 4 corners: got %d", label, count)
		}
		if line_end >= len(text) do break
		line_start = line_end + 1
	}
	return
}

// ---------------------------------------------------------------------------
// Small graph helpers for shape engine tests.

shape_graph_add :: proc(t: ^testing.T, g: ^shapenodes.Graph, kind, id: string) {
	testing.expectf(t, g_add_node(t, g, kind, id), "add node %s (%s)", id, kind)
}

shape_engine_update_text :: proc(t: ^testing.T, g: ^shapenodes.Graph, id, name, text: string) {
	err: shapenodes.Error
	testing.expectf(t, shapenodes.graph_set_param_text(g, id, name, text, &err), "set %s.%s: %s", id, name, shapenodes.err_text(&err))
}

shape_format_points :: proc(s: shapenodes.Shape) -> string {
	return fmt.tprintf("%d points, %d faces", len(s.points), len(s.faces))
}

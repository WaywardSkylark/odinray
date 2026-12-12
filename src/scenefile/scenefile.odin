// SPDX-License-Identifier: MIT
// The plain-text scene file: one thing per line, parsed once, version 1.
package scenefile

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strconv"
import "core:strings"
import "src:maths"
import "src:scene"

VERSION :: 1
MAX_NODES :: 100000

// Node names read from a file are allocated with context.allocator.  scene.destroy does not know
// that (it must not own names added by hand), so the caller must delete each n.name after a load;
// read also does this for every partial scene on failure.  Making scene.destroy free names is a
// one-line change in scene.odin, which this package may not edit.
write :: proc(s: ^scene.Scene, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	put := proc(b: ^strings.Builder, text: string) { strings.write_string(b, text) }
	f := proc(b: ^strings.Builder, v: f32) {
		buf: [64]byte
		r, ok := strconv.write_float(buf[:], f64(v), 'g', -1, 32, nil)
		if !ok { strings.write_string(b, "0") } else { strings.write_string(b, r) }
	}
	kv := proc(b: ^strings.Builder, key: string) { strings.write_string(b, key); strings.write_byte(b, ' ') }
	put(&b, "modeler scene 1\n")
	kv(&b, "camera target"); f(&b, s.camera.target.x); strings.write_byte(&b, ' '); f(&b, s.camera.target.y); strings.write_byte(&b, ' '); f(&b, s.camera.target.z)
	strings.write_string(&b, " yaw "); f(&b, s.camera.yaw); strings.write_string(&b, " pitch "); f(&b, s.camera.pitch)
	strings.write_string(&b, " distance "); f(&b, s.camera.distance); strings.write_string(&b, " fov "); f(&b, math.to_degrees_f32(s.camera.fov_y)); strings.write_byte(&b, '\n')
	kv(&b, "sky top"); f(&b, s.sky.top.x); strings.write_byte(&b, ' '); f(&b, s.sky.top.y); strings.write_byte(&b, ' '); f(&b, s.sky.top.z)
	strings.write_string(&b, " horizon "); f(&b, s.sky.horizon.x); strings.write_byte(&b, ' '); f(&b, s.sky.horizon.y); strings.write_byte(&b, ' '); f(&b, s.sky.horizon.z); strings.write_byte(&b, '\n')
	for l in s.lights {
		kv(&b, "light sun dir"); f(&b, l.dir.x); strings.write_byte(&b, ' '); f(&b, l.dir.y); strings.write_byte(&b, ' '); f(&b, l.dir.z)
		strings.write_string(&b, " color "); f(&b, l.color.x); strings.write_byte(&b, ' '); f(&b, l.color.y); strings.write_byte(&b, ' '); f(&b, l.color.z); strings.write_byte(&b, '\n')
	}
	for m in s.materials {
		strings.write_string(&b, "material color "); f(&b, m.color.x); strings.write_byte(&b, ' '); f(&b, m.color.y); strings.write_byte(&b, ' '); f(&b, m.color.z)
		strings.write_string(&b, " roughness "); f(&b, m.roughness); strings.write_string(&b, " metal "); f(&b, m.metal)
		strings.write_string(&b, " ior "); f(&b, m.ior); strings.write_string(&b, " transmission "); f(&b, m.transmission)
		strings.write_string(&b, " emission "); f(&b, m.emission.x); strings.write_byte(&b, ' '); f(&b, m.emission.y); strings.write_byte(&b, ' '); f(&b, m.emission.z); strings.write_byte(&b, '\n')
	}
	for node in s.nodes {
		if hf, ok := node.kind.(scene.Shape).(scene.Heightfield); ok { _ = hf; strings.write_string(&b, "# skipped Heightfield node\n"); continue }
		if mr, ok := node.kind.(scene.Shape).(scene.Mesh_Ref); ok { _ = mr; strings.write_string(&b, "# skipped Mesh_Ref node\n"); continue }
		strings.write_string(&b, "node \"")
		write_escaped(&b, node.name)
		strings.write_string(&b, "\" ")
		shape, is_shape := node.kind.(scene.Shape)
		if is_shape {
			switch sh in shape {
			case scene.Sphere: strings.write_string(&b, "sphere "); f(&b, sh.radius)
			case scene.Box: strings.write_string(&b, "box "); f(&b, sh.size.x); strings.write_byte(&b, ' '); f(&b, sh.size.y); strings.write_byte(&b, ' '); f(&b, sh.size.z)
			case scene.Cylinder: strings.write_string(&b, "cylinder "); f(&b, sh.radius); strings.write_byte(&b, ' '); f(&b, sh.height)
			case scene.Torus: strings.write_string(&b, "torus "); f(&b, sh.major); strings.write_byte(&b, ' '); f(&b, sh.minor)
			case scene.Plane: strings.write_string(&b, "plane")
			case scene.Heightfield, scene.Mesh_Ref: // handled above
			}
		} else if op, is_op := node.kind.(scene.CSG_Op); is_op {
			switch op { case .Union: strings.write_string(&b, "union"); case .Difference: strings.write_string(&b, "difference"); case .Intersection: strings.write_string(&b, "intersection") }
		} else { strings.write_string(&b, "group") }
		strings.write_byte(&b, '\n')
		if node.parent != 0 { strings.write_string(&b, "  parent "); put(&b, fmt.tprintf("%d", int(node.parent))); strings.write_byte(&b, '\n') }
		strings.write_string(&b, "  position "); f(&b, node.xform.position.x); strings.write_byte(&b, ' '); f(&b, node.xform.position.y); strings.write_byte(&b, ' '); f(&b, node.xform.position.z); strings.write_byte(&b, '\n')
		q := node.xform.rotation
		strings.write_string(&b, "  rotation "); f(&b, q.x); strings.write_byte(&b, ' '); f(&b, q.y); strings.write_byte(&b, ' '); f(&b, q.z); strings.write_byte(&b, ' '); f(&b, q.w); strings.write_byte(&b, '\n')
		strings.write_string(&b, "  scale "); f(&b, node.xform.scale.x); strings.write_byte(&b, ' '); f(&b, node.xform.scale.y); strings.write_byte(&b, ' '); f(&b, node.xform.scale.z); strings.write_byte(&b, '\n')
		strings.write_string(&b, "  material "); put(&b, fmt.tprintf("%d", int(node.material))); strings.write_byte(&b, '\n')
		if node.hidden do strings.write_string(&b, "  hidden\n")
	}
	return strings.to_string(b)
}

write_escaped :: proc(b: ^strings.Builder, name: string) {
	for c in name {
		switch c {
		case '"': strings.write_string(b, "\\\"")
		case '\\': strings.write_string(b, "\\\\")
		case: strings.write_rune(b, c)
		}
	}
}

read_number :: proc(fields: []string, i: int, line_no: int) -> (f32, bool, string) {
	if i >= len(fields) do return 0, false, fmt.aprintf("line %d: missing number", line_no)
	v, ok := strconv.parse_f32(fields[i])
	if !ok do return 0, false, fmt.aprintf("line %d: bad number \"%s\"", line_no, fields[i])
	if math.is_nan(v) || math.is_inf(v, 0) do return 0, false, fmt.aprintf("line %d: number is not finite", line_no)
	return v, true, ""
}

read_int :: proc(fields: []string, i: int, line_no: int) -> (int, bool, string) {
	if i >= len(fields) do return 0, false, fmt.aprintf("line %d: missing integer", line_no)
	v, ok := strconv.parse_int(fields[i])
	if !ok do return 0, false, fmt.aprintf("line %d: bad integer \"%s\"", line_no, fields[i])
	return v, true, ""
}

read_name :: proc(line: string, start: int) -> (name: string, next: int, ok: bool) {
	i := start
	for i < len(line) && (line[i] == ' ' || line[i] == '\t') do i += 1
	if i >= len(line) || line[i] != '"' do return "", i, false
	i += 1
	b := strings.builder_make()
	for i < len(line) {
		c := line[i]
		if c == '"' { return strings.to_string(b), i + 1, true }
		if c == '\\' {
			i += 1
			if i >= len(line) do break
			switch line[i] { case '"': strings.write_byte(&b, '"'); case '\\': strings.write_byte(&b, '\\'); case: strings.write_byte(&b, line[i]) }
			i += 1
			continue
		}
		strings.write_byte(&b, c)
		i += 1
	}
	delete(b.buf)
	return "", i, false
}

free_names :: proc(s: ^scene.Scene) {
	for &n in s.nodes do if n.name != "" do delete(n.name)
}

// Fills an empty scene; on failure s is untouched and every partial allocation is freed.
read :: proc(text: string, s: ^scene.Scene) -> (ok: bool, message: string) {
	tmp: scene.Scene
	lines := strings.split(text, "\n", context.temp_allocator)
	parent_lines := make([dynamic]int)
	defer delete(parent_lines)
	mat_lines := make([dynamic]int)
	defer delete(mat_lines)
	skipped := 0
	current := -1
	for raw, li in lines {
		line := strings.trim_space(strings.trim_suffix(raw, "\r"))
		line_no := li + 1
		if line == "" || line[0] == '#' do continue
		fields := strings.fields(line, context.temp_allocator)
		if len(fields) == 0 do continue
		key := fields[0]
		// Node properties are indented.  "material" is both a top-level material and a node
		// property, so the open node decides which one this line is.
		if current >= 0 && (key == "parent" || key == "position" || key == "rotation" || key == "scale" || key == "material" || key == "hidden") {
			switch key {
			case "parent":
				v, vok, m := read_int(fields, 1, line_no); if !vok { free_partial(&tmp, parent_lines, mat_lines); return false, m }
				tmp.nodes[current].parent = scene.Node_ID(v)
				parent_lines[current] = line_no
			case "position":
				vals: [3]f32
				for k in 0 ..< 3 { v, vok, m := read_number(fields, 1 + k, line_no); if !vok { free_partial(&tmp, parent_lines, mat_lines); return false, m }; vals[k] = v }
				tmp.nodes[current].xform.position = {vals[0], vals[1], vals[2]}
			case "rotation":
				vals: [4]f32
				for k in 0 ..< 4 { v, vok, m := read_number(fields, 1 + k, line_no); if !vok { free_partial(&tmp, parent_lines, mat_lines); return false, m }; vals[k] = v }
				tmp.nodes[current].xform.rotation = quaternion(w = vals[3], x = vals[0], y = vals[1], z = vals[2])
			case "scale":
				vals: [3]f32
				for k in 0 ..< 3 { v, vok, m := read_number(fields, 1 + k, line_no); if !vok { free_partial(&tmp, parent_lines, mat_lines); return false, m }; vals[k] = v }
				tmp.nodes[current].xform.scale = {vals[0], vals[1], vals[2]}
			case "material":
				v, vok, m := read_int(fields, 1, line_no); if !vok { free_partial(&tmp, parent_lines, mat_lines); return false, m }
				tmp.nodes[current].material = scene.Material_ID(v)
			case "hidden": tmp.nodes[current].hidden = true
			}
			continue
		}
		switch key {
		case "modeler":
			if len(fields) < 3 || fields[1] != "scene" || fields[2] != "1" { free_partial(&tmp, parent_lines, mat_lines); return false, fmt.aprintf("line %d: not a modeler scene version 1 file", line_no) }
		case "camera":
			if len(fields) < 13 { free_partial(&tmp, parent_lines, mat_lines); return false, fmt.aprintf("line %d: camera wants target/yaw/pitch/distance/fov", line_no) }
			vals: [7]f32
			indices := [7]int{2, 3, 4, 6, 8, 10, 12}
			for k in 0 ..< 7 { v, vok, m := read_number(fields, indices[k], line_no); if !vok { free_partial(&tmp, parent_lines, mat_lines); return false, m }; vals[k] = v }
			tmp.camera = scene.Camera{target = {vals[0], vals[1], vals[2]}, yaw = vals[3], pitch = vals[4], distance = vals[5], fov_y = math.to_radians_f32(vals[6])}
		case "sky":
			if len(fields) < 9 { free_partial(&tmp, parent_lines, mat_lines); return false, fmt.aprintf("line %d: sky wants top R G B horizon R G B", line_no) }
			vals: [6]f32
			for k in 0 ..< 6 { idx := 2 + k; if k >= 3 do idx += 1; v, vok, m := read_number(fields, idx, line_no); if !vok { free_partial(&tmp, parent_lines, mat_lines); return false, m }; vals[k] = v }
			tmp.sky = scene.Sky{top = {vals[0], vals[1], vals[2]}, horizon = {vals[3], vals[4], vals[5]}}
		case "light":
			if len(fields) < 10 { free_partial(&tmp, parent_lines, mat_lines); return false, fmt.aprintf("line %d: light wants sun dir X Y Z color R G B", line_no) }
			vals: [6]f32
			for k in 0 ..< 6 { idx := 3 + k; if k >= 3 do idx += 1; v, vok, m := read_number(fields, idx, line_no); if !vok { free_partial(&tmp, parent_lines, mat_lines); return false, m }; vals[k] = v }
			append(&tmp.lights, scene.Light{dir = {vals[0], vals[1], vals[2]}, color = {vals[3], vals[4], vals[5]}})
		case "material":
			if len(fields) < 17 { free_partial(&tmp, parent_lines, mat_lines); return false, fmt.aprintf("line %d: material wants color/roughness/metal/ior/transmission/emission (got %d fields)", line_no, len(fields)) }
			vals: [10]f32
			indices := [10]int{2, 3, 4, 6, 8, 10, 12, 14, 15, 16}
			for k in 0 ..< 10 { v, vok, m := read_number(fields, indices[k], line_no); if !vok { free_partial(&tmp, parent_lines, mat_lines); return false, m }; vals[k] = v }
			append(&tmp.materials, scene.Material{color = {vals[0], vals[1], vals[2]}, roughness = vals[3], metal = vals[4], ior = vals[5], transmission = vals[6], emission = {vals[7], vals[8], vals[9]}})
		case "node":
			if len(tmp.nodes) >= MAX_NODES { free_partial(&tmp, parent_lines, mat_lines); return false, fmt.aprintf("line %d: more than %d nodes", line_no, MAX_NODES) }
			name, next, nok := read_name(line, 4)
			if !nok { free_partial(&tmp, parent_lines, mat_lines); return false, fmt.aprintf("line %d: node needs a quoted name", line_no) }
			rest := strings.trim_space(line[next:])
			rf := strings.fields(rest, context.temp_allocator)
			if len(rf) == 0 { delete(name); free_partial(&tmp, parent_lines, mat_lines); return false, fmt.aprintf("line %d: node needs a kind", line_no) }
			kind: scene.Node_Kind
			switch rf[0] {
			case "sphere":
				v, vok, m := read_number(rf, 1, line_no); if !vok { delete(name); free_partial(&tmp, parent_lines, mat_lines); return false, m }
				kind = scene.Shape(scene.Sphere{radius = v})
			case "box":
				vals: [3]f32
				for k in 0 ..< 3 { v, vok, m := read_number(rf, 1 + k, line_no); if !vok { delete(name); free_partial(&tmp, parent_lines, mat_lines); return false, m }; vals[k] = v }
				kind = scene.Shape(scene.Box{size = {vals[0], vals[1], vals[2]}})
			case "cylinder":
				a, aok, m := read_number(rf, 1, line_no); if !aok { delete(name); free_partial(&tmp, parent_lines, mat_lines); return false, m }
				h, hok, m2 := read_number(rf, 2, line_no); if !hok { delete(name); free_partial(&tmp, parent_lines, mat_lines); return false, m2 }
				kind = scene.Shape(scene.Cylinder{radius = a, height = h})
			case "torus":
				a, aok, m := read_number(rf, 1, line_no); if !aok { delete(name); free_partial(&tmp, parent_lines, mat_lines); return false, m }
				h, hok, m2 := read_number(rf, 2, line_no); if !hok { delete(name); free_partial(&tmp, parent_lines, mat_lines); return false, m2 }
				kind = scene.Shape(scene.Torus{major = a, minor = h})
			case "plane": kind = scene.Shape(scene.Plane{})
			case "group": kind = scene.Group{}
			case "union": kind = scene.CSG_Op.Union
			case "difference": kind = scene.CSG_Op.Difference
			case "intersection": kind = scene.CSG_Op.Intersection
			case:
				skipped += 1
				delete(name)
				continue
			}
			append(&tmp.nodes, scene.Node{id = scene.Node_ID(len(tmp.nodes) + 1), name = name, kind = kind, xform = scene.IDENTITY, material = 0})
			append(&parent_lines, 0)
			append(&mat_lines, line_no)
			current = len(tmp.nodes) - 1
		case:
			skipped += 1
		}
	}
	for i in 0 ..< len(tmp.nodes) {
		p := int(tmp.nodes[i].parent)
		if p < 0 || p >= i + 1 { free_partial(&tmp, parent_lines, mat_lines); return false, fmt.aprintf("line %d: parent %d is not an earlier node", parent_lines[i], p) }
		m := int(tmp.nodes[i].material)
		if m < 0 || m >= len(tmp.materials) { free_partial(&tmp, parent_lines, mat_lines); return false, fmt.aprintf("line %d: material %d does not exist", mat_lines[i], m) }
	}
	s^ = tmp
	if skipped > 0 do return true, fmt.aprintf("skipped %d unknown line%s", skipped, skipped == 1 ? "" : "s")
	return true, ""
}

free_partial :: proc(s: ^scene.Scene, parent_lines, mat_lines: [dynamic]int) {
	free_names(s)
	scene.destroy(s)
}

save :: proc(path: string, s: ^scene.Scene) -> bool {
	text := write(s)
	defer delete(text)
	return os.write_entire_file(path, transmute([]byte)text) == nil
}

load :: proc(path: string, s: ^scene.Scene) -> (ok: bool, message: string) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil do return false, fmt.aprintf("cannot read %s: %v", path, err)
	defer delete(data)
	return read(string(data), s)
}

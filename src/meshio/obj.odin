// SPDX-License-Identifier: MIT
// Reading and writing Wavefront OBJ, the plain-text mesh format every 3D program understands.
// Kept: points, texture positions, faces of any size, groups, smoothing. Dropped: normals (they
// are worked out from the faces), materials (the scene's materials are used), curves.
package meshio

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "src:scene"

// The message is static or temporary text; when ok is false the mesh is empty.
read_obj :: proc(text: string) -> (m: scene.Mesh, ok: bool, message: string) {
	uvs := make([dynamic][2]f32, context.temp_allocator)
	face_v := make([dynamic]u32, context.temp_allocator)
	face_uv := make([dynamic][2]f32, context.temp_allocator)
	group: u16 = 0
	group_used := false
	smooth := false
	fail :: proc(m: ^scene.Mesh, line_no: int, what: string) -> (scene.Mesh, bool, string) {
		scene.mesh_destroy(m)
		return {}, false, fmt.tprintf("line %d: %s", line_no, what)
	}
	rest := text
	line_no := 0
	for line in strings.split_lines_iterator(&rest) {
		line_no += 1
		f := strings.fields(line, context.temp_allocator)
		if len(f) == 0 || strings.has_prefix(f[0], "#") do continue
		switch f[0] {
		case "v":
			if len(f) < 4 do return fail(&m, line_no, "a point needs three numbers")
			p: scene.Vec3
			for i in 0 ..< 3 {
				v, num_ok := strconv.parse_f32(f[i + 1])
				if !num_ok do return fail(&m, line_no, "a point needs three numbers")
				p[i] = v
			}
			append(&m.positions, p)
		case "vt":
			uv: [2]f32
			for i in 0 ..< min(2, len(f) - 1) do uv[i], _ = strconv.parse_f32(f[i + 1])
			append(&uvs, uv)
		case "g", "o", "usemtl":
			// Each of these starts a new named part.
			if group_used || len(m.groups) == 0 {
				append(&m.groups, strings.clone(f[1] if len(f) > 1 else "part"))
				group = u16(len(m.groups) - 1)
				group_used = false
			}
		case "s":
			smooth = len(f) > 1 && f[1] != "off" && f[1] != "0"
		case "f":
			clear(&face_v)
			clear(&face_uv)
			for corner in f[1:] {
				parts := strings.split(corner, "/", context.temp_allocator)
				vi, v_ok := strconv.parse_int(parts[0])
				if !v_ok do return fail(&m, line_no, "a face corner is not a number")
				if vi < 0 do vi += len(m.positions) + 1   // negative counts back from the newest point
				if vi < 1 || vi > len(m.positions) do return fail(&m, line_no, "a face names a point that does not exist")
				uv: [2]f32
				if len(parts) > 1 && parts[1] != "" {
					ti, _ := strconv.parse_int(parts[1])
					if ti < 0 do ti += len(uvs) + 1
					if ti >= 1 && ti <= len(uvs) do uv = uvs[ti - 1]
				}
				append(&face_v, u32(vi - 1))
				append(&face_uv, uv)
			}
			if len(face_v) < 3 do continue   // a line or a point: nothing to draw
			if len(m.groups) == 0 do append(&m.groups, strings.clone("part"))
			scene.mesh_add_face(&m, face_v[:], face_uv[:], group, smooth)
			group_used = true
		}
	}
	if len(m.faces) == 0 do return fail(&m, line_no, "no faces found")
	return m, true, ""
}

// The caller owns the text.
write_obj :: proc(m: scene.Mesh) -> string {
	b := strings.builder_make()
	strings.write_string(&b, "# odinray mesh\n")
	for p in m.positions do fmt.sbprintf(&b, "v %v %v %v\n", p.x, p.y, p.z)
	textured := false
	for c in m.corners do if c.uv != {} {
		textured = true
		break
	}
	if textured do for c in m.corners do fmt.sbprintf(&b, "vt %v %v\n", c.uv.x, c.uv.y)
	group := -1
	smooth := false
	for f in m.faces {
		if int(f.group) != group {
			group = int(f.group)
			fmt.sbprintf(&b, "g %s\n", m.groups[group] if group < len(m.groups) else "part")
		}
		if f.smooth != smooth {
			smooth = f.smooth
			strings.write_string(&b, "s 1\n" if smooth else "s off\n")
		}
		strings.write_string(&b, "f")
		for i in f.first ..< f.first + f.count {
			if textured {
				fmt.sbprintf(&b, " %d/%d", m.corners[i].vertex + 1, i + 1)
			} else {
				fmt.sbprintf(&b, " %d", m.corners[i].vertex + 1)
			}
		}
		strings.write_string(&b, "\n")
	}
	return strings.to_string(b)
}

load_obj :: proc(path: string) -> (m: scene.Mesh, ok: bool, message: string) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return {}, false, "could not read the file"
	m, ok, message = read_obj(string(data))
	if ok do m.source = strings.clone(path)
	return
}

save_obj :: proc(path: string, m: scene.Mesh) -> bool {
	text := write_obj(m)
	defer delete(text)
	return os.write_entire_file(path, transmute([]u8)text) == nil
}

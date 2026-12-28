// SPDX-License-Identifier: GPL-2.0-or-later
// What glTF has no place for and a model saved with its scene must not lose: the first frame's
// name, runs of frames that play by themselves, attachment points, groups that glow and cut-outs
// turned inside out, and the recipe it was made from (recipe_file.odin). They ride in the file's extras, as "odinray_model"; other programs skip them.
package meshio

import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "src:scene"

// `groups` is the mesh group each group of the file came from, in the file's order.
@(private)
gltf_write_odinray_model :: proc(b: ^strings.Builder, m: scene.Mesh, groups: []int) {
	numbers :: proc(b: ^strings.Builder, list: ..f32) {
		strings.write_byte(b, '[')
		for v, i in list do fmt.sbprintf(b, "%s%v", "," if i > 0 else "", v if gltf_finite(v) else 0)
		strings.write_byte(b, ']')
	}
	fmt.sbprintf(b, "\"odinray_model\":{{\"first_frame\":\"%s\",\"loops\":[", gltf_json_string(m.frame_names[0] if len(m.frame_names) > 0 else ""))
	for l, i in m.frame_loops {
		if i > 0 do strings.write_byte(b, ',')
		numbers(b, f32(l.loop), l.until)
	}
	strings.write_string(b, "],\"tags\":[")
	for t, i in m.tags {
		fmt.sbprintf(b, "%s{{\"name\":\"%s\",\"frames\":[", "," if i > 0 else "", gltf_json_string(t.name))
		for f, k in t.frames {
			if k > 0 do strings.write_byte(b, ',')
			numbers(b, f.origin.x, f.origin.y, f.origin.z, f.axis[0].x, f.axis[0].y, f.axis[0].z,
				f.axis[1].x, f.axis[1].y, f.axis[1].z, f.axis[2].x, f.axis[2].y, f.axis[2].z)
		}
		strings.write_string(b, "]}")
	}
	strings.write_string(b, "],\"groups\":[")   // each group's light, and 1 where its cut-out is inside out
	for g, i in groups {
		if i > 0 do strings.write_byte(b, ',')
		glow := m.group_emission[g] if g < len(m.group_emission) else {}
		numbers(b, glow.x, glow.y, glow.z, 1 if g < len(m.group_alpha_invert) && m.group_alpha_invert[g] else 0)
	}
	strings.write_string(b, "]")
	if len(m.group_shaders) > 0 {
		strings.write_string(b, ",\"shaders\":[")
		for g, i in groups {
			if i > 0 do strings.write_byte(b, ',')
			name := m.group_shaders[g] if g >= 0 && g < len(m.group_shaders) else ""
			fmt.sbprintf(b, "\"%s\"", gltf_json_string(name))
		}
		strings.write_byte(b, ']')
	}
	if recipe := recipe_json(m); recipe != "" do fmt.sbprintf(b, ",\"recipe\":%s", recipe)
	strings.write_byte(b, '}')
}

// Fill `out` from a JSON list of exactly that many numbers.
@(private)
gltf_numbers :: proc(v: json.Value, out: []f32) -> bool {
	row, ok := gltf_arr(v)
	if !ok || len(row) != len(out) do return false
	for x, i in row {
		#partial switch n in x {
		case json.Integer: out[i] = f32(n)
		case json.Float:   out[i] = f32(n)
		case:              return false
		}
		if !gltf_finite(out[i]) do return false
	}
	return true
}

// Anything damaged in it is left out: the model itself is whole without it.
@(private)
gltf_read_odinray_model :: proc(m: ^scene.Mesh, own: json.Object) {
	if name, ok := gltf_string(own["first_frame"]); ok && name != "" {
		if len(m.frame_names) == 0 do for _ in 0 ..= len(m.frames) do append(&m.frame_names, strings.clone(""))
		delete(m.frame_names[0])
		m.frame_names[0] = strings.clone(name)
	}
	if loops, ok := gltf_field_arr(own, "loops"); ok && len(loops) <= 1 + len(m.frames) {
		for v in loops {
			n: [2]f32
			if !gltf_numbers(v, n[:]) || n[0] < 0 || n[0] > 65535 {
				clear(&m.frame_loops)
				break
			}
			append(&m.frame_loops, scene.Frame_Loop{u16(n[0]), n[1]})
		}
	}
	if tags, ok := gltf_field_arr(own, "tags"); ok do for v in tags {
		obj, is_obj := gltf_obj(v)
		if !is_obj do continue
		name, named := gltf_string(obj["name"])
		frames, has_frames := gltf_field_arr(obj, "frames")
		if !named || !has_frames do continue
		tag := scene.Mesh_Tag{name = strings.clone(name)}
		for f in frames {
			n: [12]f32
			if !gltf_numbers(f, n[:]) do break
			append(&tag.frames, scene.Mesh_Tag_Frame{{n[0], n[1], n[2]}, {{n[3], n[4], n[5]}, {n[6], n[7], n[8]}, {n[9], n[10], n[11]}}})
		}
		append(&m.tags, tag)
	}
	if shaders, ok := gltf_field_arr(own, "shaders"); ok && len(shaders) == len(m.groups) {
		for value in shaders {
			name, valid := gltf_string(value)
			append(&m.group_shaders, strings.clone(name if valid && len(name) <= 63 && !strings.contains(name, "\x00") else ""))
		}
	}
	if groups, ok := gltf_field_arr(own, "groups"); ok && len(groups) == len(m.groups) {
		for v, g in groups {
			n: [4]f32
			if !gltf_numbers(v, n[:]) do continue
			if n[0] > 0 || n[1] > 0 || n[2] > 0 {
				resize(&m.group_emission, len(m.groups))
				m.group_emission[g] = {n[0], n[1], n[2]}
			}
			if n[3] != 0 {
				resize(&m.group_alpha_invert, len(m.groups))
				m.group_alpha_invert[g] = true
			}
		}
	}
	if recipe, ok := gltf_field_obj(own, "recipe"); ok do recipe_from_json(m, recipe)
}

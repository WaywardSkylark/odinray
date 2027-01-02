// SPDX-License-Identifier: GPL-2.0-or-later
// A .glb or .gltf as somebody brings it in: its materials, and each of its parts a mesh of its own. A saved scene
// reads its models with load_mesh, which makes one mesh of them and knows nothing of looks.
package meshio

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "src:scene"

GLTF_MAX_PARTS :: 200

Gltf_Part :: struct {
	name:  string,
	at:    scene.Vec3,   // where it stands; its points are measured from there
	mesh:  scene.Mesh,   // whoever asked owns it
	looks: []int,        // each group's material in Gltf_Parts.looks
}

Gltf_Parts :: struct {
	looks:   []scene.Material,
	parts:   [dynamic]Gltf_Part,
	too_many: int,   // how many parts there were when that is why they are one
}

// Several parts when several nodes have meshes; one when bones or animation tie them together, when odinray wrote the
// file, and when there are more than GLTF_MAX_PARTS. All but the meshes is temp memory.
load_gltf_parts :: proc(path: string) -> (out: Gltf_Parts, ok: bool, message: string) {
	native := meshio_native_path(path)
	data, err := os.read_entire_file(native, context.temp_allocator)
	if err != nil do return {}, false, "could not read the file"
	ctx: Gltf_Context
	if ctx, ok, message = gltf_gather(data, gltf_dir_of(native)); !ok do return
	extras, _ := gltf_field_obj(ctx.root, "extras")
	own := "odinray_model" in extras
	moves, _ := gltf_field_arr(ctx.root, "animations")
	still := !ctx.has_skin && ctx.morph_max_targets == 0 && len(moves) == 0
	for p in ctx.pending do still &= !p.has_skin

	// The looks: the file's, and a last one for what has none.
	materials, _ := gltf_field_arr(ctx.root, "materials")
	looks := make([dynamic]scene.Material, context.temp_allocator)
	look_of := make([]int, len(materials), context.temp_allocator)
	for v, i in materials {
		obj, _ := gltf_obj(v)
		look := gltf_look(obj)
		look_of[i] = len(looks)
		if own do for had, k in looks do if had == look do look_of[i] = k   // odinray writes one for every group
		if look_of[i] == len(looks) do append(&looks, look)
	}
	plain := -1
	for p in ctx.pending do if p.material < 0 && plain < 0 {
		plain = len(looks)
		append(&looks, scene.Material{color = {0.7, 0.7, 0.7}, roughness = 0.7})
	}
	out.looks = looks[:]

	nodes := make([dynamic]int, context.temp_allocator)
	next: for p in ctx.pending {
		for n in nodes do if n == p.node do continue next
		append(&nodes, p.node)
	}
	several := len(nodes) > 1 && still && !own
	if several && len(nodes) > GLTF_MAX_PARTS do out.too_many, several = len(nodes), false
	alone := len(nodes) == 1 && still && !own

	out.parts.allocator = context.temp_allocator
	all := ctx.pending
	for node in (nodes[:] if several else nodes[:1]) {
		ctx.pending = make([dynamic]Gltf_Pending, context.temp_allocator)
		for p in all do if !several || p.node == node do append(&ctx.pending, p)
		part: Gltf_Part
		if part.mesh, ok, message = gltf_assemble(&ctx); !ok {
			for &had in out.parts do scene.mesh_destroy(&had.mesh)
			return {}, false, message
		}
		m := &part.mesh
		m.source = strings.clone(path)
		m.saved = m.version
		part.looks = make([]int, len(ctx.pending), context.temp_allocator)
		for p, g in ctx.pending do part.looks[g] = plain if p.material < 0 else look_of[p.material]
		// A scene file knows a group by its name.
		different := false
		for look in part.looks do different |= look != part.looks[0]
		if several || different do for &name, g in m.groups do for other in m.groups[:g] do if other == name {
			free := strings.clone(scene.group_free_name(m^, name))
			delete(name)
			name = free
			m.version += 1
			break
		}
		if several || alone do scene.mesh_weld_alike(m, gltf_all_normals(ctx.pending[:]))
		if several {
			part.name = ctx.pending[0].node_name
			if part.name == "" do part.name = ctx.pending[0].group
			part.at = ctx.pending[0].origin
			for &p in m.positions do p -= part.at
			m.version += 1   // the file has it with the others: it is saved on its own
		}
		append(&out.parts, part)
	}
	return out, true, ""
}

@(private = "file")
gltf_all_normals :: proc(parts: []Gltf_Pending) -> []scene.Vec3 {
	out := make([dynamic]scene.Vec3, context.temp_allocator)
	for p in parts do for i in 0 ..< len(p.positions) {
		n: scene.Vec3
		if 3 * i + 2 < len(p.file_normals) do n = {p.file_normals[3 * i], p.file_normals[3 * i + 1], p.file_normals[3 * i + 2]}
		l := gltf_len(n)
		append(&out, n / l if l > 1e-9 else {})
	}
	return out[:]
}

// A material of the file. Its pictures go with the mesh's groups; what it can't say, it leaves as glTF has it when unsaid.
@(private = "file")
gltf_look :: proc(mat: json.Object) -> scene.Material {
	number :: proc(o: json.Object, key: string, unsaid: f32) -> f32 {
		v, ok := gltf_f32(o[key])
		return v if ok && gltf_finite(v) else unsaid
	}
	colour :: proc(o: json.Object, key: string) -> (c: scene.Vec3, ok: bool) {
		list := gltf_field_arr(o, key) or_return
		if len(list) < 3 do return
		for &x, i in c {
			x = gltf_f32(list[i]) or_return
			if !gltf_finite(x) || x < 0 do return {}, false
		}
		return c, true
	}
	look := scene.Material{color = {1, 1, 1}, roughness = 0.7}
	if pbr, ok := gltf_field_obj(mat, "pbrMetallicRoughness"); ok {
		if c, has := colour(pbr, "baseColorFactor"); has do look.color = c
		look.roughness = clamp(number(pbr, "roughnessFactor", 1), 0, 1)
		// All metal when unsaid. With a picture of it, which isn't read, most of it is not.
		look.metal = clamp(number(pbr, "metallicFactor", 1), 0, 1) if "metallicRoughnessTexture" not_in pbr else 0
	}
	if "emissiveTexture" not_in mat do if glow, has := colour(mat, "emissiveFactor"); has {
		extensions, _ := gltf_field_obj(mat, "extensions")
		strong, _ := gltf_field_obj(extensions, "KHR_materials_emissive_strength")
		look.emission = glow * clamp(number(strong, "emissiveStrength", 1), 0, 1000)
	}
	return look
}

// What to tell whoever brought it in, "" for nothing. Temp memory.
gltf_parts_note :: proc(p: Gltf_Parts) -> string {
	if p.too_many == 0 do return ""
	return fmt.tprintf("imported as one model: it has %d parts, and only up to %d come in as things of their own", p.too_many, GLTF_MAX_PARTS)
}

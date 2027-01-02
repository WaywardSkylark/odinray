// SPDX-License-Identifier: GPL-2.0-or-later
// A glTF model in the scene: a group with a thing for each of its parts, or one thing; and a group as one model again.
package main

import "core:fmt"
import "core:math/linalg"
import "core:path/filepath"
import "core:strings"
import "src:maths"
import "src:meshio"
import "src:scene"

// As import_model: standing on the ground, one undo step.
@(private)
import_gltf :: proc(s: ^scene.Scene, history: ^scene.History, path: string) -> (scene.Node_ID, string) {
	model, ok, message := meshio.load_gltf_parts(path)
	if !ok do return 0, message
	unkept: scene.History   // for a caller who keeps none
	defer scene.history_destroy(&unkept)
	h := history if history != nil else &unkept
	from := h.at
	looks := make([]scene.Material_ID, len(model.looks), context.temp_allocator)
	for look, i in model.looks do looks[i] = scene.add_material_step(s, h, look)

	lowest := max(f32)
	for p in model.parts {
		lo, _ := scene.mesh_bounds(p.mesh)
		lowest = min(lowest, p.at.y + lo.y)
	}
	at := maths.Vec3{0, -lowest, 0}
	if history != nil do at += {s.camera.target.x, 0, s.camera.target.z}

	name := free_thing_name(s, filepath.short_stem(path)) if len(model.parts) > 1 else filepath.short_stem(path)
	top: scene.Node_ID
	if len(model.parts) > 1 do top = scene.add_node_step(s, h, name, scene.Node_Kind(scene.Group{}), at, looks[model.parts[0].looks[0]])
	for &p in model.parts {
		own := p.looks[0]
		for look, g in p.looks do if look != own {
			for len(p.mesh.group_look) <= g do append(&p.mesh.group_look, 0)
			p.mesh.group_look[g] = u32(looks[look]) + 1
		}
		kind := scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(s, p.mesh)}))
		if top == 0 {
			top = scene.add_node_step(s, h, name, kind, at, looks[own])
			break
		}
		id := scene.add_node_step(s, h, free_thing_name(s, p.name), kind, p.at, looks[own])
		v := scene.node_values(scene.find_node(s, id))
		v.parent = top
		scene.set_node(s, h, id, v)
	}
	scene.one_action(h, from)
	return top, meshio.gltf_parts_note(model)
}

// The name, or "name 2" and on when a thing has it: scripts know things by name. Temp memory.
@(private = "file")
free_thing_name :: proc(s: ^scene.Scene, want: string) -> string {
	name := want
	next: for k := 2; ; k += 1 {
		for n in s.nodes do if !n.hidden && n.name == name {
			name = fmt.tprintf("%s %d", want, k)
			continue next
		}
		return name
	}
}

// The things inside a group that have a shape, those in groups in it too. Temp memory.
group_parts :: proc(s: ^scene.Scene, group: scene.Node_ID) -> []scene.Node_ID {
	gather :: proc(s: ^scene.Scene, out: ^[dynamic]scene.Node_ID, group: scene.Node_ID) {
		for &n in s.nodes do if n.parent == group && !n.hidden {
			if _, is_group := n.kind.(scene.Group); is_group do gather(s, out, n.id)
			else if _, is_shape := n.kind.(scene.Shape); is_shape do append(out, n.id)
			else if _, is_op := n.kind.(scene.CSG_Op); is_op do append(out, n.id)
		}
	}
	out := make([dynamic]scene.Node_ID, context.temp_allocator)
	gather(s, &out, group)
	return out[:]
}

// A group as one mesh in the group's own space, each part in its looks. The caller destroys it. why: temp memory.
group_mesh :: proc(s: ^scene.Scene, group: ^scene.Node) -> (out: scene.Mesh, why: string) {
	matrix_of :: proc(s: ^scene.Scene, n: ^scene.Node) -> maths.Mat4 {
		x := scene.node_world_xform(s, n)
		return linalg.matrix4_from_trs(x.position, x.rotation, x.scale)
	}
	parts := group_parts(s, group.id)
	if len(parts) == 0 do return {}, fmt.tprintf("%s has nothing in it with faces", group.name)
	defer if why != "" do scene.mesh_destroy(&out)
	into := linalg.inverse(matrix_of(s, group))
	for id in parts {
		n := scene.find_node(s, id)
		m, owned := export_mesh_of(s, n)
		defer if owned do scene.mesh_destroy(m)
		if m == nil do return out, fmt.tprintf("%s in it can't be a model", n.name)
		if len(m.frames) + len(m.bones) > 0 do return out, fmt.tprintf("%s in it moves: export it by itself", n.name)
		part := scene.mesh_clone(m^)
		defer scene.mesh_destroy(&part)
		meshio.pin_pictures(&part)   // they are looked for beside its own file
		looks := make([]u32, max(len(m.groups), 1), context.temp_allocator)
		for &look, g in looks do if worn := scene.face_material(n, m, g); worn != group.material do look = u32(worn) + 1
		if !scene.mesh_attach(&out, part, into * matrix_of(s, n), looks) do return out, fmt.tprintf("%s in it can't join the others", n.name)
	}
	return out, ""
}

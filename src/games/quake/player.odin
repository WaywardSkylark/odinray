// SPDX-License-Identifier: GPL-2.0-or-later
// Import a Quake III player model as one small hierarchy: Legs > Body > Head, with the body
// riding lower.md3's tag_torso and the head riding upper.md3's tag_head.
package quake

import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:scene"

@(private)
player_import_color :: proc(m: scene.Mesh) -> scene.Vec3 {
	if m.has_import_color do return m.import_color
	for p in m.group_texture_paths {
		if p != "" do return {1, 1, 1}
	}
	for img in m.group_images {
		if strings.has_prefix(img, "data:") || strings.has_prefix(img, "DATA:") do return {1, 1, 1}
	}
	return {0.7, 0.7, 0.7}
}

// The three files of a player. The strings live in the context's temporary allocator.
Player_Files :: struct {
	lower, upper, head: string,
}

// The three model paths when `path` names one of lower.md3, upper.md3 or head.md3 in a folder
// that holds all three. Otherwise ok is false.
player_files :: proc(path: string) -> (files: Player_Files, ok: bool) {
	base := strings.to_lower(filepath.base(path), context.temp_allocator)
	if base != "lower.md3" && base != "upper.md3" && base != "head.md3" do return {}, false
	dir := filepath.dir(path)
	if dir == "" do dir = "."
	files.lower, _ = filepath.join({dir, "lower.md3"}, context.temp_allocator)
	files.upper, _ = filepath.join({dir, "upper.md3"}, context.temp_allocator)
	files.head, _ = filepath.join({dir, "head.md3"}, context.temp_allocator)
	if !os.exists(files.lower) || !os.exists(files.upper) || !os.exists(files.head) do return {}, false
	return files, true
}

// Add a whole player to the scene: three mesh nodes parented Legs > Body > Head, attached at
// tag_torso and tag_head, scaled from Quake units and grounded where the camera looks. With a
// history, all of it is one undo action. Returns the root Legs node, or 0 and a message.
import_player :: proc(s: ^scene.Scene, history: ^scene.History, path: string) -> (node: scene.Node_ID, message: string) {
	files, ok := player_files(path)
	if !ok do return 0, "a player needs lower.md3, upper.md3 and head.md3 in one folder"

	lower, lok, lmsg := load_md3(files.lower)
	if !lok do return 0, lmsg
	upper, uok, umsg := load_md3(files.upper)
	if !uok {
		scene.mesh_destroy(&lower)
		return 0, umsg
	}
	head_mesh, hok, hmsg := load_md3(files.head)
	if !hok {
		scene.mesh_destroy(&lower)
		scene.mesh_destroy(&upper)
		return 0, hmsg
	}

	lo, _ := scene.mesh_bounds(lower)
	size := lower.import_scale if lower.import_scale > 0 else f32(1.0 / 32.0)
	at := scene.Vec3{s.camera.target.x, -lo.y * size, s.camera.target.z} if history != nil else scene.Vec3{0, -lo.y * size, 0}
	root_scale := scene.Vec3{size, size, size}
	own_scale := scene.Vec3{1, 1, 1}

	from := history.at if history != nil else 0
	grey := scene.add_material_step(s, history, scene.Material{color = player_import_color(lower), roughness = 0.7})
	lower_id := scene.add_mesh(s, lower)
	upper_id := scene.add_mesh(s, upper)
	head_id := scene.add_mesh(s, head_mesh)
	legs_kind := scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = lower_id}))
	body_kind := scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = upper_id}))
	head_kind := scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = head_id}))

	if history != nil {
		legs := scene.add_node_step(s, history, "Legs", legs_kind, at, grey)
		lv := scene.node_values(scene.find_node(s, legs))
		lv.xform.scale = root_scale
		scene.set_node(s, history, legs, lv)

		body := scene.add_node_step(s, history, "Body", body_kind, {0, 0, 0}, grey)
		bv := scene.node_values(scene.find_node(s, body))
		bv.parent = legs
		bv.xform.scale = own_scale
		scene.set_node(s, history, body, bv)
		scene.set_tag(s, history, body, "tag_torso")

		head := scene.add_node_step(s, history, "Head", head_kind, {0, 0, 0}, grey)
		hv := scene.node_values(scene.find_node(s, head))
		hv.parent = body
		hv.xform.scale = own_scale
		scene.set_node(s, history, head, hv)
		scene.set_tag(s, history, head, "tag_head")
		scene.one_action(history, from)
		return legs, ""
	}

	legs := scene.add_node(s, "Legs", legs_kind, at, grey)
	scene.find_node(s, legs).xform.scale = root_scale
	body := scene.add_node(s, "Body", body_kind, {0, 0, 0}, grey)
	bn := scene.find_node(s, body)
	bn.parent = legs
	bn.xform.scale = own_scale
	bn.tag = strings.clone("tag_torso")
	head := scene.add_node(s, "Head", head_kind, {0, 0, 0}, grey)
	hn := scene.find_node(s, head)
	hn.parent = body
	hn.xform.scale = own_scale
	hn.tag = strings.clone("tag_head")
	scene.touch(s)
	return legs, ""
}

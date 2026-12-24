// SPDX-License-Identifier: GPL-2.0-or-later
// A shape as a model of the scene, and the model a graph's text makes.
package shapenodes

import "core:strings"
import "src:scene"

shape_mesh :: proc(shape: Shape) -> (m: scene.Mesh) {
	append(&m.groups, strings.clone("shape"))
	for p in shape.points do append(&m.positions, scene.Vec3{f32(p.x), f32(p.y), f32(p.z)})
	for f in shape.faces {
		corners: [4]u32
		uvs: [4][2]f32
		for i in 0 ..< f.count {
			corners[i] = u32(f.corner[i])
			uvs[i] = {f32(f.uv[i].x), 1 - f32(f.uv[i].y)}   // a scene counts v from the top
		}
		scene.mesh_add_face(&m, corners[:f.count], uvs[:f.count])
	}
	return
}

// What a graph kept with a model makes, at the graph's own moment. The message says why not.
mesh_from_text :: proc(text: string) -> (m: scene.Mesh, message: string) {
	err: Error
	g, ok := graph_from_json_text(text, &err)
	if !ok do return {}, "The graph cannot be read"
	defer graph_destroy(&g)
	e := engine_init()
	defer engine_destroy(&e)
	engine_run(&e, &g, g.moment)
	for node in g.nodes do if node.kind == "output" {
		value, has := engine_value(&e, node.id)
		if !has || value.kind != .Shape || len(value.shape.faces) == 0 do break
		return shape_mesh(value.shape), ""
	}
	return {}, "The graph makes no shape"
}

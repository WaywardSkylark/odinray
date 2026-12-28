// SPDX-License-Identifier: GPL-2.0-or-later
// Which look (a material of the scene) each face of a thing wears.
package scene

// The look of a mesh thing's faces in one group. Whatever draws or writes a mesh asks here.
face_material :: proc(n: ^Node, m: ^Mesh, group: int) -> Material_ID {
	return n.material
}

// Every look a thing wears, its own first. Temp memory.
node_looks :: proc(s: ^Scene, n: ^Node) -> []Material_ID {
	out := make([]Material_ID, 1, context.temp_allocator)
	out[0] = n.material
	return out
}

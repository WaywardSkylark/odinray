// SPDX-License-Identifier: MIT
// What the file on disk last contained: scene edits, the history position and each mesh version.
package unsaved

import "src:scene"

Mark :: struct {
	edit:          u64,
	history_at:    int,
	mesh_versions: [dynamic]u64,
}

mark_clean :: proc(s: ^scene.Scene, h: ^scene.History, m: ^Mark) {
	m.edit = s.edit_count
	m.history_at = h.at
	resize(&m.mesh_versions, len(s.meshes))
	for mesh, i in s.meshes do m.mesh_versions[i] = mesh.version
}

is_dirty :: proc(s: ^scene.Scene, h: ^scene.History, m: ^Mark) -> bool {
	if s.edit_count != m.edit || h.at != m.history_at do return true
	if len(m.mesh_versions) != len(s.meshes) do return true
	for mesh, i in s.meshes do if mesh.version != m.mesh_versions[i] do return true
	return false
}

mark_destroy :: proc(m: ^Mark) {
	delete(m.mesh_versions)
	m^ = {}
}

// SPDX-License-Identifier: MIT
// Stub paint package for the Paint tab and viewport wiring.
//
// NOTE: lanturn's paint1 branch replaces this file with the real texture painting
// implementation. Keep these signatures in step with paint1:
//   paint_prepare, paint_stroke_begin, paint_stroke_end, paint_stamp, paint_save_scene.
package paint

import "src:scene"
import "src:texture"

// Prepare a mesh group for painting. The stub never succeeds; paint1 unwraps and
// returns the paintable texture here.
paint_prepare :: proc(
	s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int,
) -> (tex: ^texture.Texture, ok: bool, message: string) {
	return nil, false, "painting is not available yet"
}

// Begin an undoable stroke. paint1 replaces this; the stub never starts one.
paint_stroke_begin :: proc(
	s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int,
) -> bool {
	return false
}

// Finish the active stroke (paint1 records one undo step). The stub does nothing.
paint_stroke_end :: proc(
	s: ^scene.Scene, h: ^scene.History, mesh_id: scene.Mesh_ID, group: int,
) -> bool {
	return false
}

// Stamp one soft brush dab. paint1 replaces this; the stub is a no-op.
paint_stamp :: proc(
	tex: ^texture.Texture, uv: [2]f32, radius_uv: f32,
	colour: scene.Vec3, hardness: f32, opacity: f32,
) {
}

// Write painted textures beside the scene. The stub has none, so it succeeds.
// paint1 replaces this with the real PNG writer.
paint_save_scene :: proc(s: ^scene.Scene, scene_path: string) -> bool {
	return true
}

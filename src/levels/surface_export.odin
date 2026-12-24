// SPDX-License-Identifier: GPL-2.0-or-later
// Plain note about game surfaces a target game cannot express, for export success messages.
package levels

import "core:strings"
import "src:scene"

// Return "" when the sky's picture is of a kind in skies (or there is none) and every used non-solid surface in lvl is in supported; otherwise one plain
// line naming the used unsupported surfaces in enum order. The caller owns a non-empty result.
surface_note :: proc(lvl: ^Level, supported: bit_set[scene.Game_Surface], skies := bit_set[scene.Sky_Kind]{}, allocator := context.allocator) -> string {
	if lvl == nil do return ""
	b: strings.Builder
	wrote := false
	for surface in scene.Game_Surface {
		if surface == .Solid do continue
		if surface in supported do continue
		if lvl.surfaces_used[surface] <= 0 do continue
		if !wrote {
			b = strings.builder_make(allocator)
			strings.write_string(&b, "surfaces skipped: ")
			wrote = true
		} else {
			strings.write_string(&b, ", ")
		}
		name := strings.to_lower(scene.game_surface_name(surface), context.temp_allocator)
		strings.write_string(&b, name)
	}
	if lvl.sky.image != "" && lvl.sky.image_kind not_in skies {
		if !wrote do b = strings.builder_make(allocator)
		else do strings.write_string(&b, "; ")
		strings.write_string(&b, "the sky's picture is left out: this game's sky is one tiled texture" if .Tiles in skies else "the sky's picture is left out: only its colours are written")
		wrote = true
	}
	if !wrote do return ""
	return strings.to_string(b)
}

// SPDX-License-Identifier: GPL-2.0-or-later
// Models that can't be made of brushes: misc_model entities, each with its MD3 beside the map. q3map2
// puts their triangles into the .bsp, so the game needs no file of them.
package quake3

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:games/quake"
import "src:levels"

// q3map2's spawnflags of a misc_model
@(private)
MODEL_SOLID :: 2   // every triangle stops players
@(private)
MODEL_LIGHTMAP :: 4   // lit like walls, not only at its corners

@(private)
Prop_File :: struct { name: string, bytes: []u8 }

// The level's props as model files (paths under the game folder) and the entities that place them;
// left_out says why the others aren't there. All in the temp allocator.
q3_props :: proc(lvl: ^levels.Level) -> (files: []Prop_File, entities: string, left_out: []string) {
	out := make([dynamic]Prop_File, context.temp_allocator)
	left := make([dynamic]string, context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	dir := levels.asset_dir(lvl)
	for &p in lvl.props {
		if len(p.mesh.faces) == 0 {
			append(&left, p.why)
			continue
		}
		m := p.mesh   // the lists it doesn't share are temporary
		m.positions = make([dynamic][3]f32, 0, len(p.mesh.positions), context.temp_allocator)
		for v in p.mesh.positions do append(&m.positions, v * quake.Q1_SCALE)
		m.corners = levels.prop_corners(&p, lvl.materials[p.material] if p.material >= 0 && p.material < len(lvl.materials) else {}, true)
		m.frames, m.frame_names, m.tags = nil, nil, nil
		m.groups = make([dynamic]string, context.temp_allocator)
		m.group_images = make([dynamic]string, context.temp_allocator)
		for material, g in levels.prop_materials(lvl, &p) {
			append(&m.groups, fmt.tprintf("part%d", g))
			append(&m.group_images, q3_material_surface_shader_name(dir, material, p.surface))
		}
		name := fmt.tprintf("models/%s/model%d.md3", dir, len(out))
		bytes, ok, why := quake.write_md3(m, name)
		if !ok {
			append(&left, fmt.tprintf("%s; as a model: %s", p.why, why))
			continue
		}
		defer delete(bytes)
		kept := make([]u8, len(bytes), context.temp_allocator)
		copy(kept, bytes)
		append(&out, Prop_File{name, kept})
		at := quake.to_quake(p.middle)
		fmt.sbprintf(&b, "{{\n\"classname\" \"misc_model\"\n\"model\" \"%s\"\n\"spawnflags\" \"%d\"\n\"origin\" \"%f %f %f\"\n}}\n",
			name, MODEL_LIGHTMAP if p.surface == .No_Collision || p.surface == .Water else MODEL_LIGHTMAP | MODEL_SOLID, at.x, at.y, at.z)
	}
	return out[:], strings.to_string(b), left[:]
}

@(private)
write_props :: proc(files: []Prop_File, dir: string) -> (message: string) {
	for f in files {
		path, _ := filepath.join({dir, f.name}, context.temp_allocator)
		_ = os.make_directory_all(filepath.dir(path))
		if os.write_entire_file(path, f.bytes) != nil do return fmt.aprintf("could not write %s", path)
	}
	return ""
}

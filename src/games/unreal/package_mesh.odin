// SPDX-License-Identifier: GPL-2.0-or-later
// UT2004's static meshes: ready-made triangle models (pillars, crates, whole buildings) that a
// map places many times over. They live in .usx packages or in the map itself.
package unreal

import "core:slice"
import "core:strings"
import "src:levels"

// One static mesh actor of the map: which mesh, and where.
@(private)
Mesh_Use :: struct {
	ref:       int,      // object reference in the map package
	placement: Placement,
	key:       string,   // lower-case "package.name", for grouping
}

Static_Mesh :: struct {
	positions: [][3]f32,
	normals:   [][3]f32,
	uvs:       [][2]f32,   // 0..1 across the texture, v downwards
	indices:   []u16,      // three to a triangle, into the lists above
	sections:  []Mesh_Section,
}

// A run of triangles that share a material.
Mesh_Section :: struct {
	first_index: int,
	triangles:   int,
	material:    int,   // object reference in the mesh's package
}

// Read a StaticMesh export (temp allocator).
read_static_mesh :: proc(p: ^Package, e: ^Export) -> (m: Static_Mesh, ok: bool) {
	props, r := export_props(p, e)
	r_take(&r, 25)   // bounding box
	r_take(&r, 16)   // bounding sphere
	section_count := read_count(&r, 14)
	m.sections = make([]Mesh_Section, section_count, context.temp_allocator)
	for &s in m.sections {
		r_u32(&r)   // drawn as a strip or not
		s.first_index = int(r_u16(&r))
		r_take(&r, 6)   // first and last vertex used, and a spare
		s.triangles = int(r_u16(&r))
	}
	r_take(&r, 25)   // the bounding box once more

	n := read_count(&r, 24)
	m.positions = make([][3]f32, n, context.temp_allocator)
	m.normals = make([][3]f32, n, context.temp_allocator)
	for i in 0 ..< n {
		m.positions[i] = r_vec(&r)
		m.normals[i] = r_vec(&r)
	}
	r_u32(&r)   // revision
	for _ in 0 ..< 2 {
		// two colour lists, not used
		colours := read_count(&r, 4)
		r_take(&r, colours * 4)
		r_u32(&r)
	}
	uv_sets := read_count(&r, 9)
	m.uvs = make([][2]f32, n, context.temp_allocator)
	for set in 0 ..< uv_sets {
		if r.bad do break
		count := read_count(&r, 8)
		for i in 0 ..< count {
			u, v := r_f32(&r), r_f32(&r)
			if set == 0 && i < n do m.uvs[i] = {u, v}
		}
		r_take(&r, 8)   // which coordinates, and a revision
	}
	index_count := read_count(&r, 2)
	m.indices = make([]u16, index_count, context.temp_allocator)
	for &ix in m.indices do ix = r_u16(&r)
	if r.bad do return {}, false

	// "Materials": one entry a section, each a small property list naming its material
	if pr := prop_find(props, "Materials"); pr != nil && pr.type == .Array {
		mr := Reader{data = pr.data}
		count := r_index(&mr)
		for i in 0 ..< count {
			if mr.bad do break
			entry := read_props(p, &mr)
			if i < len(m.sections) do m.sections[i].material = prop_object(entry, "Material")
		}
	}
	return m, true
}

// The package a mesh reference of the map points into ("" for the map) and its name there.
@(private)
mesh_key :: proc(p: ^Package, ref: int) -> string {
	return strings.to_lower(strings.concatenate({ref_package(p, ref), ".", ref_name(p, ref)}, context.temp_allocator), context.temp_allocator)
}

// Build every static mesh actor recorded in b.uses: one model for each mesh, holding all the
// places it stands. Returns how many actors' meshes could not be read.
@(private)
build_static_meshes :: proc(b: ^Build) -> (skipped: int) {
	for &u in b.uses do u.key = mesh_key(b.p, u.ref)
	slice.sort_by(b.uses[:], proc(x, y: Mesh_Use) -> bool { return x.key < y.key })
	for start := 0; start < len(b.uses); {
		end := start
		for end < len(b.uses) && b.uses[end].key == b.uses[start].key do end += 1
		uses := b.uses[start:end]
		start = end

		// the mesh: in the map, or by name in the package the map says
		ref := uses[0].ref
		pkg_name := strings.clone(ref_package(b.p, ref), context.temp_allocator)
		name := ref_name(b.p, ref)
		p := finder_package(b.finder, pkg_name)
		e: ^Export
		if p != nil do e = export_of(p, ref) if pkg_name == "" else find_export(p, "StaticMesh", name)
		mesh: Static_Mesh
		ok := false
		if e != nil do mesh, ok = read_static_mesh(p, e)
		if !ok {
			skipped += len(uses)
			continue
		}

		model := levels.Imported_Model{name = strings.clone(name), entity_index = -1}
		section_tex := make([]int, len(mesh.sections), context.temp_allocator)
		for s, i in mesh.sections do section_tex[i] = build_texture(b, p, pkg_name, s.material)
		for u in uses {
			sc := u.placement.main_scale * u.placement.post_scale
			mirrored := sc.x * sc.y * sc.z < 0
			for s, si in mesh.sections {
				for tri in 0 ..< s.triangles {
					at := s.first_index + tri * 3
					if at + 3 > len(mesh.indices) do break
					local, pts: [3][3]f32
					uvs: [3][2]f32
					normal: [3]f32
					good := true
					for k in 0 ..< 3 {
						vi := int(mesh.indices[at + k])
						if vi >= len(mesh.positions) {
							good = false
							break
						}
						local[k] = mesh.positions[vi]
						pts[k] = place_point(u.placement, local[k])
						normal += mesh.normals[vi]
						// build_face counts in texels of the texture's size as known so far
						uvs[k] = mesh.uvs[vi] * b.sources[section_tex[si]].size
					}
					if !good do continue
					build_face(b, &model, pts[:], uvs[:], seen_from(local[:], normal, pts[:], mirrored), section_tex[si])
				}
			}
		}
		append(&b.out.models, model)
	}
	return
}

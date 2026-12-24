// SPDX-License-Identifier: GPL-2.0-or-later
// Plain imported-level data shared by the BSP readers, and its conversion into scene meshes.
package levels

import "core:encoding/base64"
import "core:fmt"
import "core:image"
import "core:image/png"
import "core:math"
import "core:math/linalg"
import "core:strings"
import "src:maths"
import "src:scene"

// One textured corner of an imported face. Positions are already in odinray units and axes.
Imported_Corner :: struct {
	vertex:   u32,
	uv:       [2]f32,
	light_uv: [2]f32,   // in the model's lightmap atlas, in atlas pixels (see lightmap.odin)
}

Imported_Face :: struct {
	first, count: u32,   // corners in Imported_Model.corners
	texture:      int,   // index into Imported_Level.textures
}

// A BSP model owned by an entity: model 0 is the world, others usually brush entities.
Imported_Model :: struct {
	name:        string,   // entity classname/targetname, or "model N"
	model_index: int,      // index in the BSP models lump
	entity_index: int,     // index in the BSP entity list, or -1
	positions:   [dynamic]scene.Vec3,
	corners:     [dynamic]Imported_Corner,
	faces:       [dynamic]Imported_Face,
	lightmap:    Lightmap_Atlas,   // the baked light its faces read; empty when the level has none
}

Imported_Texture :: struct {
	name:       string,   // texture or shader name as stored in the BSP
	image_path: string,   // resolved file path or data: URI; "" means flat colour
	color:      scene.Vec3,   // flat fallback colour (linear)
	glow:       scene.Vec3,   // light its surfaces give off in the raytracer (a Quake III surface light)
	opacity:    f32,      // how opaque the game draws it see-through, 0 for solid
	fullbright: string,   // data: URI of the texels the game draws unlit (Quake's fullbright colours), or ""
}

Imported_Spawn :: struct {
	position: scene.Vec3,
	forward:  scene.Vec3,   // horizontal unit facing, odinray space
}

Imported_Light :: struct {
	position:   scene.Vec3,
	color:      scene.Vec3,   // hue with the largest component at 1
	brightness: f32,          // relative emission strength
	aim:        scene.Vec3,   // a spot's way, odinray space, unit length
	spot:       f32,          // a spot's cone half-angle in radians; 0 all round
}

Imported_Item :: struct {
	kind:     scene.Item_Kind,
	position: scene.Vec3,
}

// A terrain: res by res heights 0..1 (row z, column x) spread over size and centred on position
// as a Heightfield is. Its picture repeats every 2 * tile units.
Imported_Terrain :: struct {
	name:     string,
	res:      int,
	heights:  []f32,
	size:     scene.Vec3,
	position: scene.Vec3,
	texture:  int,   // index into Imported_Level.textures, -1 for none
	tile:     f32,
}

// A jump pad: its floor centre and where it lands the player (standing height).
Imported_Jump :: struct {
	position, landing: scene.Vec3,
}

// A teleporter: its floor centre, where it sends the player and the way they face there.
Imported_Teleport :: struct {
	position, destination, forward: scene.Vec3,
}

Imported_Level :: struct {
	models:    [dynamic]Imported_Model,
	textures:  [dynamic]Imported_Texture,
	spawns:    [dynamic]Imported_Spawn,
	items:     [dynamic]Imported_Item,
	lights:    [dynamic]Imported_Light,
	terrains:  [dynamic]Imported_Terrain,
	jumps:     [dynamic]Imported_Jump,
	teleports: [dynamic]Imported_Teleport,
}

destroy_imported_level :: proc(l: ^Imported_Level) {
	for &m in l.models {
		delete(m.name)
		delete(m.positions)
		delete(m.corners)
		delete(m.faces)
		lightmap_atlas_destroy(&m.lightmap)
	}
	delete(l.models)
	for t in l.terrains {
		delete(t.name)
		delete(t.heights)
	}
	delete(l.terrains)
	for t in l.textures {
		delete(t.name)
		delete(t.image_path)
		delete(t.fullbright)
	}
	delete(l.textures)
	delete(l.spawns)
	delete(l.items)
	delete(l.lights)
	delete(l.jumps)
	delete(l.teleports)
	l^ = {}
}

// Find or add a texture by name (case-insensitive, as the id Tech games treat names).
imported_add_texture :: proc(l: ^Imported_Level, name: string) -> int {
	for t, i in l.textures {
		if len(t.name) == len(name) && strings.equal_fold(t.name, name) do return i
	}
	append(&l.textures, Imported_Texture{
		name = strings.clone(name),
		color = flat_color_for_texture(name),
	})
	return len(l.textures) - 1
}

@(private)
linear_from_srgb_byte :: proc(b: u8) -> f32 {
	x := f32(b) / 255
	return x / 12.92 if x <= 0.04045 else math.pow((x + 0.055) / 1.055, 2.4)
}

// Stable, readable colour per texture name: FNV-1a picks a hue and moderate saturation/value.
flat_color_for_texture :: proc(name: string) -> scene.Vec3 {
	h := u32(2166136261)
	for i in 0 ..< len(name) {
		h ~= u32(name[i])
		h *= 16777619
	}
	hue := f32((h >> 8) & 0xffff) / 65535 * 6
	sat := 0.35 + f32((h >> 24) & 0x3f) / 63 * 0.35
	val := 0.55 + f32((h >> 4) & 0x3f) / 63 * 0.25
	c := val * (1 - sat)
	x := val * (1 - (sat * (hue - math.floor(hue))))
	// hsv sector
	r, g, b: f32
	switch int(math.floor(hue)) % 6 {
	case 0: r, g, b = val, x, c
	case 1: r, g, b = x, val, c
	case 2: r, g, b = c, val, x
	case 3: r, g, b = c, x, val
	case 4: r, g, b = x, c, val
	case:   r, g, b = val, c, x
	}
	return {
		linear_from_srgb_byte(u8(maths.to_srgb8(r))),
		linear_from_srgb_byte(u8(maths.to_srgb8(g))),
		linear_from_srgb_byte(u8(maths.to_srgb8(b))),
	}
}

// A 1 x 1 solid-colour PNG data URI for a group whose texture image was not found. Decoded
// game textures use quake.rgba_to_data_uri instead.
solid_color_data_uri :: proc(color: scene.Vec3) -> string {
	pix := make([dynamic]u8, 4, context.allocator)
	defer delete(pix)
	pix[0] = u8(maths.to_srgb8(color.x))
	pix[1] = u8(maths.to_srgb8(color.y))
	pix[2] = u8(maths.to_srgb8(color.z))
	pix[3] = 255
	img := image.Image{width = 1, height = 1, channels = 4, depth = 8, pixels = pix}
	png_bytes: [dynamic]u8
	if png.save_to_buffer(&png_bytes, &img, allocator = context.allocator) != nil {
		delete(png_bytes)
		return ""
	}
	defer delete(png_bytes)
	b64, berr := base64.encode(png_bytes[:], base64.ENC_TABLE, context.allocator)
	if berr != nil {
		delete(b64)
		return ""
	}
	defer delete(b64)
	return strings.concatenate({"data:image/png;base64,", b64})
}

@(private)
group_image_for :: proc(tex: Imported_Texture) -> string {
	if tex.image_path != "" do return strings.clone(tex.image_path)
	color := tex.color
	if color == {} do color = flat_color_for_texture(tex.name)
	return solid_color_data_uri(color)
}

// Turn plain imported level data into plain scene meshes: one mesh per imported model, one
// group per texture used by that model, and a per-group image (a found image path/data URI or
// a flat colour image from the texture name). Caller destroys each mesh with scene.mesh_destroy.
build_imported_meshes :: proc(imp: ^Imported_Level) -> (meshes: []scene.Mesh, names: []string, ok: bool, message: string) {
	if imp == nil do return nil, nil, false, fmt.aprintf("no imported level")
	meshes = make([]scene.Mesh, len(imp.models))
	names = make([]string, len(imp.models))
	for model, mi in imp.models {
		m := &meshes[mi]
		names[mi] = strings.clone(model.name)
		m.import_color = {1, 1, 1}
		m.has_import_color = true
		m.version = 1
		append(&m.positions, ..model.positions[:])
		lit := model.lightmap.height > 0
		if lit do m.lightmap = lightmap_atlas_uri(&imp.models[mi].lightmap)
		atlas_size := [2]f32{f32(max(model.lightmap.width, 1)), f32(max(model.lightmap.height, 1))}
		group_for_tex := make([]int, len(imp.textures), context.temp_allocator)
		for &g in group_for_tex do g = -1
		for face in model.faces {
			if face.count < 3 do continue
			first := int(face.first)
			count := int(face.count)
			if first < 0 || count < 0 || first + count > len(model.corners) do continue
			if face.texture < 0 || face.texture >= len(imp.textures) do continue
			if group_for_tex[face.texture] < 0 {
				tex := imp.textures[face.texture]
				gi := len(m.groups)
				if gi >= int(max(u16)) do continue
				append(&m.groups, strings.clone(tex.name))
				append(&m.group_images, strings.clone(tex.name))
				append(&m.group_texture_paths, group_image_for(tex))
				append(&m.group_alpha_cutoff, 0)
				append(&m.group_alpha_invert, false)
				if tex.glow != {} {
					for len(m.group_emission) < gi do append(&m.group_emission, scene.Vec3{})
					append(&m.group_emission, tex.glow)
				}
				if tex.opacity > 0 {
					for len(m.group_opacity) < gi do append(&m.group_opacity, 0)
					append(&m.group_opacity, tex.opacity)
				}
				if tex.fullbright != "" {
					for len(m.group_fullbright) < gi do append(&m.group_fullbright, strings.clone(""))
					append(&m.group_fullbright, strings.clone(tex.fullbright))
				}
				group_for_tex[face.texture] = gi
			}
			gi := group_for_tex[face.texture]
			good := true
			base_corner := len(m.corners)
			for k in 0 ..< count {
				c := model.corners[first + k]
				if int(c.vertex) >= len(m.positions) {
					good = false
					break
				}
				append(&m.corners, scene.Mesh_Corner{vertex = c.vertex, uv = c.uv, light_uv = c.light_uv / atlas_size if lit else {}})
			}
			if !good {
				resize(&m.corners, base_corner)
				continue
			}
			append(&m.faces, scene.Mesh_Face{first = u32(base_corner), count = u32(count), group = u16(gi)})
		}
	}
	return meshes, names, true, ""
}

Import_Options :: struct {
	at: scene.Vec3,   // offset added to every imported model and spawn
}

Import_Result :: struct {
	nodes:     [dynamic]scene.Node_ID,
	spawns:    [dynamic]scene.Node_ID,
	meshes:    [dynamic]scene.Mesh_ID,
	materials: [dynamic]scene.Material_ID,
}

destroy_import_result :: proc(r: ^Import_Result) {
	delete(r.nodes)
	delete(r.spawns)
	delete(r.meshes)
	delete(r.materials)
	r^ = {}
}

// Add an imported level to a scene: one mesh node per imported model, one terrain node per
// terrain (its heights move to the scene), one Player_Start node per spawn and one Item node
// per pickup. With a history, all nodes are one undo action. The returned
// result owns its lists.
add_imported_level :: proc(s: ^scene.Scene, history: ^scene.History, imp: ^Imported_Level, options := Import_Options{}) -> (result: Import_Result, ok: bool, message: string) {
	if s == nil do return {}, false, fmt.aprintf("no scene to import into")
	if imp == nil do return {}, false, fmt.aprintf("no imported level")
	meshes, names, mok, mmsg := build_imported_meshes(imp)
	if !mok {
		delete(meshes)
		delete(names)
		return {}, false, mmsg
	}
	defer {
		delete(meshes)
		for n in names do delete(n)
		delete(names)
	}
	from := history.at if history != nil else 0
	white := scene.Material_ID(0)
	if len(meshes) > 0 || len(imp.spawns) > 0 || len(imp.items) > 0 || len(imp.jumps) > 0 || len(imp.teleports) > 0 {
		white = scene.add_material_step(s, history, scene.Material{color = {1, 1, 1}, roughness = 0.7})
		append(&result.materials, white)
	}
	for &m, mi in meshes {
		// Every model with faces becomes its own mesh. A model with none (a trigger brush) is
		// left out: there is nothing to draw, and a saved empty mesh file would not open again.
		if len(m.faces) == 0 {
			scene.mesh_destroy(&m)
			continue
		}
		id := scene.add_mesh(s, m)
		m = {}   // ownership moved to the scene
		append(&result.meshes, id)
		name := names[mi] if names[mi] != "" else "mesh"
		kind := scene.Node_Kind(scene.Shape(scene.Mesh_Ref{mesh = id}))
		node := scene.add_node_step(s, history, name, kind, options.at, white) if history != nil else scene.add_node(s, name, kind, options.at, white)
		append(&result.nodes, node)
	}
	for &t in imp.terrains {
		if t.res < 2 || len(t.heights) != t.res * t.res do continue
		// its own material: a terrain shows one picture laid from above, not the faces' textures
		mat := scene.Material{color = {1, 1, 1}, roughness = 0.9}
		if t.texture >= 0 && t.texture < len(imp.textures) {
			tex := imp.textures[t.texture]
			if tex.image_path != "" {
				mat.pattern = {kind = .Picture, scale = t.tile if t.tile > 0 else 1, picture = scene.picture_intern(tex.image_path)}
			} else {
				mat.color = tex.color
			}
		}
		mid := scene.add_material_step(s, history, mat)
		append(&result.materials, mid)
		// heights not made from a seed: saved beside the scene, as sculpted heights are
		kind := scene.Node_Kind(scene.Shape(scene.Heightfield{res = {t.res, t.res}, samples = t.heights, size = t.size, roughness = 0.5, sculpted = true}))
		t.heights = nil   // the scene owns them now
		name := t.name if t.name != "" else "Terrain"
		node := scene.add_node_step(s, history, name, kind, options.at + t.position, mid) if history != nil else scene.add_node(s, name, kind, options.at + t.position, mid)
		append(&result.nodes, node)
	}
	starts: for sp, i in imp.spawns {
		// Quake maps mark one start for each kind of game in the same place: one is enough.
		for other in imp.spawns[:i] do if other == sp do continue starts
		f := sp.forward
		fl := maths.length({f.x, 0, f.z})
		angle := f32(0)
		if fl > 1e-6 do angle = math.atan2(-f.z, f.x)
		rotation := linalg.quaternion_from_euler_angle_y_f32(angle)
		if history != nil {
			node := scene.add_node_step(s, history, "Player start", scene.Node_Kind(scene.Player_Start{}), options.at + sp.position, white)
			// add_node_step snapshots the node before rotation, so record the turn as a step in
			// the same undo action or redo would restore an unrotated player start.
			vals := scene.node_values(scene.find_node(s, node))
			vals.xform.rotation = rotation
			scene.set_node(s, history, node, vals)
			append(&result.spawns, node)
		} else {
			node := scene.add_node(s, "Player start", scene.Node_Kind(scene.Player_Start{}), options.at + sp.position, white)
			scene.find_node(s, node).xform.rotation = rotation
			append(&result.spawns, node)
		}
	}
	for it in imp.items {
		name := scene.item_display_name(it.kind)
		kind := scene.Node_Kind(scene.Item{kind = it.kind})
		node := scene.add_node_step(s, history, name, kind, options.at + it.position, white) if history != nil else scene.add_node(s, name, kind, options.at + it.position, white)
		append(&result.nodes, node)
	}
	// Jump pads and teleporters, each with the Arrival it points at (made first, so the pad can
	// name it). An arrival turned the way the player faces there.
	add_marker :: proc(s: ^scene.Scene, history: ^scene.History, name: string, kind: scene.Node_Kind, at: scene.Vec3, mat: scene.Material_ID, forward := scene.Vec3{}) -> scene.Node_ID {
		node := scene.add_node_step(s, history, name, kind, at, mat) if history != nil else scene.add_node(s, name, kind, at, mat)
		if maths.length(scene.Vec3{forward.x, 0, forward.z}) > 1e-6 {
			v := scene.node_values(scene.find_node(s, node))
			v.xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.atan2(-forward.z, forward.x))
			if history != nil do scene.set_node(s, history, node, v)
			else do scene.find_node(s, node).xform = v.xform
		}
		return node
	}
	for j in imp.jumps {
		land := add_marker(s, history, "Landing", scene.Arrival{}, options.at + j.landing, white)
		pad := add_marker(s, history, "Jump pad", scene.Jump_Pad{landing = land}, options.at + j.position, white)
		append(&result.nodes, pad, land)
	}
	for t in imp.teleports {
		arrive := add_marker(s, history, "Destination", scene.Arrival{}, options.at + t.destination, white, t.forward)
		tele := add_marker(s, history, "Teleporter", scene.Teleporter{destination = arrive}, options.at + t.position, white)
		append(&result.nodes, tele, arrive)
	}
	for li in imp.lights {
		// A Lamp as bright as the light, so it exports back to the same light value.
		kind := scene.Node_Kind(scene.Lamp{color = li.color, brightness = max(li.brightness, 0.05) / LAMP_LIGHT, radius = scene.LAMP_DEFAULT.radius, spot = li.spot})
		node := scene.add_node_step(s, history, "Light", kind, options.at + li.position, white) if history != nil else scene.add_node(s, "Light", kind, options.at + li.position, white)
		// A spot is turned so its -Y axis, the way a lamp shines, points along the light's aim; as
		// for player starts, the turn is its own step in the same undo action.
		if li.spot > 0 {
			v := scene.node_values(scene.find_node(s, node))
			v.xform.rotation = linalg.quaternion_between_two_vector3(scene.Vec3{0, -1, 0}, li.aim)
			if history != nil {
				scene.set_node(s, history, node, v)
			} else {
				scene.find_node(s, node).xform = v.xform
			}
		}
		append(&result.nodes, node)
	}
	if history != nil do scene.one_action(history, from)
	return result, true, ""
}

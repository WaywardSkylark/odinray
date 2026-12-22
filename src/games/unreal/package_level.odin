// SPDX-License-Identifier: GPL-2.0-or-later
// Open an Unreal Tournament (.unr) or UT2004 (.ut2) map as plain imported-level data. What is
// seen comes from the compiled level the package holds (an Unreal map is solid rock that brushes
// add to and carve from, so the brushes themselves would show rooms inside out); doors and
// lifts, which the compiled level leaves out, come from their own brushes.
package unreal

import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strings"
import "src:games/quake"
import "src:levels"
import "src:maths"
import "src:scene"
import "src:texture"

Csg_Oper :: enum u8 {
	Active   = 0,   // the editor's own builder brush, not part of the level
	Add      = 1,
	Subtract = 2,
}

// A brush as the mapper placed it. Not shown by read_map_level; kept for tools that want the
// level's building blocks rather than its walls.
Brush :: struct {
	name:      string,
	class:     string,
	oper:      Csg_Oper,
	flags:     u32,
	placement: Placement,
	polys:     []Poly,
}

// Every brush actor of the package, movers included (temp allocator).
read_brushes :: proc(p: ^Package) -> []Brush {
	out := make([dynamic]Brush, 0, 64, context.temp_allocator)
	for &e in p.exports {
		if e.class == 0 do continue
		props, r := export_props(p, &e)
		if r.bad do continue
		me := export_of(p, prop_object(props, "Brush"))
		if me == nil do continue
		model, mok := read_model(p, me)
		if !mok do continue
		pe := export_of(p, model.polys)
		if pe == nil do continue
		polys, pok := read_polys(p, pe)
		if !pok do continue
		append(&out, Brush{
			name = e.name,
			class = export_class(p, &e),
			oper = Csg_Oper(prop_byte(props, "CsgOper")),
			flags = u32(prop_int(props, "PolyFlags")),
			placement = placement_of(p, props),
			polys = polys,
		})
	}
	return out[:]
}

// Where a texture of the level comes from: an object reference in the map ("") or in another
// package, by name.
@(private)
Texture_Source :: struct {
	pkg:      string,
	ref:      int,
	size:     [2]f32,   // full size in texels; a guess until the texture is read
	resolved: bool,
}

@(private)
Build :: struct {
	p:       ^Package,
	out:     ^levels.Imported_Level,
	finder:  ^Texture_Finder,
	sources: [dynamic]Texture_Source,   // one per out.textures entry
	game:    quake.Item_Game,
	scale:   f32,
	missing: int,   // textures not found
	uses:    [dynamic]Mesh_Use,   // UT2004 static mesh actors, built at the end
}

// "Package.Name", the way the editor shows a texture.
@(private)
texture_label :: proc(p: ^Package, pkg_name: string, ref: int) -> string {
	from := pkg_name
	if from == "" do from = ref_package(p, ref)
	if from == "" do from = "MyLevel"
	return fmt.tprintf("%s.%s", from, ref_name(p, ref))
}

// The level texture for an object reference of package p (the map when pkg_name is ""), added
// on first use. -1 for no texture.
@(private)
build_texture :: proc(b: ^Build, p: ^Package, pkg_name: string, ref: int) -> int {
	label := "none" if ref == 0 else texture_label(p, pkg_name, ref)
	idx := levels.imported_add_texture(b.out, label)
	if idx == len(b.sources) {
		append(&b.sources, Texture_Source{pkg = strings.clone(pkg_name, context.temp_allocator), ref = ref, size = {256, 256}, resolved = ref == 0})
	}
	return idx
}

// Read every texture not read yet, package by package so each file is opened once.
@(private)
build_resolve_textures :: proc(b: ^Build) {
	Pending :: struct { key: string, index: int }
	order := make([dynamic]Pending, 0, len(b.sources), context.temp_allocator)
	for &s, i in b.sources {
		if s.resolved do continue
		key := strings.to_lower(s.pkg if s.pkg != "" else ref_package(b.p, s.ref), context.temp_allocator)
		append(&order, Pending{key, i})
	}
	slice.sort_by(order[:], proc(x, y: Pending) -> bool { return x.key < y.key })
	for pending in order {
		i := pending.index
		s := &b.sources[i]
		s.resolved = true
		pic, ok := texture_finder_read(b.finder, s.pkg, s.ref, texture.PACKAGE_VIEW_SIDE)
		if !ok {
			b.missing += 1
			continue
		}
		s.size = {f32(pic.width), f32(pic.height)}
		tex := &b.out.textures[i]
		if pic.path != "" {
			tex.image_path = picture_ref(pic)
			continue
		}
		// a texture of the map's own goes into the scene: an export may write over that file
		if pic.smaller do pic, _ = read_texture(b.p, &b.p.exports[pic.export])
		if uri := picture_uri(pic); uri != "" do tex.image_path = uri
	}
}

@(private)
newell :: proc(pts: [][3]f32) -> (n: [3]f32) {
	for a, i in pts {
		c := pts[(i + 1) % len(pts)]
		n.x += (a.y - c.y) * (a.z + c.z)
		n.y += (a.z - c.z) * (a.x + c.x)
		n.z += (a.x - c.x) * (a.y + c.y)
	}
	return
}

// Add one polygon to a model. pts are in Unreal world space with texel coordinates uv; normal
// is the side it is seen from. Swapping y and z mirrors the world, so the corners go in the
// order that is anticlockwise about the normal after the swap.
@(private)
build_face :: proc(b: ^Build, model: ^levels.Imported_Model, pts: [][3]f32, uv: [][2]f32, normal: [3]f32, texture: int) {
	if len(pts) < 3 do return
	n := newell(pts)
	reverse := maths.dot(scene.Vec3(n), scene.Vec3(normal)) > 0
	first := len(model.corners)
	size := b.sources[texture].size
	for k in 0 ..< len(pts) {
		i := len(pts) - 1 - k if reverse else k
		append(&model.positions, from_unreal(pts[i], b.game))
		append(&model.corners, levels.Imported_Corner{
			vertex = u32(len(model.positions) - 1),
			uv = {uv[i].x / size.x, 1 - uv[i].y / size.y},
		})
	}
	append(&model.faces, levels.Imported_Face{first = u32(first), count = u32(len(pts)), texture = texture})
}

// The side a placed polygon is seen from: local_normal says it for the polygon's own points, and
// a mirroring scale turns the placed points over.
@(private)
seen_from :: proc(local: [][3]f32, local_normal: [3]f32, placed: [][3]f32, mirrored: bool) -> [3]f32 {
	normal := newell(placed)
	if (maths.dot(scene.Vec3(newell(local)), scene.Vec3(local_normal)) < 0) != mirrored do normal = -normal
	return normal
}

@(private)
surface_hidden :: proc(flags: u32) -> bool {
	return flags & (PF_INVISIBLE | PF_FAKE_BACKDROP | PF_PORTAL) != 0
}

// The compiled level as one model named "world".
@(private)
build_world :: proc(b: ^Build, m: ^Model) {
	surf_tex := make([]int, len(m.surfs), context.temp_allocator)
	for s, i in m.surfs {
		surf_tex[i] = -1 if surface_hidden(s.flags) else build_texture(b, b.p, "", s.texture)
	}
	model := levels.Imported_Model{name = strings.clone("world"), entity_index = -1}
	pts := make([dynamic][3]f32, 0, 16, context.temp_allocator)
	uvs := make([dynamic][2]f32, 0, 16, context.temp_allocator)
	// (read_model has checked that every number below lies inside its list)
	for node in m.nodes {
		if node.count < 3 || surf_tex[node.surf] < 0 do continue
		s := m.surfs[node.surf]
		base, tu, tv := m.points[s.base], m.vectors[s.texture_u], m.vectors[s.texture_v]
		clear(&pts)
		clear(&uvs)
		for k in 0 ..< node.count {
			pt := m.points[m.verts[node.vert_pool + k]]
			d := scene.Vec3(pt - base)
			append(&pts, pt)
			append(&uvs, [2]f32{maths.dot(d, scene.Vec3(tu)), maths.dot(d, scene.Vec3(tv))} + s.pan)
		}
		if s.flags & PF_TRANSLUCENT != 0 do b.out.textures[surf_tex[node.surf]].opacity = 0.5
		build_face(b, &model, pts[:], uvs[:], m.vectors[s.normal], surf_tex[node.surf])
	}
	append(&b.out.models, model)
}

// A door or lift: its brush's polygons, placed where the actor stands.
@(private)
build_mover :: proc(b: ^Build, br: Brush) {
	texs := make([]int, len(br.polys), context.temp_allocator)
	for po, i in br.polys {
		texs[i] = -1 if surface_hidden(po.flags) else build_texture(b, b.p, "", po.texture)
	}
	model := levels.Imported_Model{name = strings.clone(br.name), entity_index = -1}
	pl := br.placement
	sc := pl.main_scale * pl.post_scale
	mirrored := sc.x * sc.y * sc.z < 0
	for po, i in br.polys {
		if texs[i] < 0 do continue
		pts := make([][3]f32, len(po.vertices), context.temp_allocator)
		uvs := make([][2]f32, len(po.vertices), context.temp_allocator)
		for v, k in po.vertices {
			d := scene.Vec3(v - po.base)
			uvs[k] = [2]f32{maths.dot(d, scene.Vec3(po.texture_u)), maths.dot(d, scene.Vec3(po.texture_v))} + po.pan
			pts[k] = place_point(pl, v)
		}
		build_face(b, &model, pts, uvs, seen_from(po.vertices, po.normal, pts, mirrored), texs[i])
	}
	if len(model.faces) == 0 {
		delete(model.name)
		delete(model.positions)
		delete(model.corners)
		delete(model.faces)
		return
	}
	append(&b.out.models, model)
}

// The pickup class an actor stands for. UT99 maps place the pickup itself; UT2004 maps mostly
// place the base it appears on: a weapon base naming its weapon (RocketLauncher, whose pickup is
// RocketLauncherPickup) or a charger (HealthCharger for HealthPack).
@(private)
pickup_class :: proc(p: ^Package, class: string, props: []Prop) -> string {
	if weapon := prop_object(props, "WeaponType"); weapon != 0 do return fmt.tprintf("%sPickup", ref_name(p, weapon))
	if strings.has_suffix(class, "Charger") do return fmt.tprintf("%sPack", class[:len(class) - len("Charger")])
	return class
}

@(private)
class_is_light :: proc(class: string) -> bool {
	lower := strings.to_lower(class, context.temp_allocator)
	return strings.has_suffix(lower, "light") && lower != "sunlight"
}

@(private)
build_light :: proc(b: ^Build, class: string, props: []Prop) {
	// what a plain Light is when its properties say nothing: white, brightness 64, radius 64
	// (UT2004 keeps both as floats)
	light := levels.Imported_Light{
		position = from_unreal(prop_vec(props, "Location"), b.game),
		color = light_colour(prop_byte(props, "LightHue", 0), prop_byte(props, "LightSaturation", 255)),
		brightness = light_brightness(prop_byte(props, "LightBrightness", int(prop_float(props, "LightBrightness", 64))), prop_byte(props, "LightRadius", int(prop_float(props, "LightRadius", 64))), b.scale),
	}
	if strings.equal_fold(class, "Spotlight") || prop_byte(props, "LightEffect", 0) == UT2_LIGHT_SPOT {
		light.aim = from_unreal_dir(rotate({1, 0, 0}, prop_rot(props, "Rotation")))
		light.spot = math.acos(1 - f32(prop_byte(props, "LightCone", 128)) / 256)   // as the writers say it
	}
	append(&b.out.lights, light)
}

// Read a map package into imported-level data. finder may be nil (no game folder: only textures
// stored in the map itself are shown). On success message is "" or a plain note of what was
// left out; on failure a plain error. The message is owned by the caller.
@(private)
Pending_Pad :: struct {
	location, velocity: [3]f32,
	height:             f32,   // its CollisionHeight: the floor is this far under its middle
	target:             int,   // JumpTarget, an object reference (0: none)
	event:              string,   // a Kicker's Event: the Tag of what marks its landing
}

@(private)
Pending_Teleporter :: struct {
	location:    [3]f32,
	yaw, height: f32,
	tag, url:    string,
}

// A Name or String property's text ("" when missing).
@(private)
prop_text :: proc(p: ^Package, props: []Prop, name: string) -> string {
	pr := prop_find(props, name)
	if pr == nil do return ""
	r := Reader{data = pr.data}
	#partial switch pr.type {
	case .Name:        return pkg_name(p, r_index(&r))
	case .String, .Str: return r_string(&r)
	}
	return ""
}

read_map_level :: proc(data: []u8, finder: ^Texture_Finder = nil) -> (out: levels.Imported_Level, ok: bool, message: string) {
	p, pok, pmsg := read_package(data)
	if !pok do return {}, false, pmsg
	defer destroy_package(&p)
	own_finder: Texture_Finder
	defer texture_finder_destroy(&own_finder)
	f := finder if finder != nil else &own_finder
	f.map_pkg = &p
	defer f.map_pkg = nil

	b := Build{p = &p, out = &out, finder = f, game = package_game(&p)}
	b.scale = unreal_scale(b.game)
	b.sources.allocator = context.temp_allocator
	b.uses.allocator = context.temp_allocator

	// the level's own model is the one with compiled faces that no actor uses as its brush
	brush_models := make(map[int]bool, 64, context.temp_allocator)
	pads := make([dynamic]Pending_Pad, 0, 8, context.temp_allocator)
	teleporters := make([dynamic]Pending_Teleporter, 0, 8, context.temp_allocator)
	spots := make([dynamic]Pending_Teleporter, 0, 8, context.temp_allocator)
	terrains, meshes_skipped, terrain_holes := 0, 0, 0
	for &e in p.exports {
		if e.class == 0 do continue
		class := export_class(&p, &e)
		switch {
		case strings.equal_fold(class, "Model"), strings.equal_fold(class, "Polys"), strings.equal_fold(class, "Texture"), strings.equal_fold(class, "Palette"):
			continue
		}
		props, r := export_props(&p, &e)
		if r.bad || len(props) == 0 do continue
		if ref := prop_object(props, "Brush"); ref != 0 do brush_models[ref] = true
		switch {
		case strings.equal_fold(class, "PlayerStart"):
			append(&out.spawns, levels.Imported_Spawn{
				position = from_unreal(scene.Vec3(prop_vec(props, "Location")) - start_lift(b.game), b.game),
				forward = forward_from_yaw(f32(prop_rot(props, "Rotation")[1])),
			})
		case strings.equal_fold(class, "TerrainInfo"):
			if pt, hidden, tok := read_terrain(&b, props, e.name); tok {
				append(&out.terrains, pt)
				terrain_holes += hidden
			} else {
				terrains += 1   // its heightmap could not be read, or the game draws none of it
			}
		case strings.has_suffix(strings.to_lower(class, context.temp_allocator), "kicker"),
		     strings.has_suffix(strings.to_lower(class, context.temp_allocator), "jumppad"):
			velocity := prop_vec(props, "KickVelocity") if prop_find(props, "KickVelocity") != nil else prop_vec(props, "JumpVelocity")
			append(&pads, Pending_Pad{location = prop_vec(props, "Location"), velocity = velocity,
				height = prop_float(props, "CollisionHeight", player_half_height(b.game)), target = prop_object(props, "JumpTarget"),
				event = prop_text(&p, props, "Event")})
		case strings.equal_fold(class, "JumpSpot"):   // a Kicker's Event may name one: where it lands
			append(&spots, Pending_Teleporter{location = prop_vec(props, "Location"), tag = prop_text(&p, props, "Tag")})
		case strings.has_suffix(strings.to_lower(class, context.temp_allocator), "teleporter"):
			append(&teleporters, Pending_Teleporter{location = prop_vec(props, "Location"), yaw = f32(prop_rot(props, "Rotation")[1]),
				height = prop_float(props, "CollisionHeight", player_half_height(b.game)), tag = prop_text(&p, props, "Tag"), url = prop_text(&p, props, "URL")})
		case class_is_light(class):
			build_light(&b, class, props)
		case prop_object(props, "StaticMesh") != 0:
			append(&b.uses, Mesh_Use{ref = prop_object(props, "StaticMesh"), placement = placement_of(&p, props)})
		case:
			if kind, is_item := item_kind_for_class(pickup_class(&p, class, props), b.game); is_item {
				append(&out.items, levels.Imported_Item{kind = kind, position = from_unreal(prop_vec(props, "Location"), b.game)})
			}
		}
	}

	// A pad lands at its JumpTarget, or where its throw comes down; a teleporter goes to the one
	// whose Tag its URL names (one with no URL, or one to another level, is only a way in).
	for pad in pads {
		landing := kick_landing(pad.location, pad.velocity, b.game)
		if pad.event != "" do for sp in spots do if strings.equal_fold(sp.tag, pad.event) do landing = sp.location
		if pad.target > 0 && pad.target <= len(p.exports) {
			if target_props, tr := export_props(&p, &p.exports[pad.target - 1]); !tr.bad && prop_find(target_props, "Location") != nil {
				landing = prop_vec(target_props, "Location")
			}
		}
		append(&out.jumps, levels.Imported_Jump{position = from_unreal(pad.location - {0, 0, pad.height}, b.game), landing = from_unreal(landing, b.game)})
	}
	for t in teleporters {
		if t.url == "" do continue
		for d in teleporters do if strings.equal_fold(d.tag, t.url) {
			append(&out.teleports, levels.Imported_Teleport{position = from_unreal(t.location - {0, 0, t.height}, b.game),
				destination = from_unreal(d.location - start_lift(b.game), b.game), forward = forward_from_yaw(d.yaw)})
			break
		}
	}

	world: Model
	have_world, unreadable := false, false
	for &e, i in p.exports {
		if e.class == 0 || (i + 1) in brush_models || !strings.equal_fold(export_class(&p, &e), "Model") do continue
		m, mok := read_model(&p, &e)
		if !mok || !m.sound {
			unreadable = true
			continue
		}
		if len(m.nodes) <= len(world.nodes) do continue
		world, have_world = m, true
	}
	brushes := read_brushes(&p)
	is_mover :: proc(br: Brush) -> bool {
		return strings.contains(strings.to_lower(br.class, context.temp_allocator), "mover")
	}
	// Textures first, all in one go: a face's mapping needs its texture's size, and reading them
	// together opens each of the game's packages once rather than once for every door.
	if have_world {
		for sf in world.surfs do if !surface_hidden(sf.flags) do build_texture(&b, &p, "", sf.texture)
	}
	for br in brushes {
		if !is_mover(br) do continue
		for po in br.polys do if !surface_hidden(po.flags) do build_texture(&b, &p, "", po.texture)
	}
	build_resolve_textures(&b)
	if have_world do build_world(&b, &world)
	for br in brushes do if is_mover(br) do build_mover(&b, br)
	meshes_skipped = build_static_meshes(&b)
	build_resolve_textures(&b)

	if len(out.models) == 0 && len(out.spawns) == 0 && len(out.lights) == 0 && len(out.terrains) == 0 {
		levels.destroy_imported_level(&out)
		if unreadable do return {}, false, fmt.aprintf("this map's walls could not be read (package version %d is laid out differently)", p.version)
		return {}, false, fmt.aprintf("this Unreal package holds no level (is it a map?)")
	}
	notes := make([dynamic]string, 0, 4, context.temp_allocator)
	if !have_world && unreadable {
		append(&notes, fmt.tprintf("the walls could not be read (package version %d is laid out differently)", p.version))
	} else if !have_world {
		append(&notes, "no walls found")
	}
	if b.missing > 0 && len(f.index) == 0 {
		append(&notes, fmt.tprintf("%d textures not found (choose the game folder in Level)", b.missing))
	} else if b.missing > 0 {
		append(&notes, fmt.tprintf("%d textures not found in the game folder", b.missing))
	}
	if terrains > 0 do append(&notes, fmt.tprintf("%d terrain left out", terrains))
	if terrain_holes > 0 do append(&notes, fmt.tprintf("%d terrain holes shown filled", terrain_holes))
	if meshes_skipped > 0 do append(&notes, fmt.tprintf("%d meshes not found", meshes_skipped))
	if len(notes) > 0 do message = strings.join(notes[:], "; ")
	return out, true, message
}

// Open a map file, looking for its textures in game_dir and in the game folder the map is in.
load_map_level :: proc(path: string, game_dir: string = "") -> (out: levels.Imported_Level, ok: bool, message: string) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil do return {}, false, fmt.aprintf("could not read %s", path)
	defer delete(data)
	finder := Texture_Finder{index = package_index_for_map(game_dir, path)}
	defer texture_finder_destroy(&finder)
	return read_map_level(data, &finder)
}

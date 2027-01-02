// SPDX-License-Identifier: GPL-2.0-or-later
// What a scene is made of. The editor changes a Scene; the viewport and the raytracer only read one.
package scene

import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:sync"
import "src:maths"

Vec3 :: maths.Vec3
Mat4 :: maths.Mat4
Ray  :: maths.Ray

Node_ID     :: distinct u32
Material_ID :: distinct u32

Transform :: struct { position: Vec3, rotation: quaternion128, scale: Vec3 }

Sphere      :: struct { radius: f32 }
Box         :: struct { size: Vec3 }
Cylinder    :: struct { radius, height: f32 }
Cone        :: struct { radius, height: f32 }   // base radius; centred like the cylinder, point up
Torus       :: struct { major, minor: f32 }
Plane       :: struct {}                                           // y = 0 in its own space, facing up
// A terrain: res[0] columns along X by res[1] rows along Z, heights 0..1 at samples[z * res[0] + x],
// spread over size.x by size.z and raised by size.y. The scene owns the samples. An untouched
// terrain is rebuilt from its seed on load; a sculpted one also keeps its heights in a side file.
// The sculpt fields track whether the heights differ from the seed, the last change version, and
// which grid rectangle (inclusive sample coordinates) changed since the renderer last looked.
Heightfield :: struct {
	res: [2]int,
	samples: []f32,
	size: Vec3,
	seed: u64,
	roughness: f32,
	sculpted: bool,
	version: u64,
	dirty: bool,
	dirty_min: [2]int,
	dirty_max: [2]int,
}

// Remember that the samples in the inclusive rectangle [min_x..max_x] x [min_z..max_z] changed.
// An already dirty terrain keeps the union of its old and new rectangles.
terrain_mark_dirty :: proc(hf: ^Heightfield, min_x, min_z, max_x, max_z: int) {
	if hf == nil do return
	if hf.dirty {
		hf.dirty_min[0] = min(hf.dirty_min[0], min_x)
		hf.dirty_min[1] = min(hf.dirty_min[1], min_z)
		hf.dirty_max[0] = max(hf.dirty_max[0], max_x)
		hf.dirty_max[1] = max(hf.dirty_max[1], max_z)
	} else {
		hf.dirty_min = {min_x, min_z}
		hf.dirty_max = {max_x, max_z}
	}
	hf.dirty = true
}

// The renderer has caught up with the dirty rectangle.
terrain_dirty_clear :: proc(hf: ^Heightfield) {
	if hf == nil do return
	hf.dirty = false
}
Mesh_Ref    :: struct { mesh: Mesh_ID }                            // a polygon mesh held in Scene.meshes (mesh.odin)

Shape  :: union { Sphere, Box, Cylinder, Torus, Plane, Heightfield, Mesh_Ref, Cone }
CSG_Op :: enum { Union, Difference, Intersection }
Group  :: struct {}
Player_Start :: struct {}   // a spawn marker for exported levels; ignored by the raytracer

Item_Kind :: enum {
	Health,
	Mega_Health,
	Armor,
	Heavy_Armor,
	Shotgun,
	Machine_Gun,
	Grenade_Launcher,
	Rocket_Launcher,
	Lightning_Gun,
	Railgun,
	Plasma_Gun,
	Shells,
	Bullets,
	Grenades,
	Rockets,
	Cells,
	Slugs,
	// Added after the first seventeen, and kept after them so a game's shared class names still
	// read back as the earlier kinds.
	Small_Health,
	Large_Health,
	Armor_Shard,
	BFG,
	Lightning_Ammo,
	BFG_Ammo,
	Quad_Damage,
	Haste,
	Regeneration,
	Invisibility,
	Battle_Suit,
	Flight,
	Medkit,
	Personal_Teleporter,
}
Item :: struct { kind: Item_Kind }   // a pickup marker for exported levels; ignored by the raytracer

item_display_name :: proc(kind: Item_Kind) -> string {
	switch kind {
	case .Health:           return "Health"
	case .Mega_Health:      return "Mega health"
	case .Armor:            return "Armor"
	case .Heavy_Armor:      return "Heavy armor"
	case .Shotgun:          return "Shotgun"
	case .Machine_Gun:      return "Machine gun"
	case .Grenade_Launcher: return "Grenade launcher"
	case .Rocket_Launcher:  return "Rocket launcher"
	case .Lightning_Gun:    return "Lightning gun"
	case .Railgun:          return "Railgun"
	case .Plasma_Gun:       return "Plasma gun"
	case .Shells:           return "Shells"
	case .Bullets:          return "Bullets"
	case .Grenades:         return "Grenades"
	case .Rockets:          return "Rockets"
	case .Cells:            return "Cells"
	case .Slugs:            return "Slugs"
	case .Small_Health: return "Small health"
	case .Large_Health: return "Large health"
	case .Armor_Shard: return "Armor shard"
	case .BFG: return "BFG"
	case .Lightning_Ammo: return "Lightning"
	case .BFG_Ammo: return "BFG ammo"
	case .Quad_Damage: return "Quad damage"
	case .Haste: return "Haste"
	case .Regeneration: return "Regeneration"
	case .Invisibility: return "Invisibility"
	case .Battle_Suit: return "Battle suit"
	case .Flight: return "Flight"
	case .Medkit: return "Medkit"
	case .Personal_Teleporter: return "Hand teleporter"
	}
	return ""
}

// A jump pad for exported levels: it sits on the floor and throws the player so they land on
// `landing`, an Arrival node. Ignored by the raytracer, like the markers below.
Jump_Pad :: struct { landing: Node_ID }

// A teleporter for exported levels: stepping onto it sends the player to `destination`, an
// Arrival node, facing the way the arrival is turned.
Teleporter :: struct { destination: Node_ID }

// Where a jump pad lands the player or a teleporter sends them; at a player's standing height.
Arrival :: struct {}

// A lamp: light from a glowing ball `radius` across (a bigger ball gives softer shadows), as
// bright as `brightness` times `color` one unit away, falling off with the square of the
// distance. A spot (`spot` above 0, the cone's half-angle in radians) shines along the node's
// turned -Y axis, so an unturned spot points straight down; 0 shines all round. It has no
// surface of its own: the raytracer, the viewport and exported levels light with it.
Lamp :: struct {
	color:      Vec3,
	brightness: f32,
	radius:     f32,
	spot:       f32,
}

LAMP_DEFAULT :: Lamp{color = {1, 0.9, 0.75}, brightness = 20, radius = 0.15}   // about the Level room's lamp
LAMP_LIFT :: f32(2)   // how far above where the camera looks Add puts a lamp

// The way a spot lamp shines, from its node's world rotation.
lamp_aim :: proc(rotation: quaternion128) -> Vec3 {
	return linalg.quaternion_mul_vector3(linalg.normalize(rotation), Vec3{0, -1, 0})
}

// How much of a lamp's light reaches direction `dir` (unit, from the lamp outward): 1 all round;
// for a spot 1 inside the inner three quarters of the cone, fading to 0 at its edge.
lamp_cone :: proc(l: Lamp, aim, dir: Vec3) -> f32 {
	if l.spot <= 0 do return 1
	outer := math.cos(min(l.spot, math.PI))
	inner := math.cos(min(l.spot, math.PI) * 0.75)
	c := maths.dot(aim, dir)
	if c <= outer do return 0
	if c >= inner do return 1
	f := (c - outer) / (inner - outer)
	return f * f * (3 - 2 * f)
}

Node_Kind :: union { Shape, CSG_Op, Group, Player_Start, Item, Jump_Pad, Teleporter, Arrival, Lamp }   // a CSG node combines its children

// The Arrival a jump pad or teleporter points at, or 0.
link_target :: proc(n: Node) -> Node_ID {
	#partial switch k in n.kind {
	case Jump_Pad:   return k.landing
	case Teleporter: return k.destination
	}
	return 0
}

// A marker for exported levels with a place and a facing but no shape: a player start, a jump
// pad, a teleporter or an arrival.
is_level_marker :: proc(n: ^Node) -> bool {
	#partial switch _ in n.kind {
	case Player_Start, Jump_Pad, Teleporter, Arrival: return true
	}
	return false
}

Node :: struct {
	id:       Node_ID,
	name:     string,
	parent:   Node_ID,   // 0 is "no parent"; ids start at 1
	xform:    Transform,
	kind:     Node_Kind,
	material: Material_ID,
	hidden:   bool,
	reference: bool,
	tag:      string,   // parent's shown mesh tag to attach at; "" is an ordinary child
	game_surface: Game_Surface,   // game collision/surface type in exported levels; Solid by default
	detail:   Shape_Detail,   // round shape tessellation; zero is the default (24 segments)
}

// A procedural pattern that changes a material's colour across a surface, in the shape's own
// space so it moves with the shape. Terrain colours by height and steepness: the material's colour
// low down, color_b (rock) where it is steeper than `slope`, color_c (snow) above `high`.
Pattern_Kind :: enum { None, Checker, Stripes, Noise, Terrain, Zigzag, Picture }   // Zigzag: chevron bands across x, running along z
Pattern :: struct {
	kind:             Pattern_Kind,
	color_b, color_c: Vec3,
	scale:            f32,
	low, high, slope: f32,
	picture:          u32,   // Picture: the picture's number (picture_name gives its file or name); 0 is none
	from_above:       bool,  // Picture: laid from above on slopes too (see terrain_pattern); not saved
}

Material :: struct {
	color:    Vec3,
	roughness, metal, ior, transmission: f32,
	emission: Vec3,
	pattern:  Pattern,
	graph:    Graph,   // what its nodes work out in place of the settings above; none by default
	gone:     bool,    // undone or deleted: not listed and not saved (its number stays taken)
}

// How see-through materials are shown. Artistic is the full physical look; Game previews what
// the chosen game can show (flat tinted see-through, or solid where it has no translucency).
// Game_Light: imported levels drawn in their own baked light (texture x lightmap), no sun or lamps.
Render_Mode :: enum { Artistic, Game, Game_Light }

// A sun: light arrives from `dir` (unit, pointing from the scene toward the light).
Light :: struct { dir: Vec3, color: Vec3 }

// sun_disc draws the sun in the sky; the glows brighten the sky around it and along its side of
// the horizon; haze fades far things toward the horizon colour (0 is none).
// What a sky's picture is: one tiled over the dome as in Quake, one picture all the way round (twice
// as wide as high), or one of the six sides of a box, whose others are found beside it.
Sky_Kind :: enum { Tiles, Wide, Box }

Sky :: struct {
	top, horizon: Vec3,
	sun_disc:     bool,
	sun_glow, horizon_glow, haze: f32,
	image:        string,   // a picture shown instead of the gradient; "" for none; the scene owns it
	image_kind:   Sky_Kind,
	image_scale:  f32,      // how large one tile of the picture looks; 0 means 1
	image_turn:   f32,      // the picture turned to the right, in degrees
	image_light:  f32,      // how bright the picture is; 0 means 1
	exposure:     f32,      // picture exposure in stops, -3..+5; 0 is as rendered before exposure
	cel:          bool,     // the cartoon look: light in a few flat bands
	cel_bands:    int,      // how many bands, CEL_BANDS_MIN..CEL_BANDS_MAX; 0 means CEL_BANDS_DEFAULT
	outline:      bool,     // a dark line round every thing (see outline.odin); works with or without cel
}

CEL_BANDS_MIN :: 2
CEL_BANDS_MAX :: 5
CEL_BANDS_DEFAULT :: 3

// How many bands of light the cartoon look uses; 0 when it is off.
cel_bands :: proc(k: Sky) -> int {
	if !k.cel do return 0
	return CEL_BANDS_DEFAULT if k.cel_bands == 0 else clamp(k.cel_bands, CEL_BANDS_MIN, CEL_BANDS_MAX)
}

// Light in flat steps: the brightest channel rounds up to the next of `bands` steps per unit of
// light, and the colour of the light is kept. No bands, or no light, leaves it as it is.
cel_light :: proc(lit: Vec3, bands: int) -> Vec3 {
	l := max(lit.x, lit.y, lit.z)
	if bands <= 0 || l <= 1e-6 do return lit
	q := max(math.ceil(l * f32(bands) - 1e-3), 1) / f32(bands)
	return lit * (q / l)
}

// An orbit camera: it looks at `target` from `distance` away. Angles in radians.
Camera :: struct {
	target:   Vec3,
	yaw:      f32,
	pitch:    f32,
	distance: f32,
	fov_y:    f32,
	shrink:   f32,   // what every length from the eye is multiplied by, for a view from far outside; 0 means 1
	// The part of the image the camera's picture fills, as {x0, y0, x1, y1} fractions from the
	// top-left; all zero is the whole image. The window sets it from its layout; never saved.
	lens:     [4]f32,
}

// The Level drawer's choices kept with the scene: the game (0 Quake, 1 Quake II, 2 Quake III
// Arena, 3 OpenArena) and Light with odinray. The game folder and engine belong to the computer.
Level_Settings :: struct {
	game: int,
	bake: bool,
	shape_patterns: bool,   // in the exported level a pattern starts at each shape's middle, not the scene's
}

LEVEL_GAME_KEYS :: [7]string{"q1", "q2", "q3", "oa", "ut99", "ut2004", "boxer"}   // as in the scene file and --level

Scene :: struct {
	nodes:      [dynamic]Node,
	materials:  [dynamic]Material,
	lights:     [dynamic]Light,
	meshes:     [dynamic]Mesh,
	camera:     Camera,
	sky:        Sky,
	render_mode: Render_Mode,
	level:       Level_Settings,
	triangle_budget: int,   // 0 is off
	edit_count: u64,   // bumped on every change; the renderer watches it
	generation: u64,   // unique per loaded or new scene; edit_count can repeat across a swap
	// Terrain heights an edit replaced. Older undo steps can still point at them (a move step
	// keeps the whole shape), so they are freed only with the scene.
	retired:    [dynamic][]f32,
}

retire_samples :: proc(s: ^Scene, samples: []f32) {
	if samples != nil do append(&s.retired, samples)
}

IDENTITY :: Transform{scale = {1, 1, 1}, rotation = quaternion(w = 1, x = 0, y = 0, z = 0)}

// Every change to a scene goes through this, so the renderer knows to start again.
touch :: proc(s: ^Scene) { s.edit_count += 1 }

@(private)
scene_generation_counter: u64

// A fresh identity for a whole scene, so swapping in another one with the same edit_count
// still restarts the renderer and viewport.
next_generation :: proc() -> u64 {
	return sync.atomic_add(&scene_generation_counter, u64(1)) + 1
}

add_node :: proc(s: ^Scene, name: string, kind: Node_Kind, position: Vec3, material: Material_ID) -> Node_ID {
	id := Node_ID(len(s.nodes) + 1)
	x := IDENTITY
	x.position = position
	// The scene owns its node names (destroy frees them), so a name from a file and one typed here are alike.
	append(&s.nodes, Node{id = id, name = strings.clone(name), xform = x, kind = kind, material = material})
	touch(s)
	return id
}

// The bare rename; a rename the user makes goes through rename_step, which can be undone.
rename_node :: proc(s: ^Scene, id: Node_ID, name: string) {
	i := int(id) - 1
	if i < 0 || i >= len(s.nodes) || name == "" do return
	delete(s.nodes[i].name)
	s.nodes[i].name = strings.clone(name)
	touch(s)
}

add_material :: proc(s: ^Scene, m: Material) -> Material_ID {
	append(&s.materials, m)
	touch(s)
	return Material_ID(len(s.materials) - 1)
}

// The first scene: a sphere standing on a ground plane under one sun.
default_scene :: proc() -> Scene {
	s: Scene
	s.generation = next_generation()
	ground := add_material(&s, Material{color = {0.55, 0.6, 0.5}, roughness = 1})
	ball   := add_material(&s, Material{color = {0.85, 0.3, 0.25}, roughness = 0.6})
	add_node(&s, "Ground", Shape(Plane{}), {0, 0, 0}, ground)
	add_node(&s, "Sphere", Shape(Sphere{radius = 1}), {0, 1, 0}, ball)
	append(&s.lights, Light{dir = maths.normalize({0.5, 0.8, 0.3}), color = {1, 0.97, 0.9}})
	s.sky = Sky{top = {0.35, 0.55, 0.9}, horizon = {0.8, 0.87, 0.95}}
	s.camera = Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	touch(&s)
	return s
}

destroy :: proc(s: ^Scene) {
	// Undo can put a retired block back on a node, so free each block once.
	freed := make(map[rawptr]bool, context.temp_allocator)
	for n in s.nodes {
		delete(n.name)
		delete(n.tag)
		if hf, ok := as_heightfield(n); ok && !freed[raw_data(hf.samples)] {
			freed[raw_data(hf.samples)] = true
			delete(hf.samples)
		}
	}
	for r in s.retired do if !freed[raw_data(r)] {
		freed[raw_data(r)] = true
		delete(r)
	}
	delete(s.retired)
	delete(s.nodes)
	for &m in s.meshes do mesh_destroy(&m)
	delete(s.meshes)
	delete(s.materials)
	delete(s.lights)
	delete(s.sky.image)
}

// A node's terrain, when it is one. (Chaining .(Shape).(Heightfield) would crash on a group.)
as_heightfield :: proc(n: Node) -> (hf: Heightfield, ok: bool) {
	shape := n.kind.(Shape) or_return
	return shape.(Heightfield)
}

PITCH_LIMIT :: 1.5   // just short of straight up or down

// Turn the camera around its target and move it in or out.
orbit :: proc(s: ^Scene, dyaw, dpitch, zoom: f32) {
	c := &s.camera
	c.yaw += dyaw
	c.pitch = clamp(c.pitch + dpitch, -PITCH_LIMIT, PITCH_LIMIT)
	c.distance = clamp(c.distance * zoom, 0.5, 200)
	// Over a shown Ground, the eye stays above it (under it everything vanishes); a scene with no
	// Ground, or a target already below it, keeps the full range.
	if y, ok := ground_height(s); ok && c.target.y > y {
		floor := y + GROUND_CLEARANCE
		if camera_eye(c^).y < floor do c.pitch = math.asin(clamp((floor - c.target.y) / c.distance, -1, 1))
	}
	touch(s)
}

GROUND_CLEARANCE :: 0.05

// The height of the scene's ground: the first shown, level plane. ok false when there is none.
ground_height :: proc(s: ^Scene) -> (y: f32, ok: bool) {
	for &n in s.nodes {
		shape, is_shape := n.kind.(Shape)
		if !is_shape || n.reference || !polycount_node_visible(s, &n) do continue
		if _, is_plane := shape.(Plane); !is_plane do continue
		xf := node_world_xform(s, &n)
		if linalg.quaternion_mul_vector3(xf.rotation, Vec3{0, 1, 0}).y < 0.99 do continue
		return xf.position.y, true
	}
	return 0, false
}

camera_eye :: proc(c: Camera) -> Vec3 {
	cp := math.cos(c.pitch)
	return c.target + Vec3{math.sin(c.yaw) * cp, math.sin(c.pitch), math.cos(c.yaw) * cp} * c.distance
}

NEAR :: 0.05
FAR  :: 1000.0

camera_view :: proc(c: Camera) -> Mat4 {
	view := linalg.matrix4_look_at_f32(camera_eye(c), c.target, Vec3{0, 1, 0})
	return linalg.matrix4_scale_f32(c.shrink) * view if c.shrink > 0 else view
}

camera_proj :: proc(c: Camera, aspect: f32) -> Mat4 {
	x0, y0, sx, sy := camera_lens(c)
	shift := Mat4(1)   // the lens part of the image is the frustum; the rest lies outside it
	shift[0, 0], shift[0, 3] = sx, 2 * x0 + sx - 1
	shift[1, 1], shift[1, 3] = sy, 1 - 2 * y0 - sy
	return shift * linalg.matrix4_perspective_f32(c.fov_y, aspect * sx / sy, NEAR, FAR)
}

// The lens as an offset and a size, all fractions of the image; the whole image when unset.
camera_lens :: proc(c: Camera) -> (x0, y0, sx, sy: f32) {
	l := c.lens
	if l[2] <= l[0] || l[3] <= l[1] do return 0, 0, 1, 1
	return l[0], l[1], l[2] - l[0], l[3] - l[1]
}

// The eye and axes for an image of this aspect, with f moved and h (the tangent of half the
// image's height) scaled so the ray through u, v is eye + f + r*(u*2-1)*h*aspect + up*(1-v*2)*h.
camera_basis :: proc(c: Camera, aspect: f32) -> (eye, f, r, up: Vec3, h: f32) {
	eye = camera_eye(c)
	f = maths.normalize(c.target - eye)
	r = maths.normalize(maths.cross(f, Vec3{0, 1, 0}))
	up = maths.cross(r, f)
	x0, y0, sx, sy := camera_lens(c)
	h = math.tan(c.fov_y * 0.5) / sy
	f -= r * ((2 * x0 + sx - 1) * h * aspect) + up * ((1 - 2 * y0 - sy) * h)
	return
}

// The ray through a point of the image: u and v run 0..1 from the top-left corner.
// The viewport and the raytracer both use this camera, so their pictures line up.
camera_ray :: proc(c: Camera, u, v, aspect: f32) -> Ray {
	eye, f, r, up, h := camera_basis(c, aspect)
	d := f + r * ((u * 2 - 1) * h * aspect) + up * ((1 - v * 2) * h)
	return Ray{eye, maths.normalize(d)}
}

// Where a direction meets a sky picture tiled over a flattened dome, as old games drew their
// skies: tiles stay large overhead and crowd toward the horizon. Below the horizon mirrors above.
sky_image_uv :: proc(k: Sky, dir: Vec3) -> [2]f32 {
	flat := Vec3{dir.x, 3 * abs(dir.y), dir.z}
	l := max(linalg.length(flat), 1e-6)
	s := (k.image_scale if k.image_scale > 0 else 1) * l
	return {dir.x * 2.95 / s, dir.z * 2.95 / s}   // 378/128: one tile spans the old games' dome
}

sky_color :: proc(k: Sky, dir: Vec3) -> Vec3 {
	t := clamp(dir.y, 0, 1)
	return k.horizon + (k.top - k.horizon) * t
}

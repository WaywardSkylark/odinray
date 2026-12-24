// SPDX-License-Identifier: GPL-2.0-or-later
// Write a levels.Level as a T3D map for UnrealEd (File > Import) in UT99 or UT2004. An Unreal
// level starts as solid rock: the first brush after the builder brush subtracts a room around
// the whole level, then every odinray solid is added back as a brush. Lights, player starts,
// pickups, jump pads and teleporters become actors. Textures are named, not written: odinray_<stem>_m<N> for UT99,
// odinray_<stem>.m<N> (package.texture) for UT2004.
package unreal

import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:games/quake"
import "src:levels"
import "src:maths"
import "src:scene"

T3D_MARK :: "Tag=odinray"   // on the builder brush: a .t3d with it was written here and may be written over
WORLD_MARGIN :: f32(2)       // odinray units of air between the level and the rock around it

// Half a player's height, from the floor to a PlayerStart's middle.
player_half_height :: proc(game: quake.Item_Game) -> f32 {
	return 44 if game == .UT2004 else 39
}

// How far a PlayerStart's middle is above a player start's or a teleporter arrival's, which stands 0.75 over its floor (as in
// Quake): the taller player's feet stay one Unreal unit clear of that floor.
start_lift :: proc(game: quake.Item_Game) -> scene.Vec3 {
	return {0, 0, player_half_height(game) - scene.ROOM_PLAYER_HEIGHT * unreal_scale(game) + 1}
}

// Player starts and teleporter arrivals less than standing height over a floor are lifted to it: the
// games put nobody in a place where a player doesn't fit. Returns how many of each.
lift_players :: proc(lvl: ^levels.Level) -> (starts, arrivals: int) {
	lift :: proc(lvl: ^levels.Level, p: ^scene.Vec3) -> int {
		HALF_WIDTH :: f32(0.42)   // UT2004's player, the wider one
		floor := p.y - scene.ROOM_PLAYER_HEIGHT
		for &solid in lvl.solids do if solid.surface != .No_Collision do for corner in ([5][2]f32{{0, 0}, {-1, -1}, {-1, 1}, {1, -1}, {1, 1}}) {
			// where the upright line there enters and leaves the solid
			x, z := p.x + corner.x * HALF_WIDTH, p.z + corner.y * HALF_WIDTH
			lo, hi := -math.INF_F32, math.INF_F32
			for f in solid.faces[:solid.face_count] {
				room := maths.dot(f.normal, f.point) - f.normal.x * x - f.normal.z * z
				if f.normal.y > 1e-4 do hi = min(hi, room / f.normal.y)
				else if f.normal.y < -1e-4 do lo = max(lo, room / f.normal.y)
				else if room <= 0 do lo = math.INF_F32
			}
			// the floor it stands on, not a wall beside it or a roof over it
			if lo < hi && lo < p.y && hi < p.y + scene.ROOM_PLAYER_HEIGHT do floor = max(floor, hi)
		}
		if floor <= p.y - scene.ROOM_PLAYER_HEIGHT + 1e-3 do return 0
		p.y = floor + scene.ROOM_PLAYER_HEIGHT
		return 1
	}
	for &sp in lvl.spawns do starts += lift(lvl, &sp.position)
	for &t in lvl.teleports do arrivals += lift(lvl, &t.destination)
	return
}

// An odinray lamp as Unreal's LightBrightness and LightRadius. odinray's lamp fades with the
// square of the distance and never quite ends; Unreal's ends at 25 * (LightRadius + 1) units. The
// reach is where the lamp has faded to FAINT of its strength one unit away, so a lamp that lights
// a room in odinray lights it in the game (a reach from Quake's light value left levels dark).
UNREAL_LIGHT_FAINT :: f32(0.06)
unreal_light :: proc(brightness: f32, game: quake.Item_Game) -> (bright, radius: f32) {
	lamp := brightness / levels.LAMP_LIGHT   // the lamp's own brightness
	reach := math.sqrt(max(lamp, 0) / UNREAL_LIGHT_FAINT) * unreal_scale(game)
	radius = clamp(math.round(reach / 25) - 1, 1, 255)
	bright = clamp(math.round(brightness * 160), 32, 255)   // seen in UT99: 128 reads dim, 256 washes a room out
	return
}

// The path a level's files share: out_path without its .bsp, .t3d, .unr or .ut2.
level_base :: proc(out_path: string) -> string {
	lower := strings.to_lower(out_path, context.temp_allocator)
	for ending in ([]string{".bsp", ".t3d", ".unr", ".ut2"}) do if strings.has_suffix(lower, ending) do return out_path[:len(out_path) - 4]
	return out_path
}

// Export a level as <stem>.t3d beside out_path (a .bsp, .t3d, .unr or .ut2 path), and as a map the
// game plays without UnrealEd: <stem>.unr, or <stem>.ut2 lit by baker. On success message lists what was left out
// ("" when nothing); either way the caller owns it.
export_level :: proc(lvl: ^levels.Level, out_path: string, game: quake.Item_Game, baker := levels.Lightmap_Baker{}) -> (ok: bool, message: string) {
	if lvl == nil do return false, fmt.aprintf("no level to export")
	named := out_path
	if base := level_base(out_path); base != out_path do named = strings.concatenate({base, ".bsp"}, context.temp_allocator)   // else a folder called base is taken for the place
	out_dir, stem, out_ok, out_msg := quake.level_output(named)
	if !out_ok do return false, out_msg
	path, _ := filepath.join({out_dir, strings.concatenate({stem, ".t3d"}, context.temp_allocator)}, context.temp_allocator)
	if os.exists(path) {
		head: [4096]u8
		f, err := os.open(path)
		if err != nil do return false, fmt.aprintf("cannot read %s.t3d", stem)
		n, _ := os.read(f, head[:])
		os.close(f)
		if !strings.contains(string(head[:n]), T3D_MARK) {
			return false, fmt.aprintf("%s.t3d was not written by odinray: save the scene under another name, or move that file", stem)
		}
	}
	ext := ".ut2" if game == .UT2004 else ".unr"
	playable := unr_path(out_dir, stem, ext)
	if os.exists(playable) && !unr_written_here(playable) {
		return false, fmt.aprintf("%s%s was not written by odinray: save the scene under another name, or move that file", stem, ext)
	}
	starts, arrivals := lift_players(lvl)
	data: []u8
	if game == .UT2004 {
		done: bool
		if data, done = write_ut2(lvl, stem, baker); !done do return false, fmt.aprintf("export canceled")
	} else {
		data = write_unr(lvl, stem)
	}
	text := write_t3d(lvl, game, levels.asset_dir_for_stem(stem))
	defer delete(text)
	if os.write_entire_file(path, transmute([]u8)text) != nil do return false, fmt.aprintf("could not write %s", path)
	if os.write_entire_file(playable, data) != nil do return false, fmt.aprintf("could not write %s", playable)
	return true, export_note(lvl, game, starts, arrivals)
}

// The T3D text of a level; the caller deletes it. tex_base names the level's textures.
write_t3d :: proc(lvl: ^levels.Level, game: quake.Item_Game, tex_base: string) -> string {
	b := strings.builder_make()
	w := &b
	strings.write_string(w, "Begin Map\n")
	brushes := 0
	pool := make(Weld_Pool, context.temp_allocator)

	// The builder brush comes first: UnrealEd takes it as its red brush, not as level geometry.
	strings.write_string(w, "Begin Actor Class=Brush Name=Brush\n    " + T3D_MARK + "\n")
	builder := box_faces({-128, -128, -128}, {128, 128, 128})
	write_brush(w, &pool, "Brush", builder[:], "", 1, levels.MATERIAL_TILE_SIZE)
	strings.write_string(w, "End Actor\n")

	// The room carved out of the rock: the level's bounds and some air.
	lo, hi := scene.Vec3{-8, 0, -8}, scene.Vec3{8, 8, 8}
	if lvl.have_bounds do lo, hi = lvl.lo, lvl.hi
	lo -= WORLD_MARGIN
	hi += WORLD_MARGIN
	a, c := to_unreal(lo, game), to_unreal(hi, game)
	world := tex_name(tex_base, -1, game)
	brushes += 1
	fmt.sbprintf(w, "Begin Actor Class=Brush Name=Brush%d\n    CsgOper=CSG_Subtract\n", brushes)
	room := box_faces({min(a.x, c.x), min(a.y, c.y), min(a.z, c.z)}, {max(a.x, c.x), max(a.y, c.y), max(a.z, c.z)})
	write_brush(w, &pool, fmt.tprintf("Model%d", brushes), room[:], world, texels_per_unit(1, game), levels.MATERIAL_TILE_SIZE)
	strings.write_string(w, "End Actor\n")

	for &solid in lvl.solids {
		faces := make([]quake.Map_Source_Face, solid.face_count, context.temp_allocator)
		for f, i in solid.faces[:solid.face_count] {
			faces[i] = {normal = maths.normalize(to_unreal_dir(f.normal)), point = to_unreal(f.point, game)}
			// a model's own picture: the point is then where it starts, on the same plane
			if on := unr_laid(lvl, &solid, f, game); on.size != {} do faces[i] = {normal = faces[i].normal, point = to_f32(on.base), u_axis = to_f32(on.u), v_axis = to_f32(on.v), texture = tex_name(tex_base, on.material, game)}
		}
		m := lvl.materials[solid.material] if solid.material >= 0 && solid.material < len(lvl.materials) else levels.Material{}
		brushes += 1
		fmt.sbprintf(w, "Begin Actor Class=Brush Name=Brush%d\n    CsgOper=CSG_Add\n", brushes)
		write_brush(w, &pool, fmt.tprintf("Model%d", brushes), faces, m.own.name if m.own.name != "" else tex_name(tex_base, solid.material, game), material_texels(m, game), texture_size(m, game), PF_NOT_SOLID if solid.surface == .No_Collision else 0, to_v3(to_unreal(solid.start, game)))
		strings.write_string(w, "End Actor\n")
	}

	for l, i in lvl.lights {
		bright, radius := unreal_light(l.brightness, game)
		hue, sat := light_hue(l.color)
		class := "Spotlight" if l.spot > 0 else "Light"
		fmt.sbprintf(w, "Begin Actor Class=%s Name=%s%d\n", class, class, i)
		fmt.sbprintf(w, "    LightBrightness=%d\n    LightHue=%d\n    LightSaturation=%d\n    LightRadius=%d\n", int(bright), hue, sat, int(radius))
		if l.spot > 0 {
			u := to_unreal_dir(l.aim)
			yaw := math.atan2(u.y, u.x) / math.TAU * TURN
			pitch := math.atan2(u.z, math.sqrt(u.x * u.x + u.y * u.y)) / math.TAU * TURN
			// The cone's edge is where the cosine falls to 1 - LightCone / 256.
			cone := clamp(math.round(256 * (1 - math.cos(l.spot))), 1, 255)
			fmt.sbprintf(w, "    LightCone=%d\n    Rotation=(Pitch=%d,Yaw=%d)\n", int(cone), int(math.round(pitch)), int(math.round(yaw)))
		}
		write_location(w, to_unreal(l.position, game))
		strings.write_string(w, "End Actor\n")
	}

	for sp, i in lvl.spawns {
		fmt.sbprintf(w, "Begin Actor Class=PlayerStart Name=PlayerStart%d\n", i)
		write_location(w, to_unreal(sp.position, game) + start_lift(game))
		fmt.sbprintf(w, "    Rotation=(Yaw=%d)\n", unreal_yaw(sp.forward))
		strings.write_string(w, "End Actor\n")
	}

	// Jump pads: UT99 kicks the player with a Kicker's KickVelocity; UT2004's UTJumpPad throws
	// toward a JumpSpot at the landing (JumpVelocity is what the editor would work out for it).
	// Both games get a JumpSpot there: bots path through it, and it says where the pad lands.
	half := player_half_height(game)
	for j, i in lvl.jumps {
		from := to_unreal(j.position, game) + {0, 0, half}
		to := to_unreal(j.landing, game)
		v, _ := quake.jump_arc(from, to, UNREAL_GRAVITY, pad_rise(game))
		if game == .UT2004 {
			fmt.sbprintf(w, "Begin Actor Class=UTJumpPad Name=UTJumpPad%d\n    JumpTarget=JumpSpot'MyLevel.JumpSpot%d'\n", i, i)
			fmt.sbprintf(w, "    JumpVelocity=(X=%.3f,Y=%.3f,Z=%.3f)\n", v.x, v.y, v.z)
		} else {
			// Its Event names the JumpSpot at the landing, so the landing reads back exactly.
			fmt.sbprintf(w, "Begin Actor Class=Kicker Name=Kicker%d\n    KickVelocity=(X=%.3f,Y=%.3f,Z=%.3f)\n    bKillVelocity=True\n    Event=\"odinray_land%d\"\n", i, v.x, v.y, v.z, i)
		}
		// as wide as the other games' 64-unit pad: one odinray unit each way
		fmt.sbprintf(w, "    CollisionRadius=%.3f\n    CollisionHeight=%.3f\n", unreal_scale(game), half)
		write_location(w, from)
		strings.write_string(w, "End Actor\n")
		fmt.sbprintf(w, "Begin Actor Class=JumpSpot Name=JumpSpot%d\n", i)
		if game == .UT99 do fmt.sbprintf(w, "    Tag=\"odinray_land%d\"\n", i)
		write_location(w, to)
		strings.write_string(w, "End Actor\n")
	}

	// Teleporters: a pair each. The first sends the player to the one whose Tag its URL names;
	// that one, turned the way the player should face, sends nowhere.
	for t, i in lvl.teleports {
		fmt.sbprintf(w, "Begin Actor Class=Teleporter Name=Teleporter%d\n    Tag=\"odinray_from%d\"\n    URL=\"odinray_to%d\"\n", 2 * i, i, i)
		fmt.sbprintf(w, "    CollisionRadius=%.3f\n    CollisionHeight=%.3f\n", unreal_scale(game), half)
		write_location(w, to_unreal(t.position, game) + {0, 0, half})
		strings.write_string(w, "End Actor\n")
		fmt.sbprintf(w, "Begin Actor Class=Teleporter Name=Teleporter%d\n    Tag=\"odinray_to%d\"\n", 2 * i + 1, i)
		write_location(w, to_unreal(t.destination, game) + start_lift(game))
		fmt.sbprintf(w, "    Rotation=(Yaw=%d)\nEnd Actor\n", unreal_yaw(t.forward))
	}

	for it, i in lvl.items {
		class := item_class(game, it.kind)
		if class == "" do continue
		fmt.sbprintf(w, "Begin Actor Class=%s Name=%s%d\n", class, class, i)
		write_location(w, to_unreal(it.position, game))
		strings.write_string(w, "End Actor\n")
	}
	strings.write_string(w, "End Map\n")
	return strings.to_string(b)
}

// What the export left out, in plain words; "" when nothing. Owned by the caller.
@(private)
export_note :: proc(lvl: ^levels.Level, game: quake.Item_Game, starts, arrivals: int) -> string {
	parts: [dynamic]string
	parts.allocator = context.temp_allocator
	if lvl.skipped_message != "" do append(&parts, lvl.skipped_message)
	if note := levels.surface_note(lvl, {.Solid, .No_Collision}, allocator = context.temp_allocator); note != "" do append(&parts, note)
	if starts > 0 do append(&parts, fmt.tprintf("%d player start%s lifted to standing height", starts, "" if starts == 1 else "s"))
	if arrivals > 0 do append(&parts, fmt.tprintf("%d teleporter arrival%s lifted to standing height", arrivals, "" if arrivals == 1 else "s"))
	none := 0
	for it in lvl.items do if item_class(game, it.kind) == "" do none += 1
	if none > 0 do append(&parts, fmt.tprintf("%d item%s this game has no pickup for", none, "" if none == 1 else "s"))
	if lvl.have_sun && game == .UT99 do append(&parts, "the sun becomes the .unr's even light, without its shadows; the .t3d leaves it out")
	else if lvl.have_sun do append(&parts, "the sun's light is in the .ut2; the .t3d leaves it out")
	if n := lvl.props_written; n > 0 do append(&parts, fmt.tprintf("%d model%s in the .ut2 as a mesh; the .t3d leaves %s out", n, "" if n == 1 else "s", "it" if n == 1 else "them"))
	if len(parts) == 0 do return ""
	return strings.join(parts[:], "; ")
}

@(private)
tex_name :: proc(base: string, material: int, game: quake.Item_Game) -> string {
	sep := "." if game == .UT2004 else "_"
	if material < 0 do return fmt.tprintf("%s%sworld", base, sep)
	return fmt.tprintf("%s%sm%d", base, sep, material)
}

// The sizes the textures can have.
UT99_TILES :: levels.Tile_Rule{max = 256, powers = true}
UT2004_TILES :: levels.Tile_Rule{max = 1024, powers = true}

// A 64-texel tile spans 2 * scale odinray units, as on the other games' maps.
@(private)
texels_per_unit :: proc(scale: f32, game: quake.Item_Game) -> f32 {
	return f32(levels.MATERIAL_TILE_SIZE) / (2 * scale * unreal_scale(game))
}

// The same along each side of a material's texture, which may be one of the game's own.
@(private)
material_texels :: proc(m: levels.Material, game: quake.Item_Game) -> [2]f32 {
	size := texture_size(m, game)
	return texels_per_unit(levels.material_texture_scale(m), game) * [2]f32{f32(size.x), f32(size.y)} / levels.MATERIAL_TILE_SIZE
}

@(private)
texture_size :: proc(m: levels.Material, game: quake.Item_Game) -> [2]int {
	if m.own.name == "" do return levels.tile_size(m, UT2004_TILES if game == .UT2004 else UT99_TILES)
	return {max(m.own.size.x, 1), max(m.own.size.y, 1)}
}

// Hue and saturation (0..255) of a colour whose largest part is 1; Unreal's 255 is white.
@(private)
light_hue :: proc(color: scene.Vec3) -> (hue, sat: int) {
	mx := max(color.x, color.y, color.z)
	mn := min(color.x, color.y, color.z)
	if mx <= 0 || mx - mn < 1e-4 do return 0, 255
	d := mx - mn
	h: f32
	switch mx {
	case color.x: h = (color.y - color.z) / d
	case color.y: h = 2 + (color.z - color.x) / d
	case:         h = 4 + (color.x - color.y) / d
	}
	h = h / 6
	if h < 0 do h += 1
	return int(math.round(h * 255)) % 256, int(math.round((1 - d / mx) * 255))
}

@(private)
box_faces :: proc(lo, hi: scene.Vec3) -> [6]quake.Map_Source_Face {
	return {
		{normal = {-1, 0, 0}, point = lo}, {normal = {1, 0, 0}, point = hi},
		{normal = {0, -1, 0}, point = lo}, {normal = {0, 1, 0}, point = hi},
		{normal = {0, 0, -1}, point = lo}, {normal = {0, 0, 1}, point = hi},
	}
}

// A Brush block: the convex solid of faces (Unreal space, outward), one polygon per face, wound
// so Unreal's normal ((v1 - v0) x (v2 - v0) summed) points out.
@(private)
write_brush :: proc(w: ^strings.Builder, pool: ^Weld_Pool, model: string, faces: []quake.Map_Source_Face, texture: string, texels: [2]f32, size: [2]int, flags := u32(0), start := V3{}) {
	if flags != 0 do fmt.sbprintf(w, "    PolyFlags=%d\n", flags)
	fmt.sbprintf(w, "    MainScale=(SheerAxis=SHEER_ZX)\n    PostScale=(SheerAxis=SHEER_ZX)\n    Begin Brush Name=%s\n       Begin PolyList\n", model)
	verts := quake.map_brush_vertices(faces)
	for f in faces {
		corners := quake.map_face_polygon(verts[:], f, maths.dot(f.normal, f.point))
		for &p in corners do p = weld_point(pool, p)
		poly := weld_polygon(corners[:])
		if len(poly) < 3 do continue
		u, v := texture_axes(f.normal)
		strings.write_string(w, "          Begin Polygon")
		laid := f.texture != ""
		if laid || texture != "" do fmt.sbprintf(w, " Texture=%s", f.texture if laid else texture)
		if flags != 0 do fmt.sbprintf(w, " Flags=%d", flags)
		strings.write_byte(w, '\n')
		origin := poly[0]
		if texels.x > 0 && texels.y > 0 do origin = to_f32(pattern_origin(to_v3(f.normal), to_v3(u * texels.x), to_v3(v * texels.y), to_v3(poly[0]), size, start))
		tu, tv := u * texels.x, v * texels.y
		if laid do origin, tu, tv = f.point, f.u_axis, f.v_axis
		write_vector(w, "Origin  ", origin)
		write_vector(w, "Normal  ", f.normal)
		write_vector(w, "TextureU", tu)
		write_vector(w, "TextureV", tv)
		for p in poly do write_vector(w, "Vertex  ", p)
		strings.write_string(w, "          End Polygon\n")
	}
	fmt.sbprintf(w, "       End PolyList\n    End Brush\n    Brush=Model'MyLevel.%s'\n", model)
}

WELD :: f32(0.01)   // Unreal units: closer points are one (UnrealEd collapses them with a warning)

// The points written so far, by WELD-sized cell.
Weld_Pool :: map[[3]i32][dynamic]scene.Vec3

// A corner two brushes share comes out of each brush's own float maths up to 0.003 apart (seen
// on the Red Room's round columns); UnrealEd's CSG then cuts slivers between the two. So a point
// within WELD of one written before is written as that one.
weld_point :: proc(pool: ^Weld_Pool, p: scene.Vec3) -> scene.Vec3 {
	cell := [3]i32{i32(math.floor(p.x / WELD)), i32(math.floor(p.y / WELD)), i32(math.floor(p.z / WELD))}
	for dx in i32(-1) ..= 1 do for dy in i32(-1) ..= 1 do for dz in i32(-1) ..= 1 {
		for q in pool[cell + {dx, dy, dz}] do if maths.length(q - p) < WELD do return q
	}
	if cell not_in pool do pool[cell] = make([dynamic]scene.Vec3, context.temp_allocator)
	append(&pool[cell], p)
	return p
}

// The polygon without points that sit on the one before them (or, for the last, on the first).
// The plane corners come out of float maths, so one corner can arrive twice a hair apart.
weld_polygon :: proc(poly: []scene.Vec3) -> []scene.Vec3 {
	out := make([dynamic]scene.Vec3, 0, len(poly), context.temp_allocator)
	for p in poly {
		if len(out) > 0 && maths.length(p - out[len(out) - 1]) < WELD do continue
		append(&out, p)
	}
	for len(out) > 1 && maths.length(out[len(out) - 1] - out[0]) < WELD do pop(&out)
	return out[:]
}

// Where a face's texture starts, for it to lie as if laid from `start`, a tile's middle there, as in Quake's
// games: from the world's middle walls side by side match. u and v are its axes in texels to a unit,
// at is a point of the face; the start given is the one nearest to it, whole tiles being the same.
@(private)
pattern_origin :: proc(n, u, v, at: V3, size: [2]int, start: V3) -> V3 {
	w, h := f64(size.x), f64(size.y)
	s, t := -w / 2 - dot3(at - start, u), -h / 2 - dot3(at - start, v)
	return plane_point(n, u, v, at, s - math.round(s / w) * w, t - math.round(t / h) * h)
}

// Texture axes along the two world axes the face is least turned to (Unreal space; V points down
// on walls, as UnrealEd's own brushes have it).
@(private)
texture_axes :: proc(n: scene.Vec3) -> (u, v: scene.Vec3) {
	ax, ay, az := abs(n.x), abs(n.y), abs(n.z)
	if az >= ax && az >= ay do return {1, 0, 0}, {0, 1, 0}
	if ax >= ay do return {0, 1, 0}, {0, 0, -1}
	return {1, 0, 0}, {0, 0, -1}
}

@(private)
write_vector :: proc(w: ^strings.Builder, key: string, p: scene.Vec3) {
	fmt.sbprintf(w, "             %s %+013.6f,%+013.6f,%+013.6f\n", key, p.x, p.y, p.z)
}

@(private)
write_location :: proc(w: ^strings.Builder, p: scene.Vec3) {
	fmt.sbprintf(w, "    Location=(X=%.3f,Y=%.3f,Z=%.3f)\n", p.x, p.y, p.z)
}

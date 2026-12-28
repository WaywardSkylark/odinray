// SPDX-License-Identifier: GPL-2.0-or-later
// The plain-text scene file: one thing per line. The caller owns read's message. A file of an older
// version is brought up to date first (MIGRATIONS); a damaged one can be read for what is good in it.
package scenefile

import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "src:lib/savefile"
import "src:maths"
import "src:meshio"
import "src:scene"
import "src:terrain"
import "src:texture"

VERSION :: 2   // 2 has material graphs
HEADER :: "odinray scene "
MAX_WARNINGS :: 50   // more are only counted

// Changes the lines of a scene file, in place, from one version to the next. A line's number stays
// what it is in the file, so messages name the right one: a line may be emptied, never moved.
Migration :: proc(lines: []string)

// MIGRATIONS[n - 1] turns version n into version n + 1. When the format changes in a way older
// files don't fit: raise VERSION, add the step here, and a file of the old version to the tests.
MIGRATIONS := [VERSION - 1]Migration{
	proc(lines: []string) {},   // 2 only added the graph lines
}

migrate :: proc(lines: []string, from: int, steps: []Migration) {
	for n in from ..= len(steps) do steps[n - 1](lines)
}

MAX_NODES :: 100000
MAX_TERRAIN_RES :: 1025   // a hostile file must not ask for gigabytes
VEC_EPS :: 1e-6

// Scene owns every node name (scene.destroy frees them); read uses context.allocator for names
// and context.temp_allocator for its line/token scratch.  The returned message is owned by the
// caller, who must delete it when it is not "".

Writer :: struct { b: ^strings.Builder, base: string, stem: string }   // base: the scene file's folder, absolute; stem names terrain side files

wstr :: proc(w: Writer, s: string) { strings.write_string(w.b, s) }
wbyte :: proc(w: Writer, c: byte) { strings.write_byte(w.b, c) }
wfloat :: proc(w: Writer, v: f32) {
	buf: [64]byte
	r, ok := strconv.write_float(buf[:], f64(v), 'g', -1, 32, nil)
	if ok { wstr(w, r) } else { wstr(w, "0") }
}
wvec3 :: proc(w: Writer, v: maths.Vec3) {
	wfloat(w, v.x)
	wbyte(w, ' ')
	wfloat(w, v.y)
	wbyte(w, ' ')
	wfloat(w, v.z)
}
wkey :: proc(w: Writer, key: string) {
	wstr(w, key)
	wbyte(w, ' ')
}
wline :: proc(w: Writer) { wbyte(w, '\n') }

write_escaped :: proc(w: Writer, name: string) {
	for c in name {
		switch c {
		case '"': wstr(w, "\\\"")
		case '\\': wstr(w, "\\\\")
		case: strings.write_rune(w.b, c)
		}
	}
}

@(private)
write_pose_name :: proc(w: Writer, name: string) {
	simple := len(name) > 0
	if simple {
		for c in name {
			if c <= ' ' || c == '"' || c == '\\' {
				simple = false
				break
			}
		}
	}
	if simple {
		all_digits := true
		for c in name {
			if c < '0' || c > '9' {
				all_digits = false
				break
			}
		}
		if all_digits do simple = false
	}
	if simple {
		wstr(w, name)
	} else {
		wbyte(w, '"')
		write_escaped(w, name)
		wbyte(w, '"')
	}
}

@(private)
terrain_file_name :: proc(stem: string, id: scene.Node_ID) -> string {
	return fmt.tprintf("%s-terrain%d.f32", stem, int(id))
}

// With `base_dir` (the folder the scene is saved in), model files inside it are written relative
// to it, so the scene and its models can move together. `stem` names the terrain height side
// files; when empty it falls back to "scene".
// The node indexes in writing order: as they are, but each parent moved up before its first child.
@(private = "file")
write_order :: proc(s: ^scene.Scene) -> []int {
	order := make([dynamic]int, 0, len(s.nodes))
	placed := make([]bool, len(s.nodes), context.temp_allocator)
	place :: proc(s: ^scene.Scene, order: ^[dynamic]int, placed: []bool, k, depth: int) {
		if placed[k] do return
		placed[k] = true   // set first, so a parent loop cannot recurse forever
		if p := s.nodes[k].parent; p != 0 && depth < 64 {
			for &n, j in s.nodes do if n.id == p {
				place(s, order, placed, j, depth + 1)
				break
			}
		}
		append(order, k)
	}
	for k in 0 ..< len(s.nodes) do place(s, &order, placed, k, 0)
	return order[:]
}

// The materials' lines: the materials, then their patterns and graphs by the material's number.
@(private)
write_materials :: proc(w: Writer, materials: []scene.Material) {
	for m in materials {
		wkey(w, "material color")
		wvec3(w, m.color)
		wstr(w, " roughness ")
		wfloat(w, m.roughness)
		wstr(w, " metal ")
		wfloat(w, m.metal)
		wstr(w, " ior ")
		wfloat(w, m.ior)
		wstr(w, " transmission ")
		wfloat(w, m.transmission)
		wstr(w, " emission ")
		wvec3(w, m.emission)
		wline(w)
	}
	for m, i in materials {   // patterns follow the materials they belong to, by number
		p := m.pattern
		if p.kind == .None do continue
		wstr(w, fmt.tprintf("pattern %d ", i))
		write_pattern(w, p)
		wline(w)
	}
	// graph M at X Y KIND ... for each node in order, then graph M out NAME K for each it feeds.
	// An input is a number or a colour, or the node it takes from as @K.
	input :: proc(w: Writer, k: scene.Graph_Input, number := false) {
		if k.node > 0 do wstr(w, fmt.tprintf("@%d", k.node))
		else if number do wfloat(w, k.value.x)
		else do wvec3(w, k.value)
	}
	for &m, i in materials {
		for &n in m.graph.nodes[:m.graph.count] {
			wstr(w, fmt.tprintf("graph %d at ", i))
			wfloat(w, n.at.x)
			wbyte(w, ' ')
			wfloat(w, n.at.y)
			wbyte(w, ' ')
			switch n.kind {
			case .Colour:
				wstr(w, "colour ")
				input(w, n.inputs[0])
			case .Number:
				wstr(w, "number ")
				input(w, n.inputs[0], true)
			case .Picture:
				write_pattern(w, n.pattern)
			case .Pattern:
				wstr(w, "pattern on ")
				input(w, n.inputs[0])
				wbyte(w, ' ')
				write_pattern(w, n.pattern)
			case .Mix, .Multiply, .Add:
				wstr(w, "mix a " if n.kind == .Mix else "multiply a " if n.kind == .Multiply else "add a ")
				input(w, n.inputs[0])
				wstr(w, " b ")
				input(w, n.inputs[1])
				if n.kind == .Mix {
					wstr(w, " by ")
					input(w, n.inputs[2], true)
				}
			}
			wline(w)
		}
		for from, out in m.graph.out do if from > 0 {
			wstr(w, fmt.tprintf("graph %d out %s %d", i, GRAPH_OUT_KEYS[out], from))
			wline(w)
		}
	}
}

@(private)
GRAPH_OUT_KEYS := [scene.Graph_Out]string{.Colour = "colour", .Metal = "metal", .Roughness = "roughness", .Bumps = "bumps", .Glow = "glow"}

// A pattern from its kind on, as pattern and graph lines have it.
@(private)
write_pattern :: proc(w: Writer, p: scene.Pattern) {
	if p.kind == .Picture {
		// pattern M picture "file" scale S: the picture is saved beside the scene first
		wstr(w, "picture \"")
		write_escaped(w, path_from(w.base, scene.picture_name(p.picture)))
		wstr(w, "\" scale ")
		wfloat(w, p.scale if p.scale > 0 else 1)
	} else if p.kind == .Terrain {
		wstr(w, "terrain rock ")
		wvec3(w, p.color_b)
		wstr(w, " snow ")
		wvec3(w, p.color_c)
		wstr(w, " low ")
		wfloat(w, p.low)
		wstr(w, " high ")
		wfloat(w, p.high)
		wstr(w, " slope ")
		wfloat(w, p.slope)
	} else {
		wstr(w, PATTERN_NAMES[p.kind])
		wstr(w, " color ")
		wvec3(w, p.color_b)
		wstr(w, " scale ")
		wfloat(w, p.scale)
	}
}

write :: proc(s: ^scene.Scene, allocator := context.allocator, base_dir := "", stem := "") -> string {
	b := strings.builder_make(allocator)
	w := Writer{b = &b, stem = stem}
	if base_dir != "" do w.base, _ = filepath.abs(base_dir, context.temp_allocator)
	if w.stem == "" do w.stem = "scene"
	// A scene without graphs is written as version 1, which older odinrays open too.
	version := 1
	for &m in s.materials do if m.graph.count > 0 do version = VERSION
	wstr(w, fmt.tprintf("%s%d", HEADER, version))
	wline(w)
	wkey(w, "camera target")
	wvec3(w, s.camera.target)
	wstr(w, " yaw ")
	wfloat(w, s.camera.yaw)
	wstr(w, " pitch ")
	wfloat(w, s.camera.pitch)
	wstr(w, " distance ")
	wfloat(w, s.camera.distance)
	wstr(w, " fov ")
	wfloat(w, math.to_degrees_f32(s.camera.fov_y))
	wline(w)
	wkey(w, "sky top")
	wvec3(w, s.sky.top)
	wstr(w, " horizon ")
	wvec3(w, s.sky.horizon)
	wline(w)
	if s.sky.image != "" {
		wstr(w, "sky image \"")
		write_escaped(w, path_from(w.base, s.sky.image))
		wstr(w, "\" scale ")
		wfloat(w, s.sky.image_scale if s.sky.image_scale > 0 else 1)
		wline(w)
		// A line of its own: an older odinray skips it and shows the picture tiled.
		if s.sky.image_kind != .Tiles || s.sky.image_turn != 0 || (s.sky.image_light > 0 && s.sky.image_light != 1) {
			wstr(w, "skypicture ")
			wstr(w, SKY_KIND_NAMES[s.sky.image_kind])
			wstr(w, " turn ")
			wfloat(w, s.sky.image_turn)
			wstr(w, " light ")
			wfloat(w, s.sky.image_light if s.sky.image_light > 0 else 1)
			wline(w)
		}
	}
	switch s.render_mode {   // Artistic, the default, writes nothing
	case .Artistic:
	case .Game:
		wstr(w, "render game")
		wline(w)
	case .Game_Light:
		wstr(w, "render game-light")
		wline(w)
	}
	if s.level != {} {   // Quake without Light with odinray, the default, writes nothing
		keys := scene.LEVEL_GAME_KEYS
		wstr(w, fmt.tprintf("level game %s bake %s", keys[clamp(s.level.game, 0, len(keys) - 1)], "on" if s.level.bake else "off"))
		if s.level.shape_patterns do wstr(w, " patterns shape")
		wline(w)
	}
	if s.triangle_budget != 0 {
		wstr(w, fmt.tprintf("polygon budget %d", s.triangle_budget))
		wline(w)
	}
	if bands := scene.cel_bands(s.sky); bands > 0 {   // off, the default, writes nothing
		wstr(w, fmt.tprintf("cartoon bands %d", bands))
		wline(w)
	}
	if s.sky.outline {   // off, the default, writes nothing
		wstr(w, "outline on")
		wline(w)
	}
	if k := s.sky; k.sun_disc || k.sun_glow != 0 || k.horizon_glow != 0 || k.haze != 0 || k.exposure != 0 {
		wstr(w, "atmosphere sun ")
		wstr(w, "1" if k.sun_disc else "0")
		wstr(w, " glow ")
		wfloat(w, k.sun_glow)
		wstr(w, " horizon ")
		wfloat(w, k.horizon_glow)
		wstr(w, " haze ")
		wfloat(w, k.haze)
		if k.exposure != 0 {
			wstr(w, " exposure ")
			wfloat(w, k.exposure)
		}
		wline(w)
	}
	for l in s.lights {
		wkey(w, "light sun dir")
		wvec3(w, l.dir)
		wstr(w, " color ")
		wvec3(w, l.color)
		wline(w)
	}
	write_materials(w, s.materials[:])
	// A skipped node has no written number; its children must point at 0. Numbered first, since a
	// jump pad or teleporter names its arrival, which is written after it.
	// Nodes go out in their order, except that a parent is written before its children (a group
	// is made after the things it holds), as the reader needs.
	order := write_order(s)
	defer delete(order)
	mapping := make([]int, len(s.nodes) + 1)
	defer delete(mapping)
	written := 0
	for k in order {
		node := s.nodes[k]
		if !node_writable(s, node) do continue
		written += 1
		if int(node.id) < len(mapping) { mapping[int(node.id)] = written }
	}
	for k in order {
		node := s.nodes[k]
		// A mesh node names the file its mesh came from; one with no file cannot be written.
		shape, _ := node.kind.(scene.Shape)
		if !node_writable(s, node) {
			wstr(w, "# skipped a mesh with no file")
			wline(w)
			continue
		}
		source := ""
		if ref, ok := shape.(scene.Mesh_Ref); ok do source = path_from(w.base, scene.find_mesh(s, ref.mesh).source)
		write_node(w, node, mapping, source)
		if hf, ok := shape.(scene.Heightfield); ok && hf.sculpted {
			wstr(w, "  heights \"")
			write_escaped(w, terrain_file_name(w.stem, node.id))
			wstr(w, "\"")
			wline(w)
		}
		// An animated model keeps the frame it shows, so a posed animated model opens posed.
		if ref, ok := shape.(scene.Mesh_Ref); ok {
			if m := scene.find_mesh(s, ref.mesh); m != nil {
				if m.library != "" {
					wstr(w, "  library \"")
					write_escaped(w, savefile.written_path(m.library, allocator = context.temp_allocator))
					wstr(w, "\"")
					wline(w)
				}
				for look, g in m.group_look do if look != 0 && g < len(m.groups) {
					wstr(w, "  look \"")
					write_escaped(w, m.groups[g])
					wstr(w, fmt.tprintf("\" %d", look - 1))
					wline(w)
				}
				for mask, g in m.group_mask do if mask != "" && g < len(m.groups) && (scene.mesh_waits(m) || scene.mesh_group_used(m^, g)) {
					wstr(w, "  mask \"")
					write_escaped(w, m.groups[g])
					wstr(w, "\" \"")
					write_escaped(w, path_from(w.base, mask))
					wstr(w, "\"")
					wline(w)
				}
				if m.shown > 0 {
					wstr(w, "  frame ")
					wfloat(w, f32(m.shown))
					wline(w)
				}
				for b in m.bones {
					if b.turn == 1 && b.move == {} do continue
					wstr(w, "  pose ")
					write_pose_name(w, b.name)
					wbyte(w, ' ')
					wfloat(w, b.turn.x)
					wbyte(w, ' ')
					wfloat(w, b.turn.y)
					wbyte(w, ' ')
					wfloat(w, b.turn.z)
					wbyte(w, ' ')
					wfloat(w, b.turn.w)
					wbyte(w, ' ')
					wvec3(w, b.move)
					wline(w)
				}
				// Animation keys: key FRAME BONE qx qy qz qw mx my mz [KIND]; no kind is smooth.
				for k in m.keys {
					if k.bone < 0 || k.bone >= len(m.bones) do continue
					wstr(w, "  key ")
					wstr(w, fmt.tprint(k.frame))
					wbyte(w, ' ')
					write_pose_name(w, m.bones[k.bone].name)
					wbyte(w, ' ')
					wfloat(w, k.turn.x)
					wbyte(w, ' ')
					wfloat(w, k.turn.y)
					wbyte(w, ' ')
					wfloat(w, k.turn.z)
					wbyte(w, ' ')
					wfloat(w, k.turn.w)
					wbyte(w, ' ')
					wvec3(w, k.move)
					if k.kind != .Smooth {
						wbyte(w, ' ')
						wstr(w, scene.KEY_KIND_WORDS[k.kind])
					}
					wline(w)
				}
				if m.loop {
					wstr(w, "  loop on")
					wline(w)
				}
				// Named moves: move FRAME WORD.
				for mk in m.moves {
					wstr(w, fmt.tprintf("  move %d %s", mk.frame, scene.PLAYER_MOVE_WORDS[mk.move]))
					wline(w)
				}
			}
		}
	}
	return strings.to_string(b)
}

// A mesh node names the file its mesh came from; one with no file cannot be written.
@(private)
node_writable :: proc(s: ^scene.Scene, node: scene.Node) -> bool {
	shape, _ := node.kind.(scene.Shape)
	if ref, ok := shape.(scene.Mesh_Ref); ok {
		if m := scene.find_mesh(s, ref.mesh); m == nil || m.source == "" do return false
	}
	return true
}

write_node :: proc(w: Writer, node: scene.Node, mapping: []int, node_mesh_source := "") {
	wstr(w, "node \"")
	write_escaped(w, node.name)
	wstr(w, "\" ")
	shape, is_shape := node.kind.(scene.Shape)
	if is_shape {
		switch sh in shape {
		case scene.Sphere:
			wstr(w, "sphere radius ")
			wfloat(w, sh.radius)
		case scene.Box:
			wstr(w, "box size ")
			wvec3(w, sh.size)
		case scene.Cylinder:
			wstr(w, "cylinder radius ")
			wfloat(w, sh.radius)
			wstr(w, " height ")
			wfloat(w, sh.height)
		case scene.Cone:
			wstr(w, "cone radius ")
			wfloat(w, sh.radius)
			wstr(w, " height ")
			wfloat(w, sh.height)
		case scene.Torus:
			wstr(w, "torus major ")
			wfloat(w, sh.major)
			wstr(w, " minor ")
			wfloat(w, sh.minor)
		case scene.Plane: wstr(w, "plane")
		case scene.Heightfield:   // the heights are made again from the seed on load
			wstr(w, fmt.tprintf("terrain res %d seed %d roughness ", sh.res[0], sh.seed))
			wfloat(w, sh.roughness)
			wstr(w, " size ")
			wvec3(w, sh.size)
		case scene.Mesh_Ref:
			wstr(w, "mesh \"")
			write_escaped(w, node_mesh_source)
			wstr(w, "\"")
		}
	} else if op, is_op := node.kind.(scene.CSG_Op); is_op {
		switch op {
		case .Union: wstr(w, "union")
		case .Difference: wstr(w, "difference")
		case .Intersection: wstr(w, "intersection")
		}
	} else if _, is_player := node.kind.(scene.Player_Start); is_player {
		wstr(w, "player_start")
	} else if item, is_item := node.kind.(scene.Item); is_item {
		wstr(w, "item ")
		wstr(w, ITEM_NAMES[item.kind])
	} else if _, is_pad := node.kind.(scene.Jump_Pad); is_pad {
		wstr(w, "jump_pad")
	} else if _, is_tele := node.kind.(scene.Teleporter); is_tele {
		wstr(w, "teleporter")
	} else if _, is_arrival := node.kind.(scene.Arrival); is_arrival {
		wstr(w, "arrival")
	} else if lamp, is_lamp := node.kind.(scene.Lamp); is_lamp {
		wstr(w, "lamp color ")
		wvec3(w, lamp.color)
		wstr(w, " brightness ")
		wfloat(w, lamp.brightness)
		wstr(w, " radius ")
		wfloat(w, lamp.radius)
		wstr(w, " spot ")
		wfloat(w, math.to_degrees(lamp.spot))
	} else {
		wstr(w, "group")
	}
	wline(w)
	if node.parent != 0 && int(node.parent) < len(mapping) && mapping[int(node.parent)] > 0 {
		wstr(w, "  parent ")
		wfloat(w, f32(mapping[int(node.parent)]))
		wline(w)
	}
	if t := scene.link_target(node); t != 0 && int(t) < len(mapping) && mapping[int(t)] > 0 {
		wstr(w, "  target ")
		wfloat(w, f32(mapping[int(t)]))
		wline(w)
	}
	wstr(w, "  position ")
	wvec3(w, node.xform.position)
	wline(w)
	q := node.xform.rotation
	wstr(w, "  rotation ")
	wfloat(w, q.x)
	wbyte(w, ' ')
	wfloat(w, q.y)
	wbyte(w, ' ')
	wfloat(w, q.z)
	wbyte(w, ' ')
	wfloat(w, q.w)
	wline(w)
	wstr(w, "  scale ")
	wvec3(w, node.xform.scale)
	wline(w)
	wstr(w, "  material ")
	wfloat(w, f32(node.material))
	wline(w)
	if node.tag != "" {
		wstr(w, "  tag ")
		wstr(w, node.tag)
		wline(w)
	}
	if node.game_surface != .Solid {
		wstr(w, "  surface ")
		wstr(w, scene.game_surface_key(node.game_surface))
		wline(w)
	}
	if node.hidden {
		wstr(w, "  hidden")
		wline(w)
	}
	if node.reference {
		wstr(w, "  reference")
		wline(w)
	}
	if is_shape && scene.shape_detail_applies(shape) {
		segments := scene.shape_detail_segments(node.detail)
		if segments != scene.SHAPE_DETAIL_DEFAULT_SEGMENTS {
			wstr(w, fmt.tprintf("  sides %d", segments))
			wline(w)
		}
	}
}

Reader :: struct {
	fields:        []string,
	rest:          string,   // the node line after its name (quoted mesh path), or the raw property line
	base:          string,   // the scene file's folder, where model paths start
	line:          int,
	err:           string,
	warnings:      [dynamic]string,   // non-fatal problems; joined into the message read returns
	parent_line:   [dynamic]int,
	material_line: [dynamic]int,
	keep:          bool,             // a bad line is left out with a warning, instead of refusing the file
	more:          int,              // warnings past MAX_WARNINGS
	lost:          [dynamic]int,     // nodes that could not be read: they keep their number until the end
	unknown:       [dynamic]int,     // lines that say nothing this version knows
}

@(private)
warn :: proc(r: ^Reader, msg: string) {
	if len(r.warnings) >= MAX_WARNINGS {
		r.more += 1
		return
	}
	append(&r.warnings, fmt.aprintf("line %d: %s", r.line, msg))
}

// Whether reading goes on after what was just read: always when it was good; when it was not,
// only for a reader that keeps the rest, which has it as a warning from now on.
@(private)
go_on :: proc(r: ^Reader) -> bool {
	if r.err == "" do return true
	if !r.keep do return false
	if len(r.warnings) < MAX_WARNINGS {
		append(&r.warnings, r.err)
	} else {
		r.more += 1
		delete(r.err)
	}
	r.err = ""
	return true
}

// Holds the place of a node that could not be read, so the numbers of the nodes after it hold.
@(private)
lose_node :: proc(r: ^Reader, s: ^scene.Scene) {
	append(&r.lost, len(s.nodes))
	append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), kind = scene.Group{}, xform = scene.IDENTITY})
	append(&r.parent_line, r.line)
	append(&r.material_line, r.line)
}

// Takes the lost nodes' places out again and renumbers the rest. Nothing names one by now.
@(private)
drop_lost :: proc(r: ^Reader, s: ^scene.Scene) {
	if len(r.lost) == 0 do return
	new_id := make([]scene.Node_ID, len(s.nodes) + 1, context.temp_allocator)
	kept, next := 0, 0
	for i in 0 ..< len(s.nodes) {
		if next < len(r.lost) && r.lost[next] == i {
			next += 1
			continue
		}
		s.nodes[kept] = s.nodes[i]
		kept += 1
		new_id[i + 1] = scene.Node_ID(kept)
	}
	resize(&s.nodes, kept)
	for &n, i in s.nodes {
		n.id = scene.Node_ID(i + 1)
		n.parent = new_id[int(n.parent)]
		#partial switch &k in n.kind {
		case scene.Jump_Pad:   k.landing = new_id[int(k.landing)]
		case scene.Teleporter: k.destination = new_id[int(k.destination)]
		}
	}
}

fail :: proc(r: ^Reader, msg: string) {
	if r.err == "" do r.err = fmt.aprintf("line %d: %s", r.line, msg)
}
need :: proc(r: ^Reader, n: int) -> bool {
	if r.err != "" do return false
	if len(r.fields) != n {
		fail(r, fmt.tprintf("expected %d fields, got %d", n, len(r.fields)))
		return false
	}
	return true
}
num :: proc(r: ^Reader, i: int) -> f32 {
	if r.err != "" || i >= len(r.fields) { return 0 }
	v, ok := strconv.parse_f32(r.fields[i])
	if !ok {
		fail(r, fmt.tprintf("bad number \"%s\"", r.fields[i]))
		return 0
	}
	if math.is_nan(v) || math.is_inf(v, 0) {
		fail(r, "number is not finite")
		return 0
	}
	return v
}
integer :: proc(r: ^Reader, i: int) -> int {
	if r.err != "" || i >= len(r.fields) { return 0 }
	v, ok := strconv.parse_int(r.fields[i])
	if !ok {
		fail(r, fmt.tprintf("bad integer \"%s\"", r.fields[i]))
		return 0
	}
	return v
}
words :: proc(r: ^Reader, at: int, expected: ..string) -> bool {
	if r.err != "" do return false
	for word, k in expected {
		if at + k >= len(r.fields) || r.fields[at + k] != word {
			fail(r, fmt.tprintf("expected \"%s\"", word))
			return false
		}
	}
	return true
}
vec3 :: proc(r: ^Reader, at: int) -> maths.Vec3 {
	return {num(r, at), num(r, at + 1), num(r, at + 2)}
}

read_name :: proc(line: string, start: int) -> (name: string, next: int, ok: bool) {
	i := start
	for i < len(line) && (line[i] == ' ' || line[i] == '\t') { i += 1 }
	if i >= len(line) || line[i] != '"' { return "", i, false }
	i += 1
	b := strings.builder_make(context.allocator)
	for i < len(line) {
		c := line[i]
		if c == '"' { return strings.to_string(b), i + 1, true }
		if c == '\\' {
			i += 1
			if i >= len(line) do break
			switch line[i] {
			case '"': strings.write_byte(&b, '"')
			case '\\': strings.write_byte(&b, '\\')
			case: strings.write_byte(&b, line[i])
			}
			i += 1
			continue
		}
		strings.write_byte(&b, c)
		i += 1
	}
	delete(b.buf)
	return "", i, false
}

valid_positive :: proc(r: ^Reader, v: f32, what: string) {
	if r.err == "" && v <= 0 do fail(r, fmt.tprintf("%s must be positive", what))
}
valid_vector :: proc(r: ^Reader, v: maths.Vec3, what: string, normalize: bool) -> maths.Vec3 {
	if r.err != "" do return v
	l := maths.length(v)
	if l < VEC_EPS {
		fail(r, fmt.tprintf("%s must not be zero", what))
		return v
	}
	if normalize && math.abs(l - 1) > 1e-6 do return maths.normalize(v)
	return v
}

read_node :: proc(r: ^Reader, s: ^scene.Scene, name: string) -> bool {
	kind := r.fields[0]
	switch kind {
	case "sphere":
		if !need(r, 3) || !words(r, 1, "radius") { return false }
		v := num(r, 2)
		valid_positive(r, v, "sphere radius")
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name,
			kind = scene.Shape(scene.Sphere{radius = v}), xform = scene.IDENTITY})
	case "terrain":
		if !need(r, 11) || !words(r, 1, "res") || !words(r, 3, "seed") || !words(r, 5, "roughness") || !words(r, 7, "size") { return false }
		res := integer(r, 2)
		seed := integer(r, 4)
		roughness := num(r, 6)
		size := vec3(r, 8)
		if res < 2 || res > MAX_TERRAIN_RES do fail(r, fmt.tprintf("terrain res must be 2 to %d", MAX_TERRAIN_RES))
		if seed < 0 do fail(r, "terrain seed must not be negative")
		if roughness < 0 || roughness > 1 do fail(r, "terrain roughness must be 0 to 1")
		valid_positive(r, size.x, "terrain size")
		valid_positive(r, size.y, "terrain size")
		valid_positive(r, size.z, "terrain size")
		if r.err != "" { return false }
		hf := scene.Heightfield{res = {res, res}, size = size, seed = u64(seed), roughness = roughness}
		hf.samples = terrain.generate(res, hf.seed, roughness)
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name,
			kind = scene.Shape(hf), xform = scene.IDENTITY})
	case "box":
		if !need(r, 5) || !words(r, 1, "size") { return false }
		v := vec3(r, 2)
		valid_positive(r, v.x, "box size")
		valid_positive(r, v.y, "box size")
		valid_positive(r, v.z, "box size")
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name,
			kind = scene.Shape(scene.Box{size = v}), xform = scene.IDENTITY})
	case "cylinder":
		if !need(r, 5) || !words(r, 1, "radius") || !words(r, 3, "height") { return false }
		a := num(r, 2)
		h := num(r, 4)
		valid_positive(r, a, "cylinder radius")
		valid_positive(r, h, "cylinder height")
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name,
			kind = scene.Shape(scene.Cylinder{radius = a, height = h}), xform = scene.IDENTITY})
	case "cone":
		if !need(r, 5) || !words(r, 1, "radius") || !words(r, 3, "height") { return false }
		a := num(r, 2)
		h := num(r, 4)
		valid_positive(r, a, "cone radius")
		valid_positive(r, h, "cone height")
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name,
			kind = scene.Shape(scene.Cone{radius = a, height = h}), xform = scene.IDENTITY})
	case "torus":
		if !need(r, 5) || !words(r, 1, "major") || !words(r, 3, "minor") { return false }
		a := num(r, 2)
		b := num(r, 4)
		valid_positive(r, a, "torus major")
		valid_positive(r, b, "torus minor")
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name,
			kind = scene.Shape(scene.Torus{major = a, minor = b}), xform = scene.IDENTITY})
	case "plane":
		if !need(r, 1) do return false
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name,
			kind = scene.Shape(scene.Plane{}), xform = scene.IDENTITY})
	case "group":
		if !need(r, 1) do return false
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name,
			kind = scene.Group{}, xform = scene.IDENTITY})
	case "player_start":
		if !need(r, 1) do return false
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name,
			kind = scene.Node_Kind(scene.Player_Start{}), xform = scene.IDENTITY})
	case "lamp":
		if !need(r, 11) || !words(r, 1, "color") || !words(r, 5, "brightness") || !words(r, 7, "radius") || !words(r, 9, "spot") { return false }
		lamp := scene.Lamp{color = vec3(r, 2), brightness = num(r, 6), radius = num(r, 8), spot = math.to_radians(num(r, 10))}
		if lamp.color.x < 0 || lamp.color.y < 0 || lamp.color.z < 0 do fail(r, "lamp color must not be negative")
		if lamp.brightness < 0 do fail(r, "lamp brightness must not be negative")
		valid_positive(r, lamp.radius, "lamp radius")
		if lamp.spot < 0 || lamp.spot > math.PI do fail(r, "lamp spot must be 0 to 180 degrees")
		if r.err != "" { return false }
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name, kind = lamp, xform = scene.IDENTITY})
	case "jump_pad", "teleporter", "arrival":
		if !need(r, 1) do return false
		k: scene.Node_Kind = scene.Arrival{}
		if kind == "jump_pad" do k = scene.Jump_Pad{}
		if kind == "teleporter" do k = scene.Teleporter{}
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name, kind = k, xform = scene.IDENTITY})
	case "item":
		if !need(r, 2) do return false
		item_kind, known := item_kind_from_name(r.fields[1])
		if !known {
			fail(r, fmt.tprintf("unknown item \"%s\"", r.fields[1]))
			return false
		}
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name,
			kind = scene.Node_Kind(scene.Item{kind = item_kind}), xform = scene.IDENTITY})
	case "mesh":
		path, _, path_ok := read_name(r.rest, len("mesh"))   // unescapes, so Windows backslashes come back single
		if !path_ok {
			fail(r, "mesh needs a quoted file name")
			return false
		}
		defer delete(path)
		if beside := path_read(r.base, path); filepath.is_abs(path) || r.base != "" {
			if filepath.is_abs(path) || os.exists(beside) {
				delete(path)
				path = strings.clone(beside)
			}
		}
		m: scene.Mesh
		ok: bool
		message: string
		if strings.has_prefix(path, texture.GAME_FILE) && meshio.game_model_read != nil {
			// not there: a box stands in for it and keeps its name, so nothing is lost by saving
			m, ok, message = meshio.game_model_read(path)
			if !ok do warn(r, fmt.tprintf("%s; a box stands in for %s", message, path[len(texture.GAME_FILE):]))
			ok = true
		} else do m, ok, message = meshio.load_mesh(path)
		if !ok {
			fail(r, fmt.tprintf("mesh file %s: %s", path, message))
			return false
		}
		id := scene.add_mesh(s, m)
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name,
			kind = scene.Shape(scene.Mesh_Ref{mesh = id}), xform = scene.IDENTITY})
	case "union", "difference", "intersection":
		if !need(r, 1) do return false
		op := scene.CSG_Op.Union
		if kind == "difference" do op = .Difference
		if kind == "intersection" do op = .Intersection
		append(&s.nodes, scene.Node{id = scene.Node_ID(len(s.nodes) + 1), name = name,
			kind = op, xform = scene.IDENTITY})
	case:
		return false
	}
	append(&r.parent_line, r.line)
	append(&r.material_line, r.line)
	return true
}

read_camera :: proc(r: ^Reader, s: ^scene.Scene) {
	ok := need(r, 13)
	ok = ok && words(r, 1, "target")
	ok = ok && words(r, 5, "yaw")
	ok = ok && words(r, 7, "pitch")
	ok = ok && words(r, 9, "distance")
	ok = ok && words(r, 11, "fov")
	if !ok do return
	target := vec3(r, 2)
	yaw := num(r, 6)
	pitch := num(r, 8)
	distance := num(r, 10)
	fov := num(r, 12)
	if distance <= 0 do fail(r, "camera distance must be positive")
	if fov < 1 || fov > 179 do fail(r, "camera fov must be between 1 and 179 degrees")
	s.camera = scene.Camera{
		target = target,
		yaw = yaw,
		pitch = pitch,
		distance = distance,
		fov_y = math.to_radians_f32(fov),
	}
}

// sky top R G B horizon R G B, or sky image "file" scale S (a picture tiled over the sky dome).
read_sky :: proc(r: ^Reader, s: ^scene.Scene) {
	if len(r.fields) > 1 && r.fields[1] == "image" {
		path, next, path_ok := read_name(r.rest, len("sky image"))
		if !path_ok {
			fail(r, "sky image needs a quoted file name")
			return
		}
		rest := strings.fields(r.rest[next:], context.temp_allocator)
		scale := f32(1)
		if len(rest) == 2 && rest[0] == "scale" {
			v, vok := strconv.parse_f32(rest[1])
			if !vok || !(v > 0) || v > 1000 {
				delete(path)
				fail(r, "sky image scale must be a number above 0")
				return
			}
			scale = v
		} else if len(rest) != 0 {
			delete(path)
			fail(r, "sky image takes a quoted file name and an optional scale S")
			return
		}
		native := strings.clone(path_read(r.base, path))
		delete(path)
		path = native
		delete(s.sky.image)
		s.sky.image = path
		s.sky.image_scale = scale
		return
	}
	ok := need(r, 9)
	ok = ok && words(r, 1, "top")
	ok = ok && words(r, 5, "horizon")
	if !ok do return
	s.sky.top = vec3(r, 2)
	s.sky.horizon = vec3(r, 6)
}

SKY_KIND_NAMES := [scene.Sky_Kind]string{.Tiles = "tiles", .Wide = "wide", .Box = "box"}

// skypicture tiles|wide|box turn DEGREES light L: more about the sky image line's picture.
read_sky_picture :: proc(r: ^Reader, s: ^scene.Scene) {
	ok := need(r, 6)
	ok = ok && words(r, 2, "turn")
	ok = ok && words(r, 4, "light")
	if !ok do return
	turn, light := num(r, 3), num(r, 5)
	if r.err != "" do return
	for name, kind in SKY_KIND_NAMES do if r.fields[1] == name {
		if light <= 0 do break
		s.sky.image_kind, s.sky.image_turn, s.sky.image_light = kind, turn, light
		return
	}
	fail(r, "skypicture takes tiles, wide or box, and a light above 0")
}

PATTERN_NAMES := [scene.Pattern_Kind]string{.None = "none", .Checker = "checker", .Stripes = "stripes", .Noise = "noise", .Terrain = "terrain", .Zigzag = "zigzag", .Picture = "picture"}

ITEM_NAMES := [scene.Item_Kind]string{
	.Health           = "health",
	.Mega_Health      = "mega_health",
	.Armor            = "armor",
	.Heavy_Armor      = "heavy_armor",
	.Shotgun          = "shotgun",
	.Machine_Gun      = "machine_gun",
	.Grenade_Launcher = "grenade_launcher",
	.Rocket_Launcher  = "rocket_launcher",
	.Lightning_Gun    = "lightning_gun",
	.Railgun          = "railgun",
	.Plasma_Gun       = "plasma_gun",
	.Shells           = "shells",
	.Bullets          = "bullets",
	.Grenades         = "grenades",
	.Rockets          = "rockets",
	.Cells            = "cells",
	.Slugs            = "slugs",
	.Small_Health = "small_health",
	.Large_Health = "large_health",
	.Armor_Shard = "armor_shard",
	.BFG = "bfg",
	.Lightning_Ammo = "lightning",
	.BFG_Ammo = "bfg_ammo",
	.Quad_Damage = "quad_damage",
	.Haste = "haste",
	.Regeneration = "regeneration",
	.Invisibility = "invisibility",
	.Battle_Suit = "battle_suit",
	.Flight = "flight",
	.Medkit = "medkit",
	.Personal_Teleporter = "personal_teleporter",
}

item_kind_from_name :: proc(name: string) -> (kind: scene.Item_Kind, ok: bool) {
	for n, k in ITEM_NAMES {
		if n == name do return k, true
	}
	return {}, false
}

read_atmosphere :: proc(r: ^Reader, s: ^scene.Scene) {
	if r.err != "" do return
	if len(r.fields) != 9 && len(r.fields) != 11 {
		fail(r, fmt.tprintf("expected 9 fields, got %d", len(r.fields)))
		return
	}
	if !words(r, 1, "sun") || !words(r, 3, "glow") || !words(r, 5, "horizon") || !words(r, 7, "haze") do return
	s.sky.sun_disc = integer(r, 2) != 0
	s.sky.sun_glow = num(r, 4)
	s.sky.horizon_glow = num(r, 6)
	s.sky.haze = num(r, 8)
	if s.sky.sun_glow < 0 || s.sky.horizon_glow < 0 || s.sky.haze < 0 do fail(r, "atmosphere values must not be negative")
	if r.err != "" do return
	if len(r.fields) == 11 {
		if !words(r, 9, "exposure") do return
		v, ok := strconv.parse_f32(r.fields[10])
		if !ok {
			fail(r, fmt.tprintf("bad exposure \"%s\"", r.fields[10]))
			return
		}
		if math.is_nan(v) || math.is_inf(v, 0) {
			fail(r, "exposure must be a finite number")
			return
		}
		if v < -3 || v > 5 {
			fail(r, "exposure must be between -3 and 5 stops")
			return
		}
		s.sky.exposure = v
	} else {
		s.sky.exposure = 0
	}
}

// pattern M checker|stripes|noise color R G B scale S
// pattern M terrain rock R G B snow R G B low L high H slope S
read_pattern :: proc(r: ^Reader, s: ^scene.Scene) {
	if len(r.fields) < 3 {
		fail(r, "pattern needs a material number and a kind")
		return
	}
	m := integer(r, 1)
	if r.err != "" do return
	if m < 0 || m >= len(s.materials) {
		fail(r, fmt.tprintf("pattern names material %d, which is not defined above it", m))
		return
	}
	if p, ok := parse_pattern(r, 2); ok do s.materials[m].pattern = p
}

// A pattern whose kind is field `at`.
@(private)
parse_pattern :: proc(r: ^Reader, at: int) -> (p: scene.Pattern, ok: bool) {
	if at >= len(r.fields) {
		fail(r, "a pattern needs a kind")
		return
	}
	if r.fields[at] == "picture" {
		start := strings.index(r.rest, "picture")
		if start < 0 {
			fail(r, "pattern picture needs a quoted file name")
			return
		}
		path, next, path_ok := read_name(r.rest[start:], len("picture"))
		if !path_ok {
			fail(r, "pattern picture needs a quoted file name")
			return
		}
		defer delete(path)
		rest := strings.fields(r.rest[start + next:], context.temp_allocator)
		scale, sok := f32(0), false
		if len(rest) == 2 && rest[0] == "scale" do scale, sok = strconv.parse_f32(rest[1])
		if !sok || !(scale > 0) || scale > 1000 {
			fail(r, "pattern picture takes a quoted file name and scale S (a number above 0)")
			return
		}
		return {kind = .Picture, scale = scale, picture = scene.picture_intern(path_read(r.base, path))}, true
	}
	switch r.fields[at] {
	case "checker": p.kind = .Checker
	case "stripes": p.kind = .Stripes
	case "noise":   p.kind = .Noise
	case "zigzag":  p.kind = .Zigzag
	case "terrain": p.kind = .Terrain
	case:
		fail(r, fmt.tprintf("unknown pattern \"%s\"", r.fields[at]))
		return
	}
	if p.kind == .Terrain {
		if !need(r, at + 15) || !words(r, at + 1, "rock") || !words(r, at + 5, "snow") || !words(r, at + 9, "low") || !words(r, at + 11, "high") || !words(r, at + 13, "slope") do return
		p.color_b = vec3(r, at + 2)
		p.color_c = vec3(r, at + 6)
		p.low, p.high, p.slope = num(r, at + 10), num(r, at + 12), num(r, at + 14)
	} else {
		if !need(r, at + 7) || !words(r, at + 1, "color") || !words(r, at + 5, "scale") do return
		p.color_b = vec3(r, at + 2)
		p.scale = num(r, at + 6)
		valid_positive(r, p.scale, "pattern scale")
	}
	return p, r.err == ""
}

// A line of a material's graph (see write_materials).
read_graph :: proc(r: ^Reader, s: ^scene.Scene) {
	if len(r.fields) < 5 {
		fail(r, "graph needs a material number and a node or an output")
		return
	}
	mi := integer(r, 1)
	if r.err != "" do return
	if mi < 0 || mi >= len(s.materials) {
		fail(r, fmt.tprintf("graph names material %d, which is not defined above it", mi))
		return
	}
	g := &s.materials[mi].graph
	source :: proc(r: ^Reader, text: string, count: int) -> u8 {   // "@3", or "3" of an output
		k, ok := strconv.parse_int(text, 10)
		if !ok || k < 1 || k > count {
			fail(r, fmt.tprintf("graph takes from node %s, which is not above it", text))
			return 0
		}
		return u8(k)
	}
	if r.fields[2] == "out" {
		if !need(r, 5) do return
		for key, out in GRAPH_OUT_KEYS do if key == r.fields[3] {
			g.out[out] = source(r, r.fields[4], g.count)
			return
		}
		fail(r, fmt.tprintf("unknown graph output \"%s\"", r.fields[3]))
		return
	}
	if !words(r, 2, "at") || len(r.fields) < 6 {
		if r.err == "" do fail(r, "a graph node needs at X Y and a kind")
		return
	}
	if g.count >= scene.GRAPH_MAX {
		fail(r, fmt.tprintf("more than %d nodes in a graph", scene.GRAPH_MAX))
		return
	}
	n := scene.Graph_Node{at = {num(r, 3), num(r, 4)}}
	i := 6
	take :: proc(r: ^Reader, i: ^int, count: int, number := false) -> (input: scene.Graph_Input) {
		if i^ < len(r.fields) && strings.has_prefix(r.fields[i^], "@") {
			input.node = source(r, r.fields[i^][1:], count)
			i^ += 1
		} else if i^ + (1 if number else 3) > len(r.fields) {
			fail(r, "a graph node is cut short")
		} else if number {
			input.value = num(r, i^)   // the same in all three
			i^ += 1
		} else {
			input.value = vec3(r, i^)
			i^ += 3
		}
		return
	}
	whole := false   // the line was read to its end by parse_pattern
	switch r.fields[5] {
	case "colour":
		n.kind = .Colour
		n.inputs[0] = take(r, &i, g.count)
	case "number":
		n.kind = .Number
		n.inputs[0] = take(r, &i, g.count, true)
	case "picture":
		n.kind = .Picture
		n.pattern, whole = parse_pattern(r, 5)
	case "pattern":
		n.kind = .Pattern
		if !words(r, i, "on") do return
		i += 1
		n.inputs[0] = take(r, &i, g.count)
		if r.err == "" do n.pattern, whole = parse_pattern(r, i)
	case "mix", "multiply", "add":
		n.kind = .Mix if r.fields[5] == "mix" else .Multiply if r.fields[5] == "multiply" else .Add
		if !words(r, i, "a") do return
		i += 1
		n.inputs[0] = take(r, &i, g.count)
		if !words(r, i, "b") do return
		i += 1
		n.inputs[1] = take(r, &i, g.count)
		if n.kind == .Mix {
			if !words(r, i, "by") do return
			i += 1
			n.inputs[2] = take(r, &i, g.count, true)
		}
	case:
		fail(r, fmt.tprintf("unknown graph node \"%s\"", r.fields[5]))
	}
	if r.err == "" && !whole && i != len(r.fields) do fail(r, "a graph node has too many values")
	if r.err != "" do return
	g.nodes[g.count] = n
	g.count += 1
}

read_light :: proc(r: ^Reader, s: ^scene.Scene) {
	ok := need(r, 10)
	ok = ok && words(r, 1, "sun")
	ok = ok && words(r, 2, "dir")
	ok = ok && words(r, 6, "color")
	if !ok do return
	dir := valid_vector(r, vec3(r, 3), "light dir", true)
	append(&s.lights, scene.Light{dir = dir, color = vec3(r, 7)})
}

read_material :: proc(r: ^Reader, s: ^scene.Scene) {
	ok := need(r, 17)
	ok = ok && words(r, 1, "color")
	ok = ok && words(r, 5, "roughness")
	ok = ok && words(r, 7, "metal")
	ok = ok && words(r, 9, "ior")
	ok = ok && words(r, 11, "transmission")
	ok = ok && words(r, 13, "emission")
	if !ok do return
	append(&s.materials, scene.Material{
		color = vec3(r, 2),
		roughness = num(r, 6),
		metal = num(r, 8),
		ior = num(r, 10),
		transmission = num(r, 12),
		emission = vec3(r, 14),
	})
}

// odinray 1.1.0 saved targets unrenumbered after a delete, so they point past their arrival. When any
// target is not an arrival, every pad and teleporter is linked again to the next arrival after it
// that no earlier one has taken (as the Add tab places them), and a warning says so.
repair_link_targets :: proc(r: ^Reader, s: ^scene.Scene) {
	is_arrival :: proc(s: ^scene.Scene, t: int) -> bool {
		if t < 1 || t > len(s.nodes) do return false
		_, ok := s.nodes[t - 1].kind.(scene.Arrival)
		return ok
	}
	first_bad := -1
	for n, i in s.nodes {
		if t := int(scene.link_target(n)); t != 0 && !is_arrival(s, t) { first_bad = i; break }
	}
	if first_bad < 0 do return
	r.line = r.parent_line[first_bad]
	warn(r, fmt.tprintf("target %d is not an arrival: each jump pad and teleporter was linked again to the next free arrival after it", int(scene.link_target(s.nodes[first_bad]))))
	owned := make([]bool, len(s.nodes), context.temp_allocator)
	for &n, i in s.nodes {
		if scene.link_target(n) == 0 do continue   // not a link, or one the user left unlinked
		found := scene.Node_ID(0)
		for j in i + 1 ..< len(s.nodes) {
			if !owned[j] && is_arrival(s, j + 1) { owned[j] = true; found = scene.Node_ID(j + 1); break }
		}
		#partial switch &k in n.kind {
		case scene.Jump_Pad:   k.landing = found
		case scene.Teleporter: k.destination = found
		}
	}
}

validate_references :: proc(r: ^Reader, s: ^scene.Scene) {
	if len(r.lost) > 0 {   // what named a lost node names none
		gone := make([]bool, len(s.nodes) + 1, context.temp_allocator)
		for i in r.lost do gone[i + 1] = true
		is_gone :: proc(gone: []bool, id: scene.Node_ID) -> bool { return int(id) > 0 && int(id) < len(gone) && gone[int(id)] }
		for &n in s.nodes {
			if is_gone(gone, n.parent) do n.parent = 0
			#partial switch &k in n.kind {
			case scene.Jump_Pad:   if is_gone(gone, k.landing) do k.landing = 0
			case scene.Teleporter: if is_gone(gone, k.destination) do k.destination = 0
			}
		}
	}
	if r.keep && len(s.materials) == 0 && len(s.nodes) > 0 do append(&s.materials, GREY)
	repair_link_targets(r, s)
	for i in 0 ..< len(s.nodes) {
		p := int(s.nodes[i].parent)
		if p < 0 || p >= i + 1 {
			r.line = r.parent_line[i]
			fail(r, fmt.tprintf("parent %d is not an earlier node", p))
			if !go_on(r) do return
			s.nodes[i].parent = 0
		}
		if t := int(scene.link_target(s.nodes[i])); t != 0 {
			is_arrival := false
			if t >= 1 && t <= len(s.nodes) do _, is_arrival = s.nodes[t - 1].kind.(scene.Arrival)
			if !is_arrival {
				r.line = r.parent_line[i]
				fail(r, fmt.tprintf("target %d is not an arrival", t))
				if !go_on(r) do return
				#partial switch &k in s.nodes[i].kind {
				case scene.Jump_Pad:   k.landing = 0
				case scene.Teleporter: k.destination = 0
				}
			}
		}
		m := int(s.nodes[i].material)
		if m < 0 || m >= len(s.materials) {
			r.line = r.material_line[i]
			fail(r, fmt.tprintf("material %d does not exist", m))
			if !go_on(r) do return
			s.nodes[i].material = 0
		}
		shape, _ := s.nodes[i].kind.(scene.Shape)
		ref, is_mesh := shape.(scene.Mesh_Ref)
		mesh := scene.find_mesh(s, ref.mesh) if is_mesh else nil
		if mesh != nil do for &look in mesh.group_look do if int(look) > len(s.materials) {
			r.line = r.material_line[i]
			fail(r, fmt.tprintf("material %d does not exist", look - 1))
			if !go_on(r) do return
			look = 0
		}
	}
}

// `base_dir` is the scene file's folder: a model path that is not absolute is looked for there
// first, then from the current folder (how older scene files were written). With keep, a line that
// is wrong is left out and named in the message, and the rest is read; without it, the file is
// refused at its first wrong line.
read :: proc(text: string, s: ^scene.Scene, base_dir := "", keep := false) -> (ok: bool, message: string) {
	lines := strings.split(text, "\n", context.temp_allocator)
	first := -1
	for raw, i in lines {
		line := strings.trim_space(strings.trim_suffix(raw, "\r"))
		if line != "" && line[0] != '#' {
			first = i
			break
		}
	}
	if first < 0 { return false, fmt.aprintf("line 1: expected \"odinray scene 1\"") }
	header := strings.trim_space(strings.trim_suffix(lines[first], "\r"))
	version, headed := 0, false
	if strings.has_prefix(header, HEADER) do version, headed = strconv.parse_int(strings.trim_space(header[len(HEADER):]), 10)
	if headed && (version < 1 || version > VERSION) {
		return false, fmt.aprintf("line %d: scene version %d is not supported: this odinray reads up to %d, so the file needs a newer one", first + 1, version, VERSION)
	}
	if !headed && !keep do return false, fmt.aprintf("line %d: expected \"odinray scene %d\"", first + 1, VERSION)
	tmp: scene.Scene
	r := Reader{base = base_dir, keep = keep, line = first + 1}
	if headed {
		migrate(lines, version, MIGRATIONS[:])
	} else {
		fail(&r, "this is not how a scene file starts")   // go on only for the nodes that may follow
		go_on(&r)
	}
	defer {
		for w in r.warnings do delete(w)
		delete(r.warnings)
		delete(r.lost)
		delete(r.unknown)
	}
	defer delete(r.parent_line)
	defer delete(r.material_line)
	current := -1
	skipping := false
	full := false
	maybe_node := false   // the unknown line above may be a damaged node: it is if it has properties
	for raw, i in lines {
		if i <= first do continue
		line := strings.trim_space(strings.trim_suffix(raw, "\r"))
		if line == "" || line[0] == '#' do continue
		indented := len(raw) > 0 && (raw[0] == ' ' || raw[0] == '\t')
		fields := strings.fields(line, context.temp_allocator)
		if len(fields) == 0 do continue
		r.fields = fields
		r.line = i + 1
		if indented {
			if skipping {
				if maybe_node do lose_node(&r, &tmp)
				maybe_node = false
				continue
			}
			if current < 0 {
				fail(&r, "indented line has no node above it")
				if !go_on(&r) do break
				continue
			}
			r.rest = line   // quoted pose bone names need the raw property line
			before := tmp.nodes[current]
			if !read_property(&r, &tmp, current) && r.err == "" do append(&r.unknown, r.line)
			if r.err != "" do tmp.nodes[current] = before   // not half of it
			if !go_on(&r) do break
			continue
		}
		skipping, maybe_node = false, false
		camera, sky := tmp.camera, tmp.sky
		materials, lights := len(tmp.materials), len(tmp.lights)
		key := fields[0]
		switch key {
		case "camera":
			read_camera(&r, &tmp)
		case "sky":
			r.rest = line
			read_sky(&r, &tmp)
		case "skypicture":
			read_sky_picture(&r, &tmp)
		case "light":
			read_light(&r, &tmp)
		case "atmosphere":
			read_atmosphere(&r, &tmp)
		case "render":
			if !need(&r, 2) do break
			switch r.fields[1] {
			case "artistic": tmp.render_mode = .Artistic
			case "game":     tmp.render_mode = .Game
			case "game-light": tmp.render_mode = .Game_Light
			case:            fail(&r, fmt.tprintf("unknown render mode \"%s\"", r.fields[1]))
			}
		case "level":   // level game q1|q2|q3|oa|ut99|ut2004 bake on|off [patterns shape]
			by_shape := len(r.fields) > 5
			if !need(&r, 7 if by_shape else 5) || !words(&r, 1, "game") || !words(&r, 3, "bake") do break
			if by_shape && (!words(&r, 5, "patterns") || !words(&r, 6, "shape")) do break
			game := -1
			for k, i in scene.LEVEL_GAME_KEYS do if k == r.fields[2] do game = i
			if game < 0 {
				fail(&r, fmt.tprintf("unknown level game \"%s\"", r.fields[2]))
				break
			}
			tmp.level = {game = game, bake = r.fields[4] == "on", shape_patterns = by_shape}
		case "polygon":
			if !need(&r, 3) || !words(&r, 1, "budget") do break
			v := integer(&r, 2)
			if r.err != "" do break
			if v < 0 {
				fail(&r, "polygon budget must not be negative")
			} else if v > scene.TRIANGLE_BUDGET_MAX {
				fail(&r, fmt.tprintf("polygon budget must be at most %d", scene.TRIANGLE_BUDGET_MAX))
			} else {
				tmp.triangle_budget = v
			}
		case "outline":
			if need(&r, 2) && words(&r, 1, "on") do tmp.sky.outline = true
		case "cartoon":
			if !need(&r, 3) || !words(&r, 1, "bands") do break
			v := integer(&r, 2)
			if r.err != "" do break
			if v < scene.CEL_BANDS_MIN || v > scene.CEL_BANDS_MAX {
				fail(&r, fmt.tprintf("cartoon bands must be %d to %d", scene.CEL_BANDS_MIN, scene.CEL_BANDS_MAX))
			} else {
				tmp.sky.cel, tmp.sky.cel_bands = true, v
			}
		case "pattern":
			r.rest = line   // a picture's quoted file name needs the raw line
			read_pattern(&r, &tmp)
		case "graph":
			r.rest = line   // so does a graph's
			read_graph(&r, &tmp)
		case "material":
			read_material(&r, &tmp)
		case "node":
			if len(tmp.nodes) >= MAX_NODES {
				fail(&r, fmt.tprintf("more than %d nodes", MAX_NODES))
				full = true
				break
			}
			current, skipping = -1, true   // until it is read
			name, next, name_ok := read_name(line, 4)
			if !name_ok {
				fail(&r, "node needs a quoted name")
				lose_node(&r, &tmp)
				break
			}
			rest := strings.trim_space(line[next:])
			rf := strings.fields(rest, context.temp_allocator)
			if len(rf) == 0 {
				delete(name)
				fail(&r, "node needs a kind")
				lose_node(&r, &tmp)
				break
			}
			r.fields = rf
			r.rest = rest
			nodes := len(tmp.nodes)
			if !read_node(&r, &tmp, name) || r.err != "" {
				if len(tmp.nodes) > nodes {
					resize(&tmp.nodes, nodes)
					resize(&r.parent_line, nodes)
					resize(&r.material_line, nodes)
				}
				delete(name)
				lose_node(&r, &tmp)
				// An unknown kind is not fatal: it and its indented lines are skipped.
				if r.err == "" do append(&r.unknown, r.line)
				break
			}
			current, skipping = len(tmp.nodes) - 1, false
		case:
			append(&r.unknown, r.line)
			current, skipping, maybe_node = -1, true, true
		}
		if r.err != "" {   // not half of it, and a material keeps its number
			tmp.camera, tmp.sky = camera, sky
			resize(&tmp.materials, materials)
			resize(&tmp.lights, lights)
			if key == "material" do append(&tmp.materials, GREY)
		}
		if !go_on(&r) || full do break
	}
	if r.err != "" {
		scene.destroy(&tmp)
		return false, r.err
	}
	validate_references(&r, &tmp)
	if r.err != "" {
		scene.destroy(&tmp)
		return false, r.err
	}
	drop_lost(&r, &tmp)
	if !headed && len(tmp.nodes) == 0 {
		scene.destroy(&tmp)
		return false, fmt.aprintf("line %d: expected \"odinray scene %d\"", first + 1, VERSION)
	}
	if keep && tmp.camera.distance <= 0 do tmp.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.6, pitch = 0.35, distance = 6, fov_y = math.to_radians_f32(45)}
	scene.touch(&tmp)
	tmp.generation = scene.next_generation()
	s^ = tmp
	return true, reader_message(&r)
}

// What a node shows when its material could not be read.
@(private)
GREY :: scene.Material{color = {0.7, 0.7, 0.7}, roughness = 1}

@(private)
reader_message :: proc(r: ^Reader) -> string {
	skipped := len(r.unknown)
	if len(r.warnings) == 0 && skipped == 0 do return ""
	b := strings.builder_make(context.allocator)
	first := true
	for w in r.warnings {
		if !first do strings.write_string(&b, "; ")
		strings.write_string(&b, w)
		first = false
	}
	if r.more > 0 do strings.write_string(&b, fmt.tprintf("; and %d more", r.more))
	if skipped > 0 {
		if !first do strings.write_string(&b, "; ")
		strings.write_string(&b, fmt.tprintf("skipped %d unknown line%s (", skipped, skipped == 1 ? "" : "s"))
		for l, i in r.unknown {
			if i == 5 {
				strings.write_string(&b, "...")
				break
			}
			if i > 0 do strings.write_string(&b, ", ")
			strings.write_int(&b, l)
		}
		strings.write_byte(&b, ')')
	}
	return strings.to_string(b)
}

@(private)
read_pose :: proc(r: ^Reader, s: ^scene.Scene, current: int) -> bool {
	raw := r.rest
	i := 0
	for i < len(raw) && (raw[i] == ' ' || raw[i] == '\t') { i += 1 }
	// A key line is a pose line with its frame first: key FRAME BONE qx qy qz qw mx my mz.
	keyed := strings.has_prefix(raw[i:], "key")
	if !keyed && !strings.has_prefix(raw[i:], "pose") {
		fail(r, "expected pose")
		return false
	}
	i += len("key") if keyed else len("pose")
	if i >= len(raw) || (raw[i] != ' ' && raw[i] != '\t') {
		fail(r, "pose needs a bone name and 7 numbers")
		return false
	}
	for i < len(raw) && (raw[i] == ' ' || raw[i] == '\t') { i += 1 }
	key_frame := 0
	if keyed {
		start := i
		for i < len(raw) && raw[i] != ' ' && raw[i] != '\t' { i += 1 }
		f, fok := strconv.parse_int(raw[start:i])
		if !fok || f < 0 {
			fail(r, "key needs a frame number, a bone name and 7 numbers")
			return false
		}
		key_frame = f
		for i < len(raw) && (raw[i] == ' ' || raw[i] == '\t') { i += 1 }
	}
	if i >= len(raw) {
		fail(r, "pose needs a bone name and 7 numbers")
		return false
	}
	name: string
	name_owned := false
	if raw[i] == '"' {
		nm, next, ok := read_name(raw, i)
		if !ok {
			fail(r, "pose bone name has no closing quote")
			return false
		}
		name = nm
		name_owned = true
		i = next
	} else {
		start := i
		for i < len(raw) && raw[i] != ' ' && raw[i] != '\t' { i += 1 }
		name = raw[start:i]
	}
	defer if name_owned do delete(name)
	numbers := strings.fields(strings.trim_space(raw[i:]), context.temp_allocator)
	kind := scene.Key_Kind.Smooth
	if keyed && len(numbers) == 8 {
		// A word the reader does not know (from a newer odinray) leaves the key Smooth.
		for word, k in scene.KEY_KIND_WORDS do if word == numbers[7] do kind = k
		numbers = numbers[:7]
	}
	if len(numbers) != 7 {
		fail(r, fmt.tprintf("pose needs 7 numbers (qx qy qz qw mx my mz), got %d", len(numbers)))
		return false
	}
	r.fields = numbers
	qx, qy, qz, qw := num(r, 0), num(r, 1), num(r, 2), num(r, 3)
	mx, my, mz := num(r, 4), num(r, 5), num(r, 6)
	if r.err != "" do return false
	l := math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw)
	if l < VEC_EPS {
		fail(r, "pose rotation must not be zero")
		return false
	}
	if current < 0 || current >= len(s.nodes) {
		fail(r, "pose has no mesh node above it")
		return false
	}
	shape, _ := s.nodes[current].kind.(scene.Shape)
	ref, is_mesh := shape.(scene.Mesh_Ref)
	m := scene.find_mesh(s, ref.mesh) if is_mesh else nil
	// A model that failed to load, or has since lost the bone, skips the line: the scene still opens.
	if m == nil do return false
	bone := -1
	for b, bi in m.bones {
		if b.name == name {
			bone = bi
			break
		}
	}
	if bone < 0 {
		if idx, ok := strconv.parse_int(name); ok && idx >= 0 && idx < len(m.bones) do bone = idx
	}
	if bone < 0 do return false
	turn := quaternion(w = qw / l, x = qx / l, y = qy / l, z = qz / l)
	if keyed {
		// Two nodes showing one model both write its keys: the second copy replaces the first.
		for &k in m.keys do if k.bone == bone && k.frame == key_frame {
			k.turn, k.move, k.kind = turn, {mx, my, mz}, kind
			return true
		}
		append(&m.keys, scene.Bone_Key{bone = bone, frame = key_frame, turn = turn, move = {mx, my, mz}, kind = kind})
		return true
	}
	m.bones[bone].turn = turn
	m.bones[bone].move = {mx, my, mz}
	scene.mesh_pose_update(m)
	return true
}

// Apply one scene-file pose line (e.g. `pose Root 0 0 0 1 0 0 0`) to the mesh node at index
// `current` in s. Returns "" or an error message owned by the caller.
apply_pose_line :: proc(line: string, s: ^scene.Scene, current: int) -> (ok: bool, message: string) {
	trimmed := strings.trim_space(line)
	fields := strings.fields(trimmed, context.temp_allocator)
	r := Reader{fields = fields, rest = trimmed, line = 1}
	read: bool
	switch fields[0] if len(fields) > 0 else "" {
	case "move": read = read_move(&r, s, current)
	case "loop": read = read_loop(r = &r, s = s, current = current)
	case:        read = read_pose(&r, s, current)
	}
	if !read {
		if r.err == "" do r.err = fmt.aprintf("line 1: bad pose line")
		return false, r.err
	}
	return true, ""
}

@(private)
read_f32_le :: proc(data: []byte, at: int) -> f32 {
	bits := u32(data[at]) | (u32(data[at + 1]) << 8) | (u32(data[at + 2]) << 16) | (u32(data[at + 3]) << 24)
	return transmute(f32)bits
}

// The `heights "file"` property loads a sculpted terrain's raw little-endian f32 side file.
// A missing or bad file is not fatal: the seed samples made when the node was read stay, and a
// warning says what happened.
@(private)
read_heights :: proc(r: ^Reader, s: ^scene.Scene, current: int) -> bool {
	raw := r.rest
	i := 0
	for i < len(raw) && (raw[i] == ' ' || raw[i] == '\t') do i += 1
	if !strings.has_prefix(raw[i:], "heights") {
		fail(r, "expected heights")
		return false
	}
	i += len("heights")
	if i >= len(raw) || (raw[i] != ' ' && raw[i] != '\t') {
		warn(r, "terrain heights needs a quoted file name; using the seed")
		return true
	}
	for i < len(raw) && (raw[i] == ' ' || raw[i] == '\t') do i += 1
	filename, next, name_ok := read_name(raw, i)
	if !name_ok {
		warn(r, "terrain heights needs a quoted file name; using the seed")
		return true
	}
	defer delete(filename)
	if strings.trim_space(raw[next:]) != "" {
		warn(r, "terrain heights has extra text after the file name; using the seed")
		return true
	}
	shape, _ := s.nodes[current].kind.(scene.Shape)
	hf, is_hf := shape.(scene.Heightfield)
	if !is_hf {
		warn(r, "heights does not belong to a terrain; ignored")
		return true
	}
	w, h := hf.res[0], hf.res[1]
	if w <= 0 || h <= 0 {
		warn(r, fmt.tprintf("terrain heights file %s: bad terrain size; using the seed", filename))
		return true
	}
	resolved := filename
	if r.base != "" && !filepath.is_abs(filename) {
		if joined, join_err := filepath.join({r.base, filename}, context.temp_allocator); join_err == .None {
			resolved = joined
		}
	}
	if !os.exists(resolved) {
		warn(r, fmt.tprintf("terrain heights file %s: missing; using the seed", filename))
		return true
	}
	data, read_err := os.read_entire_file(resolved, context.allocator)
	if read_err != nil {
		warn(r, fmt.tprintf("terrain heights file %s: unreadable; using the seed", filename))
		return true
	}
	defer delete(data)
	count := w * h
	if len(data) != count * size_of(f32) {
		warn(r, fmt.tprintf("terrain heights file %s: wrong size; using the seed", filename))
		return true
	}
	samples := make([]f32, count)
	reason := ""
	for k in 0 ..< count {
		v := read_f32_le(data, k * 4)
		if math.is_nan(v) || math.is_inf(v, 0) {
			reason = "non-finite height"
			break
		}
		if v < 0 || v > 1 {
			reason = "height outside 0..1"
			break
		}
		samples[k] = v
	}
	if reason != "" {
		delete(samples)
		warn(r, fmt.tprintf("terrain heights file %s: %s; using the seed", filename, reason))
		return true
	}
	delete(hf.samples)
	hf.samples = samples
	hf.sculpted = true
	hf.version = 1
	hf.dirty = true
	hf.dirty_min = {0, 0}
	hf.dirty_max = {w - 1, h - 1}
	s.nodes[current].kind = scene.Shape(hf)
	return true
}

// loop on: the mesh above plays its keys round (Mesh.loop). "loop off" is accepted too.
@(private)
read_loop :: proc(r: ^Reader, s: ^scene.Scene, current: int) -> bool {
	if !need(r, 2) || current < 0 || current >= len(s.nodes) do return false
	shape, _ := s.nodes[current].kind.(scene.Shape)
	ref, is_mesh := shape.(scene.Mesh_Ref)
	m := scene.find_mesh(s, ref.mesh) if is_mesh else nil
	if m == nil do return false
	m.loop = r.fields[1] == "on"
	return true
}

// move FRAME WORD: a named move starts at FRAME on the mesh above. An unknown word or a model
// that did not load skips the line, so the scene still opens.
@(private)
read_move :: proc(r: ^Reader, s: ^scene.Scene, current: int) -> bool {
	if !need(r, 3) do return false
	frame := integer(r, 1)
	if r.err != "" || frame < 0 || current < 0 || current >= len(s.nodes) do return false
	shape, _ := s.nodes[current].kind.(scene.Shape)
	ref, is_mesh := shape.(scene.Mesh_Ref)
	m := scene.find_mesh(s, ref.mesh) if is_mesh else nil
	if m == nil do return false
	for word, move in scene.PLAYER_MOVE_WORDS {
		if word != r.fields[2] do continue
		// Two nodes showing one model both write its moves: the second copy replaces the first.
		if i := scene.mesh_move_mark_at(m^, frame); i >= 0 {
			m.moves[i].move = move
		} else {
			append(&m.moves, scene.Move_Mark{frame = frame, move = move})
		}
		return true
	}
	return false
}

read_property :: proc(r: ^Reader, s: ^scene.Scene, current: int) -> bool {
	key := r.fields[0]
	switch key {
	case "pose", "key":
		return read_pose(r, s, current)
	case "move":
		return read_move(r, s, current)
	case "loop":
		return read_loop(r, s, current)
	case "heights":
		return read_heights(r, s, current)
	case "parent":
		if !need(r, 2) { return false }
		s.nodes[current].parent = scene.Node_ID(integer(r, 1))
		if current < len(r.parent_line) do r.parent_line[current] = r.line
	case "target":   // the arrival a jump pad or teleporter sends the player to
		if !need(r, 2) { return false }
		t := scene.Node_ID(integer(r, 1))
		#partial switch &k in s.nodes[current].kind {
		case scene.Jump_Pad:   k.landing = t
		case scene.Teleporter: k.destination = t
		case:
			fail(r, "only a jump pad or teleporter has a target")
			return false
		}
	case "position":
		if !need(r, 4) { return false }
		s.nodes[current].xform.position = vec3(r, 1)
	case "rotation":
		if !need(r, 5) { return false }
		q := quaternion(w = num(r, 4), x = num(r, 1), y = num(r, 2), z = num(r, 3))
		l := math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
		if l < VEC_EPS {
			fail(r, "rotation must not be zero")
		} else {
			s.nodes[current].xform.rotation = quaternion(w = q.w / l, x = q.x / l, y = q.y / l, z = q.z / l)
		}
	case "scale":
		if !need(r, 4) { return false }
		v := vec3(r, 1)
		if v.x == 0 || v.y == 0 || v.z == 0 {
			fail(r, "scale components must not be zero")
		} else {
			s.nodes[current].xform.scale = v
		}
	case "material":
		if !need(r, 2) { return false }
		s.nodes[current].material = scene.Material_ID(integer(r, 1))
		if current < len(r.material_line) do r.material_line[current] = r.line
	case "look":   // look "GROUP" MATERIAL: the faces of a model's group wear another material
		m, at, next, found := read_group(r, s, current, "look")
		number, number_ok := strconv.parse_uint(strings.trim_space(r.rest[next:]) if found else "", 10)
		if found && (!number_ok || number >= 1 << 31) do fail(r, "look needs a material's number after the group")
		if r.err != "" do return false
		for len(m.group_look) <= at do append(&m.group_look, 0)
		m.group_look[at] = u32(number) + 1
		if current < len(r.material_line) do r.material_line[current] = r.line
	case "mask":   // mask "GROUP" "FILE": the picture of a group's painted finish
		m, at, next, found := read_group(r, s, current, "mask")
		file, _, file_ok := read_name(r.rest, next)
		defer delete(file)
		if found && !file_ok do fail(r, "mask needs a quoted file name after the group")
		if r.err != "" do return false
		scene.group_mask_put(m, at, path_read(r.base, file))
	case "hidden":
		if !need(r, 1) { return false }
		s.nodes[current].hidden = true
	case "reference":
		if !need(r, 1) { return false }
		s.nodes[current].reference = true
	case "tag":   // a parent mesh tag to attach at
		if !need(r, 2) { return false }
		s.nodes[current].tag = strings.clone(r.fields[1])
	case "library":   // the library file a model was added from
		path, _, path_ok := read_name(r.rest, len("library"))
		shape, _ := s.nodes[current].kind.(scene.Shape)
		ref, is_mesh := shape.(scene.Mesh_Ref)
		m := scene.find_mesh(s, ref.mesh) if is_mesh else nil
		if !path_ok || m == nil {
			delete(path)
			fail(r, "library needs a model and a quoted file name")
			return false
		}
		delete(m.library)
		m.library = strings.clone(path_read("", path))
		delete(path)
	case "surface":   // a plain shape's game surface
		if !need(r, 2) { return false }
		surface, known := scene.game_surface_from_key(r.fields[1])
		if !known {
			fail(r, fmt.tprintf("unknown surface \"%s\"", r.fields[1]))
			return false
		}
		s.nodes[current].game_surface = surface
	case "frame":   // which animation frame a model shows; 0 is its first
		if !need(r, 2) { return false }
		shape, _ := s.nodes[current].kind.(scene.Shape)
		ref, is_mesh := shape.(scene.Mesh_Ref)
		m := scene.find_mesh(s, ref.mesh) if is_mesh else nil
		if m == nil {
			fail(r, "frame is only for models")
		} else {
			scene.mesh_show_frame(s, ref.mesh, clamp(int(integer(r, 1)), 0, len(m.frames)))
		}
	case "sides":   // round-shape tessellation segments
		if !need(r, 2) { return false }
		shape, is_shape := s.nodes[current].kind.(scene.Shape)
		if !is_shape || !scene.shape_detail_applies(shape) {
			fail(r, "sides is only for round shapes")
			return false
		}
		v := integer(r, 1)
		if r.err != "" { return false }
		if v < scene.SHAPE_DETAIL_MIN_SEGMENTS || v > scene.SHAPE_DETAIL_MAX_SEGMENTS {
			fail(r, fmt.tprintf("sides must be %d to %d", scene.SHAPE_DETAIL_MIN_SEGMENTS, scene.SHAPE_DETAIL_MAX_SEGMENTS))
			return false
		}
		s.nodes[current].detail = scene.Shape_Detail{segments = v}
	case:
		return false
	}
	return true
}

// The model of the thing being read and the group a line names, in quotes after `word`; next is where the
// rest of the line starts. A model that can't be read just now gets the group, so the line is kept for
// the next save.
@(private)
read_group :: proc(r: ^Reader, s: ^scene.Scene, current: int, word: string) -> (m: ^scene.Mesh, at, next: int, ok: bool) {
	group, after, name_ok := read_name(r.rest, len(word))
	defer delete(group)
	if ref, is_mesh := scene.mesh_of(&s.nodes[current]); is_mesh do m = scene.find_mesh(s, ref)
	if m == nil || !name_ok {
		fail(r, fmt.tprintf("%s needs a model and a quoted group name", word))
		return
	}
	for g, i in m.groups do if g == group do return m, i, after, true
	if !m.stand_in {
		fail(r, fmt.tprintf("the model has no group \"%s\"", group))
		return
	}
	append(&m.groups, strings.clone(group))
	return m, len(m.groups) - 1, after, true
}

// Not a file: what is in the scene itself (data:), or a name for a thing in a game's files. Never
// joined, cleaned or respelt.
@(private)
is_data :: proc(path: string) -> bool { return strings.has_prefix(path, "data:") }

// A model's or picture's path as the scene file should hold it: relative to the scene's folder when
// it is inside it, otherwise absolute. A file that is missing just now keeps its place.
@(private)
path_from :: proc(base, source: string) -> string {
	if base == "" || is_data(source) do return source
	full, err := filepath.abs(source, context.temp_allocator)
	if err != nil do full = source
	if !filepath.is_abs(full) do return savefile.written_path(source, allocator = context.temp_allocator)
	r, rerr := filepath.rel(base, full, context.temp_allocator)
	if rerr != .None || r == ".." || strings.has_prefix(r, "../") || strings.has_prefix(r, "..\\") do return savefile.written_path(full, allocator = context.temp_allocator)
	return savefile.written_path(r, allocator = context.temp_allocator)
}

// The other way: a path from a file as this system spells it (a name for a picture is one of the
// names it is held under, so the spelling counts). Relative ones start at base. Temp memory.
@(private)
path_read :: proc(base, path: string) -> string {
	if path == "" || is_data(path) do return path
	out: string
	if base != "" && !filepath.is_abs(path) do out, _ = filepath.join({base, path}, context.temp_allocator)
	else do out, _ = filepath.clean(path, context.temp_allocator)
	return out
}

@(private)
write_f32_le :: proc(buf: []byte, at: int, v: f32) {
	bits := transmute(u32)v
	buf[at] = byte(bits & 0xFF)
	buf[at + 1] = byte((bits >> 8) & 0xFF)
	buf[at + 2] = byte((bits >> 16) & 0xFF)
	buf[at + 3] = byte((bits >> 24) & 0xFF)
}

save :: proc(path: string, s: ^scene.Scene) -> bool {
	if s == nil do return false
	dir := filepath.dir(path)
	stem := filepath.base(path)
	if strings.has_suffix(stem, ".odinray") do stem = stem[:len(stem) - len(".odinray")]
	if stem == "" do stem = "scene"
	// Side files go first: if one cannot be written, leave the old scene file alone.
	for n in s.nodes {
		hf, is_hf := scene.as_heightfield(n)
		if !is_hf || !hf.sculpted do continue
		w, h := hf.res[0], hf.res[1]
		if w <= 0 || h <= 0 do return false
		count := w * h
		if len(hf.samples) < count do return false
		side_path, join_err := filepath.join({dir, terrain_file_name(stem, n.id)}, context.temp_allocator)
		if join_err != .None do return false
		data := make([]byte, count * size_of(f32))
		for k in 0 ..< count do write_f32_le(data, k * 4, hf.samples[k])
		write_err := savefile.write(side_path, data)
		delete(data)
		if write_err != nil do return false
	}
	text := write(s, context.allocator, dir, stem)
	defer delete(text)
	return savefile.write(path, transmute([]byte)text) == nil
}

// keep: as read's.
load :: proc(path: string, s: ^scene.Scene, keep := false) -> (ok: bool, message: string) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil do return false, fmt.aprintf("cannot read %s: %v", path, err)
	defer delete(data)
	return read(string(data), s, filepath.dir(path), keep)
}

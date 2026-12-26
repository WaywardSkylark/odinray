// SPDX-License-Identifier: GPL-2.0-or-later
package needs

import "core:fmt"
import "core:mem"
import "core:slice"
import "core:strings"
import "../archive"
import "../bsp/q3bsp"
import "../material/q3shader"
import "../models/md3"

@(private) SKY :: 0x4
@(private) NODRAW :: 0x80
@(private) PLAYERS :: "models/players/"

@(private)
Walk :: struct {
	files: ^Files,
	r:     ^Result,
	known: map[string]int,   // kind and path or name of a file, to its place
	pairs: map[Pair]int,     // links of the file at hand
	from:  int,
	times: int,              // how often the file at hand uses what is added
	unused: bool,            // now at the shaders nobody uses
}
@(private)
Pair :: struct { to: int, how: How }

@(private)
walk :: proc(f: ^Files, starts: []string, whole: []int, allocator: mem.Allocator) -> (r: Result, bad: int) {
	context.allocator = allocator
	// Its own, since it is emptied after every file.
	scratch: mem.Dynamic_Arena
	mem.dynamic_arena_init(&scratch, allocator, allocator)
	defer mem.dynamic_arena_destroy(&scratch)
	context.temp_allocator = mem.dynamic_arena_allocator(&scratch)

	mem.dynamic_arena_init(&r.names, allocator, allocator)
	r.list.allocator, r.joins.allocator, r.trouble.allocator = allocator, allocator, allocator
	w := Walk{files = f, r = &r, from = -1, times = 1}
	defer delete(w.known)
	defer delete(w.pairs)

	for name, i in starts do if !start(&w, name) {
		destroy(&r)
		return {}, i
	}
	for n in whole do for e, i in f.archives[n].entries {
		if !e.directory && locate(f, e.key) == {n, i} do start_entry(&w, e.key)
	}
	at := 0
	for ; at < len(r.list); at += 1 do visit(&w, at)
	used := at
	w.unused = true
	for d in f.shaders.definitions do if d.winner && slice.contains(whole, script_of(f, d.body).at.archive) {
		w.from = -1
		shader(&w, d.name, .Surface, "")
	}
	for ; at < len(r.list); at += 1 do visit(&w, at)

	for s in f.scripts do if s.reason != "" {
		// Someone else's broken script is only worth a note when one package is asked about.
		append(&r.trouble, Problem{-1, text(&w, s.name), s.at, s.reason, len(whole) > 0 && !slice.contains(whole, s.at.archive)})
	}
	weigh(&w, used)
	unused_twins(&w)
	r.files, r.links, r.problems = r.list[:], r.joins[:], r.trouble[:]
	return r, -1
}

@(private)
text :: proc(w: ^Walk, s: string) -> string {
	return strings.clone(s, mem.dynamic_arena_allocator(&w.r.names))
}

// Engine names: lower case, forward slashes, no slash in front.
@(private)
clean :: proc(name: string) -> string {
	return strings.trim_prefix(archive.normalize(name, context.temp_allocator), "/")
}

@(private)
start :: proc(w: ^Walk, name: string) -> bool {
	w.from = -1
	key := strings.trim_suffix(clean(name), "/")
	if strings.has_prefix(key, PLAYERS) && !strings.contains(key[len(PLAYERS):], "/") && is_player(w.files, key) {
		player(w, key, .Part)
		return true
	}
	if locate(w.files, key) != NOWHERE {
		switch {
		case strings.has_suffix(key, ".bsp"): add(w, .Map, key, key, locate(w.files, key), .Entity)
		case strings.has_suffix(key, ".md3"): model(w, key, .Entity)
		case strings.has_suffix(key, ".skin"): add(w, .Skin, key, key, locate(w.files, key), .Skin)
		case: return shader(w, key, .Surface, "")
		}
		return true
	}
	return shader(w, key, .Surface, "")
}

@(private)
start_entry :: proc(w: ^Walk, key: string) {
	w.from = -1
	if strings.has_prefix(key, PLAYERS) {
		rest := key[len(PLAYERS):]
		if slash := strings.index_byte(rest, '/'); slash >= 0 {
			folder := key[:len(PLAYERS) + slash]
			file := rest[slash + 1:]
			if file == "lower.md3" || file == "upper.md3" || file == "head.md3" || file == "animation.cfg" do player(w, folder, .Part)
			if is_player(w.files, folder) do return
		}
	}
	switch {
	case strings.has_prefix(key, "maps/") && strings.has_suffix(key, ".bsp"): start(w, key)
	case strings.has_suffix(key, ".skin"): start(w, key)
	case strings.has_suffix(key, ".md3"):
		// A detail level comes with its model.
		stem := key[:len(key) - 4]
		if strings.has_suffix(stem, "_1") || strings.has_suffix(stem, "_2") {
			if locate(w.files, strings.concatenate({stem[:len(stem) - 2], ".md3"}, context.temp_allocator)) != NOWHERE do return
		}
		start(w, key)
	}
}

@(private)
is_player :: proc(f: ^Files, folder: string) -> bool {
	for part in ([3]string{"lower", "upper", "head"}) {
		if locate(f, fmt.tprintf("%s/%s.md3", folder, part)) != NOWHERE do return true
	}
	return false
}

// The file is known by id. Makes it if it is new, and links the file at hand to it.
@(private)
add :: proc(w: ^Walk, kind: Kind, id, name: string, at: Place, how: How, detail := "", optional := false) -> int {
	key := fmt.tprintf("%d %s", int(kind), id)
	to, known := w.known[key]
	if !known {
		to = len(w.r.list)
		w.known[text(w, key)] = to
		n := File{kind = kind, state = .Found if at != NOWHERE else .Missing, name = text(w, name), at = at, start = w.from < 0, why = -1}
		if at != NOWHERE {
			e := entry(w.files, at)
			n.path = text(w, e.key)
			if kind != .Shader && kind != .Player do n.size = e.size
		}
		append(&w.r.list, n)
	}
	if w.from < 0 || w.from == to do return to
	if i, there := w.pairs[{to, how}]; there {
		w.r.joins[i].times += w.times
		w.r.joins[i].optional &&= optional
	} else {
		w.pairs[{to, how}] = len(w.r.joins)
		append(&w.r.joins, Link{w.from, to, how, w.times, text(w, detail), optional})
	}
	return to
}

@(private)
problem :: proc(w: ^Walk, file: int, reason: string, note := false) {
	n := w.r.list[file]
	append(&w.r.trouble, Problem{file, n.path, n.at, text(w, reason), note})
	if !note do w.r.list[file].state = .Damaged
}

@(private)
visit :: proc(w: ^Walk, i: int) {
	w.from = i
	clear(&w.pairs)
	first := len(w.r.joins)
	n := w.r.list[i]
	if n.state == .Found {
		#partial switch n.kind {
		case .Map, .Model, .Skin:
			data, reason := load(w.files, n.at)
			defer delete(data)
			if reason == "" do #partial switch n.kind {
			case .Map: reason = read_map(w, n, data)
			case .Model: reason = read_model(w, n, data)
			case .Skin: read_skin(w, string(data), strings.has_prefix(n.path, PLAYERS))
			}
			if reason != "" do problem(w, i, reason)
		case .Player: read_player(w, n.name)
		case .Shader: read_shader(w, i)
		}
	}
	slice.stable_sort_by(w.r.joins[first:], proc(a, b: Link) -> bool { return a.to < b.to })
	for l, k in w.r.joins[first:] {
		to := &w.r.list[l.to]
		if to.why < 0 && !to.start do to.why = first + k
	}
	free_all(context.temp_allocator)
}

// A name that never is a file: $lightmap, *white, noshader.
@(private)
no_file :: proc(name: string) -> bool {
	return name == "" || name[0] == '$' || name[0] == '*' || name == "noshader"
}

@(private)
picture :: proc(w: ^Walk, name: string, how: How, detail := "", optional := false) {
	key := clean(name)
	if no_file(key) do return
	// The engine cuts a longer name.
	key = key[:min(len(key), 63)]
	at := locate_any(w.files, key, PICTURES[:])
	stem, _ := split(key, PICTURES[:])
	add(w, .Picture, entry(w.files, at).key if at != NOWHERE else stem, key, at, how, detail, optional)
}

// A shader's name: its definition if it has one, else the picture of that name.
@(private)
material :: proc(w: ^Walk, name: string, how: How, detail := "", optional := false) {
	if no_file(clean(name)) do return
	if !shader(w, name, how, detail, optional) do picture(w, name, how, detail, optional)
}

@(private)
shader :: proc(w: ^Walk, name: string, how: How, detail: string, optional := false) -> bool {
	key := stem_of(clean(name))
	body, ok := q3shader.lookup(&w.files.shaders, key)
	if ok do add(w, .Shader, key, key, script_of(w.files, body).at, how, detail, optional)
	return ok
}

@(private)
sound :: proc(w: ^Walk, name: string, how: How, detail: string) {
	key := clean(name)
	if no_file(key) do return
	at := locate_any(w.files, key, SOUNDS[:])
	stem, _ := split(key, SOUNDS[:])
	add(w, .Sound, entry(w.files, at).key if at != NOWHERE else stem, key, at, how, detail)
}

// The engine takes x.md3, x_1.md3 and x_2.md3, and is content with any of them.
@(private)
model :: proc(w: ^Walk, name: string, how: How, detail := "") {
	key := clean(name)
	if no_file(key) do return
	stem := strings.trim_suffix(key, ".md3")
	at := NOWHERE
	for end in ([3]string{"", "_1", "_2"}) do if at == NOWHERE do at = locate(w.files, fmt.tprintf("%s%s.md3", stem, end))
	add(w, .Model, entry(w.files, at).key if at != NOWHERE else stem, key, at, how, detail)
}

@(private)
player :: proc(w: ^Walk, folder: string, how: How) {
	at := NOWHERE
	for part in ([3]string{"lower", "upper", "head"}) do if at == NOWHERE do at = locate(w.files, fmt.tprintf("%s/%s.md3", folder, part))
	if at != NOWHERE do add(w, .Player, folder, folder, at, how)
}

// ---------------------------------------------------------------- what each kind names

@(private)
read_map :: proc(w: ^Walk, n: File, data: []byte) -> string {
	level, err := q3bsp.read(data)
	if err != "" do return err
	defer q3bsp.destroy(&level)
	counts := make([]int, len(level.shaders), context.temp_allocator)
	for s in level.surfaces do counts[s.shader] += 1
	for &mat, i in level.shaders {
		if counts[i] == 0 do continue
		w.times = counts[i]
		if mat.flags & NODRAW != 0 && mat.flags & SKY == 0 do continue
		name, _ := q3bsp.name(mat.name[:])
		sky := false
		if mat.flags & SKY != 0 {
			body, found := q3shader.lookup(&w.files.shaders, clean(name))
			p: q3shader.Shader
			if found do q3shader.parse(body, &p)
			sky = p.sky
			if !sky && mat.flags & NODRAW != 0 do continue
		}
		material(w, name, .Sky if sky else .Surface)
	}
	w.times = 1
	for &g in level.fogs {
		name, _ := q3bsp.name(g.name[:])
		key := clean(name)
		if no_file(key) do continue
		if !shader(w, key, .Fog, "") do add(w, .Shader, key, key, NOWHERE, .Fog)
	}
	entities(w, level.entities)

	stem := strings.trim_suffix(n.name, ".bsp")
	base := stem[strings.last_index_byte(stem, '/') + 1:]
	aas := fmt.tprintf("%s.aas", stem)
	add(w, .Navigation, aas, aas, locate(w.files, aas), .Beside, optional = true)
	picture(w, fmt.tprintf("levelshots/%s", base), .Beside, optional = true)
	arena, at := find_arena(w.files, base)
	add(w, .Arena, arena, arena, at, .Beside, fmt.tprintf("map %s", base), true)
	return ""
}

@(private)
entities :: proc(w: ^Walk, source: string) {
	c := q3shader.Cursor{rest = source}
	for q3shader.word(&c, true) == "{" {
		// The class can come after the keys.
		keys := make([dynamic][2]string, context.temp_allocator)
		class := ""
		for {
			key := q3shader.word(&c, true)
			if key == "" || key == "}" do break
			value := q3shader.word(&c, true)
			key = strings.to_lower(key, context.temp_allocator)
			if key == "classname" do class = value
			append(&keys, [2]string{key, value})
		}
		for k in keys {
			detail := fmt.tprintf("%s %s", class, k[0])
			switch k[0] {
			case "music":
				// A beginning and a part that repeats.
				words := k[1]
				for word in strings.fields_iterator(&words) do sound(w, word, .Entity, detail)
			case "noise":
				name := k[1]
				if !strings.contains(name, ".wav") do name = strings.concatenate({name, ".wav"}, context.temp_allocator)
				if k[1] != "" do sound(w, name, .Entity, detail)
			case "model", "model2":
				// The compiler has already put a misc_model into the map.
				if class != "misc_model" do model(w, k[1], .Entity, detail)
			case "targetshadernewname":
				if k[1] != "" do material(w, k[1], .Entity, detail)
			}
		}
	}
}

@(private)
find_arena :: proc(f: ^Files, base: string) -> (string, Place) {
	#reverse for a, n in f.archives do for e, i in a.entries {
		if e.directory || !strings.has_prefix(e.key, "scripts/") do continue
		if e.key != "scripts/arenas.txt" && !strings.has_suffix(e.key, ".arena") || locate(f, e.key) != {n, i} do continue
		data, reason := load(f, {n, i})
		defer delete(data)
		if reason != "" do continue
		c := q3shader.Cursor{rest = string(data)}
		for {
			key := q3shader.word(&c, true)
			if key == "" do break
			if key == "{" || key == "}" do continue
			value := q3shader.word(&c)
			if strings.equal_fold(key, "map") && strings.equal_fold(value, base) do return e.key, {n, i}
		}
	}
	return fmt.tprintf("scripts/%s.arena", base), NOWHERE
}

@(private)
read_model :: proc(w: ^Walk, n: File, data: []byte) -> string {
	m, err := md3.read(data)
	if err != "" do return err
	defer md3.destroy(&m)
	// A skin names the shaders of a player's parts, so the model's own ones are not used.
	dressed := strings.has_prefix(n.path, PLAYERS)
	for s in m.surfaces do for &named in s.shaders {
		name, _ := md3.name(named.name[:])
		material(w, name, .Part, s.name, dressed)
	}
	stem := strings.trim_suffix(n.path, ".md3")
	if strings.has_suffix(stem, "_1") || strings.has_suffix(stem, "_2") do return ""
	for end in ([5]string{"_1", "_2", "_hand", "_flash", "_barrel"}) {
		path := fmt.tprintf("%s%s.md3", stem, end)
		if at := locate(w.files, path); at != NOWHERE do add(w, .Model, path, path, at, .Detail if len(end) == 2 else .Friend, end)
	}
	return ""
}

@(private)
read_skin :: proc(w: ^Walk, source: string, of_player: bool) {
	rest := source
	for {
		surface := skin_word(&rest)
		if surface == "" do break
		if strings.contains(surface, "tag_") do continue
		name := skin_word(&rest)
		if name == "" do break
		material(w, name, .Skin, surface)
	}
}

// Words end at white space or a comma.
@(private)
skin_word :: proc(rest: ^string) -> string {
	s := rest^
	defer rest^ = s
	for len(s) > 0 {
		if s[0] == 0 { s = ""; return "" }
		if s[0] <= ' ' || s[0] == ',' { s = s[1:]; continue }
		comment := strings.has_prefix(s, "//")
		if !comment && !strings.has_prefix(s, "/*") do break
		end := strings.index(s[2:], "\n" if comment else "*/")
		s = s[2 + end + (1 if comment else 2):] if end >= 0 else ""
	}
	if len(s) == 0 do return ""
	quoted := s[0] == '"'
	if quoted do s = s[1:]
	n := 0
	for n < len(s) && s[n] != 0 && !(s[n] == '"' if quoted else s[n] <= ' ' || s[n] == ',') do n += 1
	out := s[:min(n, 63)]
	s = s[n + 1:] if quoted && n < len(s) else s[n:]
	return out
}

@(private)
read_player :: proc(w: ^Walk, folder: string) {
	Parts :: bit_set[enum { lower, upper, head }]
	for part in ([3]string{"lower", "upper", "head"}) do model(w, fmt.tprintf("%s/%s.md3", folder, part), .Part, part)
	cfg := fmt.tprintf("%s/animation.cfg", folder)
	add(w, .Animation, cfg, cfg, locate(w.files, cfg), .Animation)
	prefix := fmt.tprintf("%s/", folder)
	for a, n in w.files.archives do for e, i in a.entries {
		if !strings.has_prefix(e.key, prefix) || !strings.has_suffix(e.key, ".skin") || locate(w.files, e.key) != {n, i} do continue
		file := e.key[len(prefix):]
		for part in ([3]string{"lower_", "upper_", "head_"}) do if strings.has_prefix(file, part) {
			add(w, .Skin, e.key, e.key, {n, i}, .Skin, part[:len(part) - 1])
			if part == "head_" do picture(w, fmt.tprintf("%s/icon_%s", folder, file[5:len(file) - 5]), .Icon)
		}
	}
}

@(private)
read_shader :: proc(w: ^Walk, i: int) {
	name := w.r.list[i].name
	body, _ := q3shader.lookup(&w.files.shaders, name)
	script := script_of(w.files, body)
	add(w, .Script, script.name, script.name, script.at, .Defined)
	s := new(q3shader.Shader, context.temp_allocator)
	if !q3shader.parse(body, s) {
		// Many that nobody uses are for the map compiler only.
		if !w.unused do problem(w, i, fmt.tprintf("the engine can't use the definition of %s and takes the picture of that name", name), true)
		picture(w, name, .Stage)
		return
	}
	// The engine never draws the inner box. Without any picture of the outer one it draws the clouds alone.
	if s.sky && s.outer != "" {
		sides := [6]string{"rt", "lf", "bk", "ft", "up", "dn"}
		none := s.count > 0
		for side in sides do none &&= locate_any(w.files, clean(fmt.tprintf("%s_%s.tga", s.outer, side)), PICTURES[:]) == NOWHERE
		if none && !w.unused do problem(w, i, fmt.tprintf("the sky %s has clouds only: no picture of its box %s is there", name, s.outer), true)
		for side in sides do picture(w, fmt.tprintf("%s_%s.tga", s.outer, side), .Sky, side, none)
	}
	for &p in s.stages[:s.count] {
		if p.video {
			video := clean(p.images[0])
			if !strings.contains(video, "/") do video = strings.concatenate({"video/", video}, context.temp_allocator)
			add(w, .Video, video, video, locate(w.files, video), .Video)
			continue
		}
		for image in p.images[:max(p.animation, 1)] do picture(w, image, .Frame if p.animation > 0 else .Stage)
	}
}

// ---------------------------------------------------------------- at the end

// What is missing only for files that do without it, or for shaders nobody uses, is Absent.
@(private)
weigh :: proc(w: ^Walk, used: int) {
	needed := make([]bool, len(w.r.list))
	defer delete(needed)
	for n, i in w.r.list do needed[i] = n.start && i < used
	for more := true; more; {
		more = false
		for l in w.r.joins do if needed[l.from] && !needed[l.to] && !l.optional do needed[l.to], more = true, true
	}
	for &n, i in w.r.list do if n.state == .Missing && !needed[i] do n.state = .Absent
}

// x.jpg in a new package does nothing while an older one has the x.tga that is asked for.
@(private)
unused_twins :: proc(w: ^Walk) {
	defer free_all(context.temp_allocator)
	for n, i in w.r.list do if n.kind == .Picture && n.at != NOWHERE {
		stem, _ := split(n.path, PICTURES[:])
		for end in PICTURES {
			path := strings.concatenate({stem, end}, context.temp_allocator)
			at := locate(w.files, path)
			if path == n.path || at == NOWHERE || at.archive < n.at.archive do continue
			if fmt.tprintf("%d %s", int(Kind.Picture), path) in w.known do continue
			append(&w.r.trouble, Problem{i, text(w, path), at, text(w, fmt.tprintf("never used: %s comes first", n.path)), true})
		}
	}
}

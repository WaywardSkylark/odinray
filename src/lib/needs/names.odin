// SPDX-License-Identifier: GPL-2.0-or-later
package needs

import "core:mem"
import "core:slice"
import "core:strings"
import "../archive"
import "../material/q3shader"

@(private) NOWHERE :: Place{-1, -1}
// The engine takes a picture, or a sound, under any of these endings.
PICTURES := [4]string{".tga", ".jpg", ".jpeg", ".png"}
SOUNDS := [2]string{".wav", ".ogg"}

// A script the engine reads. A script with an open section is dropped as a whole.
@(private)
Script :: struct {
	at:     Place,
	name:   string,   // the entry's key
	text:   int,      // in shaders.files, -1 if it is damaged
	reason: string,
}

// The entry the engine takes for a name in lower case. PAK takes the first of two in one archive.
@(private)
locate :: proc(f: ^Files, key: string) -> Place {
	#reverse for a, n in f.archives do if i, ok := a.index[key]; ok {
		if a.format == .PAK do for a.entries[i].previous >= 0 do i = a.entries[i].previous
		if !a.entries[i].directory do return {n, i}
	}
	return NOWHERE
}

@(private)
entry :: proc(f: ^Files, at: Place) -> archive.Entry { return f.archives[at.archive].entries[at.entry] }

// The caller deletes data. Aligned for the structs that are read from it.
@(private)
load :: proc(f: ^Files, at: Place) -> (data: []byte, reason: string) {
	raw: []byte
	err: archive.Error
	if f.read != nil do raw, err = f.read(f.user, at)
	else do raw, err = archive.read(f.archives[at.archive], at.entry)
	if e, bad := err.(archive.Failure); bad do return nil, e.reason
	if uintptr(raw_data(raw)) % 16 == 0 do return raw, ""
	defer delete(raw)
	data, _ = mem.make_aligned([]byte, len(raw), 16)
	copy(data, raw)
	return
}

@(private)
split :: proc(name: string, ends: []string) -> (stem: string, end: int) {
	for e, i in ends do if strings.has_suffix(name, e) do return name[:len(name) - len(e)], i
	return name, -1
}

// The name as asked, then the other endings under the same name in the engine's order.
@(private)
locate_any :: proc(f: ^Files, key: string, ends: []string) -> Place {
	stem, own := split(key, ends)
	if own >= 0 do if at := locate(f, key); at != NOWHERE do return at
	for e, i in ends do if i != own {
		if at := locate(f, strings.concatenate({stem, e}, context.temp_allocator)); at != NOWHERE do return at
	}
	return NOWHERE
}

// A shader is looked up without the ending of its name.
@(private)
stem_of :: proc(name: string) -> string {
	if dot := strings.last_index_byte(name, '.'); dot > strings.last_index_byte(name, '/') do return name[:dot]
	return name
}

@(private)
is_script :: proc(key: string) -> bool {
	return strings.has_prefix(key, "scripts/") && strings.has_suffix(key, ".shader") && strings.count(key, "/") <= 2
}

// From the highest archive down, in each in the order of its directory, as the engine lists them.
@(private)
load_scripts :: proc(f: ^Files) {
	context.allocator = f.allocator
	#reverse for a, n in f.archives do for e, i in a.entries {
		if e.directory || !is_script(e.key) || locate(f, e.key) != {n, i} do continue
		s := Script{at = {n, i}, name = e.key, text = -1}
		data, reason := load(f, s.at)
		defer delete(data)
		if reason != "" {
			s.reason = reason
		} else {
			// By itself first: the library only counts the scripts it drops.
			alone: q3shader.Library
			defer q3shader.destroy(&alone)
			q3shader.add(&alone, string(data))
			if q3shader.index_files(&alone) > 0 {
				s.reason = "a section has no end, so the engine drops the whole script"
			} else {
				s.text = len(f.shaders.files)
				q3shader.add(&f.shaders, string(data))
			}
		}
		append(&f.scripts, s)
	}
	q3shader.index_files(&f.shaders)
}

// The script that holds a definition's text.
@(private)
script_of :: proc(f: ^Files, body: string) -> ^Script {
	p := uintptr(raw_data(body))
	for &s in f.scripts do if s.text >= 0 {
		text := f.shaders.files[s.text][:]
		if start := uintptr(raw_data(text)); p >= start && p < start + uintptr(len(text)) do return &s
	}
	return nil
}

@(private)
find_hidden :: proc(f: ^Files, allocator: mem.Allocator) -> []Hidden {
	out := make([dynamic]Hidden, allocator)
	for a, n in f.archives do for e, i in a.entries {
		if e.directory || locate(f, e.key) != {n, i} do continue
		losers := make([dynamic]Place, allocator)
		hits := archive.lookup(f.archives, e.key, context.temp_allocator)
		same := true
		for h in hits[1:] {
			where_, _ := slice.linear_search(f.archives, h.archive)
			append(&losers, Place{where_, h.index})
			same &&= equal(f, {n, i}, {where_, h.index})
		}
		if len(losers) > 0 do append(&out, Hidden{.File, e.key, {n, i}, losers[:], same})
		else do delete(losers)
	}
	// The winner of a name comes before its losers.
	at := make(map[string]int, context.temp_allocator)
	bodies := make([dynamic]string, context.temp_allocator)
	for d in f.shaders.definitions {
		key := strings.to_lower(d.name, context.temp_allocator)
		if d.winner {
			at[key] = len(out)
			append(&out, Hidden{.Shader, d.name, script_of(f, d.body).at, nil, true})
			append(&bodies, d.body)
			continue
		}
		h := &out[at[key]]
		more := make([]Place, len(h.losers) + 1, allocator)
		copy(more, h.losers)
		more[len(h.losers)] = script_of(f, d.body).at
		delete(h.losers, allocator)
		h.losers = more
		h.same &&= d.body == bodies[len(bodies) - (len(out) - at[key])]
	}
	#reverse for h, i in out do if len(h.losers) == 0 do ordered_remove(&out, i)
	slice.sort_by(out[:], proc(a, b: Hidden) -> bool { return a.name < b.name if a.name != b.name else a.kind < b.kind })
	return out[:]
}

@(private)
equal :: proc(f: ^Files, a, b: Place) -> bool {
	x, y := entry(f, a), entry(f, b)
	if x.size != y.size do return false
	if f.read == nil && f.archives[a.archive].format == .PK3 && f.archives[b.archive].format == .PK3 do return x.crc == y.crc
	p, bad := load(f, a)
	defer delete(p)
	q, worse := load(f, b)
	defer delete(q)
	return bad == "" && worse == "" && string(p) == string(q)
}

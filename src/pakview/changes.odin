// SPDX-License-Identifier: GPL-2.0-or-later
// Changes: made in memory, taken back with undo, written by save.
package pakview

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import pak "src:lib/archive"
import "src:lib/needs"
import "src:store"

Edit :: struct { member: int, before: Member, added: bool }
Step :: struct { pack: ^Pack, edits: []Edit }

// What save would do to one file. Of a file that was added and deleted again there is nothing left to do.
Change :: struct {
	kind:   enum { Added, Replaced, Renamed, Deleted },
	pack:   ^Pack,
	member: int,
	was:    string,   // the name it has on disk, if it has another one now
}

// By package, then in the order of the package. The caller deletes the list.
changes :: proc(s: ^State, allocator := context.allocator) -> []Change {
	out := make([dynamic]Change, allocator)
	for p in s.packs do for m, i in p.members {
		c := Change{pack = p, member = i}
		if m.entry >= 0 && m.on_disk != m.name do c.was = m.on_disk
		switch {
		case m.gone && m.entry < 0: continue
		case m.gone: c.kind, c.was = .Deleted, ""
		case m.entry < 0: c.kind = .Added
		case m.from != {}: c.kind = .Replaced
		case c.was != "": c.kind = .Renamed
		case: continue
		}
		append(&out, c)
	}
	return out[:]
}

// Puts files and whole folders from disk into a folder of the package ("" or "textures/x"). A file that is
// there already is replaced. All of them or none.
add :: proc(s: ^State, p: ^Pack, into: string, paths: []string) -> string {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	if p.locked != "" do return refuse(s, p)
	found := make([dynamic]pak.Input, context.temp_allocator)
	prefix := strings.trim(into, "/\\")
	if prefix != "" do prefix = fmt.tprintf("%s/", prefix)
	for path in paths {
		if why := gather(s, &found, path, fmt.tprintf("%s%s", prefix, filepath.base(path))); why != "" do return why
	}
	if len(found) == 0 do return say(s, "There are no files in it")
	return put(s, p, found[:])
}

// Puts a file into the package that is not on the disk, under its whole name ("textures/x/y.tga"). The bytes are
// copied, and each copy is kept until the package is saved, for undo.
add_bytes :: proc(s: ^State, p: ^Pack, name: string, data: []byte) -> string {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	return put(s, p, {{name = name, data = data}})
}

// The same with several files, as one change. The last one is chosen then. A file that is there already is replaced.
add_files :: proc(s: ^State, p: ^Pack, files: []pak.Input) -> string {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	return put(s, p, files) if len(files) > 0 else say(s, "There are no files in it")
}

// Gives a missing file its contents. The new file has the name that is asked for, and the ending of the file
// it is taken from: the engine takes a .jpg where a .tga is asked for. With data these are the contents, copied, and
// path gives only the ending.
fix :: proc(s: ^State, p: ^Pack, missing: string, path: string, data: []byte = nil) -> string {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	kind := needs.Kind.Script
	for f in s.result.files do if f.state != .Found && f.name == missing do kind = f.kind
	name, why := name_for(s, missing, path, kind)
	if why != "" do return why
	return put(s, p, {{name = name, path = path if data == nil else "", data = data}})
}

// Takes the contents of a file from disk. With `into` the new contents go into that package, for a file of a
// package that can't be changed. With data as in fix.
replace :: proc(s: ^State, ref: Ref, path: string, into: ^Pack = nil, data: []byte = nil) -> string {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	if ref.kind != .File do return say(s, "Choose a file first")
	p := ref.pack if into == nil else into
	if p.locked != "" do return refuse(s, p)
	m := ref.pack.members[ref.member]
	if p.game && m.key == "licenses.txt" do return say(s, "licenses.txt is read-only")
	name, why := name_for(s, m.name, path, .Script)
	if why != "" do return why
	if strings.equal_fold(name, m.name) do name = m.name
	if p != ref.pack {
		// Of two endings the game takes the .tga first. Only what asks for the other one by its name goes on with that.
		if name != m.name && !strings.has_suffix(name, ".tga") do return say(s, "It must be a %s here, else the game goes on taking the old one", os.ext(m.name))
		return put(s, p, {{name = name, path = path if data == nil else "", data = data}})
	}
	info, bad := len(data), ""
	if data == nil do info, bad = look(s, path)
	else if info > pak.MAX_MEMBER do bad = say(s, "%s is larger than 256 MB", name)
	if bad != "" do return bad
	edits := make([dynamic]Edit, context.temp_allocator)
	arena := names_of(p)
	if name != m.name {
		if why = free_name(s, p, name, ref.member); why != "" do return why
		m.name = strings.clone(name, arena)
		m.key = pak.normalize(name, arena)
	}
	m.from, m.size, m.bad = {kind = .Disk}, info, ""
	if data == nil do m.from.path = full_path(path, arena)
	else {
		own := slice.clone(data, arena)
		m.from = {kind = .Bytes, data = raw_data(own), size = len(own)}
	}
	edit(&edits, p, ref.member, m)
	finish(s, p, edits[:])
	return ""
}

// A new name for a file or a folder, with its folders: renaming can move it.
rename :: proc(s: ^State, ref: Ref, name: string) -> string {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	if ref.kind != .File && ref.kind != .Folder do return say(s, "Choose a file or a folder first")
	p := ref.pack
	if p.locked != "" do return refuse(s, p)
	if p.game && ref.kind == .File && p.members[ref.member].key == "licenses.txt" do return say(s, "licenses.txt is read-only")
	to, _ := strings.replace_all(name, "\\", "/", context.temp_allocator)
	edits := make([dynamic]Edit, context.temp_allocator)
	arena := names_of(p)
	if ref.kind == .Folder do to = fmt.tprintf("%s/", strings.trim_right(to, "/"))
	if ref.kind == .File && p.members[ref.member].name == to do return ""
	for m, i in p.members {
		if m.gone || !below(ref, m, i) do continue
		m := m
		n := to if ref.kind == .File else strings.concatenate({to, m.name[len(ref.name):]}, context.temp_allocator)
		m.name = strings.clone(n, arena)
		m.key = pak.normalize(n, arena)
		edit(&edits, p, i, m)
	}
	// The new names are looked at together, since a folder can move into one of its own names.
	why := ""
	for e in edits do if why == "" do why = free_name(s, p, p.members[e.member].name, e.member)
	// A slip in a name would hide a file in a folder that looks like one.
	if why == "" && ref.kind == .File {
		key := pak.normalize(to, context.temp_allocator)
		for b, i in key do if b == '/' && kind_of(key[:i]) != .Other && !has_below(p, key[:i + 1], ref.member) {
			why = say(s, "%s would be a folder with a file's name", to[:i])
			break
		}
	}
	if why != "" {
		for e in edits do p.members[e.member] = e.before
		return why
	}
	finish(s, p, edits[:])
	choose(s, {kind = ref.kind, pack = p, member = ref.member, name = pak.normalize(to, context.temp_allocator)})
	return ""
}

@(private)
has_below :: proc(p: ^Pack, folder: string, but: int) -> bool {
	for m, i in p.members do if i != but && !m.gone && strings.has_prefix(m.key, folder) do return true
	return false
}

// Takes a file or a folder out of its package.
remove :: proc(s: ^State, ref: Ref) -> string {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	if ref.kind != .File && ref.kind != .Folder do return say(s, "Choose a file or a folder first")
	if ref.pack.locked != "" do return refuse(s, ref.pack)
	if ref.pack.game && ref.kind == .File && ref.pack.members[ref.member].key == "licenses.txt" do return say(s, "licenses.txt is read-only")
	edits := make([dynamic]Edit, context.temp_allocator)
	for m, i in ref.pack.members do if !m.gone && below(ref, m, i) {
		m := m
		m.gone = true
		edit(&edits, ref.pack, i, m)
	}
	finish(s, ref.pack, edits[:])
	return ""
}

// Takes back the last change. False when there is none.
undo :: proc(s: ^State) -> bool {
	step := pop_safe(&s.steps) or_return
	#reverse for e in step.edits {
		if e.added do pop(&step.pack.members)
		else do step.pack.members[e.member] = e.before
	}
	refresh(s)
	return true
}

// Writes every package that has changes: a new file beside the old one, which then takes its place. On a
// failure that package stays as it is, on disk and here, and those before it are saved.
save :: proc(s: ^State, only: ^Pack = nil, destination := "") -> string {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	context.allocator = s.allocator
	if s.checking != nil || s.reading > 0 do return say(s, "The packages are being read. Try again in a moment")
	why := ""
	list := changes(s, context.temp_allocator)
	for p in s.packs {
		if only != nil && p != only do continue
		dirty := false
		for c in list do if c.pack == p do dirty = true
		if !dirty do continue
		if reason := write(p, destination); reason != "" {
			why = say(s, "%s is not saved: %s", p.label, reason)
			break
		}
		#reverse for step, i in s.steps do if step.pack == p do ordered_remove(&s.steps, i)
		// What was read says nothing about places in the new file.
		drop_result(s)
	}
	refresh(s)
	return why
}

// Copies a file, a folder or a whole package, as it is now, to a folder on disk. Files that are there
// already are left alone and stop it, unless `force`.
take_out :: proc(s: ^State, ref: Ref, folder: string, force := false) -> string {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	if ref.kind == .None || ref.kind == .Missing do return say(s, "Choose a file or a folder first")
	target, ok := store.open_target(folder)
	if !ok do return say(s, "The folder %s can't be opened", folder)
	defer store.close_target(target)
	bad, count := "", 0
	for m, i in ref.pack.members {
		if m.gone || strings.has_suffix(m.key, "/") || !below(ref, m, i) do continue
		if pak.unsafe_reason(m.key) != "" {
			bad = m.name
			count += 1
			continue
		}
		data, err := read(ref.pack, i)
		if err != nil {
			bad = m.name
			count += 1
			continue
		}
		defer delete(data)
		name, _ := strings.replace_all(m.name, "\\", "/", context.temp_allocator)
		if !store.store(target, name, data, force) do return say(s, "%s can't be written. Is it there already?", name)
	}
	if count == 1 do return say(s, "%s can't be read and is left out", bad)
	if count > 1 do return say(s, "%d files can't be read and are left out, such as %s", count, bad)
	return ""
}

// ---------------------------------------------------------------- how

@(private)
names_of :: proc(p: ^Pack) -> mem.Allocator { return mem.dynamic_arena_allocator(&p.names) }

@(private)
refuse :: proc(s: ^State, p: ^Pack) -> string {
	return say(s, "%s can't be changed: %s. Put the change into a new package", p.label, p.locked)
}

// Whether the ref stands for this member or a folder around it.
@(private)
below :: proc(ref: Ref, m: Member, i: int) -> bool {
	#partial switch ref.kind {
	case .Package: return true
	case .File: return i == ref.member
	case .Folder: return strings.has_prefix(m.key, ref.name)
	}
	return false
}

@(private)
edit :: proc(edits: ^[dynamic]Edit, p: ^Pack, i: int, m: Member) {
	append(edits, Edit{i, p.members[i], false})
	p.members[i] = m
}

@(private)
finish :: proc(s: ^State, p: ^Pack, edits: []Edit) {
	if len(edits) == 0 do return
	append(&s.steps, Step{p, slice.clone(edits, names_of(p))})
	refresh(s)
}

// Adds or replaces by name, as one step.
@(private)
put :: proc(s: ^State, p: ^Pack, files: []pak.Input) -> string {
	if p.locked != "" do return refuse(s, p)
	arena := names_of(p)
	have := make(map[string]int, context.temp_allocator)
	for m, i in p.members do if !m.gone do have[m.key] = i
	edits := make([dynamic]Edit, context.temp_allocator)
	why := ""
	for f in files {
		size := len(f.data)
		if f.path != "" do size, why = look(s, f.path)
		if size > pak.MAX_MEMBER do why = say(s, "%s is larger than 256 MB", f.name)
		if why != "" do break
		if why = good_name(s, p, f.name); why != "" do break
		key := pak.normalize(f.name, arena)
		from := From{kind = .Disk}
		if f.path != "" do from.path = full_path(f.path, arena)
		else {
			own := slice.clone(f.data, arena)
			from = {kind = .Bytes, data = raw_data(own), size = len(own)}
		}
		if i, there := have[key]; there {
			m := p.members[i]
			m.from, m.size, m.bad = from, size, ""
			edit(&edits, p, i, m)
			continue
		}
		have[key] = len(p.members)
		append(&edits, Edit{member = len(p.members), added = true})
		append(&p.members, Member{name = strings.clone(f.name, arena), key = key, entry = -1, from = from, size = size})
	}
	if why != "" {
		#reverse for e in edits {
			if e.added do pop(&p.members)
			else do p.members[e.member] = e.before
		}
		return why
	}
	last := edits[len(edits) - 1].member
	finish(s, p, edits[:])
	choose(s, {kind = .File, pack = p, member = last, name = p.members[last].key})
	return ""
}

// The files of a folder on disk, all the way down. Links are not followed.
@(private)
gather :: proc(s: ^State, out: ^[dynamic]pak.Input, path, name: string) -> string {
	info, err := os.lstat(path, context.temp_allocator)
	if err != nil do return say(s, "%s can't be read", path)
	#partial switch info.type {
	case .Regular:
		append(out, pak.Input{name = name, path = path})
		return ""
	case .Directory:
	case: return say(s, "%s is neither a file nor a folder", path)
	}
	if len(name) > 255 do return say(s, "%s has too many folders in each other", path)
	items, io := os.read_all_directory_by_path(path, context.temp_allocator)
	if io != nil do return say(s, "%s can't be read", path)
	slice.sort_by(items, proc(a, b: os.File_Info) -> bool { return a.name < b.name })
	for item in items {
		if why := gather(s, out, item.fullpath, fmt.tprintf("%s/%s", name, item.name)); why != "" do return why
	}
	return ""
}

@(private)
full_path :: proc(path: string, allocator: mem.Allocator) -> string {
	full, err := os.get_absolute_path(path, allocator)
	return full if err == nil else strings.clone(path, allocator)
}

@(private)
look :: proc(s: ^State, path: string) -> (size: int, why: string) {
	info, err := os.stat(path, context.temp_allocator)
	if err != nil || info.type != .Regular do return 0, say(s, "%s can't be read", path)
	if info.size > pak.MAX_MEMBER do return 0, say(s, "%s is larger than 256 MB", path)
	return int(info.size), ""
}

@(private)
good_name :: proc(s: ^State, p: ^Pack, name: string) -> string {
	key := pak.normalize(name, context.temp_allocator)
	if p.game && key == "licenses.txt" do return say(s, "licenses.txt is read-only")
	if bad := pak.unsafe_reason(key); bad != "" do return say(s, "%s is no good name: %s", name, bad)
	most := 63 if p.format == .PK3 else 55
	if len(key) > most do return say(s, "%s is too long: the game reads names of up to %d letters", name, most)
	return ""
}

// Whether member i can have this name.
@(private)
free_name :: proc(s: ^State, p: ^Pack, name: string, i: int) -> string {
	if why := good_name(s, p, name); why != "" do return why
	key := pak.normalize(name, context.temp_allocator)
	for m, k in p.members do if k != i && !m.gone && m.key == key do return say(s, "%s is there already", name)
	return ""
}

// The name a file gets when it takes its contents from `path`. A picture stays a picture.
@(private)
name_for :: proc(s: ^State, name, path: string, kind: needs.Kind) -> (string, string) {
	has := os.ext(name)
	gets := strings.to_lower(os.ext(path), context.temp_allocator)
	stem := name[:len(name) - len(has)]
	// A name without an ending can have a dot in a folder's name only, which ext leaves alone.
	for ends, i in ([2][]string{needs.PICTURES[:], needs.SOUNDS[:]}) {
		is := kind == .Picture if i == 0 else kind == .Sound
		for e in ends do if strings.equal_fold(e, has) do is = true
		if !is do continue
		if !slice.contains(ends, gets) do return "", say(s, "%s has to be a %s: %s", name, "picture" if i == 0 else "sound", strings.join(ends, ", ", context.temp_allocator))
		return strings.concatenate({stem, gets}, context.temp_allocator), ""
	}
	if has == "" do return "", say(s, "%s is no file, so nothing can take its place", name)
	if !strings.equal_fold(has, gets) do return "", say(s, "%s has to be a %s file", name, has)
	return name, ""
}

@(private)
input_of :: proc(m: Member) -> pak.Input {
	return {name = m.name, path = m.from.path, data = m.from.data[:m.from.size]}
}

// Writes p.path anew and reads it again. On failure p is as before.
@(private)
write :: proc(p: ^Pack, destination: string) -> string {
	if p.locked != "" do return p.locked
	if destination != "" && !p.game do return "only a finished game can be saved under a new name"
	if p.fresh {
		inputs := make([dynamic]pak.Input, context.temp_allocator)
		for m in p.members do if !m.gone do append(&inputs, input_of(m))
		if why := text_of(pak.write(p.path, p.format, inputs[:])); why != "" do return why
	} else {
		a, err := pak.open(p.path)
		if err != nil do return text_of(err)
		defer pak.close(&a)
		if !same_file(&a, &p.archive) do return "the file has changed on disk since it was opened"
		edits := pak.begin(&a)
		defer pak.discard(&edits)
		for m, i in p.members {
			if m.entry < 0 {
				if !m.gone do pak.add(&edits, input_of(m))
				continue
			}
			if m.gone do continue
			if m.from != {} do pak.replace(&edits, i, input_of(m))
			if m.name != m.on_disk do pak.rename(&edits, i, m.name)
		}
		#reverse for m, i in p.members do if m.entry >= 0 && m.gone do pak.remove(&edits, i)
		// Windows doesn't replace a file that is open.
		pak.close(&p.archive)
		result := pak.save_game(&edits, destination) if p.game else pak.save(&edits)
		if why := text_of(result); why != "" {
			again, bad := pak.open(p.path, mode = .Inspect)
			// If it is another file by now, no place in it means anything.
			if bad == nil && !same_file(&again, &a) do pak.close(&again)
			p.archive = again
			if p.archive.file == nil do p.locked = "the file has changed on disk"
			return why
		}
	}
	unload(p)
	if destination != "" {
		full := full_path(destination, context.allocator)
		delete(p.path)
		p.path = full
	}
	if why := load(p); why != "" {
		p.locked = "it can't be read any more"
		return why
	}
	return ""
}

@(private)
same_file :: proc(a, b: ^pak.Archive) -> bool {
	return a.info.size == b.info.size && a.info.modification_time == b.info.modification_time && a.info.inode == b.info.inode
}

@(private)
text_of :: proc(err: pak.Error) -> string {
	f, bad := err.(pak.Failure)
	if !bad do return ""
	if f.length == 0 do return f.reason
	return fmt.tprintf("%s: %s", string(f.member[:f.length]), f.reason)
}

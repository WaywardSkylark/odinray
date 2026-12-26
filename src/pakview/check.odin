// SPDX-License-Identifier: GPL-2.0-or-later
// What is missing, what is damaged and why each file is needed, with the changes that are not saved yet.
package pakview

import "base:runtime"
import "core:mem"
import "core:slice"
import "core:strings"
import pak "src:lib/archive"
import "src:lib/needs"

// Everything a check reads, so that it can run while the state goes on changing. Only the packages' files
// are shared, which is why nothing is saved or closed meanwhile.
Check :: struct {
	// Not for callers.
	allocator: mem.Allocator,
	version: int,
	packs:   []^Pack,
	views:   []pak.Archive,      // the packages as they would be after save
	origins: [][]Origin,         // by package and member
	verify:  []bool,             // read every file of this package once
	damage:  [dynamic]Damage,
	result:  needs.Result,
}

@(private) Origin :: struct { entry: int, from: From }
@(private) Damage :: struct { pack: ^Pack, entry: int, text: string }

// A file that is asked for and not there.
Missing :: struct {
	file: int,     // in State.result
	pack: ^Pack,   // the one it is shown under: that of the nearest user, before the game's own packages
}

// Nil when the last check still holds, or when one is at work.
check_begin :: proc(s: ^State) -> ^Check {
	if s.checking != nil || s.checked_version == s.version || len(s.packs) == 0 do return nil
	context.allocator = s.allocator
	c := new(Check)
	c.allocator, c.version = s.allocator, s.version
	c.damage.allocator = s.allocator
	c.packs = slice.clone(s.packs[:])
	c.views = make([]pak.Archive, len(c.packs))
	c.origins = make([][]Origin, len(c.packs))
	c.verify = make([]bool, len(c.packs))
	for p, n in c.packs {
		c.verify[n] = p.locked == "" && !p.verified && !p.fresh
		c.origins[n] = make([]Origin, len(p.members))
		v := &c.views[n]
		v.format, v.mode = p.format, .Inspect
		v.entries = make([]pak.Entry, len(p.members))
		v.index = make(map[string]int, len(p.members))
		// What is gone keeps its place, but no name leads to it.
		for m, i in p.members {
			c.origins[n][i] = {m.entry, m.from}
			v.entries[i] = {name = m.name, key = m.key, size = m.size, directory = strings.has_suffix(m.key, "/"), previous = -1}
			if m.gone do continue
			if before, twice := v.index[m.key]; twice do v.entries[i].previous = before
			v.index[m.key] = i
		}
	}
	s.checking = c
	return c
}

// Takes seconds with all of the game's packages. On any thread, if the state's allocator allows it.
check_run :: proc(c: ^Check) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	context.allocator = c.allocator
	list := make([]^pak.Archive, len(c.packs), context.temp_allocator)
	whole := make([]int, len(c.packs), context.temp_allocator)
	for &v, n in c.views do list[n], whole[n] = &v, n
	files: needs.Files
	needs.open(&files, list, c.allocator, proc(user: rawptr, at: needs.Place) -> ([]byte, pak.Error) {
		c := cast(^Check)user
		o := c.origins[at.archive][at.entry]
		return read_member(&c.packs[at.archive].archive, o.entry, o.from)
	}, c)
	defer needs.close(&files)
	c.result, _ = needs.find(&files, nil, whole, c.allocator)
	for p, n in c.packs do if c.verify[n] {
		for _, i in p.archive.entries {
			if f, bad := pak.check_member(&p.archive, i).(pak.Failure); bad do append(&c.damage, Damage{p, i, f.reason})
		}
	}
}

// Takes over what the check found and frees it. Changes made since are kept: then check_begin gives a new one.
check_end :: proc(s: ^State, c: ^Check) {
	assert(s.checking == c)
	context.allocator = s.allocator
	drop_result(s)
	s.checking = nil
	s.result, s.checked, s.checked_version = c.result, c.packs, c.version
	for d in c.damage do d.pack.damage[d.entry] = d.text
	for p, n in c.packs do if c.verify[n] do p.verified = true
	for p in s.packs do for &m in p.members do m.bad = ""
	for pr in s.result.problems do if !pr.note && pr.at.archive >= 0 {
		p := s.checked[pr.at.archive]
		o := c.origins[pr.at.archive]
		if i := pr.at.entry; i < len(p.members) && p.members[i].key == c.views[pr.at.archive].entries[i].key && p.members[i].from == o[i].from {
			p.members[i].bad = strings.clone(pr.text, names_of(p))
		}
	}
	find_missing(s)

	for v in c.views {
		delete(v.entries)
		delete(v.index)
	}
	for o in c.origins do delete(o)
	delete(c.origins)
	delete(c.views)
	delete(c.verify)
	delete(c.damage)
	free(c)
	refresh_items(s)
}

@(private)
drop_result :: proc(s: ^State) {
	needs.destroy(&s.result)
	delete(s.checked, s.allocator)
	delete(s.missing, s.allocator)
	s.checked, s.missing, s.checked_version = nil, nil, -1
}

@(private)
find_missing :: proc(s: ^State) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	out := make([dynamic]Missing, s.allocator)
	for f, i in s.result.files do if f.state == .Missing {
		m := Missing{file = i}
		for u in needs.users(&s.result, {i}, context.temp_allocator) {
			at := s.result.files[u].at
			if at.archive < 0 do continue
			p := s.checked[at.archive]
			if m.pack == nil do m.pack = p
			if game_name(p.label) do continue
			m.pack = p
			break
		}
		if m.pack != nil do append(&out, m)
	}
	s.missing = out[:]
}

// ---------------------------------------------------------------- about one file

// All lie in the allocator given to about. The numbers are places in State.result: of links or of files.
About :: struct {
	files:   []int,   // what stands for it: one, or the shaders of a script. None if nothing uses it or it isn't checked
	why:     []int,   // links: the shortest way from something the game can start with. Empty for such a start
	used_by: []int,   // files: all others that use it, nearest first. Those on the way in `why` are left out
	needs:   []int,   // links: what it uses itself
}

about :: proc(s: ^State, ref: Ref, allocator := context.temp_allocator) -> (a: About) {
	r := &s.result
	files := make([dynamic]int, allocator)
	for f, i in r.files {
		#partial switch ref.kind {
		case .Missing: if f.state != .Found && f.at.archive < 0 && f.name == ref.name do append(&files, i)
		case .File: if p, m, ok := member_of(s, i); ok && p == ref.pack && m == ref.member do append(&files, i)
		}
	}
	a.files = files[:]
	if len(files) == 0 do return
	// A script stands for many: the way to the one that is used first.
	a.why = needs.why(r, files[0], allocator)
	used := make([dynamic]int, allocator)
	users: for u in needs.users(r, files[:], allocator) {
		for l in a.why do if r.links[l].from == u do continue users
		append(&used, u)
	}
	a.used_by = used[:]
	uses := make([dynamic]int, allocator)
	own, seen := make([]bool, len(r.files), allocator), make([]bool, len(r.files), allocator)
	for f in files do own[f], seen[f] = true, true
	for l, i in r.links do if own[l.from] && !seen[l.to] {
		seen[l.to] = true
		append(&uses, i)
	}
	a.needs = uses[:]
	return
}

// Why a file can't be used, "" if nothing is known against it.
trouble :: proc(p: ^Pack, member: int) -> string {
	m := p.members[member]
	if m.from == {} && m.entry in p.damage do return p.damage[m.entry]
	return m.bad
}

// Where a file of the result is now. Not ok if it was changed away since the check.
member_of :: proc(s: ^State, file: int) -> (p: ^Pack, member: int, ok: bool) {
	f := s.result.files[file]
	if f.at.archive < 0 do return
	p, member = s.checked[f.at.archive], f.at.entry
	return p, member, member < len(p.members) && !p.members[member].gone && p.members[member].key == f.path
}

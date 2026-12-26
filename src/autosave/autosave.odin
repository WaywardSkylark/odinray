// SPDX-License-Identifier: GPL-2.0-or-later
// A copy of an unsaved scene every few minutes, and finding it again after a crash. The copy goes
// beside the scene's own file (room.autosave.odinray), or in odinray's folder for a scene with no
// file yet, with side files of its own for edited models, painted pictures and sculpted terrain;
// the open scene and its files are left as they are. While a copy is there, so is a note in
// odinray's folder saying where: saving, a new scene or closing takes both away, a crash doesn't.
package autosave

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:thread"
import "core:time"
import "src:meshio"
import "src:lib/savefile"
import "src:scene"
import "src:scenefile"
import "src:texture"

EXT :: ".odinray"
NOTE_EXT :: ".txt"

State :: struct {
	dir:    string,      // odinray's folder for this; "" turns it all off (tests, headless runs)
	id:     string,      // this run's name for its note: process id and start time
	path:   string,      // the copy, "" while there is none
	serial: u64,         // the history as it was when the copy was made
	at:     int,
	models: []Model,     // what that copy has of each model
	job:    ^Job,        // the copy being written now
	threaded: bool,      // write on a thread of its own, so the window never waits (not in tests)
	since:  time.Time,   // when the scene got its first change after the last copy; zero: none yet
}

Outcome :: enum { Nothing, Written, Failed }

start :: proc(dir: string) -> State {
	return {dir = strings.clone(dir), id = fmt.aprintf("%d-%d", os.get_pid(), time.to_unix_seconds(time.now()))}
}

destroy :: proc(st: ^State) {
	finish(st)
	models_destroy(st)
	delete(st.dir)
	delete(st.id)
	delete(st.path)
	st^ = {}
}

// Call every frame that nothing is being dragged in. Copies the scene when it has had changes for
// that many minutes (0: never) that the last copy lacks, and drops the copy once all is saved.
tick :: proc(st: ^State, s: ^scene.Scene, h: ^scene.History, dirty: bool, scene_path: string, minutes: int, now: time.Time) -> Outcome {
	if st.dir == "" do return .Nothing
	if !dirty {
		forget(st)
		return .Nothing
	}
	if st.job != nil {
		if st.job.thread != nil && !thread.is_done(st.job.thread) do return .Nothing
		return .Written if finish(st) else .Failed
	}
	if st.path != "" && st.serial == h.serial && st.at == h.at do return .Nothing
	if st.since == {} do st.since = now
	if minutes <= 0 || time.diff(st.since, now) < time.Duration(minutes) * time.Minute do return .Nothing
	st.since = {}
	st.serial, st.at = h.serial, h.at
	if !begin(st, s, scene_path) do return .Failed
	return tick(st, s, h, dirty, scene_path, minutes, now) if st.job.thread == nil else .Nothing
}

// Make the copy now, and its note.
write :: proc(st: ^State, s: ^scene.Scene, scene_path: string) -> bool {
	finish(st)
	threaded := st.threaded
	st.threaded = false
	defer st.threaded = threaded
	return begin(st, s, scene_path) && finish(st)
}

// One copy being written, from a scene of its own.
@(private)
Job :: struct {
	thread:     ^thread.Thread,
	kept:       scene.Scene,
	versions:   []u64,           // each model's, as it was in the open scene
	models:     []Model,         // what the copy at old has of them (the State's own)
	old:        string,          // the copy there is, the State's own
	places:     [2]string,       // where to write, in order: a folder may refuse
	full, note: string,
	path:       string,          // where it was written, one of places; "": nowhere
}

// A model as the last copy has it in a side file: written again only when it has changed.
@(private)
Model :: struct {
	version: u64,
	file:    string,
}

@(private)
begin :: proc(st: ^State, s: ^scene.Scene, scene_path: string) -> bool {
	if err := os.make_directory_all(st.dir); err != nil && !os.is_dir(st.dir) do return false
	j := new(Job)
	st.job = j
	full := full_path(scene_path)
	home := full_path(strings.concatenate({st.dir, "/untitled-", st.id}, context.temp_allocator))
	j.full, j.note, j.old, j.models = strings.clone(full), strings.clone(note_path(st)), st.path, st.models
	// a folder that can't be written to: odinray's own instead
	if full != "" do j.places[0] = strings.clone(free_name(st, strings.trim_suffix(full, EXT)))
	if home != "" do j.places[1] = strings.clone(free_name(st, home))
	j.kept = scene.without_removed(s)
	j.versions = make([]u64, len(s.meshes))
	for m, i in s.meshes do j.versions[i] = m.version
	if st.threaded do j.thread = thread.create_and_start_with_data(j, run)
	if j.thread == nil do run(j)
	return true
}

@(private)
run :: proc(data: rawptr) {
	j := (^Job)(data)
	for path in j.places {
		if path == "" do continue
		if path == j.old do for &m, i in j.kept.meshes {
			if i >= len(j.models) || j.models[i].file == "" || j.models[i].version != m.version do continue
			delete(m.source)
			m.source = strings.clone(j.models[i].file)
			m.saved = m.version
		}
		if !write_copy(&j.kept, path) do continue
		if savefile.write(j.note, transmute([]u8)note_text(path, j.full)) == nil do j.path = path
		return
	}
}

// Waits for the copy being written, if any, and takes over what it made. The one before stays when
// this one could not be written. True when there is nothing to complain of.
finish :: proc(st: ^State) -> bool {
	j := st.job
	if j == nil do return true
	st.job = nil
	if j.thread != nil do thread.destroy(j.thread)   // waits for it
	done := j.path != ""
	if done {
		models := make([]Model, len(j.versions))
		for m, i in j.kept.meshes do if is_side_file(j.path, filepath.base(m.source)) do models[i] = {j.versions[i], strings.clone(m.source)}
		models_destroy(st)
		st.models = models
		if st.path != j.path {
			remove_copy(st.path)
			delete(st.path)
			st.path = strings.clone(j.path)
		}
	}
	scene.destroy(&j.kept)
	delete(j.versions)
	for p in j.places do delete(p)
	delete(j.full)
	delete(j.note)
	free(j)
	return done
}

@(private)
models_destroy :: proc(st: ^State) {
	for m in st.models do delete(m.file)
	delete(st.models)
	st.models = nil
}

// Take the copy and its note away: the scene is saved, or its changes were let go.
forget :: proc(st: ^State) {
	finish(st)
	st.since = {}
	models_destroy(st)
	if st.path == "" do return
	remove_copy(st.path)
	_ = os.remove(note_path(st))
	delete(st.path)
	st.path = ""
}

@(private)
note_text :: proc(path, scene_path: string) -> string {
	return fmt.tprintf("autosave=%s\nscene=%s\n", path, scene_path)
}

// The whole path of a file that need not be there yet, in a folder that is; "" when it isn't.
@(private)
full_path :: proc(path: string) -> string {
	if path == "" do return ""
	dir, err := filepath.abs(filepath.dir(path), context.temp_allocator)
	if err != nil || dir == "" do return ""
	full, _ := filepath.join({dir, filepath.base(path)}, context.temp_allocator)
	return full
}

@(private)
note_path :: proc(st: ^State) -> string {
	return strings.concatenate({st.dir, "/", st.id, NOTE_EXT}, context.temp_allocator)
}

// base.autosave.odinray, or with a number when that is there already and not this run's own: a
// copy a crash left, another odinray's, or the user's.
@(private)
free_name :: proc(st: ^State, base: string) -> string {
	for n := 1;; n += 1 {
		path := fmt.tprintf("%s.autosave%s", base, EXT) if n == 1 else fmt.tprintf("%s.autosave%d%s", base, n, EXT)
		if path == st.path || !os.exists(path) do return path
	}
}

// The kept scene as a file of its own at path. The open one is left alone: its painted pictures are
// still to be saved.
@(private)
write_copy :: proc(kept: ^scene.Scene, path: string) -> bool {
	return meshio.save_scene_meshes(kept, path, copy_only = true) && scenefile.save(path, kept)
}

// A copy and the side files made with it: its name, a dash and what each holds.
@(private)
remove_copy :: proc(path: string) {
	if path == "" do return
	files, err := os.read_all_directory_by_path(filepath.dir(path), context.temp_allocator)
	if err == nil do for f in files {
		if f.type == .Regular && is_side_file(path, f.name) do _ = os.remove(f.fullpath)
	}
	_ = os.remove(path)
}

@(private)
is_side_file :: proc(path, name: string) -> bool {
	stem := strings.trim_suffix(filepath.base(path), EXT)
	if !strings.has_prefix(name, stem) do return false
	for kind in ([3]string{"-mesh", "-picture", "-terrain"}) {
		rest := name[len(stem):]
		if strings.has_prefix(rest, kind) && len(rest) > len(kind) && rest[len(kind)] >= '0' && rest[len(kind)] <= '9' do return true
	}
	return false
}

// A copy left by an odinray that stopped without closing. All strings are the caller's.
Left :: struct {
	note, path: string,
	scene:      string,   // the scene's own file, "" when it had none
	written:    time.Time,
}

left_destroy :: proc(l: ^Left) {
	delete(l.note)
	delete(l.path)
	delete(l.scene)
	l^ = {}
}

// The newest copy whose odinray is no longer running. A note whose copy is gone is taken away.
find_left :: proc(dir: string, running := is_odinray) -> (newest: Left, found: bool) {
	files, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil do return
	for f in files {
		if !strings.has_suffix(f.name, NOTE_EXT) do continue
		pid, pid_ok := strconv.parse_int(f.name[:max(strings.index_byte(f.name, '-'), 0)], 10)
		if !pid_ok || (pid != os.get_pid() && running(pid)) do continue
		data, read_err := os.read_entire_file(f.fullpath, context.temp_allocator)
		if read_err != nil do continue
		path, own: string
		text := string(data)
		for line in strings.split_lines_iterator(&text) {
			if strings.has_prefix(line, "autosave=") do path = line[len("autosave="):]
			if strings.has_prefix(line, "scene=") do own = line[len("scene="):]
		}
		written, time_err := os.last_write_time_by_name(path)
		if path == "" || time_err != nil {
			_ = os.remove(f.fullpath)
			continue
		}
		if found && time.diff(newest.written, written) <= 0 do continue
		left_destroy(&newest)
		newest = {strings.clone(f.fullpath), strings.clone(path), strings.clone(own), written}
		found = true
	}
	return
}

@(private)
is_odinray :: proc(pid: int) -> bool {
	info, _ := os.process_info(pid, {.Executable_Path}, context.temp_allocator)
	return strings.contains(strings.to_lower(filepath.base(info.executable_path), context.temp_allocator), "odinray")
}

discard :: proc(l: ^Left) {
	remove_copy(l.path)
	_ = os.remove(l.note)
}

// After a copy was opened as s: it is this run's copy from now on, and what it keeps in side files
// counts as unsaved, so the next save writes files of the scene's own before the copy goes.
take_over :: proc(st: ^State, l: ^Left, s: ^scene.Scene) {
	forget(st)
	st.path = strings.clone(l.path)
	if savefile.write(note_path(st), transmute([]u8)note_text(l.path, l.scene)) == nil do _ = os.remove(l.note)
	dir := filepath.dir(l.path)
	ours :: proc(copy_path, dir, file: string) -> bool {
		if file == "" || strings.has_prefix(file, "data:") do return false
		full, err := filepath.abs(file, context.temp_allocator)
		return err == nil && filepath.dir(full) == dir && is_side_file(copy_path, filepath.base(full))
	}
	for &m in s.meshes {
		if ours(l.path, dir, m.source) do m.saved = m.version - 1
		for g in 0 ..< len(m.group_images) {
			img := texture.resolve_mesh_group_image(&m, g)
			if !ours(l.path, dir, img) || !texture.texture_keep(img) do continue
			full, _ := filepath.abs(img, context.temp_allocator)
			delete(m.group_images[g])
			m.group_images[g] = strings.clone(full)
		}
	}
	for &m in s.materials do for p in scene.material_pictures(&m) {
		if img := scene.picture_name(p.picture); ours(l.path, dir, img) do texture.texture_keep(img)
	}
}

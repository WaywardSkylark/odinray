// SPDX-License-Identifier: GPL-2.0-or-later
// The Texture suite's window beside OdinRay's own: opened from the top row and the right-click
// menus, drawn by the main loop, and tied to a picture in the scene. While it is tied, what is painted
// there shows on the object at once, one undo step a stroke. The layers stay with the picture: in
// memory, and as PICTURE.texlab beside it once the scene is saved.
package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:time"
import "src:paint"
import "src:platform"
import "src:lib/savefile"
import "src:scene"
import "src:texsuite"
import shapewindow "src:shapenodes/window"
import suitewindow "src:texsuite/window"
import "src:texture"
import "src:ui"

SUITE_LAYERS_EXT :: ".texlab"   // after the picture's whole name: room-picture1.png.texlab

// Where in the scene a picture is: on a material, or on a group of a model.
Suite_Place :: struct {
	on:       bool,
	material: int,             // -1 for a model's group
	mesh:     scene.Mesh_ID,
	group:    int,
	picture:  string,          // the picture's name when it was tied; owned
}

// The layers of a picture the suite made, kept while another texture is open there.
Suite_Layers :: struct {
	doc:     texsuite.Document,
	version: u64,   // the picture's version they belong to
}

Texture_Suite :: struct {
	open:        bool,
	win:         platform.Window,
	state:       ^suitewindow.State,
	fb:          []u32,
	input, last: platform.Input,
	settle:      int,         // frames still to draw: a change made while drawing shows in the next one
	look:        int,
	drawn, began: time.Tick,
	sent:        suitewindow.Dialog_Kind,
	at:          Suite_Place,   // where the open texture shows
	next:        Suite_Place,   // where the one waiting for an answer about unsaved changes shows
	from, next_from: Package_File,   // the same for one that came out of a package
	number:      u64,           // the open texture, and the version of its picture that is in the scene
	version:     u64,
	step:        bool,          // an undo step is being made, from step_from in the history
	step_from:   int,
	stroke:      bool,          // and it has a stroke open on the picture
	quitting:    bool,          // OdinRay was asked to close, and the suite has a question first
	quit_main:   bool,          // it was answered: OdinRay goes on closing
}
suite: Texture_Suite
suite_layers: map[string]Suite_Layers   // by picture name; both owned

// Open the window, or bring it to the front.
suite_show :: proc() -> bool {
	if suite.open {
		platform.raise(&suite.win)
		return true
	}
	win, ok := platform.open(suitewindow.TITLE, suitewindow.WINDOW_W, suitewindow.WINDOW_H, suitewindow.WINDOW_W, suitewindow.WINDOW_H)
	if !ok {
		edit_message = "could not open the Texture suite's window"
		return false
	}
	suite_begin()
	suite.win = win
	return true
}

// The suite without its window, which is all a test needs.
suite_begin :: proc() {
	suite = {open = true, state = new(suitewindow.State), settle = 3, began = time.tick_now(), look = ui.current_palette()}
	suite.state^ = suitewindow.state_init()
	suite.fb = make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	old := suitewindow.take_replaced(suite.state)
	texsuite.doc_destroy(&old)
	suite.number, suite.version = suitewindow.texture_number(suite.state), suitewindow.picture_version(suite.state)
}

// Close the window. The layers of a texture that is on something stay with its picture.
suite_close :: proc(s: ^scene.Scene, h: ^scene.History) {
	if !suite.open do return
	suite_stroke_end(s, h)
	doc := suitewindow.take_document(suite.state)
	suite_keep_layers(s, &suite.at, doc)
	suite_place_destroy(&suite.at)
	suite_place_destroy(&suite.next)
	package_file_destroy(&suite.from)
	package_file_destroy(&suite.next_from)
	suitewindow.state_destroy(suite.state)
	free(suite.state)
	delete(suite.fb)
	platform.close(&suite.win)
	quit := suite.quitting
	suite = {quit_main = quit}
}

// Another scene is opened: nothing in it belongs to the open texture.
suite_forget_scene :: proc(s: ^scene.Scene, h: ^scene.History) {
	suite_stroke_end(s, h)
	suite_place_destroy(&suite.at)
	suite_place_destroy(&suite.next)
	suite_layers_clear()
}

suite_layers_clear :: proc() {
	for name, &kept in suite_layers {
		texsuite.doc_destroy(&kept.doc)
		delete(name)
	}
	delete(suite_layers)
	suite_layers = nil
}

@(private = "file")
suite_place_destroy :: proc(p: ^Suite_Place) {
	delete(p.picture)
	p^ = {}
}

// Read all windows' events: the main window's come back, the others' wait for their own turn.
suite_poll :: proc(win: ^platform.Window, s: ^scene.Scene, typing: bool) -> platform.Input {
	win.typing = typing
	suite.win.typing = suite.open && suitewindow.typing(suite.state)
	nodes.win.typing = nodes.open && shapewindow.typing(nodes.state)
	pakdin.win.typing = pakdin.open && pakdin_typing()
	inputs: [4]platform.Input
	platform.poll_all({win, &suite.win, &nodes.win, &pakdin.win}, inputs[:])
	suite.input, nodes.input, pakdin.input = inputs[1], inputs[2], inputs[3]
	raw := inputs[0]
	if suite.quit_main || nodes.quit_main || pakdin.quit_main do raw.quit, suite.quit_main, nodes.quit_main, pakdin.quit_main = true, false, false, false
	if raw.quit && suite.open && suite_unsaved(s) {   // its question comes first
		raw.quit = false
		suite_drop_dialog()
		if !suitewindow.is_asking(suite.state) do suite.quitting, suite.input.quit = true, true
		platform.raise(&suite.win)
	}
	if raw.quit && nodes.open && nodes_unsaved(s) {   // then the shape nodes'
		raw.quit = false
		nodes_drop_dialog()
		if !shapewindow.is_asking(nodes.state) do nodes.quitting, nodes.input.quit = true, true
		platform.raise(&nodes.win)
	}
	if raw.quit && pakdin.open && pakdin_unsaved() {   // and Pakdin's
		raw.quit = false
		pakdin_ask_quit()
		platform.raise(&pakdin.win)
	}
	return raw
}

// Whether closing the suite would lose something: not a texture that is on an object, which keeps it.
@(private = "file")
suite_unsaved :: proc(s: ^scene.Scene) -> bool {
	suite_look_kept(s)
	return suitewindow.has_unsaved(suite.state)
}

// Tell the suite whether an object shows the open texture just as it is. One that was undone, deleted
// or replaced in the main window is asked about like any other.
@(private = "file")
suite_look_kept :: proc(s: ^scene.Scene) {
	tex := texture.texture_lookup(suite.at.picture) if suite_tied(s, &suite.at) else nil
	pic := suitewindow.finished_picture(suite.state)
	suitewindow.set_texture_kept(suite.state, tex != nil && tex.painted && tex.width == pic.width && tex.height == pic.height && slice.equal(tex.pixels, pic.pixels))
}

// Closing does not wait for a file dialog: some desktops never answer one.
@(private = "file")
suite_drop_dialog :: proc() {
	if !suitewindow.dialog_out(suite.state) do return
	platform.dialog_forget(&suite.win)
	suitewindow.dialog_result_many(suite.state, suite.sent, nil, true, "")
	suite.sent = .None
}

// Open a picture of a package in the suite. Into package puts it back there.
suite_open_from_package :: proc(s: ^scene.Scene, h: ^scene.History, from: Package_File, rgba: []u8, w, h_: int) -> (ok: bool, message: string) {
	from := from
	if !suite_show() do return false, edit_message
	suite_stroke_end(s, h)
	suite_look_kept(s)
	if ok, message = suitewindow.open_picture(suite.state, w, h_, rgba, filepath.base(from.name)); !ok {
		package_file_destroy(&from)
		return
	}
	suite_place_destroy(&suite.next)
	package_file_destroy(&suite.next_from)
	suite.next_from = from
	return
}

// ---------------------------------------------------------------------------
// The picture's place in the scene.

// The picture at a place now, by name; ok is false when the place is gone or has none.
suite_picture_at :: proc(s: ^scene.Scene, p: Suite_Place) -> (name: string, ok: bool) {
	if p.material >= 0 {
		if p.material >= len(s.materials) do return
		m := &s.materials[p.material]
		if m.gone || m.pattern.kind != .Picture do return
		return scene.picture_name(m.pattern.picture), true
	}
	m := scene.find_mesh(s, p.mesh)
	if m == nil || p.group < 0 || p.group >= len(m.groups) do return
	if p.group < len(m.group_images) && texture.texture_is_painted(m.group_images[p.group]) do return m.group_images[p.group], true
	name = texture.resolve_mesh_group_image(m, p.group)
	if name == "" && p.group < len(m.group_images) do name = m.group_images[p.group]
	return name, name != ""
}

// Whether the place still shows the picture it was tied to. Saving the scene gives a painted picture
// a new name: that one is followed.
suite_tied :: proc(s: ^scene.Scene, p: ^Suite_Place) -> bool {
	if !p.on do return false
	name, ok := suite_picture_at(s, p^)
	if !ok do return false
	if name == p.picture do return true
	tex := texture.texture_lookup(name)
	if tex == nil || !tex.painted || tex != texture.texture_lookup(p.picture) do return false
	delete(p.picture)
	p.picture = strings.clone(name)
	return true
}

// Where a thing's picture is: the picked faces' own (or the first face's) on a model that has one,
// else its material's.
suite_place_of :: proc(s: ^scene.Scene, n: ^scene.Node) -> Suite_Place {
	if ref, is_mesh := mesh_ref_of(n); is_mesh do if m := scene.find_mesh(s, ref.mesh); m != nil && len(m.faces) > 0 {
		faces := places_faces(s, ref.mesh)
		p := Suite_Place{on = true, material = -1, mesh = ref.mesh, group = int(m.faces[faces[0] if len(faces) > 0 else 0].group)}
		if _, has := suite_picture_at(s, p); has do return p
	}
	return {on = true, material = int(n.material)}
}

// Put the picture called `name` at a place; an undo step.
@(private = "file")
suite_point :: proc(s: ^scene.Scene, h: ^scene.History, p: Suite_Place, name: string) {
	if p.material >= 0 {
		m := s.materials[p.material]
		m.pattern.picture = scene.picture_intern(name)
		scene.set_material(s, h, scene.Material_ID(p.material), m)
		return
	}
	before := scene.mesh_edit_begin(s, p.mesh)
	m := scene.find_mesh(s, p.mesh)
	for len(m.group_images) < len(m.groups) do append(&m.group_images, strings.clone(""))
	for len(m.group_texture_paths) < len(m.groups) do append(&m.group_texture_paths, strings.clone(""))
	delete(m.group_images[p.group])
	delete(m.group_texture_paths[p.group])
	m.group_images[p.group], m.group_texture_paths[p.group] = strings.clone(name), strings.clone("")
	m.version += 1
	scene.mesh_edit_commit(s, h, p.mesh, before)
	scene.touch(s)
	if tex := texture.texture_lookup(name); tex != nil do tex.owner_scene, tex.owner_mesh = s, p.mesh
}

// ---------------------------------------------------------------------------
// Live: the open texture on its object.

// Show the suite's picture as it is now at its place in the scene. A picture from a file is never
// written to: the place gets a painted one of its own. False when there is nothing to do.
suite_apply :: proc(s: ^scene.Scene, h: ^scene.History) -> bool {
	version := suitewindow.picture_version(suite.state)
	if version == suite.version || !suite_tied(s, &suite.at) do return false
	suite.version = version
	pic := suitewindow.finished_picture(suite.state)
	tex := texture.texture_lookup(suite.at.picture)
	if tex == nil do tex, _, _ = texture.texture_load(suite.at.picture)   // a file is held under its whole path
	// A large texture that was just opened is drawn after it was tied: nothing changed.
	if tex != nil && tex.width == pic.width && tex.height == pic.height && slice.equal(tex.pixels, pic.pixels) do return false
	if tex == nil || !tex.painted || tex.width != pic.width || tex.height != pic.height {
		suite_stroke_end(s, h)
		suite.step, suite.step_from = true, h.at
		name := look_picture_free_name()
		texture.texture_register_painted(name, pic.width, pic.height, slice.clone(pic.pixels))
		suite_point(s, h, suite.at, name)
		delete(suite.at.picture)
		suite.at.picture = strings.clone(name)
		return true
	}
	if !suite.step do suite.step, suite.step_from = true, h.at
	if !suite.stroke do suite.stroke = paint.picture_stroke_begin(s, h, tex, suite.at.picture)
	paint.picture_set(tex, pic.pixels)
	return true
}

suite_stroke_end :: proc(s: ^scene.Scene, h: ^scene.History) {
	if !suite.step do return
	if suite.stroke do paint.paint_stroke_end(s, h, 0, -1)
	scene.one_action(h, suite.step_from)   // a first stroke also gave the object a picture of its own
	suite.step, suite.stroke = false, false
}

// Use on selected: the open texture goes on the thing and stays tied to it. One undo step.
suite_use :: proc(s: ^scene.Scene, h: ^scene.History, selected: scene.Node_ID) -> bool {
	n := scene.find_node(s, selected)
	if !takes_look(n) || int(n.material) >= len(s.materials) {
		suitewindow.show_message(suite.state, "Select an object in the scene first.")
		return false
	}
	suite_apply(s, h)
	suite_stroke_end(s, h)
	place := suite_place_of(s, n)
	tied := suite_tied(s, &suite.at)
	if tied do if there, has := suite_picture_at(s, place); has && there == suite.at.picture {
		suitewindow.show_message(suite.state, fmt.tprintf("It is on %s already: what you paint shows there.", n.name))
		return false
	}
	name := strings.clone(suite.at.picture if tied else look_picture_free_name(), context.temp_allocator)
	if !tied {
		pic := suitewindow.finished_picture(suite.state)
		texture.texture_register_painted(name, pic.width, pic.height, slice.clone(pic.pixels))
	}
	if place.material >= 0 {
		if ok, why := look_drop_picture(s, h, selected, name); !ok {
			suitewindow.show_message(suite.state, fmt.tprintf("Could not put it on %s: %s.", n.name, why))
			return false
		}
		n = scene.find_node(s, selected)
		place.material = int(n.material)   // it may have one of its own now
	} else do suite_point(s, h, place, name)
	suite_place_destroy(&suite.at)
	suite.at = place
	suite.at.picture = strings.clone(name)
	suite.version = suitewindow.picture_version(suite.state)
	suitewindow.show_message(suite.state, fmt.tprintf("On %s now: what you paint shows there at once.", n.name))
	return true
}

// ---------------------------------------------------------------------------
// Opening a picture of the scene, with its layers when they are known.

// Open the picture at a place in the suite, whose window is open already.
suite_edit :: proc(s: ^scene.Scene, h: ^scene.History, place: Suite_Place) -> (ok: bool, message: string) {
	place := place
	name, has := suite_picture_at(s, place)
	if !has do return false, "It has no picture yet: make one here, then Use on selected."
	if suite_tied(s, &suite.at) && suite.at.picture == name do return true, ""   // open already
	tex := texture.texture_lookup(name)
	if tex == nil || !tex.painted {
		why: string
		if place.material >= 0 do tex, ok, why = texture.texture_load(name)
		else do tex, ok, why = texture.load_mesh_group(scene.find_mesh(s, place.mesh), place.group)
		if !ok do return false, fmt.tprintf("The picture can't be read: %s.", why)
	}
	suite_stroke_end(s, h)
	suite_look_kept(s)
	short := picture_short_name(name)
	if doc, found := suite_find_layers(name, tex); found do ok, message = suitewindow.open_document(suite.state, doc, short)
	else do ok, message = suitewindow.open_picture(suite.state, tex.width, tex.height, tex.pixels, short)
	if !ok do return
	suite_place_destroy(&suite.next)
	package_file_destroy(&suite.next_from)
	place.picture = strings.clone(name)
	suite.next = place
	return true, ""
}

// The same from a button or menu: opens the window, and says there what went wrong.
suite_edit_shown :: proc(s: ^scene.Scene, h: ^scene.History, place: Suite_Place) {
	if !suite_show() do return
	if ok, why := suite_edit(s, h, place); !ok do suitewindow.show_message(suite.state, why)
}

// The Textures button: the suite, with the thing's picture in it if it has one.
suite_open_for :: proc(s: ^scene.Scene, h: ^scene.History, n: ^scene.Node) {
	place: Suite_Place
	if takes_look(n) do place = suite_place_of(s, n)
	if _, has := suite_picture_at(s, place); place.on && has do suite_edit_shown(s, h, place)
	else do suite_show()
}

// A picture's layers, a copy, when they still make that very picture: it may have been painted on elsewhere.
suite_find_layers :: proc(name: string, tex: ^texture.Texture) -> (doc: texsuite.Document, ok: bool) {
	for held, &kept in suite_layers do if held == name || (tex.painted && texture.texture_lookup(held) == tex) {
		if kept.version == tex.version || suite_layers_fit(&kept.doc, tex) do return texsuite.doc_clone(&kept.doc), true
	}
	path := strings.concatenate({name, SUITE_LAYERS_EXT}, context.temp_allocator)
	if !os.is_file(path) do return
	doc, ok, _ = texsuite.load_doc(path)
	if ok && suite_layers_fit(&doc, tex) do return doc, true
	texsuite.doc_destroy(&doc)
	return {}, false
}

// Whether a texture's layers make that very picture.
@(private = "file")
suite_layers_fit :: proc(doc: ^texsuite.Document, tex: ^texture.Texture) -> bool {
	if doc.width != tex.width || doc.height != tex.height do return false
	made := texsuite.render(doc)
	defer delete(made)
	return slice.equal(made, tex.pixels)
}

// Keep the layers of a texture that leaves the suite with the picture at its place, when they still
// make it. Takes doc over.
@(private = "file")
suite_keep_layers :: proc(s: ^scene.Scene, p: ^Suite_Place, doc: texsuite.Document) {
	doc := doc
	tex := texture.texture_lookup(p.picture) if suite_tied(s, p) else nil
	if tex == nil || !tex.painted || !suite_has_layers(&doc) || !suite_layers_fit(&doc, tex) {
		texsuite.doc_destroy(&doc)
		return
	}
	if old, has := &suite_layers[p.picture]; has {
		texsuite.doc_destroy(&old.doc)
		old^ = {doc, tex.version}
	} else do suite_layers[strings.clone(p.picture)] = {doc, tex.version}
}

// Whether a texture is more than the one painted layer its picture gives back anyway.
@(private = "file")
suite_has_layers :: proc(doc: ^texsuite.Document) -> bool {
	return len(doc.layers) > 1 || len(doc.layers) == 1 && doc.layers[0].kind != .Paint
}

// After a scene was saved: write the layers beside each picture the suite made. False when one could not be.
suite_save_layers :: proc(s: ^scene.Scene) -> (all: bool) {
	write :: proc(doc: ^texsuite.Document, name: string) -> bool {
		if !os.is_file(name) || !suite_has_layers(doc) do return true
		ok, _ := texsuite.save_doc(doc, strings.concatenate({name, SUITE_LAYERS_EXT}, context.temp_allocator), overwrite = true)
		return ok
	}
	all = true
	open := suite.open && suite_tied(s, &suite.at)
	if open {   // not when the picture was changed in the main window: the file may hold what still fits
		tex := texture.texture_lookup(suite.at.picture)
		open = tex != nil && suite_layers_fit(&suite.state.doc, tex)
	}
	if open do all = write(&suite.state.doc, suite.at.picture)
	if len(suite_layers) == 0 do return
	names := make([dynamic]string, context.temp_allocator)
	for &m in s.materials do for p in scene.material_pictures(&m) do append(&names, scene.picture_name(p.picture))
	for &m in s.meshes do append(&names, ..m.group_images[:])
	done := make(map[^texture.Texture]bool, context.temp_allocator)
	if open do done[texture.texture_lookup(suite.at.picture)] = true
	for name in names {
		tex := texture.texture_lookup(name)
		if tex == nil || !tex.painted || done[tex] do continue
		done[tex] = true
		if doc, ok := suite_find_layers(name, tex); ok {
			all &= write(&doc, name)
			texsuite.doc_destroy(&doc)
		}
	}
	return
}

// Add to library: the picture, and its layers beside it, as new files in the first library folder.
suite_to_library :: proc() -> (path: string, ok: bool, message: string) {
	root := library_first_folder()
	if root == "" do return "", false, "Choose a library folder first: Add > Library > Folders."
	if !os.is_dir(root) do return "", false, fmt.tprintf("The library folder %s is missing.", root)
	dir, _ := filepath.join({root, "Textures"}, context.temp_allocator)
	if err := os.make_directory_all(dir); err != nil && !os.is_dir(dir) do return "", false, fmt.tprintf("Could not make the folder %s.", dir)
	pic := suitewindow.finished_picture(suite.state)
	stem := library_file_name(pic.name)
	path = fmt.tprintf("%s/%s.png", dir, stem)
	for k := 2; os.exists(path); k += 1 do path = fmt.tprintf("%s/%s %d.png", dir, stem, k)
	png, made := texture.texture_png(&{width = pic.width, height = pic.height, pixels = pic.pixels})
	if !made || savefile.write(path, png) != nil do return "", false, fmt.tprintf("Could not save %s.", path)
	if suite_has_layers(&suite.state.doc) {
		if kept, _ := texsuite.save_doc(&suite.state.doc, strings.concatenate({path, SUITE_LAYERS_EXT}, context.temp_allocator)); !kept {
			return path, false, "The picture is in the library, but its layers could not be saved."
		}
	}
	if library.on do library_refresh()
	return path, true, ""
}

// ---------------------------------------------------------------------------
// The window's part of the main loop.

// One turn: its dialogs, its picture, what it asks for. `free` is false while a question in the main
// window waits for an answer: the scene is left alone. Returns whether the scene must be drawn again.
suite_frame :: proc(s: ^scene.Scene, h: ^scene.History, selected: scene.Node_ID, free: bool) -> (changed: bool) {
	if !suite.open do return
	st := suite.state
	suitewindow.set_selected(st, free && takes_look(scene.find_node(s, selected)))
	redraw := window_input_moves(suite.input, suite.last) || suite.look != ui.current_palette()
	suite.last, suite.look = suite.input, ui.current_palette()
	if suite.input.quit {
		suite_drop_dialog()
		_ = suitewindow.finished_picture(st)   // a large one may still be drawn: the object gets all of it
		if free do changed = suite_apply(s, h)
	}
	if suite_dialogs() do redraw = true
	if redraw do suite.settle = 3
	if suite.input.quit || suitewindow.is_asking(st) do suite_look_kept(s)   // what is on an object is not asked about
	// A preview that moves by itself needs no more than 30 or so pictures a second.
	if suite.settle > 0 || suitewindow.needs_redraw(st) && time.tick_since(suite.drawn) >= 25 * time.Millisecond {
		suite.settle = max(suite.settle - 1, 0)
		suite.drawn = time.tick_now()
		closed := suitewindow.frame(st, suite_input(suite.input), suite.fb, suitewindow.WINDOW_W, suitewindow.WINDOW_H, f32(time.duration_seconds(time.tick_since(suite.began))))
		if suite.win.window != nil {
			platform.present(&suite.win, suite.fb)
			platform.set_pointer(&suite.win, platform.choose_pointer({
				over_panel = st.ctx.over || st.modal != .None,
				over_text  = st.ctx.over_text || st.modal_ctx.over_text,
				dragging   = st.pan_drag,
			}))
		}
		if closed {
			if free do changed = suite_apply(s, h)
			suite_close(s, h)
			return true
		}
		if suite.quitting && !suitewindow.is_asking(st) do suite.quitting = false   // Cancel: OdinRay stays open too
	}
	if number := suitewindow.texture_number(st); number != suite.number {
		suite_stroke_end(s, h)
		suite_keep_layers(s, &suite.at, suitewindow.take_replaced(st))
		suite_place_destroy(&suite.at)
		suite.at, suite.next = suite.next, {}
		package_file_destroy(&suite.from)
		suite.from, suite.next_from = suite.next_from, {}
		suite.number, suite.version = number, suitewindow.picture_version(st)
	} else if (suite.next.on || suite.next_from.pack != "") && !suitewindow.picture_waiting(st) {
		package_file_destroy(&suite.next_from)
		suite_place_destroy(&suite.next)   // the question was answered with Cancel
	}
	if !free do return
	if suite_apply(s, h) do changed = true
	if !suite.input.held && suitewindow.picture_done(st) do suite_stroke_end(s, h)
	request, _ := suitewindow.take_picture_request(st)
	switch request {
	case .None:
	case .Use_On_Selected:
		if suite_use(s, h, selected) do changed = true
	case .Add_To_Library:
		path, ok, why := suite_to_library()
		suitewindow.show_message(st, fmt.tprintf("In the library: %s", path) if ok else why)
		changed = true
	case .Into_Package:
		pic := suitewindow.finished_picture(st)
		suitewindow.show_message(st, pakdin_put_picture(pic.pixels, pic.width, pic.height, pic.name, &suite.from))
		changed = true
	}
	return
}

// Whether anything happened in the window since its last turn.
window_input_moves :: proc(now, last: platform.Input) -> bool {
	quiet := platform.Input{mouse_x = last.mouse_x, mouse_y = last.mouse_y, held = last.held, other_held = last.other_held, shift = last.shift, ctrl = last.ctrl}
	return now != quiet
}

@(private = "file")
suite_input :: proc(raw: platform.Input) -> suitewindow.Input {
	return {
		mouse_x = raw.mouse_x, mouse_y = raw.mouse_y,
		pressed = raw.pressed, released = raw.released, held = raw.held,
		drag_x = raw.drag_x, drag_y = raw.drag_y, wheel = raw.wheel,
		other_pressed = raw.other_pressed, other_released = raw.other_released, other_held = raw.other_held,
		undo = raw.undo, redo = raw.redo,
		open = raw.open_scene, save = raw.save_scene, save_as = raw.save_scene_as,
		quit = raw.quit, leave = raw.leave, shift = raw.shift, ctrl = raw.ctrl,
		text = raw.text, text_len = raw.text_len,
		backspace = raw.backspace, enter = raw.enter, escape = raw.escape,
	}
}

// Start the file dialog the suite asks for, and hand it the answer.
@(private = "file")
suite_dialogs :: proc() -> (redraw: bool) {
	st, win := suite.state, &suite.win
	if kind, name, serial := suitewindow.dialog_request(st); kind != .None && suitewindow.dialog_request_ack(st, serial) {
		file := strings.clone_to_cstring(name, context.temp_allocator)
		started := false
		palettes := []string{"gpl", "pal", "hex", "txt"}
		switch kind {
		case .None:
		case .Open_Document: started = platform.request_open_file("Open texture", {"texlab"}, win)
		case .Save_Document: started = platform.request_save_file("Save texture", file, {"texlab"}, win)
		case .Load_Palette:  started = platform.request_open_file("Load palette", palettes, win)
		case .Save_Palette:  started = platform.request_save_file("Save palette", file, palettes, win)
		case .Export_Folder: started = platform.request_folder("Choose export folder", win)
		case .Add_Pictures:  started = platform.request_open_files("Add pictures", {"texlab", "png", "tga"}, win)
		case .Open_Atlas:    started = platform.request_open_file("Open atlas", {"texatlas"}, win)
		case .Save_Atlas:    started = platform.request_save_file("Save atlas", file, {"texatlas"}, win)
		case .Atlas_Export_Folder: started = platform.request_folder("Choose atlas export folder", win)
		case .Open_Shader:   started = platform.request_open_file("Open shader", {"shader"}, win)
		case .Save_Shader:   started = platform.request_save_file("Save shader", file, {"shader"}, win)
		}
		suite.sent = kind if started else .None
		if !started do suitewindow.dialog_result_many(st, kind, nil, true, "could not open the file dialog")
		redraw = true
	}
	_, paths, cancelled, ready, left_out := platform.poll_dialog_results(win)
	if !ready do return
	if suite.sent != .None do suitewindow.dialog_result_many(st, suite.sent, paths, cancelled, platform.dialog_failure(win), left_out)
	suite.sent = .None
	return true
}

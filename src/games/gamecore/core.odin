// SPDX-License-Identifier: GPL-2.0-or-later
// What odinray asks of a game: is this its folder, what pictures and models are in its files, and
// read one of them. Each game fills in a Core; src/games lists them, and the window knows no game.
package gamecore

import "src:scene"

Kind :: enum { Picture, Model }

// One thing in a game's files. path says where, from the game's own folder, with / between names;
// what follows a # is inside that file ("maps/start.bsp#wall1"). It is what a saved scene keeps.
Asset :: struct {
	path: string,
	kind: Kind,
}

// A file the list of a game's things comes from, as the disk has it.
Source :: struct {
	path:       string,
	size, time: i64,
}

// Called for each thing listed; the path is only good during the call.
Found :: proc(user: rawptr, a: Asset)

Core :: struct {
	code, name: string,   // "q3", "Quake III Arena"; the code is in saved scenes and never changes
	model_units: f32,     // how many of its models' units make one of odinray's
	mark:    string,      // a file every copy of the game has, and its folder: "id1/pak0.pak"
	// Look into the game's folder. nil and a plain reason when it is not this game's.
	open:    proc(folder: string) -> (files: rawptr, why: string),
	close:   proc(files: rawptr),
	// List what one more archive or package holds: call it with 0, 1, 2... until it says done.
	list:    proc(files: rawptr, step: int, found: Found, user: rawptr) -> (done: bool),
	// The files that list reads or names, without opening them (temp memory); none when this isn't
	// the game's folder. list_by_source: step n lists the n-th of them, and that one alone.
	sources: proc(folder: string) -> []Source,
	list_by_source: bool,
	// A picture as RGBA, top row first; the caller owns rgba. max_side: a smaller size will do when
	// the game has one stored (0: the full size). full_w and full_h are the picture's own size.
	picture: proc(files: rawptr, path: string, max_side: int) -> (w, h, full_w, full_h: int, rgba: []u8, ok: bool),
	// A model, its pictures named by ref (see src/games); the caller owns it. nil: the game has none
	// that can be read. why is temp memory.
	model:   proc(files: rawptr, path: string, ref: proc(code, path: string) -> string) -> (m: scene.Mesh, ok: bool, why: string),
	// What a level of this game writes to use the picture where it is, "" when it can't (temp
	// memory). nil: its levels hold copies of their textures.
	level_name: proc(files: rawptr, path: string) -> string,
	// The model a pickup's class shows (temp memory), and how many times its size the game draws it; ""
	// when the files don't say. nil: src/games/item_models.odin lists this game's.
	item:    proc(files: rawptr, class: string) -> (path: string, size: scene.Vec3),
}

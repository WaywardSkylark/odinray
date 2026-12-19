// SPDX-License-Identifier: GPL-2.0-or-later
// Named moves on the key timeline: a mark says "the Walk move starts at this frame". A move runs
// until the next mark; the last one runs to the end of the play-through. Game exports (a Quake III player) pick
// their sequences from these names.
package scene

import "core:slice"

Player_Move :: enum u8 { Stand, Walk, Run, Back, Crouch, Crouch_Walk, Swim, Jump, Land, Turn, Attack, Gesture, Drop, Raise, Death }

// Words for the button, and single words for the scene file.
PLAYER_MOVE_NAMES := [Player_Move]string {
	.Stand = "Stand", .Walk = "Walk", .Run = "Run", .Back = "Back", .Crouch = "Crouch",
	.Crouch_Walk = "Crouch walk", .Swim = "Swim", .Jump = "Jump", .Land = "Land", .Turn = "Turn",
	.Attack = "Attack", .Gesture = "Gesture", .Drop = "Drop", .Raise = "Raise", .Death = "Death",
}
PLAYER_MOVE_WORDS := [Player_Move]string {
	.Stand = "stand", .Walk = "walk", .Run = "run", .Back = "back", .Crouch = "crouch",
	.Crouch_Walk = "crouch_walk", .Swim = "swim", .Jump = "jump", .Land = "land", .Turn = "turn",
	.Attack = "attack", .Gesture = "gesture", .Drop = "drop", .Raise = "raise", .Death = "death",
}

Move_Mark :: struct {
	frame: int,
	move:  Player_Move,
}

// The mark at `frame` exactly, or -1.
mesh_move_mark_at :: proc(m: Mesh, frame: int) -> int {
	for mk, i in m.moves do if mk.frame == frame do return i
	return -1
}

// The move that the frame is part of (the last mark at or before it); ok false before any mark.
mesh_move_of :: proc(m: Mesh, frame: int) -> (move: Player_Move, ok: bool) {
	best := -1
	for mk, i in m.moves do if mk.frame <= frame && (best < 0 || mk.frame > m.moves[best].frame) do best = i
	if best < 0 do return {}, false
	return m.moves[best].move, true
}

// The frames of a move's first mark: from the mark to the frame before the next mark, or to the
// end of the play-through for the last mark (at least one frame). ok false when the move is not marked.
mesh_move_range :: proc(m: Mesh, move: Player_Move) -> (first, count: int, ok: bool) {
	at := -1
	for mk, i in m.moves do if mk.move == move && (at < 0 || mk.frame < m.moves[at].frame) do at = i
	if at < 0 do return 0, 0, false
	first = m.moves[at].frame
	end := max(mesh_anim_frames(m), first + 1)
	for mk in m.moves do if mk.frame > first do end = min(end, mk.frame)
	return first, end - first, true
}

// The Move button: mark `frame` with the next name (Stand after none, none after Death). One undo step.
mesh_cycle_move :: proc(s: ^Scene, h: ^History, id: Mesh_ID, frame: int) -> bool {
	m := find_mesh(s, id)
	if m == nil || frame < 0 do return false
	before := mesh_edit_begin(s, id)
	if i := mesh_move_mark_at(m^, frame); i < 0 {
		append(&m.moves, Move_Mark{frame = frame, move = .Stand})
	} else if m.moves[i].move == max(Player_Move) {
		ordered_remove(&m.moves, i)
	} else {
		m.moves[i].move = Player_Move(int(m.moves[i].move) + 1)
	}
	slice.sort_by(m.moves[:], proc(a, b: Move_Mark) -> bool { return a.frame < b.frame })
	m.version += 1
	mesh_edit_commit(s, h, id, before)
	return true
}

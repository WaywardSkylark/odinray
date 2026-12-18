// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for Game!'s flow: a press starts a compile, Cancel stops it, a finished compile
// shows the snapshot, a changed scene makes it stale (and goes back), and Back returns to the
// scene. Pure state only: no compiler, thread or window.
package tests

import "core:strings"
import "core:testing"
import app "src:."
import "src:panellayout"
import "src:ui"

@(test)
game_view_start_done_back_and_show_again :: proc(t: ^testing.T) {
	g: app.Game_View
	k := app.Game_Key{scene_number = 1, serial = 4, at = 4}
	testing.expect(t, app.game_view_press(&g, k), "the first press compiles")
	testing.expect(t, g.state == .Compiling, "compiling after the press")
	testing.expect(t, !app.game_view_press(&g, k) && g.canceling, "a press while compiling cancels, it never starts a second compile")
	g = {}
	_ = app.game_view_press(&g, k)
	app.game_view_finish(&g, true, "", k)
	testing.expect(t, g.state == .Showing && g.has_snap, "a finished compile shows the snapshot")
	buf: [256]u8
	testing.expect(t, strings.has_prefix(app.game_view_text(&g, k, "", buf[:]), "As the game lights it."), "the helper says what is shown")
	testing.expect(t, !app.game_view_press(&g, k) && g.state == .Off, "the press while showing is Back")
	testing.expect(t, !app.game_view_press(&g, k) && g.state == .Showing, "an unchanged scene shows the snapshot again without compiling")
	app.game_view_back(&g)
	testing.expect(t, g.state == .Off, "Back returns to the scene")
	app.game_view_back(&g)
	testing.expect(t, g.state == .Off, "Back when off changes nothing")
}

@(test)
game_view_cancel_and_failure :: proc(t: ^testing.T) {
	g: app.Game_View
	k := app.Game_Key{scene_number = 1, serial = 2, at = 2}
	_ = app.game_view_press(&g, k)
	app.game_view_cancel(&g)
	buf: [256]u8
	testing.expect(t, app.game_view_text(&g, k, "Compiling: qbsp 1 of 3", buf[:]) == "Game!: canceling...", "the helper says it is stopping")
	testing.expect(t, g.state == .Compiling, "a cancel waits for the compile to stop")
	app.game_view_finish(&g, true, "", k)
	testing.expect(t, g.state == .Off && !g.has_snap, "a canceled compile shows nothing, even if it finished")

	_ = app.game_view_press(&g, k)
	testing.expect(t, strings.contains(app.game_view_text(&g, k, "Compiling: vis 2 of 3", buf[:]), "vis 2 of 3"), "the helper shows the compile's progress")
	app.game_view_finish(&g, false, "qbsp not found in tools/bin", k)
	testing.expect(t, g.state == .Off && !g.has_snap, "a failed compile shows nothing")
	testing.expect(t, app.game_view_error(&g) == "qbsp not found in tools/bin", "the compiler's words are kept for the helper")
	testing.expect(t, app.game_view_press(&g, k) && app.game_view_error(&g) == "", "the next press compiles again and clears the error")
}

@(test)
game_view_stale_after_a_change :: proc(t: ^testing.T) {
	g: app.Game_View
	k := app.Game_Key{scene_number = 1, serial = 3, at = 3}
	_ = app.game_view_press(&g, k)
	// an edit while compiling: the snapshot still shows, marked as older than the scene
	edited := app.Game_Key{scene_number = 1, serial = 4, at = 4}
	app.game_view_finish(&g, true, "", edited)
	testing.expect(t, g.state == .Showing && app.game_view_stale(&g, edited), "a snapshot from before an edit shows, stale")
	buf: [256]u8
	testing.expect(t, strings.contains(app.game_view_text(&g, edited, "", buf[:]), "before your last change"), "the helper says it is older")
	app.game_view_scene_changed(&g, edited)
	testing.expect(t, g.state == .Showing, "no change since it went on screen: it stays")
	// a change while it shows (an undo, say): back to the scene, and Game! compiles again
	undone := app.Game_Key{scene_number = 1, serial = 4, at = 3}
	app.game_view_scene_changed(&g, undone)
	testing.expect(t, g.state == .Off, "a change while showing goes back to the scene")
	testing.expect(t, app.game_view_press(&g, undone), "a stale snapshot compiles again")
	app.game_view_finish(&g, true, "", undone)
	testing.expect(t, !app.game_view_stale(&g, undone), "the new snapshot matches")
	// another scene with the same history position is still another scene
	opened := app.Game_Key{scene_number = 2, serial = 4, at = 3}
	testing.expect(t, app.game_view_stale(&g, opened), "New or Open makes the snapshot stale")
}

@(test)
game_button_sits_left_of_render :: proc(t: ^testing.T) {
	for w in ([2]int{panellayout.MIN_W, 1536}) {
		game_x, render_x := panellayout.top_game_x(w), panellayout.top_render_x(w)
		testing.expect(t, game_x + panellayout.TOP_GAME_W + ui.SHADOW <= render_x, "Game! clears Render!")
		testing.expect(t, panellayout.TOP_REDO_X + panellayout.TOP_REDO_W + ui.SHADOW <= game_x, "Redo clears Game!")
		testing.expect(t, ui.text_width("Cancel") + 6 <= panellayout.TOP_GAME_W, "the longest label fits")
	}
}

// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:sync"
import "core:testing"
import app "src:."
import "src:ui"
import "src:panellayout"

@(test)
feedback_names_and_pages :: proc(t: ^testing.T) {
	testing.expect_value(t, app.shelf_label("Fold Back 17", 9*ui.GLYPH_W), "Fol... 17")
	testing.expect_value(t, app.shelf_label("Ball", 4*ui.GLYPH_W), "Ball")
	testing.expect_value(t, app.shelf_label("Föld Back 17", 9*ui.GLYPH_W), "Föl... 17")
	testing.expect_value(t, app.message_page("abc/édefgh", 5, 0), "abc/é")
	testing.expect_value(t, app.message_page("abc/édefgh", 5, 1), "defgh")
	f: app.Feedback
	for i in 0..<10 do app.remember_message(&f,fmt.tprintf("path-%d",i))
	testing.expect_value(t,f.count,8)
	testing.expect_value(t,string(f.log[0].buf[:f.log[0].n]),"path-9")
	testing.expect_value(t,string(f.log[7].buf[:f.log[7].n]),"path-2")
}

@(test)
feedback_tip_stays_out_of_view :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	old, tray := app.feedback, app.tray_open
	defer { app.feedback, app.tray_open = old, tray }
	app.feedback = {}
	msg := app.game_failure("missing map tools")
	testing.expect_value(t,msg,app.GAME_FAILED)
	testing.expect_value(t,string(app.feedback.log[0].buf[:app.feedback.log[0].n]),"Game! failed. missing map tools")
	for h in ([2]int{360,450}) {
		for open in ([2]bool{true,false}) {
			app.tray_open = open
			fb := make([]u32,640*h)
			defer delete(fb)
			c := ui.Context{framebuffer=fb,w=640,h=h,pointer={x=42,y=40}}
			for i in 0..<2 {
				c.time = f32(i)
				ui.tooltip(&c,40,40,20,20,"A long hint that would otherwise overlap the view",beside=204)
				app.panel_overlays(&c)
			}
			top := panellayout.tray_top(h,open)
			above,below := false,false
			for pixel,i in fb {
				if pixel == 0 do continue
				if i < top*640 do above=true
				else do below=true
			}
			testing.expect(t,!above && below,"only the reserved helper changes")
			testing.expect(t,c.overlay.tip_active,"a stationary pointer needs no further redraw")
		}
	}
}

@(test)
feedback_log_pages_and_closes :: proc(t: ^testing.T) {
	f: app.Feedback
	app.remember_message(&f, "Previous")
	app.remember_message(&f, "A very long message that keeps the compiler output past the end of a narrow strip, including the last file name at the very end.")
	f.open = true
	fb := make([]u32,640*360)
	defer delete(fb)
	c := ui.Context{framebuffer=fb,w=640,h=360}
	click :: proc(c: ^ui.Context, f: ^app.Feedback, x: int) {
		c.pointer = {x=x,y=342,down=true,pressed=true}
		app.draw_log(c,f,316)
		c.pointer = {x=x,y=342,released=true}
		app.draw_log(c,f,316)
	}
	click(&c,&f,422)
	testing.expect_value(t,f.page,1)
	click(&c,&f,230)
	testing.expect_value(t,f.page,0)
	testing.expect_value(t,f.index,1)
	click(&c,&f,297)
	testing.expect_value(t,f.index,0)
	click(&c,&f,560)
	testing.expect(t,!f.open && c.labels_cut==0,"Done closes the log and the buttons fit")
}

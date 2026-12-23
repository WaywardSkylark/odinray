// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:sync"
import "core:testing"
import app "src:."
import "src:scene"
import "src:ui"

@(test)
quick_access_obeys_menu_and_routes :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	old, page, help, scroll := app.view_options, app.settings_page, app.show_help, app.help_scroll
	defer {
		app.view_options, app.settings_page, app.show_help, app.help_scroll = old, page, help, scroll
	}
	app.settings_page, app.show_help, app.view_options = {}, false, {}
	fb := make([]u32,640*360)
	defer delete(fb)
	c := ui.Context{framebuffer=fb,w=640,h=360}
	s: scene.Scene
	defer scene.destroy(&s)
	press :: proc(c: ^ui.Context,s: ^scene.Scene,x,y:int) {
		for i in 0..<2 {
			c.pointer = {x=x,y=y,down=i==0,pressed=i==0,released=i==1}
			app.quick_access(c,s,0,20,180,80)
		}
	}
	c.open_id = 123
	press(&c,&s,40,223)
	testing.expect(t,!app.settings_page.open,"an open menu owns the click")
	c.open_id = 0
	press(&c,&s,40,223)
	testing.expect(t,app.settings_page.open,"Settings uses the shared page")
	app.settings_page.open = false
	press(&c,&s,80,206)
	testing.expect(t,app.show_help,"Help opens the existing keys panel")
	c.pending_id,c.pending_choice = app.ID_VIEW_MENU,1
	app.quick_access(&c,&s,0,20,180,80)
	testing.expect(t,app.view_options.snap,"the View menu can latch snap")
	c.pending_id,c.pending_choice = app.ID_VIEW_MENU,6
	app.quick_access(&c,&s,0,20,180,80)
	testing.expect(t,app.view_options == {},"Reset releases the latches")
}

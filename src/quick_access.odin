// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "src:ui"
import "src:scene"

ID_ACTIONS :: 960
ID_VIEW_BUTTON :: 961
ID_VIEW_MENU :: 962
ID_SETTINGS_BUTTON :: 963
ID_HELP_BUTTON :: 964
ID_HELP_CLOSE :: 965
QUICK_H :: 56

View_Options :: struct {
	snap, add: bool,
	axis: int,
}
view_options: View_Options

// Use the same handlers as the shelf menu, File > Settings, and the Keys button.
quick_access :: proc(c: ^ui.Context, s: ^scene.Scene, selected: scene.Node_ID, x,y,w: int) {
	if ui.block_button(c, ID_ACTIONS, {x,y,w,16}, "Actions...") {
		thing_menu_open(c,selected,selected)
		thing_menu_x, thing_menu_y = x,y
	}
	ui.tooltip(c,x,y,w,16,"Rename, copy, group or delete the selected things")
	face := ui.COLORS.accent if view_options != {} else ui.COLORS.button
	if ui.block_button(c, ID_VIEW_BUTTON, {x,y+18,w/2-1,16}, "View", face) do ui.menu_open(c,ID_VIEW_MENU)
	ui.tooltip(c,x,y+18,w/2-1,16,"Focus, snap, add to the selection or lock an edit axis")
	if ui.block_button(c, ID_HELP_BUTTON, {x+w/2+1,y+18,w/2-1,16}, "Help") {
		show_help = !show_help
		help_scroll = 0
	}
	if ui.block_button(c, ID_SETTINGS_BUTTON, {x,y+36,w,16}, "Settings") do settings_open()

	names := [?]string{"Look at it","Snap moves","Add to selection","Edit along X","Edit along Y","Edit along Z","Reset controls"}
	state := [len(names)]string{}
	if view_options.snap do state[1] = "On"
	if view_options.add do state[2] = "On"
	if view_options.axis > 0 do state[2+view_options.axis] = "On"
	switch ui.menu(c,ID_VIEW_MENU,x,y+18,names[:],state[:],nil) {
	case 0: request_focus(s,selected,c.w,c.h)
	case 1: view_options.snap = !view_options.snap
	case 2: view_options.add = !view_options.add
	case 3: view_options.axis = 0 if view_options.axis == 1 else 1
	case 4: view_options.axis = 0 if view_options.axis == 2 else 2
	case 5: view_options.axis = 0 if view_options.axis == 3 else 3
	case 6: view_options = {}
	}
}

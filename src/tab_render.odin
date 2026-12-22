// SPDX-License-Identifier: GPL-2.0-or-later
// The Render tab: how the raytraced picture is made. Its controls come with the Render drawer.
package main

import "src:scene"
import "src:ui"

render_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	return selected
}

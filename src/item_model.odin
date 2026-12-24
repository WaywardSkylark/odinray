// SPDX-License-Identifier: GPL-2.0-or-later
// Adding a game item as the pickup, as the model the game shows for it, or as both. The model stays in
// the game's files, as one from the Library does: the scene keeps only its name.
package main

import "core:fmt"
import "core:strings"
import "src:games"
import "src:games/quake"
import "src:maths"
import "src:scene"

Item_As :: enum { Pickup, Model, Both }
ITEM_AS_NAMES := [Item_As]string{.Pickup = "Pickup", .Model = "Model", .Both = "Both"}
ITEM_HEIGHT :: f32(0.5)   // a pickup's middle over the floor it stands on

// Add an item whose pickup sits at `at`: one undo step. When its model can't be had, the pickup is added
// and `why` (temp memory) says so. With both, they are one group, and the model is left out of exported
// levels: the game draws its own.
add_item_as :: proc(s: ^scene.Scene, h: ^scene.History, game: int, item: Game_Item, at: maths.Vec3, as: Item_As) -> (id: scene.Node_ID, why: string) {
	if as == .Pickup do return add_game_item(s, h, item.kind, at, item.name), ""
	from: scene.Scene
	defer scene.destroy(&from)
	why = item_model_load(&from, game, item)
	if why != "" do return add_game_item(s, h, item.kind, at, item.name), why
	step := h.at
	pickup := add_game_item(s, h, item.kind, at, item.name) if as == .Both else 0
	id = library_put(s, h, &from, item.name, at - {0, ITEM_HEIGHT, 0})
	if as == .Both {
		scene.set_game_surface(s, h, id, .Left_Out)
		id = scene.group_nodes(s, h, {pickup, id})
		n := scene.find_node(s, id)
		delete(n.name)
		n.name = strings.clone(item.name)
	}
	scene.one_action(h, step)
	return id, ""
}

@(private = "file")
item_model_load :: proc(s: ^scene.Scene, game: int, item: Game_Item) -> (why: string) {
	code := game_code_for_index(game)
	table := quake.item_table_for_game(item_game_for_index(game))
	name := games.item_model(code, table[item.kind] if table != nil else "")
	defer delete(name)
	if name == "" do return fmt.tprintf("odinray knows no %s model for it", game_display_name(code))
	node, wrong := import_model(s, nil, name)
	if node == 0 do return wrong if wrong != "" else "its model can't be read"
	n := scene.find_node(s, node)
	delete(n.name)
	n.name = strings.clone(item.name)
	return ""
}

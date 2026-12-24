// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

Layer_Kind :: enum {
	Flat,
	Noise,
	Bricks,
	Tiles,
	Grime,
	Edge_Wear,
	Corrosion,
	Details,
	Paint,
}

Details_Kind :: enum {
	Rivets,
	Scratches,
	Cracks,
	Panel_Lines,
}

Blend_Mode :: enum {
	Normal,
	Multiply,
	Screen,
	Overlay,
	Add,
}

MIN_TEXTURE_SIZE :: 1
MAX_TEXTURE_SIZE :: 1024
DEFAULT_TEXTURE_SIZE :: 64
MAX_LAYERS :: 16
MAX_PALETTE :: 256
HISTORY_LIMIT :: 32

Colour :: [3]f32

Layer :: struct {
	kind:        Layer_Kind,
	on:          bool,
	strength:    f32,
	blend:       Blend_Mode,
	color_a:     Colour,
	color_b:     Colour,
	scale:       f32,
	detail:      f32,
	cells_x:     int,
	cells_y:     int,
	mortar:      f32,
	variation:   f32,
	seed_offset: u32,
	pixels:      []u8,
	corrosion_amount:    f32,
	corrosion_size:      f32,
	corrosion_roughness: f32,
	corrosion_streaks:   f32,
	detail_kind:         Details_Kind,
	detail_size:         f32,
	detail_spacing:      f32,
	detail_count:        int,
	detail_depth:        f32,
}

Document :: struct {
	width:       int,
	height:      int,
	seed:        u64,
	layers:      [dynamic]Layer,
	palette:     [dynamic][3]u8,
	use_palette: bool,
	see_through: bool, // the picture starts empty, not black, and keeps its alpha
}

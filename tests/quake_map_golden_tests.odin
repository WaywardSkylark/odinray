// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:games/quake"
import "src:levels"
import "src:scene"
import "src:scenefile"

// Pinned output captured from the Quake 1 map exporter before sharing the map builder with
// Quake II.  The small scene has two boxes, a sun, a lamp light and a turned player start.
@(private)
Q1_GOLDEN_SCENE :: `odinray scene 1
camera target 0 1 0 yaw 0.5 pitch 0.35 distance 8 fov 45
sky top 0.3 0.5 0.9 horizon 0.8 0.87 0.95
light sun dir 0 1 0 color 1 0.5 0
material color 0.5 0.4 0.3 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
material color 1 0.8 0.5 roughness 0.5 metal 0 ior 0 transmission 0 emission 130.9 65.45 0
node "Floor" box size 2 1 2
  position 0 -0.5 0
  material 0
node "Lamp" box size 0.4 0.4 0.4
  position 1 1.5 0
  material 1
node "Start" player_start
  position 0 0.75 0
  rotation 0 0.70710678 0 0.70710678
  material 0
`

@(private)
Q1_GOLDEN_MAP :: `// Written by odinray; export replaces this file.
{
"classname" "worldspawn"
"wad" "golden.wad"
"_generator" "odinray"
"_sunlight" "200"
"_sunlight_mangle" "0 -90 0"
"_sunlight_color" "255 128 0"
{
( 0 32 -16 ) ( 32 32 -16 ) ( 0 32 16 ) mat0 0 0 0 1 1
( 0 -32 -16 ) ( -32 -32 -16 ) ( 0 -32 16 ) mat0 0 0 0 1 1
( 0 0 -32 ) ( 0 -32 -32 ) ( 32 0 -32 ) mat0 0 0 0 1 1
( 0 0 0 ) ( 0 32 0 ) ( 32 0 0 ) mat0 0 0 0 1 1
( -32 0 -16 ) ( -32 32 -16 ) ( -32 0 16 ) mat0 0 0 0 1 1
( 32 0 -16 ) ( 32 -32 -16 ) ( 32 0 16 ) mat0 0 0 0 1 1
}
{
( 32 6.4 48 ) ( 64 6.4 48 ) ( 32 6.4 80 ) mat1 0 0 0 1 1
( 32 -6.4 48 ) ( 0 -6.4 48 ) ( 32 -6.4 80 ) mat1 0 0 0 1 1
( 32 0 41.6 ) ( 32 -32 41.6 ) ( 64 0 41.6 ) mat1 0 0 0 1 1
( 32 0 54.4 ) ( 32 32 54.4 ) ( 64 0 54.4 ) mat1 0 0 0 1 1
( 25.6 0 48 ) ( 25.6 32 48 ) ( 25.6 0 80 ) mat1 0 0 0 1 1
( 38.4 0 48 ) ( 38.4 -32 48 ) ( 38.4 0 80 ) mat1 0 0 0 1 1
}
{
( 103 0 -80 ) ( 103 -32 -80 ) ( 103 0 -48 ) sky 0 0 0 1 1
( -96 0 -80 ) ( -96 32 -80 ) ( -96 0 -48 ) sky 0 0 0 1 1
( 3.5 96 -80 ) ( 35.5 96 -80 ) ( 3.5 96 -48 ) sky 0 0 0 1 1
( 3.5 -96 -80 ) ( -28.5 -96 -80 ) ( 3.5 -96 -48 ) sky 0 0 0 1 1
( 3.5 0 -64 ) ( 3.5 32 -64 ) ( 35.5 0 -64 ) sky 0 0 0 1 1
( 3.5 0 -96 ) ( 3.5 -32 -96 ) ( 35.5 0 -96 ) sky 0 0 0 1 1
}
{
( 103 0 199 ) ( 103 -32 199 ) ( 103 0 231 ) sky 0 0 0 1 1
( -96 0 199 ) ( -96 32 199 ) ( -96 0 231 ) sky 0 0 0 1 1
( 3.5 96 199 ) ( 35.5 96 199 ) ( 3.5 96 231 ) sky 0 0 0 1 1
( 3.5 -96 199 ) ( -28.5 -96 199 ) ( 3.5 -96 231 ) sky 0 0 0 1 1
( 3.5 0 215 ) ( 3.5 32 215 ) ( 35.5 0 215 ) sky 0 0 0 1 1
( 3.5 0 183 ) ( 3.5 -32 183 ) ( 35.5 0 183 ) sky 0 0 0 1 1
}
{
( -64 0 59.5 ) ( -64 -32 59.5 ) ( -64 0 91.5 ) sky 0 0 0 1 1
( -96 0 59.5 ) ( -96 32 59.5 ) ( -96 0 91.5 ) sky 0 0 0 1 1
( -80 96 59.5 ) ( -48 96 59.5 ) ( -80 96 91.5 ) sky 0 0 0 1 1
( -80 -96 59.5 ) ( -112 -96 59.5 ) ( -80 -96 91.5 ) sky 0 0 0 1 1
( -80 0 183 ) ( -80 32 183 ) ( -48 0 183 ) sky 0 0 0 1 1
( -80 0 -64 ) ( -80 -32 -64 ) ( -48 0 -64 ) sky 0 0 0 1 1
}
{
( 103 0 59.5 ) ( 103 -32 59.5 ) ( 103 0 91.5 ) sky 0 0 0 1 1
( 71 0 59.5 ) ( 71 32 59.5 ) ( 71 0 91.5 ) sky 0 0 0 1 1
( 87 96 59.5 ) ( 119 96 59.5 ) ( 87 96 91.5 ) sky 0 0 0 1 1
( 87 -96 59.5 ) ( 55 -96 59.5 ) ( 87 -96 91.5 ) sky 0 0 0 1 1
( 87 0 183 ) ( 87 32 183 ) ( 119 0 183 ) sky 0 0 0 1 1
( 87 0 -64 ) ( 87 -32 -64 ) ( 119 0 -64 ) sky 0 0 0 1 1
}
{
( 71 -80 59.5 ) ( 71 -112 59.5 ) ( 71 -80 91.5 ) sky 0 0 0 1 1
( -64 -80 59.5 ) ( -64 -48 59.5 ) ( -64 -80 91.5 ) sky 0 0 0 1 1
( 3.5 -64 59.5 ) ( 35.5 -64 59.5 ) ( 3.5 -64 91.5 ) sky 0 0 0 1 1
( 3.5 -96 59.5 ) ( -28.5 -96 59.5 ) ( 3.5 -96 91.5 ) sky 0 0 0 1 1
( 3.5 -80 183 ) ( 3.5 -48 183 ) ( 35.5 -80 183 ) sky 0 0 0 1 1
( 3.5 -80 -64 ) ( 3.5 -112 -64 ) ( 35.5 -80 -64 ) sky 0 0 0 1 1
}
{
( 71 80 59.5 ) ( 71 48 59.5 ) ( 71 80 91.5 ) sky 0 0 0 1 1
( -64 80 59.5 ) ( -64 112 59.5 ) ( -64 80 91.5 ) sky 0 0 0 1 1
( 3.5 96 59.5 ) ( 35.5 96 59.5 ) ( 3.5 96 91.5 ) sky 0 0 0 1 1
( 3.5 64 59.5 ) ( -28.5 64 59.5 ) ( 3.5 64 91.5 ) sky 0 0 0 1 1
( 3.5 80 183 ) ( 3.5 112 183 ) ( 35.5 80 183 ) sky 0 0 0 1 1
( 3.5 80 -64 ) ( 3.5 48 -64 ) ( 35.5 80 -64 ) sky 0 0 0 1 1
}
}
{
"classname" "info_player_start"
"origin" "0 0 24"
"angle" "90.00001"
}
{
"classname" "light"
"origin" "32 0 38.4"
"light" "348"
"delay" "2"
"wait" "1.083"
"_color" "255 128 0"
}
`

@(test)
quake1_map_text_is_pinned :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	ok, msg := scenefile.read(Q1_GOLDEN_SCENE, &s)
	testing.expectf(t, ok, "golden scene reads: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	res := quake.build_map(&lvl, "golden.wad")
	defer delete(res.text)
	testing.expectf(t, res.text == Q1_GOLDEN_MAP, "Quake 1 .map text differs from the pinned golden output")
}

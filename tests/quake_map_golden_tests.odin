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
Q1_GOLDEN_MAP :: `{
"classname" "worldspawn"
"wad" "golden.wad"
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
( 102.4 0 -80 ) ( 102.4 -32 -80 ) ( 102.4 0 -48 ) sky 0 0 0 1 1
( -96 0 -80 ) ( -96 32 -80 ) ( -96 0 -48 ) sky 0 0 0 1 1
( 3.2000008 96 -80 ) ( 35.2 96 -80 ) ( 3.2000008 96 -48 ) sky 0 0 0 1 1
( 3.2000008 -96 -80 ) ( -28.8 -96 -80 ) ( 3.2000008 -96 -48 ) sky 0 0 0 1 1
( 3.2000008 0 -64 ) ( 3.2000008 32 -64 ) ( 35.2 0 -64 ) sky 0 0 0 1 1
( 3.2000008 0 -96 ) ( 3.2000008 -32 -96 ) ( 35.2 0 -96 ) sky 0 0 0 1 1
}
{
( 102.4 0 102.4 ) ( 102.4 -32 102.4 ) ( 102.4 0 134.4 ) sky 0 0 0 1 1
( -96 0 102.4 ) ( -96 32 102.4 ) ( -96 0 134.4 ) sky 0 0 0 1 1
( 3.2000008 96 102.4 ) ( 35.2 96 102.4 ) ( 3.2000008 96 134.4 ) sky 0 0 0 1 1
( 3.2000008 -96 102.4 ) ( -28.8 -96 102.4 ) ( 3.2000008 -96 134.4 ) sky 0 0 0 1 1
( 3.2000008 0 118.4 ) ( 3.2000008 32 118.4 ) ( 35.2 0 118.4 ) sky 0 0 0 1 1
( 3.2000008 0 86.4 ) ( 3.2000008 -32 86.4 ) ( 35.2 0 86.4 ) sky 0 0 0 1 1
}
{
( -64 0 11.200001 ) ( -64 -32 11.200001 ) ( -64 0 43.2 ) sky 0 0 0 1 1
( -96 0 11.200001 ) ( -96 32 11.200001 ) ( -96 0 43.2 ) sky 0 0 0 1 1
( -80 96 11.200001 ) ( -48 96 11.200001 ) ( -80 96 43.2 ) sky 0 0 0 1 1
( -80 -96 11.200001 ) ( -112 -96 11.200001 ) ( -80 -96 43.2 ) sky 0 0 0 1 1
( -80 0 86.4 ) ( -80 32 86.4 ) ( -48 0 86.4 ) sky 0 0 0 1 1
( -80 0 -64 ) ( -80 -32 -64 ) ( -48 0 -64 ) sky 0 0 0 1 1
}
{
( 102.4 0 11.200001 ) ( 102.4 -32 11.200001 ) ( 102.4 0 43.2 ) sky 0 0 0 1 1
( 70.4 0 11.200001 ) ( 70.4 32 11.200001 ) ( 70.4 0 43.2 ) sky 0 0 0 1 1
( 86.4 96 11.200001 ) ( 118.4 96 11.200001 ) ( 86.4 96 43.2 ) sky 0 0 0 1 1
( 86.4 -96 11.200001 ) ( 54.4 -96 11.200001 ) ( 86.4 -96 43.2 ) sky 0 0 0 1 1
( 86.4 0 86.4 ) ( 86.4 32 86.4 ) ( 118.4 0 86.4 ) sky 0 0 0 1 1
( 86.4 0 -64 ) ( 86.4 -32 -64 ) ( 118.4 0 -64 ) sky 0 0 0 1 1
}
{
( 70.4 -80 11.200001 ) ( 70.4 -112 11.200001 ) ( 70.4 -80 43.2 ) sky 0 0 0 1 1
( -64 -80 11.200001 ) ( -64 -48 11.200001 ) ( -64 -80 43.2 ) sky 0 0 0 1 1
( 3.2000008 -64 11.200001 ) ( 35.2 -64 11.200001 ) ( 3.2000008 -64 43.2 ) sky 0 0 0 1 1
( 3.2000008 -96 11.200001 ) ( -28.8 -96 11.200001 ) ( 3.2000008 -96 43.2 ) sky 0 0 0 1 1
( 3.2000008 -80 86.4 ) ( 3.2000008 -48 86.4 ) ( 35.2 -80 86.4 ) sky 0 0 0 1 1
( 3.2000008 -80 -64 ) ( 3.2000008 -112 -64 ) ( 35.2 -80 -64 ) sky 0 0 0 1 1
}
{
( 70.4 80 11.200001 ) ( 70.4 48 11.200001 ) ( 70.4 80 43.2 ) sky 0 0 0 1 1
( -64 80 11.200001 ) ( -64 112 11.200001 ) ( -64 80 43.2 ) sky 0 0 0 1 1
( 3.2000008 96 11.200001 ) ( 35.2 96 11.200001 ) ( 3.2000008 96 43.2 ) sky 0 0 0 1 1
( 3.2000008 64 11.200001 ) ( -28.8 64 11.200001 ) ( 3.2000008 64 43.2 ) sky 0 0 0 1 1
( 3.2000008 80 86.4 ) ( 3.2000008 112 86.4 ) ( 35.2 80 86.4 ) sky 0 0 0 1 1
( 3.2000008 80 -64 ) ( 3.2000008 48 -64 ) ( 35.2 80 -64 ) sky 0 0 0 1 1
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
"light" "600"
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

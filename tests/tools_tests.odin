// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:os"
import "core:strings"
import "core:testing"

@(private)
TOOLS_Q1_MAP :: `// hand-written closed box room for q1
// Format: Quake
{
"classname" "worldspawn"
"wad" "room.wad"
"message" "odinray compiler test room"

{
( -144 -144 -16 ) ( -144 144 -16 ) ( -144 -144 0 ) roomtex 0 0 0 1 1
( 144 -144 -16 ) ( 144 -144 0 ) ( 144 144 -16 ) roomtex 0 0 0 1 1
( -144 -144 -16 ) ( -144 -144 0 ) ( 144 -144 -16 ) roomtex 0 0 0 1 1
( -144 144 -16 ) ( 144 144 -16 ) ( -144 144 0 ) roomtex 0 0 0 1 1
( -144 -144 -16 ) ( 144 -144 -16 ) ( -144 144 -16 ) roomtex 0 0 0 1 1
( -144 -144 0 ) ( -144 144 0 ) ( 144 -144 0 ) roomtex 0 0 0 1 1
}
{
( -144 -144 128 ) ( -144 144 128 ) ( -144 -144 144 ) roomtex 0 0 0 1 1
( 144 -144 128 ) ( 144 -144 144 ) ( 144 144 128 ) roomtex 0 0 0 1 1
( -144 -144 128 ) ( -144 -144 144 ) ( 144 -144 128 ) roomtex 0 0 0 1 1
( -144 144 128 ) ( 144 144 128 ) ( -144 144 144 ) roomtex 0 0 0 1 1
( -144 -144 128 ) ( 144 -144 128 ) ( -144 144 128 ) roomtex 0 0 0 1 1
( -144 -144 144 ) ( -144 144 144 ) ( 144 -144 144 ) roomtex 0 0 0 1 1
}
{
( -144 -144 0 ) ( -144 144 0 ) ( -144 -144 128 ) roomtex 0 0 0 1 1
( -128 -144 0 ) ( -128 -144 128 ) ( -128 144 0 ) roomtex 0 0 0 1 1
( -144 -144 0 ) ( -144 -144 128 ) ( -128 -144 0 ) roomtex 0 0 0 1 1
( -144 144 0 ) ( -128 144 0 ) ( -144 144 128 ) roomtex 0 0 0 1 1
( -144 -144 0 ) ( -128 -144 0 ) ( -144 144 0 ) roomtex 0 0 0 1 1
( -144 -144 128 ) ( -144 144 128 ) ( -128 -144 128 ) roomtex 0 0 0 1 1
}
{
( 128 -144 0 ) ( 128 144 0 ) ( 128 -144 128 ) roomtex 0 0 0 1 1
( 144 -144 0 ) ( 144 -144 128 ) ( 144 144 0 ) roomtex 0 0 0 1 1
( 128 -144 0 ) ( 128 -144 128 ) ( 144 -144 0 ) roomtex 0 0 0 1 1
( 128 144 0 ) ( 144 144 0 ) ( 128 144 128 ) roomtex 0 0 0 1 1
( 128 -144 0 ) ( 144 -144 0 ) ( 128 144 0 ) roomtex 0 0 0 1 1
( 128 -144 128 ) ( 128 144 128 ) ( 144 -144 128 ) roomtex 0 0 0 1 1
}
{
( -144 -144 0 ) ( -144 -128 0 ) ( -144 -144 128 ) roomtex 0 0 0 1 1
( 144 -144 0 ) ( 144 -144 128 ) ( 144 -128 0 ) roomtex 0 0 0 1 1
( -144 -144 0 ) ( -144 -144 128 ) ( 144 -144 0 ) roomtex 0 0 0 1 1
( -144 -128 0 ) ( 144 -128 0 ) ( -144 -128 128 ) roomtex 0 0 0 1 1
( -144 -144 0 ) ( 144 -144 0 ) ( -144 -128 0 ) roomtex 0 0 0 1 1
( -144 -144 128 ) ( -144 -128 128 ) ( 144 -144 128 ) roomtex 0 0 0 1 1
}
{
( -144 128 0 ) ( -144 144 0 ) ( -144 128 128 ) roomtex 0 0 0 1 1
( 144 128 0 ) ( 144 128 128 ) ( 144 144 0 ) roomtex 0 0 0 1 1
( -144 128 0 ) ( -144 128 128 ) ( 144 128 0 ) roomtex 0 0 0 1 1
( -144 144 0 ) ( 144 144 0 ) ( -144 144 128 ) roomtex 0 0 0 1 1
( -144 128 0 ) ( 144 128 0 ) ( -144 144 0 ) roomtex 0 0 0 1 1
( -144 128 128 ) ( -144 144 128 ) ( 144 128 128 ) roomtex 0 0 0 1 1
}
}
{
"classname" "info_player_start"
"origin" "0 0 24"
"angle" "90"
}
{
"classname" "light"
"origin" "0 0 96"
"light" "300"
}
`

@(private)
TOOLS_Q3_MAP :: `// hand-written closed box room for q3
// Format: Quake
{
"classname" "worldspawn"
"message" "odinray compiler test room"

{
( -144 -144 -16 ) ( -144 144 -16 ) ( -144 -144 0 ) test/floor 0 0 0 1 1
( 144 -144 -16 ) ( 144 -144 0 ) ( 144 144 -16 ) test/floor 0 0 0 1 1
( -144 -144 -16 ) ( -144 -144 0 ) ( 144 -144 -16 ) test/floor 0 0 0 1 1
( -144 144 -16 ) ( 144 144 -16 ) ( -144 144 0 ) test/floor 0 0 0 1 1
( -144 -144 -16 ) ( 144 -144 -16 ) ( -144 144 -16 ) test/floor 0 0 0 1 1
( -144 -144 0 ) ( -144 144 0 ) ( 144 -144 0 ) test/floor 0 0 0 1 1
}
{
( -144 -144 128 ) ( -144 144 128 ) ( -144 -144 144 ) test/floor 0 0 0 1 1
( 144 -144 128 ) ( 144 -144 144 ) ( 144 144 128 ) test/floor 0 0 0 1 1
( -144 -144 128 ) ( -144 -144 144 ) ( 144 -144 128 ) test/floor 0 0 0 1 1
( -144 144 128 ) ( 144 144 128 ) ( -144 144 144 ) test/floor 0 0 0 1 1
( -144 -144 128 ) ( 144 -144 128 ) ( -144 144 128 ) test/floor 0 0 0 1 1
( -144 -144 144 ) ( -144 144 144 ) ( 144 -144 144 ) test/floor 0 0 0 1 1
}
{
( -144 -144 0 ) ( -144 144 0 ) ( -144 -144 128 ) test/floor 0 0 0 1 1
( -128 -144 0 ) ( -128 -144 128 ) ( -128 144 0 ) test/floor 0 0 0 1 1
( -144 -144 0 ) ( -144 -144 128 ) ( -128 -144 0 ) test/floor 0 0 0 1 1
( -144 144 0 ) ( -128 144 0 ) ( -144 144 128 ) test/floor 0 0 0 1 1
( -144 -144 0 ) ( -128 -144 0 ) ( -144 144 0 ) test/floor 0 0 0 1 1
( -144 -144 128 ) ( -144 144 128 ) ( -128 -144 128 ) test/floor 0 0 0 1 1
}
{
( 128 -144 0 ) ( 128 144 0 ) ( 128 -144 128 ) test/floor 0 0 0 1 1
( 144 -144 0 ) ( 144 -144 128 ) ( 144 144 0 ) test/floor 0 0 0 1 1
( 128 -144 0 ) ( 128 -144 128 ) ( 144 -144 0 ) test/floor 0 0 0 1 1
( 128 144 0 ) ( 144 144 0 ) ( 128 144 128 ) test/floor 0 0 0 1 1
( 128 -144 0 ) ( 144 -144 0 ) ( 128 144 0 ) test/floor 0 0 0 1 1
( 128 -144 128 ) ( 128 144 128 ) ( 144 -144 128 ) test/floor 0 0 0 1 1
}
{
( -144 -144 0 ) ( -144 -128 0 ) ( -144 -144 128 ) test/floor 0 0 0 1 1
( 144 -144 0 ) ( 144 -144 128 ) ( 144 -128 0 ) test/floor 0 0 0 1 1
( -144 -144 0 ) ( -144 -144 128 ) ( 144 -144 0 ) test/floor 0 0 0 1 1
( -144 -128 0 ) ( 144 -128 0 ) ( -144 -128 128 ) test/floor 0 0 0 1 1
( -144 -144 0 ) ( 144 -144 0 ) ( -144 -128 0 ) test/floor 0 0 0 1 1
( -144 -144 128 ) ( -144 -128 128 ) ( 144 -144 128 ) test/floor 0 0 0 1 1
}
{
( -144 128 0 ) ( -144 144 0 ) ( -144 128 128 ) test/floor 0 0 0 1 1
( 144 128 0 ) ( 144 128 128 ) ( 144 144 0 ) test/floor 0 0 0 1 1
( -144 128 0 ) ( -144 128 128 ) ( 144 128 0 ) test/floor 0 0 0 1 1
( -144 144 0 ) ( 144 144 0 ) ( -144 144 128 ) test/floor 0 0 0 1 1
( -144 128 0 ) ( 144 128 0 ) ( -144 144 0 ) test/floor 0 0 0 1 1
( -144 128 128 ) ( -144 144 128 ) ( 144 128 128 ) test/floor 0 0 0 1 1
}
}
{
"classname" "info_player_deathmatch"
"origin" "0 0 24"
"angle" "90"
}
{
"classname" "light"
"origin" "0 0 96"
"light" "300"
}
`

@(private)
tools_le32 :: proc(b: []u8) -> u32 {
	return u32(b[0]) | u32(b[1]) << 8 | u32(b[2]) << 16 | u32(b[3]) << 24
}

@(private)
tools_append_u32 :: proc(buf: ^[dynamic]u8, v: u32) {
	append(buf, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))
}

@(private)
tools_make_wad :: proc() -> []u8 {
	// WAD2 with one 16x16 miptex, "roomtex", four mip levels; 424 bytes.
	buf := make([dynamic]u8, 0, 424, context.temp_allocator)
	append(&buf, u8('W'), u8('A'), u8('D'), u8('2'))
	tools_append_u32(&buf, 1)
	tools_append_u32(&buf, 392)
	name := "roomtex"
	for i in 0 ..< 16 {
		append(&buf, u8(name[i]) if i < len(name) else 0)
	}
	tools_append_u32(&buf, 16)
	tools_append_u32(&buf, 16)
	tools_append_u32(&buf, 40)
	tools_append_u32(&buf, 296)
	tools_append_u32(&buf, 360)
	tools_append_u32(&buf, 376)
	for level in 0 ..< 4 {
		size := 16 >> uint(level)
		for y in 0 ..< size {
			for x in 0 ..< size {
				append(&buf, u8(32 + (((x / 2 + y / 2) % 8) * 8)))
			}
		}
	}
	tools_append_u32(&buf, 12)
	tools_append_u32(&buf, 380)
	tools_append_u32(&buf, 380)
	append(&buf, 0x43, 0, 0, 0)
	for i in 0 ..< 16 {
		append(&buf, u8(name[i]) if i < len(name) else 0)
	}
	return buf[:]
}

@(private)
tools_run :: proc(t: ^testing.T, args: []string, dir: string) -> bool {
	desc := os.Process_Desc{working_dir = dir, command = args}
	state, out, errout, err := os.process_exec(desc, context.temp_allocator)
	if err != nil {
		testing.expectf(t, false, "could not run %s: %v", args[0], err)
		return false
	}
	if state.exit_code != 0 || !state.success {
		testing.expectf(t, false, "%s exited with %d\n%s\n%s", args[0], state.exit_code, string(out), string(errout))
		return false
	}
	return true
}

@(private)
tools_body_lump :: proc(data: []u8, off_pos, len_pos: int) -> (string, bool) {
	if len(data) < off_pos + 8 do return "", false
	off := int(tools_le32(data[off_pos:off_pos + 4]))
	n := int(tools_le32(data[len_pos:len_pos + 4]))
	if off < 0 || n < 0 || off + n > len(data) do return "", false
	return string(data[off:off + n]), true
}

@(test)
tools_compile_quake1_room :: proc(t: ^testing.T) {
	cwd, cwd_err := os.get_working_directory(context.temp_allocator)
	if cwd_err != nil do return
	bin_dir := strings.concatenate({cwd, "/tools/bin/"}, context.temp_allocator)
	if !os.exists(strings.concatenate({bin_dir, "qbsp"}, context.temp_allocator)) do return

	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-map-tools-q1"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)

	map_path := strings.concatenate({root, "/room.map"}, context.temp_allocator)
	wad_path := strings.concatenate({root, "/room.wad"}, context.temp_allocator)
	bsp_path := strings.concatenate({root, "/room.bsp"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(map_path, transmute([]u8)string(TOOLS_Q1_MAP)) == nil, "map file written")
	testing.expect(t, os.write_entire_file(wad_path, tools_make_wad()) == nil, "WAD file written")

	qbsp := strings.concatenate({bin_dir, "qbsp"}, context.temp_allocator)
	vis := strings.concatenate({bin_dir, "vis"}, context.temp_allocator)
	light := strings.concatenate({bin_dir, "light"}, context.temp_allocator)
	if !tools_run(t, {qbsp, "-wadpath", root, "room.map"}, root) do return
	if !tools_run(t, {vis, "room.bsp"}, root) do return
	if !tools_run(t, {light, "room.bsp"}, root) do return

	data, derr := os.read_entire_file(bsp_path, context.temp_allocator)
	testing.expect(t, derr == nil && len(data) >= 12, "BSP written")
	if derr != nil || len(data) < 12 do return
	testing.expectf(t, tools_le32(data[0:4]) == 29, "Quake BSP version is 29, got %d", tools_le32(data[0:4]))
	if ents, ok := tools_body_lump(data, 4, 8); ok {
		testing.expect(t, strings.contains(ents, "info_player_start"), "player start is in the entity lump")
		testing.expect(t, strings.contains(ents, "light"), "light is in the entity lump")
	} else {
		testing.expect(t, false, "entity lump is readable")
	}
}

@(test)
tools_compile_quake3_room :: proc(t: ^testing.T) {
	cwd, cwd_err := os.get_working_directory(context.temp_allocator)
	if cwd_err != nil do return
	bin_dir := strings.concatenate({cwd, "/tools/bin/"}, context.temp_allocator)
	q3map2 := strings.concatenate({bin_dir, "q3map2"}, context.temp_allocator)
	if !os.exists(q3map2) do return

	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-map-tools-q3"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	maps := strings.concatenate({root, "/maps"}, context.temp_allocator)
	base := strings.concatenate({root, "/baseq3"}, context.temp_allocator)
	home := strings.concatenate({root, "/home"}, context.temp_allocator)
	_ = os.make_directory(maps)
	_ = os.make_directory(base)
	_ = os.make_directory(home)
	map_path := strings.concatenate({maps, "/room.map"}, context.temp_allocator)
	bsp_path := strings.concatenate({maps, "/room.bsp"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(map_path, transmute([]u8)string(TOOLS_Q3_MAP)) == nil, "Q3 map file written")

	if !tools_run(t, {q3map2, "-game", "quake3", "-fs_basepath", root, "-fs_home", home, "-bsp", "maps/room.map"}, root) do return
	if !tools_run(t, {q3map2, "-game", "quake3", "-fs_basepath", root, "-fs_home", home, "-vis", "maps/room.bsp"}, root) do return
	if !tools_run(t, {q3map2, "-game", "quake3", "-fs_basepath", root, "-fs_home", home, "-light", "maps/room.bsp"}, root) do return

	data, derr := os.read_entire_file(bsp_path, context.temp_allocator)
	testing.expect(t, derr == nil && len(data) >= 16, "Q3 BSP written")
	if derr != nil || len(data) < 16 do return
	testing.expect(t, string(data[0:4]) == "IBSP", "Q3 BSP magic is IBSP")
	testing.expectf(t, tools_le32(data[4:8]) == 46, "Quake III BSP version is 46, got %d", tools_le32(data[4:8]))
	if ents, ok := tools_body_lump(data, 8, 12); ok {
		testing.expect(t, strings.contains(ents, "info_player_deathmatch"), "player start is in the entity lump")
	} else {
		testing.expect(t, false, "entity lump is readable")
	}
}

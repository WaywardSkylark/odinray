// SPDX-License-Identifier: GPL-2.0-or-later
// Each exported level's own folder name for its textures, shader script and sky pictures, so
// two levels installed in the same game folder never use each other's files.
package levels

import "core:fmt"
import "core:strings"

// The stem part of a name keeps at most this many characters, so the longest names still fit:
// Quake II's 31-character texture names ("odinray_<stem>/mat9999") and Quake III's 63-character
// shader paths.
ASSET_STEM_MAX :: 15
// What levels without a stem (tests, a .map written on its own) are named under.
ASSET_DIR_DEFAULT :: "odinray"

// "odinray_<stem>" from a level file's stem: lower case, [a-z0-9_] only. A stem too long to
// keep whole keeps its start and gets a short hash of the whole stem, so two long names that
// start alike still differ. Temp-allocated.
asset_dir_for_stem :: proc(stem: string) -> string {
	clean := strings.builder_make(context.temp_allocator)
	for r in stem {
		switch r {
		case 'a' ..= 'z', '0' ..= '9', '_': strings.write_rune(&clean, r)
		case 'A' ..= 'Z':                   strings.write_rune(&clean, r - 'A' + 'a')
		case:                               strings.write_byte(&clean, '_')
		}
	}
	name := strings.to_string(clean)
	if name == "" do name = "level"
	if len(name) > ASSET_STEM_MAX {
		hash := u32(2166136261)   // FNV-1a over the whole cleaned stem
		for c in transmute([]u8)name do hash = (hash ~ u32(c)) * 16777619
		name = fmt.tprintf("%s_%04x", name[:ASSET_STEM_MAX - 5], hash & 0xffff)
	}
	return fmt.tprintf("%s_%s", ASSET_DIR_DEFAULT, name)
}

// The folder name this level's assets go under.
asset_dir :: proc(l: ^Level) -> string {
	return l.asset_dir if l != nil && l.asset_dir != "" else ASSET_DIR_DEFAULT
}

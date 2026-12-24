// SPDX-License-Identifier: GPL-2.0-or-later
// Find other packages by name in the game's folders. A map names a texture as "package.name";
// the package is a file such as Textures/Ancient.utx, and the game ignores the letters' case.
package unreal

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"
import "src:games/gamecore"

// The game's folders that hold packages a map or the library can draw from, and the endings read in them.
PACKAGE_FOLDERS :: [5]string{"Textures", "StaticMeshes", "Animations", "Maps", "System"}
PACKAGE_ENDINGS :: [6]string{".utx", ".usx", ".ukx", ".unr", ".ut2", ".u"}

// Lower-case package name to file path. Owned by the caller: package_index_destroy.
Package_Index :: map[string]string

package_index_destroy :: proc(idx: ^Package_Index) {
	for k, v in idx {
		delete(k)
		delete(v)
	}
	delete(idx^)
	idx^ = nil
}

// Add every package file below one game root; the first file found for a name is kept. added: gets
// each one's path, size and date (temp memory).
package_index_add_root :: proc(idx: ^Package_Index, root: string, added: ^[dynamic]gamecore.Source = nil) {
	if root == "" || !os.is_dir(root) do return
	subs, serr := os.read_all_directory_by_path(root, context.temp_allocator)
	if serr != nil do return
	for folder in PACKAGE_FOLDERS {
		for sub in subs {
			if sub.type != .Directory || !strings.equal_fold(sub.name, folder) do continue
			files, ferr := os.read_all_directory_by_path(sub.fullpath, context.temp_allocator)
			if ferr != nil do continue
			for f in files {
				if f.type == .Directory do continue
				ext := filepath.ext(f.name)
				known := false
				for e in PACKAGE_ENDINGS do known |= strings.equal_fold(ext, e)
				if !known do continue
				key := strings.to_lower(f.name[:len(f.name) - len(ext)], context.temp_allocator)
				if key in idx do continue
				idx[strings.clone(key)] = strings.clone(f.fullpath)
				if added != nil do append(added, gamecore.Source{f.fullpath, f.size, time.to_unix_nanoseconds(f.modification_time)})
			}
		}
	}
}

// The index for a map: the chosen game folder first, then the game folder the map itself sits
// in (the folder above its Maps folder), so a map opened from an installed game finds its
// textures with no setting at all.
package_index_for_map :: proc(game_dir, map_path: string) -> (idx: Package_Index) {
	package_index_add_root(&idx, strings.trim_space(game_dir))
	if map_path != "" {
		maps := filepath.dir(map_path)
		package_index_add_root(&idx, filepath.dir(maps))
	}
	return
}

package_index_find :: proc(idx: Package_Index, name: string) -> string {
	return idx[strings.to_lower(name, context.temp_allocator)] or_else ""
}

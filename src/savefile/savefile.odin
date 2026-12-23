// SPDX-License-Identifier: GPL-2.0-or-later
// Saving without losing the old file: write a temporary file beside it, then rename it over.
package savefile

import "core:os"
import "core:strings"

// Writes data to path through "path.tmp" and a rename, so a failed or cut-off write leaves the
// old file as it was.
write :: proc(path: string, data: []byte) -> os.Error {
	tmp := strings.concatenate({path, ".tmp"}, context.temp_allocator)
	if err := os.write_entire_file(tmp, data); err != nil {
		_ = os.remove(tmp)
		return err
	}
	if err := os.rename(tmp, path); err != nil {
		_ = os.remove(tmp)
		return err
	}
	return nil
}

// A path as every file odinray writes holds it: with /, which every system reads. Only Windows
// parts folders with \ as well; elsewhere it is a letter like any other. Temp memory when changed.
written_path :: proc(path: string, windows := ODIN_OS == .Windows) -> string {
	if !windows do return path
	out, _ := strings.replace_all(path, "\\", "/", context.temp_allocator)
	return out
}

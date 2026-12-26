// SPDX-License-Identifier: GPL-2.0-or-later
// Replace a file by renaming a sibling temporary file after a complete write.
// Use one writer per path and reserve the ".tmp" sibling for this operation.
// This does not guarantee durability across power loss.
//
//     err := savefile.write("settings.cfg", data)
package savefile

import "core:os"
import "core:strings"

// Write through path.tmp. An interrupted save can leave the temporary file.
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

// Return an owned copy for serialization. Only Windows treats a backslash as
// a separator. The caller deletes the result with the supplied allocator.
written_path :: proc(path: string, windows := ODIN_OS == .Windows, allocator := context.allocator) -> string {
	if windows {
		if out, changed := strings.replace_all(path, "\\", "/", allocator); changed do return out
	}
	return strings.clone(path, allocator)
}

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

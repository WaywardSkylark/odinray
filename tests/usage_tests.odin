// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:os"
import "core:strings"
import "core:testing"
import app "src:."

// Every option the argument parser in src/main.odin accepts has its own line in --help.
@(test)
help_lists_every_option :: proc(t: ^testing.T) {
	source, err := os.read_entire_file("src/main.odin", context.temp_allocator)
	testing.expect(t, err == nil, "src/main.odin is readable")
	start := strings.index(string(source), "for i := 0; i < len(args); i += 1 {")
	testing.expect(t, start >= 0, "the argument loop is found")
	if start < 0 do return
	found := 0
	for line in strings.split_lines(string(source)[start:], context.temp_allocator) {
		trimmed := strings.trim_space(line)
		if !strings.has_prefix(trimmed, "case \"-") do continue
		rest := trimmed[len("case "):]
		for strings.has_prefix(rest, "\"") {   // case "--a", "--b":
			end := strings.index(rest[1:], "\"")
			if end < 0 do break
			option := rest[1:end + 1]
			found += 1
			testing.expectf(t, strings.contains(app.USAGE, strings.concatenate({"  ", option, " "}, context.temp_allocator)) ||
				strings.contains(app.USAGE, strings.concatenate({"  ", option, ","}, context.temp_allocator)) ||
				strings.contains(app.USAGE, strings.concatenate({", ", option, " "}, context.temp_allocator)),
				"--help has a line for %s", option)
			rest = strings.trim_left(rest[end + 2:], ", ")
		}
	}
	testing.expectf(t, found >= 20, "the parser's options are found, got %d", found)
}

// SPDX-License-Identifier: GPL-2.0-or-later
// A test that crashes while it holds a lock leaves the others waiting for it for ever. This ends such
// a run as a failure.
package tests

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:thread"
import "core:time"

// A run takes under a minute. For a slow one, as with the race detector: -define:TEST_SECONDS=3600
TEST_SECONDS :: #config(TEST_SECONDS, 600)

@(init, private = "file")
start_time_limit :: proc "contextless" () {
	context = runtime.default_context()
	thread.create_and_start(proc() {
		time.sleep(TEST_SECONDS * time.Second)
		fmt.eprintfln("\nThe tests did not finish in %d seconds and were stopped: one of them hangs, or crashed while it held a lock the others wait for. Look above for the first error.", TEST_SECONDS)
		os.exit(1)
	})
}

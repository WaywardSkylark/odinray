// SPDX-License-Identifier: GPL-2.0-or-later
// A test that crashes while it holds a lock leaves the others waiting for it for ever. A crash ends
// the run at once, after the runner has named the test; a run that hangs ends as a failure too.
package tests

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"

// A run takes under a minute. For a slow one, as with the race detector: -define:TEST_SECONDS=3600
TEST_SECONDS :: #config(TEST_SECONDS, 600)

@(init, private = "file")
start_time_limit :: proc "contextless" () {
	context = runtime.default_context()
	thread.create_and_start(proc() {
		watch_crashes()
		start := time.tick_now()
		for time.tick_since(start) < TEST_SECONDS * time.Second {
			time.sleep(50 * time.Millisecond)
			if !a_test_crashed() do continue
			time.sleep(500 * time.Millisecond)   // the runner says which one
			fmt.eprintln("\nA test crashed, so the run was stopped here: the others may wait for a lock it held. \"Caught signal to stop test\" above names it.")
			os.exit(1)
		}
		fmt.eprintfln("\nThe tests did not finish in %d seconds and were stopped: one of them hangs. Look above for the first error.", TEST_SECONDS)
		os.exit(1)
	})
}

// To see it work: -define:TEST_CRASH=true must end at once with status 1 and the first one's name.
when #config(TEST_CRASH, false) {
	@(private = "file")
	crash_lock: sync.Mutex

	@(test)
	crash_while_holding_a_lock :: proc(t: ^testing.T) {
		sync.mutex_lock(&crash_lock)
		time.sleep(time.Second)
		nothing: ^int
		sync.atomic_store(nothing, 1)
	}

	@(test)
	crash_leaves_this_one_waiting :: proc(t: ^testing.T) {
		time.sleep(200 * time.Millisecond)
		sync.mutex_lock(&crash_lock)
	}
}

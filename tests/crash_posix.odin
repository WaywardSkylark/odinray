// SPDX-License-Identifier: GPL-2.0-or-later
#+build !windows
package tests

import "core:sync"
import "core:sys/posix"
import "core:time"

@(private = "file")
crashed: bool
@(private = "file")
runners: proc "c" (posix.Signal)

// Goes before the runner's handler, once that is there (it sets SIGTRAP's last).
@(private)
watch_crashes :: proc() {
	act: posix.sigaction_t
	for posix.sigaction(.SIGTRAP, nil, &act) == .OK && act.sa_handler == nil do time.sleep(time.Millisecond)
	runners = act.sa_handler
	act.sa_handler = proc "c" (sig: posix.Signal) {
		sync.atomic_store(&crashed, true)
		runners(sig)
	}
	for sig in ([]posix.Signal{.SIGILL, .SIGFPE, .SIGSEGV, .SIGTRAP}) do posix.sigaction(sig, &act, nil)
}

@(private)
a_test_crashed :: proc() -> bool {
	return sync.atomic_load(&crashed)
}

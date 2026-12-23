// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:sync"
import win32 "core:sys/windows"

@(private = "file")
crashed_thread: win32.DWORD

// Notes the thread, and leaves the rest to the runner's handler. (Codes as the runner picks them: not
// notices, nor what programs raise on purpose.)
@(private)
watch_crashes :: proc() {
	win32.AddVectoredExceptionHandler(1, proc "system" (info: ^win32.EXCEPTION_POINTERS) -> win32.LONG {
		code := info.ExceptionRecord.ExceptionCode
		if code >= 0x8000_0000 && code & 0x2000_0000 == 0 do sync.atomic_store(&crashed_thread, win32.GetCurrentThreadId())
		return win32.EXCEPTION_CONTINUE_SEARCH
	})
}

// The runner ends the thread of a test that crashed. One that goes on had a handler of its own.
@(private)
a_test_crashed :: proc() -> bool {
	id := sync.atomic_exchange(&crashed_thread, 0)
	if id == 0 do return false
	handle := win32.OpenThread(win32.SYNCHRONIZE, false, id)
	if handle == nil do return true
	defer win32.CloseHandle(handle)
	return win32.WaitForSingleObject(handle, 5000) == win32.WAIT_OBJECT_0
}

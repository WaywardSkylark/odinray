// SPDX-License-Identifier: GPL-2.0-or-later
// One temp folder per test run, named with the process id so concurrent suites do not collide.
package tests

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"

@(private)
Test_Temp_Record :: struct {
	t:   ^testing.T,
	dir: string,
}

@(private)
test_temp_records: [64]^Test_Temp_Record
@(private)
test_temp_record_count: int
@(private)
test_temp_next_id: int
@(private)
test_temp_mutex: sync.Mutex
@(private)
test_temp_root_buf: [512]u8
@(private)
test_temp_root_str: string

@(private)
test_temp_root :: proc() -> string {
	if len(test_temp_root_str) == 0 {
		base := os.temp_directory(context.temp_allocator) or_else ""
		root := fmt.bprintf(test_temp_root_buf[:], "%s/odinray-tests-%d", base, os.get_pid())
		_ = os.remove_all(root)
		_ = os.make_directory_all(root)
		test_temp_root_str = root
	}
	return test_temp_root_str
}

@(private)
test_temp_cleanup :: proc(data: rawptr) {
	rec := cast(^Test_Temp_Record)data
	allocator := runtime.heap_allocator()
	_ = os.remove_all(rec.dir)
	sync.mutex_lock(&test_temp_mutex)
	for i in 0 ..< test_temp_record_count {
		if test_temp_records[i] == rec {
			for j in i + 1 ..< test_temp_record_count do test_temp_records[j - 1] = test_temp_records[j]
			test_temp_record_count -= 1
			break
		}
	}
	if test_temp_record_count == 0 && len(test_temp_root_str) > 0 {
		_ = os.remove_all(test_temp_root_str)
		test_temp_root_str = ""
	}
	sync.mutex_unlock(&test_temp_mutex)
	delete(rec.dir, allocator)
	free(rec, allocator)
}

@(private)
test_temp_record :: proc(t: ^testing.T) -> ^Test_Temp_Record {
	sync.mutex_lock(&test_temp_mutex)
	defer sync.mutex_unlock(&test_temp_mutex)
	root := test_temp_root()
	for i in 0 ..< test_temp_record_count do if test_temp_records[i].t == t do return test_temp_records[i]
	if test_temp_record_count >= len(test_temp_records) do return nil
	allocator := runtime.heap_allocator()
	rec := new(Test_Temp_Record, allocator)
	rec.t = t
	rec.dir = fmt.aprintf("%s/t%d", root, test_temp_next_id, allocator = allocator)
	test_temp_next_id += 1
	_ = os.make_directory_all(rec.dir)
	test_temp_records[test_temp_record_count] = rec
	test_temp_record_count += 1
	testing.cleanup(t, test_temp_cleanup, rec)
	return rec
}

// Returns a path inside this test run's temp folder. Every test shares the per-run folder
// (named with the process id) and gets its own subfolder; that subfolder is removed when the
// test ends, and the run folder is removed once the last test using it finishes.
test_temp_path :: proc(t: ^testing.T, name := "") -> string {
	rec := test_temp_record(t)
	if rec == nil do return ""
	if name == "" do return rec.dir
	return strings.concatenate({rec.dir, "/", name}, context.temp_allocator)
}

@(fini, private = "file")
test_temp_fini :: proc "contextless" () {
	if len(test_temp_root_str) > 0 {
		context = runtime.default_context()
		_ = os.remove_all(test_temp_root_str)
	}
}

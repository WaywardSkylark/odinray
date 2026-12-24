// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for queued file/folder dialog results. No SDL window or video is opened here.
package tests

import "core:sync"
import "core:testing"
import "core:thread"
import "src:platform"

// Held by every test that uses the window layer: its windows, events and dialogs are program-wide.
PLATFORM_TEST_LOCK: sync.Mutex

@(private = "file")
Dialog_Thread_Job :: struct {
	kind:      platform.Dialog_Kind,
	path:      string,
	cancelled: bool,
}

@(private = "file")
dialog_thread_worker :: proc(data: rawptr) {
	job := cast(^Dialog_Thread_Job)data
	platform.queue_dialog_result_for_test(job.kind, job.path, job.cancelled)
}

@(private = "file")
drain_dialog_results :: proc() {
	for {
		_, _, _, ready := platform.poll_dialog_result()
		if !ready do break
	}
}

@(test)
platform_dialog_fake_open_save_folder_and_readiness :: proc(t: ^testing.T) {
	sync.mutex_lock(&PLATFORM_TEST_LOCK)
	defer sync.mutex_unlock(&PLATFORM_TEST_LOCK)
	drain_dialog_results()
	defer drain_dialog_results()

	model := test_temp_path(t, "model.odinray")
	cases := [?]struct {
		kind: platform.Dialog_Kind,
		path: string,
	}{
		{.Open, model},
		{.Save, "/home/user/models/scene.odinray"},
		{.Folder, "/home/user/textures"},
	}
	for c in cases {
		platform.queue_dialog_result_for_test(c.kind, c.path, false)
		kind, path, cancelled, ready := platform.poll_dialog_result()
		testing.expect(t, ready, "queued result is ready")
		testing.expect(t, !cancelled, "chosen result is not cancelled")
		testing.expectf(t, kind == c.kind, "kind matches: got %v", kind)
		testing.expectf(t, path == c.path, "path matches: got %q want %q", path, c.path)

		kind2, path2, cancelled2, ready2 := platform.poll_dialog_result()
		testing.expect(t, !ready2, "readiness is cleared after poll")
		testing.expect(t, path2 == "", "a not-ready poll returns an empty path")
		testing.expect(t, !cancelled2, "a not-ready poll is not cancelled")
		_ = kind2
	}
}

@(test)
platform_dialog_cancel_and_save_path_handling :: proc(t: ^testing.T) {
	sync.mutex_lock(&PLATFORM_TEST_LOCK)
	defer sync.mutex_unlock(&PLATFORM_TEST_LOCK)
	drain_dialog_results()
	defer drain_dialog_results()

	named := test_temp_path(t, "named.odinray")
	platform.queue_dialog_result_for_test(.Save, named, false)
	kind, path, cancelled, ready := platform.poll_dialog_result()
	testing.expect(t, ready && !cancelled && kind == .Save, "save with a non-empty path arrives")
	testing.expect(t, path == named, "save path is returned")

	platform.queue_dialog_result_for_test(.Save, "", true)
	kind, path, cancelled, ready = platform.poll_dialog_result()
	testing.expect(t, ready && cancelled && kind == .Save, "cancelled save arrives")
	testing.expect(t, path == "", "cancelled result has an empty path")

	// A cancelled result must not leak a path even if one was supplied.
	platform.queue_dialog_result_for_test(.Open, test_temp_path(t, "ignored"), true)
	_, path, cancelled, ready = platform.poll_dialog_result()
	testing.expect(t, ready && cancelled, "cancelled open arrives")
	testing.expect(t, path == "", "cancelled result drops its path")
}

@(test)
platform_dialog_fake_result_from_thread :: proc(t: ^testing.T) {
	sync.mutex_lock(&PLATFORM_TEST_LOCK)
	defer sync.mutex_unlock(&PLATFORM_TEST_LOCK)
	drain_dialog_results()
	defer drain_dialog_results()

	from_thread := test_temp_path(t, "from-thread")
	job := Dialog_Thread_Job{kind = .Folder, path = from_thread, cancelled = false}
	th := thread.create_and_start_with_data(&job, dialog_thread_worker)
	testing.expect(t, th != nil, "worker thread starts")
	if th != nil do thread.destroy(th)

	kind, path, cancelled, ready := platform.poll_dialog_result()
	testing.expect(t, ready, "cross-thread result is ready")
	testing.expect(t, kind == .Folder, "cross-thread kind matches")
	testing.expect(t, !cancelled, "cross-thread result is not cancelled")
	testing.expect(t, path == from_thread, "cross-thread path matches")
}

@(test)
platform_dialog_refuses_request_while_active :: proc(t: ^testing.T) {
	sync.mutex_lock(&PLATFORM_TEST_LOCK)
	defer sync.mutex_unlock(&PLATFORM_TEST_LOCK)
	drain_dialog_results()
	defer drain_dialog_results()

	// A queued, unpolled result represents a dialog that finished but has not been consumed;
	// the request must be refused before touching SDL.
	pending := test_temp_path(t, "pending")
	platform.queue_dialog_result_for_test(.Open, pending, false)
	testing.expect(t, !platform.request_open_file("Ignored"), "open refused while a result is pending")
	testing.expect(t, !platform.request_save_file("Ignored", "scene.odinray"), "save refused while a result is pending")
	testing.expect(t, !platform.request_folder("Ignored"), "folder refused while a result is pending")

	kind, path, cancelled, ready := platform.poll_dialog_result()
	testing.expect(t, ready && !cancelled && kind == .Open, "pending result still arrives")
	testing.expect(t, path == pending, "pending path still intact")
	_, _, _, still_ready := platform.poll_dialog_result()
	testing.expect(t, !still_ready, "nothing new after consuming the pending result")
}

@(test)
platform_dialog_gives_up_on_a_request_that_never_answers :: proc(t: ^testing.T) {
	sync.mutex_lock(&PLATFORM_TEST_LOCK)
	defer sync.mutex_unlock(&PLATFORM_TEST_LOCK)
	drain_dialog_results()
	defer drain_dialog_results()

	// Just asked: a second request waits for the first.
	platform.dialog_waiting_for_test(100)
	testing.expect(t, platform.dialog_begin_for_test(.Save) == 0, "a fresh request still blocks a new one")

	// Asked long ago and never answered. Only Linux portals drop requests: elsewhere a dialog
	// that is still up is never taken over, however long it shows.
	old := platform.dialog_waiting_for_test(5000)
	new_gen := platform.dialog_begin_for_test(.Save)
	when ODIN_OS != .Linux {
		testing.expect(t, new_gen == 0, "a dialog still showing is not taken over")
		platform.dialog_answer_for_test(old, "C:/user/old.odinray")
		_, old_path, _, old_ready := platform.poll_dialog_result()
		testing.expect(t, old_ready && old_path == "C:/user/old.odinray", "and its answer arrives")
		return
	}
	testing.expect(t, new_gen != 0 && new_gen != old, "a request that never answered is given up on")

	// A late answer to the dropped request is ignored; the new request's answer arrives.
	platform.dialog_answer_for_test(old, "/home/user/old.odinray")
	_, _, _, ready := platform.poll_dialog_result()
	testing.expect(t, !ready, "the given-up request's late answer is dropped")
	platform.dialog_answer_for_test(new_gen, "/home/user/new.odinray")
	kind, path, cancelled, ready2 := platform.poll_dialog_result()
	testing.expect(t, ready2 && !cancelled && kind == .Save, "the new request's answer arrives")
	testing.expectf(t, path == "/home/user/new.odinray", "the new path, got %q", path)
}

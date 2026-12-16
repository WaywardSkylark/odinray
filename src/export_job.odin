// SPDX-License-Identifier: GPL-2.0-or-later
// Level export as a small state machine plus an optional worker thread. The pure state
// transition procs are used by the UI and by tests with fake runners; the real runner
// snapshots the scene on the main thread and runs the game exporter off it.
package main

import "core:fmt"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:thread"
import "src:games/quake"
import "src:levels"
import "src:trace"
import "src:scene"

Export_State :: enum { Idle, Running, Done, Failed, Canceled }
Export_Stage :: enum { None, Qbsp, Vis, Light, Bake }

EXPORT_STEP_TOTAL :: 3

Export_Job_State :: struct {
	state:            Export_State,
	cancel_requested: bool,
	step:             int,
	total:            int,
	stage:            Export_Stage,
	message_buf:      [256]u8,
	message_len:      int,
	out_buf:          [256]u8,
	out_len:          int,
}

// Pure state transitions ----------------------------------------------------------------

export_job_state_idle :: proc() -> Export_Job_State {
	return Export_Job_State{state = .Idle}
}

export_job_state_start :: proc(j: ^Export_Job_State, out_path: string) -> bool {
	if j.state == .Running do return false
	j^ = Export_Job_State{state = .Running, total = EXPORT_STEP_TOTAL}
	n := min(len(out_path), len(j.out_buf) - 1)
	for i in 0 ..< n do j.out_buf[i] = out_path[i]
	j.out_len = n
	return true
}

export_job_state_progress :: proc(j: ^Export_Job_State, step, total: int, stage: Export_Stage) {
	if j.state != .Running do return
	j.step = step
	j.total = total
	j.stage = stage
}

export_job_state_request_cancel :: proc(j: ^Export_Job_State) {
	if j.state == .Running do j.cancel_requested = true
}

export_job_state_finish :: proc(j: ^Export_Job_State, ok: bool, message: string, canceled := false) {
	if j.state != .Running && j.state != .Idle do return
	if canceled || j.cancel_requested {
		j.state = .Canceled
		j.cancel_requested = false
		return
	}
	if ok {
		j.state = .Done
	} else {
		j.state = .Failed
	}
	n := min(len(message), len(j.message_buf) - 1)
	for i in 0 ..< n do j.message_buf[i] = message[i]
	j.message_len = n
}

export_job_stage_name :: proc(stage: Export_Stage) -> string {
	switch stage {
	case .Qbsp: return "qbsp"
	case .Vis:  return "vis"
	case .Light: return "light"
	case .Bake: return "odinray light"
	case .None: return ""
	}
	return ""
}

export_job_stage_from_label :: proc(label: string) -> Export_Stage {
	if label == "qbsp" || label == "bsp" do return .Qbsp
	if label == "vis" do return .Vis
	if label == "light" do return .Light
	if label == "bake" do return .Bake
	return .None
}

// A plain one-line status for the Level tab and tests.
export_job_state_text :: proc(j: ^Export_Job_State, buf: []u8) -> string {
	if len(buf) == 0 do return ""
	out := string(j.out_buf[:j.out_len])
	msg := string(j.message_buf[:j.message_len])
	switch j.state {
	case .Idle:
		return fmt.bprintf(buf, "Ready to export")
	case .Running:
		if j.cancel_requested do return fmt.bprintf(buf, "Canceling...")
		if j.stage == .Bake do return fmt.bprintf(buf, "Lighting with odinray: %d%%", bake_percent)
		if j.step > 0 && j.total > 0 && j.stage != .None {
			return fmt.bprintf(buf, "Compiling: %s %d of %d", export_job_stage_name(j.stage), j.step, j.total)
		}
		return fmt.bprintf(buf, "Exporting...")
	case .Done:
		_ = msg   // the Level tab shows the message on its own line
		return fmt.bprintf(buf, "Exported %s", filepath.base(out))
	case .Failed:
		if msg != "" do return fmt.bprintf(buf, "Export failed: %s", msg)
		return fmt.bprintf(buf, "Export failed")
	case .Canceled:
		return fmt.bprintf(buf, "Export canceled")
	}
	return ""
}

// Full job with snapshot, optional fake runner and real thread ---------------------------

Export_Run_Proc :: #type proc(job: ^Export_Job, data: rawptr)

Export_Job :: struct {
	mutex:        sync.Mutex,
	state:        Export_Job_State,
	cancel_flag:  bool,   // atomic mirror of state.cancel_requested for the worker callback
	thread:       ^thread.Thread,
	lvl:          levels.Level,
	has_lvl:      bool,
	game:         string,
	out_path:     string,
	game_dir:     string,
	baker:        ^trace.Baker,   // set when the lightmaps are baked by odinray; freed with the job
	is_fake:      bool,
	fake_runner:  Export_Run_Proc,
	fake_data:    rawptr,
}

@(private = "file")
active_export_job: ^Export_Job

export_job_cleanup :: proc(job: ^Export_Job) {
	if job.thread != nil {
		thread.destroy(job.thread)
		job.thread = nil
	}
	if job.has_lvl {
		levels.destroy_level(&job.lvl)
		job.lvl = {}
		job.has_lvl = false
	}
	delete(job.game)
	delete(job.out_path)
	delete(job.game_dir)
	job.game, job.out_path, job.game_dir = "", "", ""
	trace.bake_free(job.baker)
	job.baker = nil
	job.is_fake = false
	job.fake_runner = nil
	job.fake_data = nil
	job.state = export_job_state_idle()
	sync.atomic_store(&job.cancel_flag, false)
}

// Call once per frame; joins and cleans up a finished worker without waiting.
export_job_poll :: proc(job: ^Export_Job) {
	if job.thread != nil && thread.is_done(job.thread) {
		thread.destroy(job.thread)
		job.thread = nil
		if job.has_lvl {
			levels.destroy_level(&job.lvl)
			job.lvl = {}
			job.has_lvl = false
		}
	}
}

// Stop and join any running worker; safe to call when quitting the window.
export_job_shutdown :: proc(job: ^Export_Job) {
	sync.mutex_lock(&job.mutex)
	export_job_state_request_cancel(&job.state)
	sync.atomic_store(&job.cancel_flag, true)
	sync.mutex_unlock(&job.mutex)
	if job.thread != nil {
		thread.destroy(job.thread)   // joins the worker
		job.thread = nil
	}
	if job.has_lvl {
		levels.destroy_level(&job.lvl)
		job.lvl = {}
		job.has_lvl = false
	}
	delete(job.game)
	delete(job.out_path)
	delete(job.game_dir)
	job.game, job.out_path, job.game_dir = "", "", ""
	trace.bake_free(job.baker)
	job.baker = nil
	job.state = export_job_state_idle()
}

export_job_running :: proc(job: ^Export_Job) -> bool {
	return job.state.state == .Running
}

export_job_request_cancel :: proc(job: ^Export_Job) {
	sync.mutex_lock(&job.mutex)
	export_job_state_request_cancel(&job.state)
	sync.atomic_store(&job.cancel_flag, true)
	sync.mutex_unlock(&job.mutex)
}

// Called by progress hooks and fake runners; returns false when cancelled.
export_job_report :: proc(job: ^Export_Job, step, total: int, stage: Export_Stage) -> bool {
	sync.mutex_lock(&job.mutex)
	defer sync.mutex_unlock(&job.mutex)
	if job.state.state != .Running do return false
	export_job_state_progress(&job.state, step, total, stage)
	return !job.state.cancel_requested && !sync.atomic_load(&job.cancel_flag)
}

// Called by the fake runner or the real worker when the export ends.
export_job_complete :: proc(job: ^Export_Job, ok: bool, message: string) {
	sync.mutex_lock(&job.mutex)
	defer sync.mutex_unlock(&job.mutex)
	canceled := job.state.cancel_requested || sync.atomic_load(&job.cancel_flag)
	export_job_state_finish(&job.state, ok, message, canceled)
	job.is_fake = false
}

export_job_status_text :: proc(job: ^Export_Job, buf: []u8) -> string {
	sync.mutex_lock(&job.mutex)
	defer sync.mutex_unlock(&job.mutex)
	return export_job_state_text(&job.state, buf)
}

// Start with a fake runner synchronously: no scene, no thread, no game tools. Tests use this
// to drive progress, done, failed and cancel transitions.
export_job_start_fake :: proc(job: ^Export_Job, runner: Export_Run_Proc, data: rawptr, out_path: string) -> bool {
	export_job_cleanup(job)
	export_job_state_start(&job.state, out_path)
	job.is_fake = true
	job.fake_runner = runner
	job.fake_data = data
	if runner != nil {
		runner(job, data)
	}
	if job.is_fake do job.is_fake = false
	return true
}

@(private = "file")
export_job_progress_cb :: proc(step, total: int, label: string) -> bool {
	job := active_export_job
	if job == nil do return true
	sync.mutex_lock(&job.mutex)
	if job.state.state != .Running || job.state.cancel_requested || sync.atomic_load(&job.cancel_flag) {
		sync.mutex_unlock(&job.mutex)
		return false
	}
	export_job_state_progress(&job.state, step, total, export_job_stage_from_label(label))
	sync.mutex_unlock(&job.mutex)
	return true
}

@(private = "file")
export_job_thread_proc :: proc(data: rawptr) {
	job := cast(^Export_Job)data
	ok, message := export_level_description(&job.lvl, job.game, job.out_path, job.game_dir, export_job_progress_cb, job.baker)
	sync.mutex_lock(&job.mutex)
	canceled := job.state.cancel_requested || sync.atomic_load(&job.cancel_flag)
	export_job_state_finish(&job.state, ok, message, canceled)
	sync.mutex_unlock(&job.mutex)
	delete(message)
	active_export_job = nil
}

// Snapshot the scene and level description on the main thread, then run the export on a
// worker thread. Returns false if an export is already running or the thread cannot start.
// bake: light Quake III and OpenArena lightmaps with odinray's raytracer (others ignore it).
export_job_start :: proc(job: ^Export_Job, s: ^scene.Scene, game, out_path, game_dir: string, bake := false) -> bool {
	export_job_poll(job)
	if job.state.state == .Running do return false
	// Free things from the previous run.
	if job.has_lvl {
		levels.destroy_level(&job.lvl)
		job.lvl = {}
		job.has_lvl = false
	}
	delete(job.game)
	delete(job.out_path)
	delete(job.game_dir)
	job.lvl = levels.describe_scene(s)
	job.has_lvl = true
	job.game = strings.clone(game)
	job.out_path = strings.clone(out_path)
	job.game_dir = strings.clone(game_dir)
	trace.bake_free(job.baker)
	job.baker = nil
	if bake && (game == "q3" || game == "oa") do job.baker = trace.bake_prepare(s)   // the scene as it is now
	sync.mutex_lock(&job.mutex)
	export_job_state_start(&job.state, out_path)
	sync.atomic_store(&job.cancel_flag, false)
	sync.mutex_unlock(&job.mutex)
	active_export_job = job
	job.thread = thread.create_and_start_with_data(job, export_job_thread_proc)
	if job.thread == nil {
		active_export_job = nil
		sync.mutex_lock(&job.mutex)
		export_job_state_finish(&job.state, false, "could not start the export thread")
		sync.mutex_unlock(&job.mutex)
		return false
	}
	return true
}

// Thread-safe reads for the interface; the worker updates state under the same mutex.
export_job_current_state :: proc(job: ^Export_Job) -> Export_State {
	sync.mutex_lock(&job.mutex)
	defer sync.mutex_unlock(&job.mutex)
	return job.state.state
}

// The exporter's note (skipped shapes, no bots), copied into buf.
export_job_message_copy :: proc(job: ^Export_Job, buf: []u8) -> string {
	sync.mutex_lock(&job.mutex)
	defer sync.mutex_unlock(&job.mutex)
	n := min(job.state.message_len, len(buf) - 1)
	if n < 0 do n = 0
	for i in 0 ..< n do buf[i] = job.state.message_buf[i]
	return string(buf[:n])
}

export_job_out_path_copy :: proc(job: ^Export_Job, buf: []u8) -> string {
	sync.mutex_lock(&job.mutex)
	defer sync.mutex_unlock(&job.mutex)
	n := min(job.state.out_len, len(buf) - 1)
	if n < 0 do n = 0
	for i in 0 ..< n do buf[i] = job.state.out_buf[i]
	return string(buf[:n])
}

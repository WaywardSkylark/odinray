// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for marker placement/move notices and export warnings. No window or game data.
package tests

import "core:strings"
import "core:testing"
import "core:time"
import "src:scene"
import app "src:."

@(private = "file")
Marker_Test_Scene :: struct {
	sc:          scene.Scene,
	history:     scene.History,
	pad:         scene.Node_ID,
	arrival:     scene.Node_ID,
	tele:        scene.Node_ID,
	destination: scene.Node_ID,
	start:       scene.Node_ID,
}

@(private = "file")
marker_test_scene_make :: proc() -> Marker_Test_Scene {
	out: Marker_Test_Scene
	mat := scene.add_material(&out.sc, scene.Material{color = {0.7, 0.7, 0.7}, roughness = 1})
	// A solid around each marker so all four marker kinds are blocked.
	scene.add_node(&out.sc, "Pad Box", scene.Shape(scene.Box{size = {6, 6, 6}}), {0, 0, 0}, mat)
	scene.add_node(&out.sc, "Landing Box", scene.Shape(scene.Box{size = {6, 6, 6}}), {0, 0.75, scene.LINK_REACH}, mat)
	scene.add_node(&out.sc, "Tele Box", scene.Shape(scene.Box{size = {6, 6, 6}}), {12, 0, 0}, mat)
	scene.add_node(&out.sc, "Destination Box", scene.Shape(scene.Box{size = {6, 6, 6}}), {12, 0.75, scene.LINK_REACH}, mat)
	scene.add_node(&out.sc, "Start Box", scene.Shape(scene.Box{size = {6, 6, 6}}), {24, 0.75, 0}, mat)
	out.pad = scene.add_link_pair(&out.sc, &out.history, false, {0, 0, 0}, {0, 0, 1}, mat)
	if pad_node := scene.find_node(&out.sc, out.pad); pad_node != nil {
		out.arrival = scene.link_target(pad_node^)
	}
	out.tele = scene.add_link_pair(&out.sc, &out.history, true, {12, 0, 0}, {0, 0, 1}, mat)
	if tele_node := scene.find_node(&out.sc, out.tele); tele_node != nil {
		out.destination = scene.link_target(tele_node^)
	}
	out.start = scene.add_node(&out.sc, "Player start", scene.Node_Kind(scene.Player_Start{}), {24, 0.75, 0}, mat)
	return out
}

@(private = "file")
marker_test_scene_destroy :: proc(m: ^Marker_Test_Scene) {
	scene.history_destroy(&m.history)
	scene.destroy(&m.sc)
}

@(test)
marker_place_notice_names_selected_or_first_blocked :: proc(t: ^testing.T) {
	m := marker_test_scene_make()
	defer marker_test_scene_destroy(&m)
	buf: [256]u8
	pad_text, pad_blocked := app.marker_place_notice(&m.sc, m.pad, buf[:])
	testing.expect(t, pad_blocked && pad_text != "", "a blocked jump pad is reported")
	testing.expectf(t, strings.contains(pad_text, "Jump pad") && strings.contains(pad_text, "Pad Box"),
		"the notice names the selected blocked jump pad: %q", pad_text)

	buf2: [256]u8
	tele_text, tele_blocked := app.marker_place_notice(&m.sc, m.tele, buf2[:])
	testing.expect(t, tele_blocked && strings.contains(tele_text, "Teleporter") && strings.contains(tele_text, "Tele Box"),
		"the notice names the selected blocked teleporter")

	buf3: [256]u8
	fallback_text, fallback_blocked := app.marker_place_notice(&m.sc, 0, buf3[:])
	testing.expect(t, fallback_blocked && strings.contains(fallback_text, "Jump pad"),
		"with no selected block named, the first blocked marker in node order is shown: %q", fallback_text)
}

@(test)
marker_export_note_names_every_blocked_marker :: proc(t: ^testing.T) {
	m := marker_test_scene_make()
	defer marker_test_scene_destroy(&m)
	note := app.export_marker_note(&m.sc)
	testing.expect(t, note != "", "blocked markers make an export note")
	for needle in ([?]string{"Jump pad", "Landing", "Teleporter", "Destination", "Player start", "Pad Box", "Start Box"}) {
		testing.expectf(t, strings.contains(note, needle), "the export note names %s: %q", needle, note)
	}
	testing.expect(t, !strings.contains(note, "\n"), "the export note is one line")

	testing.expect_value(t, app.combine_export_message("skipped 1 shape", ""), "skipped 1 shape")
	testing.expect_value(t, app.combine_export_message("", "marker warning"), "marker warning")
	testing.expect_value(t, app.combine_export_message("", ""), "")
	combined := app.combine_export_message("skipped 1 shape", note)
	testing.expect(t, strings.contains(combined, "skipped 1 shape") && strings.contains(combined, "; ") &&
		strings.contains(combined, "Jump pad") && strings.contains(combined, "Player start"),
		"the export message and marker note combine into one message")

	job_note := app.export_job_apply_marker_note("skipped 1 shape", note)
	testing.expect_value(t, job_note, combined)
	testing.expect_value(t, app.export_job_apply_marker_note("", ""), "")
	testing.expect_value(t, app.export_job_apply_marker_note("skipped 1 shape", ""), "skipped 1 shape")
	testing.expect_value(t, app.export_job_apply_marker_note("", "marker warning"), "marker warning")
}

@(test)
marker_notices_are_quiet_when_nothing_is_blocked :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
	pad := scene.add_node(&s, "Jump pad", scene.Node_Kind(scene.Jump_Pad{}), {0, 0, 0}, mat)
	scene.add_node(&s, "Shelf", scene.Shape(scene.Box{size = {1, 1, 1}}), {10, 5, 0}, mat)
	buf: [128]u8
	text, blocked := app.marker_place_notice(&s, pad, buf[:])
	testing.expect(t, !blocked && text == "", "a clear marker has no warning")
	testing.expect_value(t, app.export_marker_note(&s), "")

	empty: scene.Scene
	defer scene.destroy(&empty)
	text, blocked = app.marker_place_notice(&empty, 0, buf[:])
	testing.expect(t, !blocked && text == "", "an empty scene has no warning")
	testing.expect_value(t, app.export_marker_note(&empty), "")
}

@(test)
marker_window_watch_warns_on_place_and_moves_and_clears :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 1})
	scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {4, 4, 4}}), {0, 0, 0}, mat)
	pad := scene.add_node_step(&s, &h, "Jump pad", scene.Node_Kind(scene.Jump_Pad{}), {0, 0, 0}, mat)

	watch: app.Marker_Watch
	notice: string
	notice_buf: [160]u8
	notice_until: time.Time
	status_at: time.Time
	testing.expect(t, app.marker_watch_frame(&s, pad, &watch, &notice, notice_buf[:], &notice_until, &status_at),
		"placing a blocked marker asks for a notice")
	testing.expectf(t, strings.contains(notice, "Jump pad") && strings.contains(notice, "Box"),
		"the notice names the blocked marker: %q", notice)
	testing.expect(t, time.diff(time.now(), notice_until) > 0, "the warning stays up for a few seconds")
	testing.expect(t, status_at == {}, "the status line is redrawn")
	testing.expect(t, !app.marker_watch_frame(&s, pad, &watch, &notice, notice_buf[:], &notice_until, &status_at),
		"an unchanged marker is not checked again")

	// Moving the marker out of the box clears our own warning instead of leaving stale text.
	v := scene.node_values(scene.find_node(&s, pad))
	v.xform.position = {20, 0, 0}
	scene.set_node(&s, &h, pad, v)
	testing.expect(t, app.marker_watch_frame(&s, pad, &watch, &notice, notice_buf[:], &notice_until, &status_at),
		"moving the marker out of the solid clears the warning")
	testing.expect_value(t, notice, "")
	testing.expect(t, status_at == {}, "clearing the warning redraws the status line")
}

@(private = "file")
fake_marker_note_runner :: proc(job: ^app.Export_Job, data: rawptr) {
	_ = data
	job.marker_note = strings.clone("Jump pad is inside or touching Box")
	app.export_job_complete(job, true, "skipped 1 shape")
}

@(test)
export_job_keeps_and_applies_the_marker_note :: proc(t: ^testing.T) {
	job: app.Export_Job
	defer app.export_job_cleanup(&job)
	job.marker_note = strings.clone("Jump pad is inside or touching Box")
	app.export_job_cleanup(&job)
	testing.expect_value(t, job.marker_note, "")
	testing.expect(t, job.state.state == .Idle, "cleanup resets the job")

	st := app.export_job_state_idle()
	testing.expect(t, app.export_job_state_start(&st, "fake.bsp"))
	note := app.export_job_apply_marker_note("skipped 1 shape", "Jump pad is inside or touching Box")
	app.export_job_state_finish(&st, true, note)
	testing.expect_value(t, string(st.message_buf[:st.message_len]), note)
	testing.expect(t, st.state == .Done, "the export still finishes done with a warning")

	job2: app.Export_Job
	defer app.export_job_cleanup(&job2)
	testing.expect(t, app.export_job_start_fake(&job2, fake_marker_note_runner, nil, "fake.bsp"), "fake runner starts")
	msg_buf: [256]u8
	msg := app.export_job_message_copy(&job2, msg_buf[:])
	testing.expect(t, strings.contains(msg, "skipped 1 shape") && strings.contains(msg, "; ") &&
		strings.contains(msg, "Jump pad is inside or touching Box"),
		"the job combines its own export note with the marker warning")
	testing.expect(t, app.export_job_current_state(&job2) == .Done, "the export still finishes done with a warning")
}

// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:strings"
import "core:testing"
import suitewindow "src:texsuite/window"

@(private = "file")
dialogs_picture_names_unique :: proc(s: ^suitewindow.State) -> bool {
	for i in 0 ..< len(s.atlas.pictures) {
		for j in i + 1 ..< len(s.atlas.pictures) {
			if s.atlas.pictures[i].name == s.atlas.pictures[j].name do return false
		}
	}
	return true
}

@(test)
app_add_pictures_takes_256_and_names_them_apart :: proc(t: ^testing.T) {
	dir := suite_temp_dir("dialog_limit")
	defer suite_temp_cleanup(dir)
	tiny_path, tiny_ok := atlas_test_make_doc_file(dir, "tiny.texlab", 2, 2, 777, .Flat)
	defer delete(tiny_path)
	if !testing.expect(t, tiny_ok, "could not make tiny picture file") do return

	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	paths: [256]string
	for &p in paths do p = tiny_path
	suitewindow.dialog_result_many(&s, .Add_Pictures, paths[:], false, "", 4)
	testing.expectf(t, len(s.atlas.pictures) == 256, "added %d pictures, expected 256", len(s.atlas.pictures))
	testing.expect(t, dialogs_picture_names_unique(&s), "256 added pictures have unique names")
	status := suitewindow.status_string(&s)
	testing.expectf(t, status == "Added 256 pictures; 4 files were left out.", "status is %q", status)
}

@(test)
app_add_pictures_accepts_seventy_and_reports_left_out :: proc(t: ^testing.T) {
	dir := suite_temp_dir("app_add_limit")
	defer suite_temp_cleanup(dir)
	tiny_path, tiny_ok := atlas_test_make_doc_file(dir, "tiny.texlab", 2, 2, 778, .Flat)
	defer delete(tiny_path)
	if !testing.expect(t, tiny_ok, "could not make tiny picture file") do return

	// 70 valid paths add all 70 pictures.
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	paths70 := [70]string{}
	for i in 0 ..< 70 do paths70[i] = tiny_path
	suitewindow.dialog_result_many(&s, suitewindow.Dialog_Kind.Add_Pictures, paths70[:], false, "")
	testing.expectf(t, len(s.atlas.pictures) == 70, "expected 70 added pictures, got %d", len(s.atlas.pictures))
	testing.expect(t, dialogs_picture_names_unique(&s), "70 added pictures have unique names")
	testing.expectf(t, strings.contains(suitewindow.status_string(&s), "Added 70"),
		"70-path status is %q", suitewindow.status_string(&s))

	// left_out = 2 with 3 valid paths still adds all 3 and reports 2 left out.
	s2 := suitewindow.state_init()
	defer suitewindow.state_destroy(&s2)
	paths3 := [3]string{tiny_path, tiny_path, tiny_path}
	suitewindow.dialog_result_many(&s2, suitewindow.Dialog_Kind.Add_Pictures, paths3[:], false, "", 2)
	testing.expectf(t, len(s2.atlas.pictures) == 3, "left_out=2 should still add 3 pictures, got %d", len(s2.atlas.pictures))
	status2 := suitewindow.status_string(&s2)
	testing.expectf(t, strings.contains(status2, "2 files were left out."),
		"left_out=2 status is %q", status2)
	testing.expectf(t, strings.contains(status2, "Added 3 pictures"), "left_out=2 status should say Added 3 pictures: %q", status2)

	// Singular wording for left_out = 1.
	s3 := suitewindow.state_init()
	defer suitewindow.state_destroy(&s3)
	one_path := [1]string{tiny_path}
	suitewindow.dialog_result_many(&s3, suitewindow.Dialog_Kind.Add_Pictures, one_path[:], false, "", 1)
	testing.expectf(t, len(s3.atlas.pictures) == 1, "left_out=1 should add 1 picture, got %d", len(s3.atlas.pictures))
	status3 := suitewindow.status_string(&s3)
	testing.expectf(t, strings.contains(status3, "1 file was left out."),
		"left_out=1 status is %q", status3)
	testing.expectf(t, !strings.contains(status3, "files were left out"),
		"left_out=1 status should be singular: %q", status3)
}

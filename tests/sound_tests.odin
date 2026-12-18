// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the synthesized sound table and its settings file. No audio device is opened.
package tests

import "core:math"
import "core:os"
import "core:strings"
import "core:testing"
import "src:sound"

@(private = "file")
sound_test_write :: proc(path, text: string) -> bool {
	return os.write_entire_file(path, transmute([]u8)text) == nil
}

@(test)
sound_settings_round_trip_enabled_on_and_off :: proc(t: ^testing.T) {
	root := test_temp_path(t, "odinray-sound-settings")
	path := strings.concatenate({root, "/settings.txt"}, context.temp_allocator)

	testing.expect(t, sound.save_settings(path, sound.Settings{enabled = true}), "saving enabled settings succeeds")
	loaded := sound.load_settings(path)
	testing.expect(t, loaded.enabled, "enabled=true round trips")
	testing.expect(t, os.is_dir(root), "save_settings creates the missing parent directory")

	data, read_err := os.read_entire_file(path, context.temp_allocator)
	testing.expect(t, read_err == nil, "settings file is readable text")
	if read_err == nil {
		text := string(data)
		testing.expect(t, strings.contains(text, "enabled=true"), "writer stores plain key=value enabled=true")
	}

	testing.expect(t, sound.save_settings(path, sound.Settings{enabled = false}), "saving disabled settings succeeds")
	loaded = sound.load_settings(path)
	testing.expect(t, !loaded.enabled, "enabled=false round trips")
	data, read_err = os.read_entire_file(path, context.temp_allocator)
	if read_err == nil {
		testing.expect(t, strings.contains(string(data), "enabled=false"), "writer stores plain key=value enabled=false")
	}
}

@(test)
sound_settings_missing_file_uses_defaults :: proc(t: ^testing.T) {
	root := test_temp_path(t, "odinray-sound-settings")
	missing := strings.concatenate({root, "/does-not-exist.txt"}, context.temp_allocator)
	loaded := sound.load_settings(missing)
	testing.expect(t, loaded == sound.default_settings(), "missing file falls back to defaults")
	testing.expect(t, sound.default_settings().enabled, "defaults leave sounds enabled")
	testing.expect(t, sound.load_settings("") == sound.default_settings(), "empty path falls back to defaults")
}

@(test)
sound_settings_garbled_unknown_and_bad_values_use_defaults :: proc(t: ^testing.T) {
	root := test_temp_path(t, "odinray-sound-settings")
	_ = os.make_directory_all(root)
	path := strings.concatenate({root, "/garbled.txt"}, context.temp_allocator)

	bad_inputs := [?]string{
		"this is not a settings file\n\x00\x01\xff\n",
		"unknown=value\nother=1\n",
		"enabled=maybe\n",
		"sounds=perhaps\n",
		"enabled\n",
		"=false\n",
	}
	for body in bad_inputs {
		testing.expect(t, sound_test_write(path, body), "test writes a bad settings file")
		loaded := sound.load_settings(path)
		testing.expectf(t, loaded == sound.default_settings(), "bad settings %q fall back to defaults", body)
	}

	// Comments, whitespace and CRLF are fine, both key spellings are accepted.
	testing.expect(t, sound_test_write(path, "# keep it quiet ;)\r\n  enabled = false  \r\n"), "comment/whitespace file written")
	testing.expect(t, !sound.load_settings(path).enabled, "comments and surrounding whitespace are ignored")
	testing.expect(t, sound_test_write(path, "  sounds = off \n"), "sounds alias file written")
	testing.expect(t, !sound.load_settings(path).enabled, "sounds=off alias is understood")
}

@(test)
sound_table_renders_quiet_non_clipping_pcm :: proc(t: ^testing.T) {
	SAMPLE_RATE :: 44100
	buf := make([]f32, SAMPLE_RATE)
	defer delete(buf)

	seen := 0
	for name in sound.Sound_Name {
		expected := sound.sound_samples(name, SAMPLE_RATE)
		written := sound.render_pcm(name, SAMPLE_RATE, buf)
		testing.expectf(t, expected > 0 && written == expected, "%v renders its expected %d samples, got %d", name, expected, written)
		testing.expectf(t, written >= SAMPLE_RATE * 30 / 1000 && written <= SAMPLE_RATE * 150 / 1000,
			"%v length %d samples is 30..150 ms at %d Hz", name, written, SAMPLE_RATE)
		testing.expectf(t, written <= len(buf), "%v fits the render buffer", name)

		max_abs := f32(0)
		finite := true
		for i in 0 ..< written {
			v := buf[i]
			if math.is_nan(v) || math.is_inf(v) do finite = false
			if a := abs(v); a > max_abs do max_abs = a
		}
		testing.expectf(t, finite, "%v samples are all finite", name)
		testing.expectf(t, max_abs < 1.0, "%v does not clip (max abs %v)", name, max_abs)
		testing.expectf(t, max_abs <= 0.15, "%v stays quiet (max abs %v)", name, max_abs)
		testing.expectf(t, max_abs > 0.01, "%v is not silent (max abs %v)", name, max_abs)
		seen += 1
	}
	testing.expect(t, seen == int(sound.Sound_Name.Splash) + 1, "every sound enum entry was rendered")
}

@(test)
sound_new_ui_sounds_render_non_silent_quiet_pcm :: proc(t: ^testing.T) {
	SAMPLE_RATE :: 44100
	new_sounds := [?]sound.Sound_Name{.Add, .Delete, .Undo, .Redo, .Splash}
	buf := make([]f32, SAMPLE_RATE)
	defer delete(buf)

	for name in new_sounds {
		expected := sound.sound_samples(name, SAMPLE_RATE)
		written := sound.render_pcm(name, SAMPLE_RATE, buf)
		testing.expectf(t, expected > 0 && written > 0, "%v renders non-empty PCM", name)
		testing.expectf(t, written == expected, "%v renders its expected %d samples, got %d", name, expected, written)
		testing.expectf(t, written >= SAMPLE_RATE * 40 / 1000 && written <= SAMPLE_RATE * 150 / 1000,
			"%v length %d samples is 40..150 ms at %d Hz", name, written, SAMPLE_RATE)

		peak := f32(0)
		energy := f64(0)
		finite := true
		for i in 0 ..< written {
			v := buf[i]
			if math.is_nan(v) || math.is_inf(v) do finite = false
			av := abs(v)
			if av > peak do peak = av
			energy += f64(v) * f64(v)
		}
		testing.expectf(t, finite, "%v samples are all finite", name)
		testing.expectf(t, peak > 0, "%v has a nonzero peak", name)
		testing.expectf(t, energy > 0, "%v has nonzero energy", name)
		testing.expectf(t, peak <= 0.15, "%v stays quiet (max abs %v)", name, peak)
		testing.expectf(t, peak < 1.0, "%v does not clip (max abs %v)", name, peak)
	}
}

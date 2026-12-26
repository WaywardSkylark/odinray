// SPDX-License-Identifier: GPL-2.0-or-later
// WAV codec portions Copyright (C) 2005 Stuart Dalton
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package pakview

import "core:strings"
import "src:vorbis"

// All of a sound, ready to be played.
Sound :: struct {
	pcm:      []i16,    // both channels in turn
	channels: int,
	rate:     int,
}

// shortcut: half an hour of CD sound at most is decoded, all at once. Stream it when someone has longer ones.
@(private) MOST_SAMPLES :: 30 * 60 * 44100

seconds :: proc(s: Sound) -> f32 { return f32(len(s.pcm)) / f32(max(s.channels * s.rate, 1)) }

@(private)
load_sound :: proc(s: ^Sound, data: []byte) -> string {
	ok: bool
	s.pcm, s.channels, s.rate, ok = vorbis.decode(data, MOST_SAMPLES)
	if !ok do ok = load_wave(s, data)
	if !ok && !vorbis.HERE && strings.has_prefix(string(data), "OggS") do return "Ogg sounds can't be opened here yet."
	return "" if ok && len(s.pcm) > 0 else "It is damaged or not a sound the game can play."
}

// 8 or 16 bits, one or two channels, as the game reads them.
@(private)
load_wave :: proc(s: ^Sound, data: []byte) -> bool {
	word :: proc(b: []byte) -> int { return int(b[0]) | int(b[1]) << 8 }
	long :: proc(b: []byte) -> int { return word(b) | word(b[2:]) << 16 }
	if len(data) < 12 || string(data[:4]) != "RIFF" || string(data[8:12]) != "WAVE" do return false
	end := 8 + long(data[4:])
	if end > len(data) do return false
	width := 0
	for i := 12; i + 8 <= end; {
		tag, n := string(data[i:i + 4]), long(data[i + 4:])
		i += 8
		if n > end - i do return false
		b := data[i:i + n]
		if tag == "fmt " && width == 0 {
			if n < 16 || word(b) != 1 do return false
			s.channels, s.rate, width = word(b[2:]), long(b[4:]), word(b[14:]) / 8
			if width != 1 && width != 2 || s.channels != 1 && s.channels != 2 || s.rate < 1 || s.rate > 384000 do return false
		} else if tag == "data" && width != 0 {
			n = min(n / width, MOST_SAMPLES)
			s.pcm = make([]i16, n - n % s.channels)
			for &v, k in s.pcm do v = i16(word(b[2 * k:])) if width == 2 else (i16(b[k]) - 128) * 256
			return true
		}
		i += n + n & 1
	}
	return false
}

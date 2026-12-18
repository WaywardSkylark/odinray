// SPDX-License-Identifier: GPL-2.0-or-later
// Short synthesized UI sounds and the single SDL3 playback stream. No sample files: every sound
// is rendered from the sound_defs table below, the one place to retune pitch, length and level.
//
// Public API:
//   Sound_Name                         named sound ids (Click, Tab, Toggle_On, Toggle_Off, Error, Export_Done,
//                                      Add, Delete, Undo, Redo, Splash)
//   open_device() -> bool              init SDL audio, open one paused-then-resumed stream; false silently on failure
//   close_device()                     stop and destroy the stream and release pre-rendered audio
//   play(name: Sound_Name)             non-blocking; queues a voice, no-op when disabled or no device
//   set_enabled(on: bool)              enable/disable playback (does not open audio)
//   is_enabled() -> bool               current playback enable flag (default true)
//   sound_samples(name, sample_rate)   expected sample count of a sound at sample_rate
//   render_pcm(name, sample_rate, out) pure renderer for tests; writes mono f32 samples and returns
//                                      the number written (min of sound length and len(out))
package sound

import "base:runtime"
import "core:c"
import "core:math"
import "core:sync"
import sdl "vendor:sdl3"

// Format requested from SDL; SDL converts it to the device's own rate and layout.
SOUND_SAMPLE_RATE :: 48000
MAX_VOICES :: 8

Sound_Name :: enum { Click, Tab, Toggle_On, Toggle_Off, Error, Export_Done, Add, Delete, Undo, Redo, Splash }

@(private = "file")
Waveform :: enum { Sine, Triangle, Square }

@(private = "file")
MAX_STEPS :: 3

@(private = "file")
Sound_Step :: struct {
	start_ms:    f32,
	end_ms:      f32,
	freq_hz:     f32,
	freq_end_hz: f32,
}

@(private = "file")
Sound_Def :: struct {
	wave:         Waveform,
	duration_ms:  f32,
	freq_hz:      f32,
	freq_end_hz:  f32,
	attack_ms:    f32,
	release_ms:   f32,
	peak:         f32,
	// Optional stepped pattern (arpeggio or repeated chirps). When steps is empty the sound
	// is one continuous glide from freq_hz to freq_end_hz.
	step_fade_ms: f32,
	steps:        []Sound_Step,
}

// Retune all UI sounds here. Keep durations in 30..150 ms and peaks quiet (about 0.08..0.12).
@(private = "file")
sound_defs := [Sound_Name]Sound_Def{
	.Click = {
		wave = .Sine,
		duration_ms = 35,
		freq_hz = 900,
		freq_end_hz = 700,
		attack_ms = 1,
		release_ms = 34,
		peak = 0.10,
	},
	.Tab = {
		wave = .Triangle,
		duration_ms = 50,
		freq_hz = 480,
		freq_end_hz = 620,
		attack_ms = 2,
		release_ms = 48,
		peak = 0.09,
	},
	.Toggle_On = {
		wave = .Triangle,
		duration_ms = 75,
		freq_hz = 440,
		freq_end_hz = 740,
		attack_ms = 3,
		release_ms = 72,
		peak = 0.10,
	},
	.Toggle_Off = {
		wave = .Triangle,
		duration_ms = 70,
		freq_hz = 560,
		freq_end_hz = 360,
		attack_ms = 3,
		release_ms = 67,
		peak = 0.10,
	},
	.Error = {
		wave = .Square,
		duration_ms = 140,
		freq_hz = 196,
		freq_end_hz = 147,
		attack_ms = 2,
		release_ms = 138,
		peak = 0.08,
	},
	.Export_Done = {
		wave = .Sine,
		duration_ms = 150,
		freq_hz = 660,
		freq_end_hz = 990,
		attack_ms = 4,
		release_ms = 146,
		peak = 0.11,
	},
	.Add = {
		wave = .Triangle,
		duration_ms = 120,
		attack_ms = 2,
		release_ms = 18,
		peak = 0.10,
		step_fade_ms = 2,
		steps = []Sound_Step{
			{start_ms = 0, end_ms = 40, freq_hz = 523.25, freq_end_hz = 523.25},
			{start_ms = 40, end_ms = 80, freq_hz = 659.25, freq_end_hz = 659.25},
			{start_ms = 80, end_ms = 120, freq_hz = 783.99, freq_end_hz = 783.99},
		},
	},
	.Delete = {
		wave = .Triangle,
		duration_ms = 105,
		freq_hz = 760,
		freq_end_hz = 260,
		attack_ms = 2,
		release_ms = 20,
		peak = 0.09,
	},
	.Undo = {
		wave = .Square,
		duration_ms = 88,
		attack_ms = 1,
		release_ms = 8,
		peak = 0.09,
		step_fade_ms = 2,
		steps = []Sound_Step{
			{start_ms = 0, end_ms = 34, freq_hz = 660, freq_end_hz = 600},
			{start_ms = 50, end_ms = 84, freq_hz = 520, freq_end_hz = 460},
		},
	},
	.Redo = {
		wave = .Square,
		duration_ms = 88,
		attack_ms = 1,
		release_ms = 8,
		peak = 0.09,
		step_fade_ms = 2,
		steps = []Sound_Step{
			{start_ms = 0, end_ms = 34, freq_hz = 460, freq_end_hz = 520},
			{start_ms = 50, end_ms = 84, freq_hz = 600, freq_end_hz = 660},
		},
	},
	.Splash = {
		wave = .Triangle,
		duration_ms = 145,
		freq_hz = 280,
		freq_end_hz = 940,
		attack_ms = 4,
		release_ms = 30,
		peak = 0.10,
	},
}

// Expected length of `name` at `sample_rate`, rounded to whole samples.
sound_samples :: proc(name: Sound_Name, sample_rate: int) -> int {
	if sample_rate <= 0 do return 0
	def := sound_defs[name]
	n := int(math.round(f64(def.duration_ms) * f64(sample_rate) / 1000.0))
	return max(n, 1)
}

@(private = "file")
wave_value :: proc(wave: Waveform, phase: f64) -> f64 {
	switch wave {
	case .Sine:
		return math.sin(phase)
	case .Triangle:
		f := phase / (2 * math.PI)
		f -= math.floor(f)
		return 1 - 4 * abs(f - 0.5)
	case .Square:
		f := phase / (2 * math.PI)
		f -= math.floor(f)
		return 1 if f < 0.5 else -1
	}
	return 0
}

// Pure renderer: writes mono f32 samples of `name` at `sample_rate` into `out` and returns how
// many samples were written (the lesser of the sound's length and len(out)). Uses no SDL or
// audio state, so tests can exercise every sound without opening an audio device.
render_pcm :: proc(name: Sound_Name, sample_rate: int, out: []f32) -> int {
	total := sound_samples(name, sample_rate)
	n := min(total, len(out))
	if n <= 0 do return 0
	def := sound_defs[name]

	sr := f64(sample_rate)
	attack := int(math.round(f64(def.attack_ms) * sr / 1000.0))
	release := int(math.round(f64(def.release_ms) * sr / 1000.0))
	attack = clamp(attack, 0, total)
	release = clamp(release, 0, total)
	release_start := total - release

	if len(def.steps) == 0 {
		phase := 0.0
		for i in 0 ..< n {
			u := 0.0
			if total > 1 do u = f64(i) / f64(total - 1)
			freq := f64(def.freq_hz) + (f64(def.freq_end_hz) - f64(def.freq_hz)) * u

			env := 1.0
			if attack > 0 && i < attack do env *= f64(i) / f64(attack)
			if release > 0 && i >= release_start {
				env *= f64(total - 1 - i) / f64(release)
			}
			if i == total - 1 do env = 0

			sample := wave_value(def.wave, phase) * env * f64(def.peak)
			out[i] = f32(sample)
			phase += 2 * math.PI * freq / sr
		}
		return n
	}

	step_count := min(len(def.steps), MAX_STEPS)
	step_starts: [MAX_STEPS]int
	step_ends: [MAX_STEPS]int
	for s in 0 ..< step_count {
		step := def.steps[s]
		start := int(math.round(f64(step.start_ms) * sr / 1000.0))
		end := int(math.round(f64(step.end_ms) * sr / 1000.0))
		step_starts[s] = clamp(start, 0, total)
		step_ends[s] = clamp(end, 0, total)
	}
	fade := int(math.round(f64(def.step_fade_ms) * sr / 1000.0))

	phase := 0.0
	for i in 0 ..< n {
		env := 1.0
		if attack > 0 && i < attack do env *= f64(i) / f64(attack)
		if release > 0 && i >= release_start {
			env *= f64(total - 1 - i) / f64(release)
		}
		if i == total - 1 do env = 0

		active := -1
		for s in 0 ..< step_count {
			if i >= step_starts[s] && i < step_ends[s] {
				active = s
				break
			}
		}
		if active < 0 {
			out[i] = 0
			continue
		}

		start := step_starts[active]
		end := step_ends[active]
		limit := max(end - start, 1)
		u := 0.0
		if limit > 1 do u = f64(i - start) / f64(limit - 1)
		step := def.steps[active]
		freq := f64(step.freq_hz) + (f64(step.freq_end_hz) - f64(step.freq_hz)) * u

		if fade > 0 {
			if i - start < fade do env *= f64(i - start) / f64(fade)
			if end - 1 - i < fade do env *= f64(end - 1 - i) / f64(fade)
		}
		sample := wave_value(def.wave, phase) * env * f64(def.peak)
		out[i] = f32(sample)
		phase += 2 * math.PI * freq / sr
	}
	return n
}

@(private = "file")
Voice :: struct {
	sound:  Sound_Name,
	active: bool,
	pos:    int,
}

@(private = "file")
Sound_State :: struct {
	mutex:      sync.Mutex,
	stream:     ^sdl.AudioStream,
	voices:     [MAX_VOICES]Voice,
	pcm:        [Sound_Name][]f32,
	we_inited:  bool,
}

@(private = "file")
state: Sound_State

@(private = "file")
enabled := true

// The SDL audio thread pulls sample data here. It mixes the active voices into a small stack
// buffer under the state mutex and hands the bytes to SDL; it never allocates or blocks on the UI.
@(private = "file")
audio_callback :: proc "c" (userdata: rawptr, stream: ^sdl.AudioStream, additional_amount, total_amount: c.int) {
	_ = userdata
	_ = total_amount
	total_frames := int(additional_amount) / size_of(f32)
	if total_frames <= 0 do return

	CHUNK :: 512
	buf: [CHUNK]f32
	remaining := total_frames
	for remaining > 0 {
		n := min(remaining, CHUNK)
		sync.mutex_lock(&state.mutex)
		for i in 0 ..< n do buf[i] = 0
		for i in 0 ..< MAX_VOICES {
			v := &state.voices[i]
			if !v.active do continue
			samples := state.pcm[v.sound]
			if v.pos < 0 || v.pos >= len(samples) {
				v.active = false
				continue
			}
			m := min(n, len(samples) - v.pos)
			for j in 0 ..< m do buf[j] += samples[v.pos + j]
			v.pos += n
			if v.pos >= len(samples) do v.active = false
		}
		for i in 0 ..< n {
			if buf[i] > 1 do buf[i] = 1
			else if buf[i] < -1 do buf[i] = -1
		}
		sync.mutex_unlock(&state.mutex)

		_ = sdl.PutAudioStreamData(stream, cast(rawptr)&buf[0], c.int(n * size_of(f32)))
		remaining -= n
	}
}

@(private = "file")
free_rendered :: proc(rendered: [Sound_Name][]f32) {
	for name in Sound_Name {
		if rendered[name] != nil do delete(rendered[name], runtime.heap_allocator())
	}
}

// Open the one playback stream and pre-render every sound at SOUND_SAMPLE_RATE. Returns false
// quietly when no audio device is available; playback calls then stay no-ops.
open_device :: proc() -> bool {
	sync.mutex_lock(&state.mutex)
	already_open := state.stream != nil
	sync.mutex_unlock(&state.mutex)
	if already_open do return true

	rendered: [Sound_Name][]f32
	for name in Sound_Name {
		count := sound_samples(name, SOUND_SAMPLE_RATE)
		if count <= 0 {
			free_rendered(rendered)
			return false
		}
		buf := make([]f32, count, runtime.heap_allocator())
		if len(buf) != count {
			free_rendered(rendered)
			return false
		}
		if render_pcm(name, SOUND_SAMPLE_RATE, buf) != count {
			delete(buf, runtime.heap_allocator())
			free_rendered(rendered)
			return false
		}
		rendered[name] = buf
	}

	audio_was_inited := sdl.WasInit(sdl.INIT_AUDIO) != {}
	if !audio_was_inited {
		if !sdl.InitSubSystem(sdl.INIT_AUDIO) {
			free_rendered(rendered)
			return false
		}
	}

	spec := sdl.AudioSpec{format = .F32, channels = 1, freq = SOUND_SAMPLE_RATE}
	stream := sdl.OpenAudioDeviceStream(sdl.AUDIO_DEVICE_DEFAULT_PLAYBACK, &spec, audio_callback, nil)
	if stream == nil {
		if !audio_was_inited do sdl.QuitSubSystem(sdl.INIT_AUDIO)
		free_rendered(rendered)
		return false
	}

	sync.mutex_lock(&state.mutex)
	state.stream = stream
	state.pcm = rendered
	for &v in state.voices do v.active = false
	state.we_inited = !audio_was_inited
	sync.mutex_unlock(&state.mutex)

	if !sdl.ResumeAudioStreamDevice(stream) {
		sync.mutex_lock(&state.mutex)
		state.stream = nil
		state.we_inited = false
		for &v in state.voices do v.active = false
		sync.mutex_unlock(&state.mutex)
		sdl.DestroyAudioStream(stream)
		sync.mutex_lock(&state.mutex)
		state.pcm = {}
		sync.mutex_unlock(&state.mutex)
		free_rendered(rendered)
		if !audio_was_inited do sdl.QuitSubSystem(sdl.INIT_AUDIO)
		return false
	}
	return true
}

close_device :: proc() {
	sync.mutex_lock(&state.mutex)
	stream := state.stream
	state.stream = nil
	for &v in state.voices do v.active = false
	we_inited := state.we_inited
	state.we_inited = false
	sync.mutex_unlock(&state.mutex)

	if stream != nil do sdl.DestroyAudioStream(stream)

	sync.mutex_lock(&state.mutex)
	for name in Sound_Name {
		if state.pcm[name] != nil {
			delete(state.pcm[name], runtime.heap_allocator())
			state.pcm[name] = nil
		}
	}
	sync.mutex_unlock(&state.mutex)

	if we_inited do sdl.QuitSubSystem(sdl.INIT_AUDIO)
}

// Queue a short sound. It only records a voice and never waits on the audio device.
play :: proc(name: Sound_Name) {
	sync.mutex_lock(&state.mutex)
	defer sync.mutex_unlock(&state.mutex)
	if !enabled || state.stream == nil do return
	if len(state.pcm[name]) == 0 do return

	slot := -1
	for i in 0 ..< MAX_VOICES {
		if !state.voices[i].active {
			slot = i
			break
		}
	}
	if slot < 0 {
		// All voices busy: replace the one nearest its end.
		best_ratio := f64(-1)
		for i in 0 ..< MAX_VOICES {
			v := state.voices[i]
			n := len(state.pcm[v.sound])
			ratio := f64(1)
			if n > 0 do ratio = f64(v.pos) / f64(n)
			if ratio > best_ratio {
				best_ratio = ratio
				slot = i
			}
		}
	}
	state.voices[slot] = Voice{sound = name, active = true, pos = 0}
}

set_enabled :: proc(on: bool) {
	sync.mutex_lock(&state.mutex)
	enabled = on
	sync.mutex_unlock(&state.mutex)
}

is_enabled :: proc() -> bool {
	sync.mutex_lock(&state.mutex)
	defer sync.mutex_unlock(&state.mutex)
	return enabled
}

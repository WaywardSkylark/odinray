// SPDX-License-Identifier: GPL-2.0-or-later
// Stands in for Pakdin's Ogg decoder, which is C code that this build does without. The package views (src/pakview)
// say so where they would show an Ogg sound.
package vorbis

HERE :: false

decode :: proc(data: []byte, most: int, allocator := context.allocator) -> (pcm: []i16, channels, rate: int, ok: bool) { return }

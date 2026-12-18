// SPDX-License-Identifier: GPL-2.0-or-later
// Picture exposure: a linear gain followed by a gentle highlight shoulder so lamps roll off
// instead of clipping flat white.
package scene

import "core:math"

// Below the knee the tone curve is the identity; above it the slope rolls off to zero and the
// channel approaches EXPOSURE_CEIL without reaching 1.0.
EXPOSURE_KNEE :: f32(0.75)
EXPOSURE_CEIL :: f32(0.96)

@(private)
exposure_channel :: proc(x: f32) -> f32 {
	if x <= 0 do return 0
	if x <= EXPOSURE_KNEE do return x
	span := EXPOSURE_CEIL - EXPOSURE_KNEE
	return EXPOSURE_KNEE + span * (1 - math.exp(-(x - EXPOSURE_KNEE) / span))
}

// Apply `stops` of exposure to a linear colour. Zero stops returns the colour untouched, so the
// no-exposure picture stays byte-identical to the one before exposure existed.
exposure_color :: proc(c: Vec3, stops: f32) -> Vec3 {
	if stops == 0 do return c
	scale := math.pow(2, stops)
	return {
		exposure_channel(c.x * scale),
		exposure_channel(c.y * scale),
		exposure_channel(c.z * scale),
	}
}

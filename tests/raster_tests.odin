// SPDX-License-Identifier: MIT
// Self-tests for the viewport: ./build.sh test
package tests

import "core:testing"
import "src:raster"
import "src:scene"

@(test)
the_viewport_fills_its_target :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	v := raster.target_make(64, 36)
	defer raster.target_destroy(&v)
	raster.draw(&v, &s)
	testing.expect(t, v.color[0] != 0 && v.color[len(v.color) - 1] != 0, "the sky is painted top to bottom")
}

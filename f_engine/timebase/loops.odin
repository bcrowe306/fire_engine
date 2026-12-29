package timebase

import "core:math"

// A tempo for a loop `seconds` long, from its length alone: the one that
// makes it a power-of-two number of beats (1 to 64) and is nearest `near`,
// between 70 and 180 BPM. 0 if none fits.
guess_bpm :: proc "contextless" (seconds, near: f64) -> f64 {
	if seconds <= 0 do return 0
	best, dist := 0.0, max(f64)
	for beats := 1.0; beats <= 64; beats *= 2 {
		bpm := 60 * beats / seconds
		if bpm < 70 || bpm > 180 do continue
		if d := abs(bpm - near); d < dist do best, dist = bpm, d
	}
	return best
}

// The beats a loop `seconds` long is meant to be at `bpm`: the nearest power
// of two (1 to 64), if its length is within about a third of that. 0 for a
// one-shot, or a length that doesn't fit.
loop_beats :: proc "contextless" (seconds, bpm: f64) -> f64 {
	if seconds <= 0 || bpm <= 0 do return 0
	beats := seconds * bpm / 60
	if beats < 0.75 do return 0
	best := math.pow(2, math.round(math.log2(beats)))
	if best < 1 || best > 64 do return 0
	ratio := beats / best
	return best if ratio > 0.75 && ratio < 1.34 else 0
}

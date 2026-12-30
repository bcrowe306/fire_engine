package test_timebase

import "core:math"
import "core:testing"

import tb "fire:timebase"
import kit "fire:testkit"

@(test)
samples_seconds_round_trip :: proc(t: ^testing.T) {
	for s in ([]tb.Sample_Time{0, 1, 47999, 48000, 1 << 40}) {
		secs := tb.samples_to_seconds(s, 48000)
		testing.expect_value(t, tb.seconds_to_samples(secs, 48000), s)
	}
}

@(test)
ticks_round_trip :: proc(t: ^testing.T) {
	testing.expect_value(t, tb.beats_to_ticks(1.5), tb.Ticks(1440))
	testing.expect_value(t, tb.ticks_to_beats(240), tb.Beats(0.25))
	testing.expect_value(t, tb.beats_to_ticks(tb.ticks_to_beats(12345, 480), 480), tb.Ticks(12345))
}

@(test)
constant_tempo :: proc(t: ^testing.T) {
	m: tb.Tempo_Map
	tb.tempo_map_init(&m, 120)
	defer tb.tempo_map_destroy(&m)

	kit.expect_near(t, f64(tb.beats_to_seconds(&m, 4)), 2.0, 1e-12, "4 beats @120")
	kit.expect_near(t, f64(tb.seconds_to_beats(&m, 1.5)), 3.0, 1e-12, "1.5 s @120")
	testing.expect_value(t, tb.beats_to_samples(&m, 1, 48000), tb.Sample_Time(24000))
}

@(test)
tempo_change :: proc(t: ^testing.T) {
	m: tb.Tempo_Map
	tb.tempo_map_init(&m, 120)
	defer tb.tempo_map_destroy(&m)
	tb.tempo_map_set_tempo(&m, 4, 60) // 4 beats @120 = 2 s, then 60 bpm

	kit.expect_near(t, f64(tb.beats_to_seconds(&m, 6)), 4.0, 1e-12, "2 s + 2 beats @60")
	kit.expect_near(t, f64(tb.seconds_to_beats(&m, 4.0)), 6.0, 1e-12, "inverse")
	kit.expect_near(t, tb.tempo_at(&m, 5), 60, 1e-12, "tempo after change")
}

// A linear ramp has a closed form; check it against brute-force integration.
@(test)
tempo_ramp_matches_numeric_integration :: proc(t: ^testing.T) {
	m: tb.Tempo_Map
	tb.tempo_map_init(&m, 100)
	defer tb.tempo_map_destroy(&m)
	tb.tempo_map_set_tempo(&m, 0, 100, ramp_to = 200)
	tb.tempo_map_set_tempo(&m, 8, 200)

	steps := 1_000_000
	db := 8.0 / f64(steps)
	secs := 0.0
	for i in 0 ..< steps {
		b := (f64(i) + 0.5) * db
		secs += 60.0 / (100 + 100 * b / 8) * db
	}
	kit.expect_near(t, f64(tb.beats_to_seconds(&m, 8)), secs, 1e-9, "ramp duration")
	kit.expect_near(t, tb.tempo_at(&m, 4), 150, 1e-12, "mid-ramp tempo")

	for b in ([]f64{0, 0.25, 3.3, 7.99, 8, 12.5}) {
		back := tb.seconds_to_beats(&m, tb.beats_to_seconds(&m, tb.Beats(b)))
		kit.expect_near(t, f64(back), b, 1e-9, "ramp round trip")
	}
}

@(test)
bbt_with_meter_change :: proc(t: ^testing.T) {
	m: tb.Tempo_Map
	tb.tempo_map_init(&m, 120, {4, 4})
	defer tb.tempo_map_destroy(&m)
	tb.tempo_map_set_meter(&m, 2, {7, 8}) // bars 0,1 in 4/4 (8 beats), then 7/8 (3.5 beats/bar)

	testing.expect_value(t, tb.beats_to_bbt(&m, 0), tb.Bar_Beat_Tick{0, 0, 0})
	testing.expect_value(t, tb.beats_to_bbt(&m, 5.5), tb.Bar_Beat_Tick{1, 1, 480})
	testing.expect_value(t, tb.beats_to_bbt(&m, 8), tb.Bar_Beat_Tick{2, 0, 0})
	// 8 + 3.5 + 1.0 beats = bar 3, two eighth-notes in
	testing.expect_value(t, tb.beats_to_bbt(&m, 12.5), tb.Bar_Beat_Tick{3, 2, 0})

	for b in ([]f64{0, 1.25, 7.75, 8, 9.5, 11.5, 20.125}) {
		bbt := tb.beats_to_bbt(&m, tb.Beats(b))
		kit.expect_near(t, f64(tb.bbt_to_beats(&m, bbt)), b, 1e-9, "bbt round trip")
	}
	_ = math.PI
}

@(test)
a_meter_change_cuts_a_bar_short :: proc(t: ^testing.T) {
	m: tb.Tempo_Map
	tb.tempo_map_init(&m, 120, {4, 4})
	defer tb.tempo_map_destroy(&m)
	// Bars at 0, 4, 6 (3/4), 9, 10 (7/8), 13.5: set out of order.
	tb.tempo_map_set_meter_at(&m, 10, {7, 8})
	tb.tempo_map_set_meter_at(&m, 6, {3, 4})
	for b, i in ([]f64{0, 4, 6, 9, 10, 13.5}) {
		testing.expect_value(t, tb.beats_to_bbt(&m, tb.Beats(b)), tb.Bar_Beat_Tick{i64(i), 0, 0})
		testing.expect_value(t, tb.bbt_to_beats(&m, {i64(i), 0, 0}), tb.Beats(b))
	}
	testing.expect_value(t, tb.beats_to_bbt(&m, 5.5), tb.Bar_Beat_Tick{1, 1, 480})
	testing.expect_value(t, tb.beats_to_bbt(&m, 6 - 1e-7), tb.Bar_Beat_Tick{2, 0, 0}) // rounds into the next bar
	for b in ([]f64{0, 1.25, 5.75, 6, 8.5, 9.5, 10, 12.5, 20.125}) {
		kit.expect_near(t, f64(tb.bbt_to_beats(&m, tb.beats_to_bbt(&m, tb.Beats(b)))), b, 1e-9, "bbt round trip")
	}
	// On a bar line it is the same as by bar; replaced, the later ones stay.
	tb.tempo_map_set_meter_at(&m, 6, {4, 4})
	testing.expect_value(t, len(m.meters), 3)
	testing.expect_value(t, m.meter_beats[2], tb.Beats(10))
	testing.expect_value(t, m.meters[2], tb.Meter_Point{bar = 3, meter = {7, 8}})
	tb.tempo_map_set_meter_at(&m, 0, {2, 4})
	testing.expect_value(t, m.meters[1], tb.Meter_Point{bar = 3, meter = {4, 4}})
}

// A song going round a loop: every pass has the song's tempos, seconds and
// bar lines.
@(test)
a_map_unrolls_round_a_loop :: proc(t: ^testing.T) {
	song, m: tb.Tempo_Map
	tb.tempo_map_init(&song, 120, {4, 4})
	tb.tempo_map_init(&m, 77, {5, 4}) // (what it had goes)
	defer tb.tempo_map_destroy(&song)
	defer tb.tempo_map_destroy(&m)
	tb.tempo_map_set_tempo(&song, 4, 60, 180) // a ramp over the loop's end
	tb.tempo_map_set_tempo(&song, 12, 180)
	tb.tempo_map_set_meter_at(&song, 6, {3, 4}) // bars at 0, 4, 6, 9, 12...
	testing.expect_value(t, tb.tempo_map_unroll(&m, &song, {{0, 10}, {5, 10}, {5, 10}, {5, 10}}), nil)
	first := tb.beats_to_seconds(&song, 10)
	pass := first - tb.beats_to_seconds(&song, 5)
	for k in 0 ..< 3 {
		at := tb.Beats(10 + 5 * k)
		for x in ([]f64{0, 0.5, 1, 2.25, 4, 4.75}) {
			kit.expect_near(t, tb.tempo_at(&m, at + tb.Beats(x)), tb.tempo_at(&song, tb.Beats(5 + x)), 1e-9, "tempo")
			want := first + tb.Seconds(k) * pass + tb.beats_to_seconds(&song, tb.Beats(5 + x)) - tb.beats_to_seconds(&song, 5)
			kit.expect_near(t, f64(tb.beats_to_seconds(&m, at + tb.Beats(x))), f64(want), 1e-9, "seconds")
		}
		// The loop's start begins a bar; then the song's at 6 and 9.
		for x in ([]f64{0, 1, 4}) {
			bbt := tb.beats_to_bbt(&m, at + tb.Beats(x))
			testing.expectf(t, bbt.beat == 0 && bbt.tick == 0, "pass %d: a bar at %v (%v)", k, x, bbt)
		}
		meter, _, _ := tb.meter_at_beat(&m, at + 0.5)
		testing.expect_value(t, meter, tb.Meter{4, 4})
		meter, _, _ = tb.meter_at_beat(&m, at + 1.5)
		testing.expect_value(t, meter, tb.Meter{3, 4})
	}
	// Once through, it is the song (and goes on as it does); later, from there.
	tb.tempo_map_unroll(&m, &song, {{0, 1}})
	for x in ([]f64{0, 5, 8, 11, 30}) {
		testing.expect_value(t, tb.tempo_at(&m, tb.Beats(x)), tb.tempo_at(&song, tb.Beats(x)))
		testing.expect_value(t, tb.beats_to_bbt(&m, tb.Beats(x)), tb.beats_to_bbt(&song, tb.Beats(x)))
	}
	tb.tempo_map_unroll(&m, &song, {{0, 1}}, at = 3)
	testing.expect_value(t, tb.tempo_at(&m, 2), 120)
	kit.expect_near(t, tb.tempo_at(&m, 9), tb.tempo_at(&song, 6), 1e-9, "from beat 3")
	testing.expect_value(t, tb.beats_to_bbt(&m, 3), tb.Bar_Beat_Tick{1, 0, 0})
}

@(test)
loops_are_measured_in_beats :: proc(t: ^testing.T) {
	testing.expect_value(t, tb.loop_beats(2, 120), 4)   // one bar
	testing.expect_value(t, tb.loop_beats(2.2, 120), 4) // close enough
	testing.expect_value(t, tb.loop_beats(4, 120), 8)
	testing.expect_value(t, tb.loop_beats(0.2, 120), 0) // a one-shot
	testing.expect_value(t, tb.loop_beats(3, 120), 0)   // 6 beats: no power of two near it
	testing.expect_value(t, tb.loop_beats(64, 120), 0)  // 128 beats: too long
	testing.expect_value(t, tb.loop_beats(2, 0), 0)
}

@(test)
a_loops_tempo_is_guessed_from_its_length :: proc(t: ^testing.T) {
	kit.expect_near(t, tb.guess_bpm(2.4, 120), 100, 1e-9, "4 beats in 2.4 s")
	// 1.6 s: 75 BPM (2 beats) or 150 (4): the nearer.
	kit.expect_near(t, tb.guess_bpm(1.6, 80), 75, 1e-9, "near 80")
	kit.expect_near(t, tb.guess_bpm(1.6, 140), 150, 1e-9, "near 140")
	testing.expect_value(t, tb.guess_bpm(0.2, 120), 0) // one beat would be 300 BPM
	testing.expect_value(t, tb.guess_bpm(0, 120), 0)
}

package test_pads_model

import "core:math"
import "core:path/filepath"
import "core:testing"

import app "app:core"
import "fire:clip"
import fc "fire:core"
import tb "fire:timebase"
import "fire:transport"
import pm "../../apps/pads/model"

// A song of `beats` beats (sequence 1, a bar, round and round), in song
// mode with the transport's loop `loop`.
@(private)
song_rig :: proc(t: ^testing.T, name: string, beats: int, loop: bool) -> ^Rig {
	r := blips(t, name)
	m := &r.m
	pm.song_add(m, 0, repeats = beats / 4)
	m.project.song_mode = true
	m.project.transport.loop = loop
	m.engine.seq_dirty = true
	return r
}

// The timeline's position after `seconds` of playing from the top.
@(private)
beat_after :: proc(r: ^Rig, seconds: f64) -> f64 {
	pm.play(&r.m.engine)
	render_synced(r, int(seconds * 48_000), 480)
	pos, _, _ := transport.timeline_status(r.m.engine.host.clock, r.m.engine.timeline)
	return f64(pos)
}

@(test)
the_tempo_lane_steps_and_ramps :: proc(t: ^testing.T) {
	pts := []pm.Tempo_Point{{0, 120, false}, {8, 60, true}, {16, 120, false}}
	testing.expect_value(t, pm.tempo_in(pts, 4), 120)
	testing.expect_value(t, pm.tempo_in(pts, 12), 90) // halfway up the ramp
	testing.expect_value(t, pm.tempo_in(pts, 20), 120)
	// Played: 8 beats at 120 (4 s), then 60: 2 s on is 2 beats further.
	r := song_rig(t, "tempo_step", 32, false)
	defer rig_destroy(r)
	m := &r.m
	pm.tempo_point_add(m, {0, 120, false})
	pm.tempo_point_add(m, {8, 60, false})
	testing.expect_value(t, m.project.song.tempo_count, 2)
	b := beat_after(r, 6)
	testing.expectf(t, abs(b - 10) < 0.02, "8 beats at 120, 2 at 60 (%v)", b)
	pm.stop(&m.engine)
	// A ramp from 120 to 240 over 8 beats takes 4·ln 2 s.
	pm.tempo_point_set(m, 0, {0, 120, true})
	pm.tempo_point_set(m, 1, {8, 240, false})
	app.seal(&m.history)
	b = beat_after(r, 4 * math.LN2)
	testing.expectf(t, abs(b - 8) < 0.02, "the ramp's 8 beats in 4 ln 2 s (%v)", b)
}

@(test)
the_tempo_follows_the_loop_round :: proc(t: ^testing.T) {
	// 120 up to beat 6, 60 from there; looping beats 4..8. The first pass
	// (0..8) takes 3 + 2 s; each pass after (4..8) 1 + 2 s.
	r := song_rig(t, "tempo_loop", 16, true)
	defer rig_destroy(r)
	m := &r.m
	pm.tempo_point_add(m, {0, 120, false})
	pm.tempo_point_add(m, {6, 60, false})
	pm.set_song_loop(m, true, 4, 8)
	b := beat_after(r, 6)
	testing.expectf(t, abs(b - 10) < 0.02, "the second pass at 120 again (%v)", b)
	render_synced(r, 2 * 48_000, 480)
	pos, _, _ := transport.timeline_status(m.engine.host.clock, m.engine.timeline)
	testing.expectf(t, abs(f64(pos) - 12) < 0.02, "then 60 (%v)", pos)
	// Past a few passes the map is laid out further.
	render_synced(r, 30 * 48_000, 2400)
	pos, _, _ = transport.timeline_status(m.engine.host.clock, m.engine.timeline)
	testing.expectf(t, abs(f64(pos) - (12 + 40)) < 0.05, "ten passes more (%v)", pos)
	// No lane: the project's tempo.
	pm.stop(&m.engine)
	for m.project.song.tempo_count > 1 do pm.tempo_point_remove(m, m.project.song.tempo_count - 1)
	pm.tempo_point_remove(m, 0)
	testing.expect_value(t, m.project.song.tempo_count, 0)
	testing.expect_value(t, pm.song_tempo_at(&m.project, 5), m.project.bpm)
}

@(test)
the_time_signature_lane_plays :: proc(t: ^testing.T) {
	r := song_rig(t, "song_meters_play", 8, false)
	defer rig_destroy(r)
	m := &r.m
	pm.song_add(m, 0, repeats = 3) // beats 8..20
	pm.meter_set(m, 8, {3, 4})
	testing.expect_value(t, pm.song_meter_at(&m.project, 9), pm.Time_Sig{3, 4})
	testing.expect_value(t, pm.song_meter_at(&m.project, 2), m.project.transport.time_sig)
	mp := pm.song_tempo_map(&m.project, pm.plan_song(&m.project, 0), 1)
	testing.expect(t, len(mp.meters) == 2 && mp.meters[1].bar == 2 && mp.meters[1].meter.numerator == 3, "3/4 from bar 3")
	// The clock's bars follow it: beat 11 is bar 3 + 1 bar of 3/4.
	pm.play(&m.engine)
	render_synced(r, int(5.5 * 48_000), 480) // beat 11
	st := transport.status(m.engine.host.clock)
	testing.expectf(t, st.meter.numerator == 3, "3/4 while it plays (%v)", st.meter)
}

@(test)
markers_and_the_loop_range_are_kept :: proc(t: ^testing.T) {
	r := song_rig(t, "song_markers", 16, true)
	defer rig_destroy(r)
	m := &r.m
	testing.expect_value(t, pm.marker_add(m, 8, "Chorus"), 0)
	testing.expect_value(t, pm.marker_add(m, 0, "Intro"), 0) // in order
	pm.marker_add(m, 12, "Outro")
	testing.expect_value(t, pm.marker_name(&m.project.song.markers[1]), "Chorus")
	testing.expect_value(t, pm.marker_next(&m.project, 0), 1)
	testing.expect_value(t, pm.marker_next(&m.project, 9, back = true), 1)
	testing.expect_value(t, pm.marker_next(&m.project, 12), -1)
	pm.marker_move(m, 2, 4) // Outro before Chorus now
	app.seal(&m.history)
	testing.expect_value(t, pm.marker_name(&m.project.song.markers[1]), "Outro")
	pm.marker_rename(m, 1, "Bridge")
	pm.set_song_loop(m, true, 12, 4) // (either way round)
	testing.expect(t, m.project.song.loop_start == 4 && m.project.song.loop_end == 12)
	pm.tempo_point_add(m, {0, 100, true})
	pm.tempo_point_add(m, {8, 140, false})
	pm.meter_set(m, 0, {7, 8})
	testing.expect_value(t, pm.model_save(m), fc.Error.None)
	r2 := rig_make(t, "song_markers_load")
	defer rig_destroy(r2)
	testing.expect_value(t, pm.model_load(&r2.m, m.project.dir), fc.Error.None)
	s := r2.m.project.song
	testing.expect_value(t, s.marker_count, 3)
	testing.expect_value(t, pm.marker_name(&s.markers[1]), "Bridge")
	testing.expect(t, s.loop_on && s.loop_start == 4 && s.loop_end == 12)
	testing.expect(t, s.tempo_count == 2 && s.tempo[0].ramp && s.tempo[1].bpm == 140)
	testing.expect(t, s.meter_count == 1 && s.meters[0].sig == pm.Time_Sig{7, 8}, "the time signature lane")
	// Undone: the loop range goes.
	app.undo(&m.history)
	app.undo(&m.history)
	app.undo(&m.history)
	app.undo(&m.history)
	testing.expect(t, !m.project.song.loop_on)
}

@(test)
an_export_lasts_as_long_as_the_song_plays :: proc(t: ^testing.T) {
	r := song_rig(t, "song_export_length", 16, false)
	defer rig_destroy(r)
	m := &r.m
	pm.tempo_point_add(m, {0, 120, false})
	pm.tempo_point_add(m, {8, 60, false}) // 4 s, then 8 s
	testing.expect(t, abs(pm.song_seconds(&m.project) - 12) < 1e-9)
	x: pm.Export
	path := fmt_path(r, "song.wav")
	if !testing.expect(t, pm.export_begin(m, &x, {source = .Song, encoding = .Float32}, path)) do return
	defer pm.export_destroy(&x)
	testing.expect_value(t, x.frames, 12 * 48_000)
	for !x.finished && !x.failed do pm.export_step(m, &x)
	pm.export_finish(m, &x)
}

@(private)
fmt_path :: proc(r: ^Rig, name: string) -> string {
	p, _ := filepath.join({r.dir, name}, context.temp_allocator)
	return p
}

// A time signature changed ahead of another leaves a bar cut short before
// it: 7/8 from the start, 3/4 from beat 8 (two bars of 7/8 and one of a
// single beat).
@(private)
cut_bar_rig :: proc(t: ^testing.T, name: string, loop: bool) -> ^Rig {
	r := song_rig(t, name, 20, loop)
	m := &r.m
	pm.meter_set(m, 8, {3, 4})
	pm.meter_set(m, 0, {7, 8})
	return r
}

@(test)
the_engines_bars_are_the_rulers :: proc(t: ^testing.T) {
	r := cut_bar_rig(t, "song_cut_bar", false)
	defer rig_destroy(r)
	m := &r.m
	bars := pm.song_bars(&m.project)
	testing.expect(t, len(bars) > 3 && bars[2] == 7 && bars[3] == 8, "the ruler's third bar is cut short")
	mp := pm.song_tempo_map(&m.project, pm.plan_song(&m.project, 0), 1)
	for b, i in bars {
		got := tb.beats_to_bbt(&mp, tb.Beats(b))
		testing.expectf(t, got == {i64(i), 0, 0}, "bar %d starts at beat %v: the engine has %v", i, b, got)
	}
	// Round a loop from the middle of a bar to the middle of one: every
	// pass has the ruler's bars.
	m.project.transport.loop = true
	pm.set_song_loop(m, true, 9, 13) // (bars at 8, 11 and 14)
	mp = pm.song_tempo_map(&m.project, pm.plan_song(&m.project, 0), 4)
	for pass in 0 ..< 3 {
		at := 13 + 4 * f64(pass)
		for x in ([]f64{at, at + 2}) { // the loop's start, and the bar at beat 11
			got := tb.beats_to_bbt(&mp, tb.Beats(x))
			testing.expectf(t, got.beat == 0 && got.tick == 0, "pass %d: a bar starts at %v (%v)", pass, x, got)
		}
		got := tb.beats_to_bbt(&mp, tb.Beats(at + 3))
		testing.expectf(t, got.beat == 1 && got.tick == 0, "pass %d: %v is a bar's second beat (%v)", pass, at + 3, got)
	}
}

@(test)
a_tempo_ramp_past_the_songs_end_plays :: proc(t: ^testing.T) {
	r := song_rig(t, "song_ramp_past_end", 8, false)
	defer rig_destroy(r)
	m := &r.m
	pm.tempo_point_add(m, {0, 120, true})
	pm.tempo_point_add(m, {16, 240, false}) // the song ends halfway up
	mp := pm.song_tempo_map(&m.project, pm.plan_song(&m.project, 0), 1)
	testing.expect_value(t, tb.tempo_at(&mp, 4), pm.song_tempo_at(&m.project, 4))
	testing.expect(t, abs(f64(tb.beats_to_seconds(&mp, 8)) - pm.song_seconds(&m.project)) < 1e-9, "as long as an export of it")
}

// A ramp the loop's end cuts, no point in between: it climbs as it does in
// the song, up to there, every time round.
@(test)
a_tempo_ramp_over_the_loops_end_plays :: proc(t: ^testing.T) {
	r := song_rig(t, "song_ramp_over_loop", 16, true)
	defer rig_destroy(r)
	m := &r.m
	pm.tempo_point_add(m, {0, 60, true})
	pm.tempo_point_add(m, {16, 220, false}) // 10 BPM a beat
	pm.set_song_loop(m, true, 4, 8)
	mp := pm.song_tempo_map(&m.project, pm.plan_song(&m.project, 0), 4)
	for x in ([][2]f64{{0, 60}, {2, 80}, {4, 100}, {7, 130}, {8, 100}, {10, 120}, {13, 110}}) {
		got := tb.tempo_at(&mp, tb.Beats(x[0]))
		testing.expectf(t, abs(got - x[1]) < 1e-9, "at beat %v: %v, not %v", x[0], got, x[1])
	}
}

@(test)
a_songs_midi_file_has_its_time_signatures :: proc(t: ^testing.T) {
	r := cut_bar_rig(t, "song_midi_meters", false)
	defer rig_destroy(r)
	m := &r.m
	pm.tempo_point_add(m, {0, 120, false})
	pm.tempo_point_add(m, {8, 60, false})
	pm.add_note(m, 0, {start = 0, length = 0.5, pad = 0, velocity = 0.8, probability = 1})
	path := fmt_path(r, "song.mid")
	testing.expect(t, pm.export_midi(m, path, -1) > 0)
	mf, err := clip.midi_file_read(path)
	if !testing.expect_value(t, err, clip.File_Error.None) do return
	defer clip.midi_file_destroy(&mf)
	for b in ([]f64{0, 6, 7.5, 8, 12}) {
		got, _, _ := tb.meter_at_beat(&mf.tempo_map, tb.Beats(b))
		want := pm.song_meter_at(&m.project, b)
		testing.expectf(t, int(got.numerator) == int(want.num) && int(got.denominator) == int(want.den), "at beat %v: %v, want %v", b, got, want)
	}
	testing.expect(t, abs(tb.tempo_at(&mf.tempo_map, 4) - 120) < 1e-3 && abs(tb.tempo_at(&mf.tempo_map, 9) - 60) < 1e-3, "and its tempos")
}

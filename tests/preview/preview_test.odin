package test_preview

import "core:math"
import "core:os"
import "core:path/filepath"
import "core:testing"

import "fire:audiofile"
import "fire:core"
import "fire:preview"
import "fire:stretch"
import kit "fire:testkit"

// A clip of a second of a 441 Hz sine at 44.1 kHz, the right side inverted.
@(private)
sine_clip :: proc() -> ^preview.Clip {
	c, _ := preview.clip_make(44_100, 44_100)
	kit.sine(c.data[0], 44_100, 441, 0.5)
	for v, i in c.data[0] do c.data[1][i] = -v
	return c
}

// A player with that clip given to it.
@(private)
make_player :: proc(_: rawptr) -> core.Node {
	node, p := preview.player_create()
	preview.player_play(p, sine_clip())
	return node
}

@(private)
silence :: proc(frames: int) -> kit.Audio_Buffer {
	return kit.buffer_make(0, frames, 48_000, context.temp_allocator)
}

// A WAV of a 500 Hz sine (each channel half the last's level).
@(private)
tone_file :: proc(name: string, seconds: f64, channels := 2) -> string {
	dir, _ := filepath.join({kit.artifacts_root(), "preview"}, context.temp_allocator)
	_ = os.make_directory_all(dir)
	path, _ := filepath.join({dir, name}, context.temp_allocator)
	a := audiofile.Audio{sample_rate = 48_000, channels = make([][]f32, channels, context.temp_allocator)}
	for &c, k in a.channels {
		c = make([]f32, int(seconds * 48_000), context.temp_allocator)
		kit.sine(c, 48_000, 500, 0.5 / f64(k + 1))
	}
	audiofile.write_file(path, a)
	return path
}

@(private)
to_fit :: proc(input, output: [][]f32, sample_rate: f64) -> bool {
	return stretch.stretch_to_fit(input, output, sample_rate)
}

@(test)
plays_a_clip_once_at_the_engine_rate :: proc(t: ^testing.T) {
	cfg := kit.default_render_config()
	node := make_player(nil)
	defer core.node_destroy(&node)
	out, rep := kit.render(&node, silence(60_000), cfg, context.temp_allocator)
	kit.expect_clean_render(t, rep)
	x := out.channels[0]
	// One second of it at 48 kHz, its pitch kept; then silence.
	amp := kit.tone_amplitude(x[4_800:][:24_000], 48_000, 441)
	testing.expectf(t, abs(amp - 0.5) < 0.02, "441 Hz at 48 kHz (%v)", amp)
	testing.expect(t, kit.peak(x[47_000:48_000]) > 0.4, "up to its end")
	testing.expect(t, kit.peak(x[48_100:]) == 0, "it ends after its second")
	testing.expect(t, abs(f64(out.channels[1][1000]) + f64(x[1000])) < 1e-6, "stereo kept")
	kit.expect_block_invariant(t, {create = make_player}, silence(60_000), cfg,
		{kit.Fixed_Blocks{512}, kit.Fixed_Blocks{1}, kit.Random_Blocks{seed = 3, min = 0, max = 512}})
}

@(test)
silent_with_nothing_to_play :: proc(t: ^testing.T) {
	node, p := preview.player_create()
	defer core.node_destroy(&node)
	out, rep := kit.render(&node, silence(2_000), kit.default_render_config(), context.temp_allocator)
	kit.expect_clean_render(t, rep)
	testing.expect(t, kit.peak(out.channels[0]) == 0 && kit.peak(out.channels[1]) == 0, "silence")
	testing.expect(t, !preview.player_playing(p) && preview.player_position(p) == -1, "not playing")
}

// What a block hook does to the player, and what it saw.
@(private)
Script :: struct {
	p:         ^preview.Player,
	seen:      int, // player_position after the 2nd block
	mid, last: bool, // player_playing after the 4th block, and the last
}

@(test)
stopping_fades_out :: proc(t: ^testing.T) {
	node, p := preview.player_create()
	defer core.node_destroy(&node)
	preview.player_play(p, sine_clip())
	testing.expect(t, preview.player_playing(p), "about to play")
	s := Script{p = p}
	cfg := kit.default_render_config()
	cfg.blocks = kit.Fixed_Blocks{480}
	cfg.user = &s
	cfg.after_block = proc(user: rawptr, block: int, _: ^core.Process_Context) {
		s := (^Script)(user)
		if block == 1 do s.seen = preview.player_position(s.p)
		if block == 3 {
			s.mid = preview.player_playing(s.p)
			preview.player_stop(s.p) // (after frame 1920)
		}
		s.last = preview.player_playing(s.p)
	}
	out, rep := kit.render(&node, silence(4_800), cfg, context.temp_allocator)
	kit.expect_clean_render(t, rep)
	x := out.channels[0]
	testing.expectf(t, s.seen == 882, "960 frames at 48 kHz are 882 of the clip's (%d)", s.seen)
	testing.expect(t, s.mid && !s.last, "playing, then not")
	testing.expect(t, kit.peak(x[1_920:2_040]) > 0.25 && kit.peak(x[2_120:2_176]) < 0.13, "a fade")
	testing.expect(t, kit.peak(x[2_176:]) == 0, "then silence, 256 frames later")
	step: f32
	for i in 1 ..< len(x) do step = max(step, abs(x[i] - x[i - 1]))
	testing.expectf(t, step < 0.035, "no click (%v)", step) // (the sine's own steepest: 0.029)
}

@(test)
a_newer_clip_replaces_the_last :: proc(t: ^testing.T) {
	node, p := preview.player_create()
	defer core.node_destroy(&node)
	preview.player_play(p, sine_clip())
	preview.player_play(p, sine_clip()) // (before it was looked at: the first is freed)
	s := Script{p = p}
	cfg := kit.default_render_config()
	cfg.blocks = kit.Fixed_Blocks{480}
	cfg.user = &s
	cfg.after_block = proc(user: rawptr, block: int, _: ^core.Process_Context) {
		s := (^Script)(user)
		preview.player_poll(s.p)
		// Stopped, then another at once: the stop isn't the new one's.
		if block == 4 {
			preview.player_stop(s.p)
			c, _ := preview.clip_make(4_800, 48_000)
			for &d in c.data do for &v in d do v = 0.25
			preview.player_play(s.p, c)
		}
		s.last = preview.player_playing(s.p)
	}
	out, rep := kit.render(&node, silence(9_600), cfg, context.temp_allocator)
	kit.expect_clean_render(t, rep)
	x := out.channels[0]
	level := true
	for v in x[2_400:2_400 + 4_799] do level &&= v == 0.25
	testing.expect(t, level, "the new one, from its start, whole")
	testing.expect(t, kit.peak(x[7_200:]) == 0 && !s.last, "then nothing")
}

@(test)
a_clip_stopped_before_it_starts_never_does :: proc(t: ^testing.T) {
	node, p := preview.player_create()
	defer core.node_destroy(&node)
	preview.player_play(p, sine_clip())
	preview.player_stop(p)
	testing.expect(t, !preview.player_playing(p), "not about to play")
	out, _ := kit.render(&node, silence(2_000), kit.default_render_config(), context.temp_allocator)
	testing.expect(t, kit.peak(out.channels[0]) == 0, "silence")
}

@(test)
loads_files_as_they_are :: proc(t: ^testing.T) {
	c, err := preview.clip_load(tone_file("raw.wav", 0.5))
	defer preview.clip_destroy(c)
	testing.expect_value(t, err, audiofile.Error.None)
	if c == nil do return
	testing.expect(t, c.frames == 24_000 && c.sample_rate == 48_000 && c.beats == 0, "its length and rate")
	testing.expect(t, abs(kit.peak(c.data[0]) - 0.5) < 1e-3 && abs(kit.peak(c.data[1]) - 0.25) < 1e-3, "its two sides")
	// Mono: on both sides. Three seconds, cut to one.
	m, _ := preview.clip_load(tone_file("mono.wav", 3, 1), {max_seconds = 1})
	defer preview.clip_destroy(m)
	testing.expect_value(t, m.frames, 48_000)
	testing.expect(t, m.data[0][30] != 0 && m.data[0][30] == m.data[1][30], "both sides")
}

@(test)
loads_loops_at_a_tempo :: proc(t: ^testing.T) {
	// 2.2 s: 4 beats at 100 BPM, near enough: stretched to 2.4 s.
	path := tone_file("loop.wav", 2.2)
	c, _ := preview.clip_load(path, {loop_bpm = 100, stretch = to_fit})
	defer preview.clip_destroy(c)
	testing.expect(t, c.beats == 4 && c.frames == 115_200, "four beats")
	amp := kit.tone_amplitude(c.data[0][24_000:][:48_000], 48_000, 500)
	testing.expectf(t, abs(amp - 0.5) < 0.05, "its pitch kept (%v)", amp)
	// Not without a stretcher, nor a one-shot; one that can't: as it is.
	refuse :: proc(_, _: [][]f32, _: f64) -> bool { return false }
	shot := tone_file("shot.wav", 0.2)
	for x in ([]struct{path: string, s: preview.Load_Settings, frames: int}{
		{path, {loop_bpm = 100}, 105_600},
		{path, {loop_bpm = 100, stretch = refuse}, 105_600},
		{shot, {loop_bpm = 100, stretch = to_fit}, 9_600},
	}) {
		raw, _ := preview.clip_load(x.path, x.s)
		defer preview.clip_destroy(raw)
		testing.expectf(t, raw.beats == 0 && raw.frames == x.frames, "as it is (%v)", raw.frames)
	}
}

@(test)
loading_fails_and_is_cancelled_cleanly :: proc(t: ^testing.T) {
	c, err := preview.clip_load("no such file.wav")
	testing.expect(t, c == nil && err == .Not_Found, "no file")
	c, err = preview.clip_load(tone_file("empty.wav", 0))
	testing.expect(t, c == nil && err == .Corrupt, "nothing in it")
	stop := true
	c, err = preview.clip_load(tone_file("cancelled.wav", 0.5), {cancel = &stop})
	testing.expect(t, c == nil && err == .None, "cancelled")
	bad, cerr := preview.clip_make(10, math.nan_f64())
	testing.expect(t, bad == nil && cerr == .Invalid_Argument, "a rate that isn't one")
}

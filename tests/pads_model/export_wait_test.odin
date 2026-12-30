package test_pads_model

import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"

import app "app:core"
import "fire:audiofile"
import "fire:stream"
import kit "fire:testkit"
import pm "../../apps/pads/model"

// Exports wait for what they play: samples still loading, renderings under
// way, files read from the disk as they play, and each clip of a song.

// Opens files as a slow disk does: "slow..." ones take three seconds to
// start reading, "late..." ones a third of a second every second or so.
@(private = "file")
slow_open :: proc(path: string, allocator: mem.Allocator) -> (^audiofile.Reader, audiofile.Error) {
	@(static) file, slow, late: audiofile.Reader_VTable
	r, err := audiofile.open(path, allocator)
	if err != .None do return r, err
	name := filepath.base(path)
	is_slow, is_late := strings.has_prefix(name, "slow"), strings.has_prefix(name, "late")
	if !is_slow && !is_late do return r, err
	file = r.vtable^
	slow, late = file, file
	slow.read = proc(r: ^audiofile.Reader, out: [][]f32, frames: int) -> (int, audiofile.Error) {
		if r.position == 0 do time.sleep(3 * time.Second)
		return file.read(r, out, frames)
	}
	late.read = proc(r: ^audiofile.Reader, out: [][]f32, frames: int) -> (int, audiofile.Error) {
		if r.position % (12 * 4096) == 0 do time.sleep(300 * time.Millisecond)
		return file.read(r, out, frames)
	}
	r.vtable = &slow if is_slow else &late
	return r, .None
}

// Exports as `settings` say; the left channel of the file.
@(private = "file")
exported :: proc(t: ^testing.T, r: ^Rig, settings: pm.Export_Settings) -> []f32 {
	path, _ := filepath.join({r.dir, "out.wav"}, context.temp_allocator)
	x: pm.Export
	defer pm.export_destroy(&x)
	testing.expect_value(t, len(pm.export_all(&r.m, settings, path, &x)), 1)
	a, err := audiofile.read_file(path, context.temp_allocator)
	if !testing.expect_value(t, err, audiofile.Error.None) do return nil
	return a.channels[0]
}

// An audio track clip of a `hz` tone, a bar long, in sequence `slot`.
@(private = "file")
tone_clip :: proc(r: ^Rig, slot, pad: int, name: string, hz: f64, seconds := 2.0) {
	m := &r.m
	path := tone(r, name, hz, seconds)
	pm.set_pad_kind(m, pad, .Audio)
	id := pm.add_sample(m, path, {format = .Wav, encoding = .Float32, sample_rate = SR, channels = 1, frames = i64(seconds * SR)})
	pm.set_clip(m, slot, pad, "Clip", {sample = id, bpm = 120})
	app.seal(&m.history)
}

// The longest silence in `x`, in frames.
@(private = "file")
longest_silence :: proc(x: []f32) -> (longest: int) {
	run := 0
	for v in x {
		run = run + 1 if v == 0 else 0
		longest = max(longest, run)
	}
	return
}

@(test)
an_export_waits_for_a_sample_still_loading :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 120 * time.Second)
	r := rig_make(t, "export_slow_sample")
	defer rig_destroy(r)
	r.host.streamer.settings.open = slow_open
	pm.load_onto_pad(&r.m, 0, tone(r, "slow.wav", 440, 0.5))
	pm.add_note(&r.m, 0, {start = 0, length = 1, pad = 0, velocity = 1, probability = 1})
	x := exported(t, r, {source = .Sequence, encoding = .Float32})
	testing.expect(t, len(x) > 0 && kit.peak(x) > 0.1, "the note is in the export")
}

@(test)
an_export_waits_for_a_warp_still_rendering :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 120 * time.Second)
	r := rig_make(t, "export_warp")
	defer rig_destroy(r)
	pm.load_onto_pad(&r.m, 0, clicks(r, "loop100.wav", 100, 4))
	pm.set_warp(&r.m, 0, {on = true, mode = .Beats, bpm = 100})
	pm.add_note(&r.m, 0, {start = 0, length = 4, pad = 0, velocity = 1, probability = 1})
	got := onsets(exported(t, r, {source = .Sequence, encoding = .Float32}))
	testing.expectf(t, len(got) == 4, "four hits (%v)", got)
	for k in 1 ..< len(got) do testing.expectf(t, abs(got[k] - got[k - 1] - 24_000) <= 48, "at the project's tempo: %v", got)
}

// A file too long to hold in memory is read as it plays; offline that is
// far ahead of the disk.
@(test)
an_export_waits_for_the_disk_as_it_plays :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 120 * time.Second)
	r := rig_make(t, "export_streamed")
	defer rig_destroy(r)
	r.host.streamer.settings.open = slow_open
	r.host.streamer.settings.ram_bytes = 0 // (stream everything)
	r.m.project.sequences[0].bars = 5
	tone_clip(r, 0, 0, "late.wav", 440, 10)
	x := exported(t, r, {source = .Sequence, encoding = .Float32})
	if !testing.expect(t, len(x) >= int(9.5 * SR)) do return
	gap := longest_silence(x[int(0.1 * SR):int(9.5 * SR)])
	testing.expectf(t, gap < 48, "%d silent frames in the middle", gap)
	testing.expect(t, !stream.is_offline(r.host.streamer), "live again after")
}

// Every clip of a song is in it: the players get the next one as it plays.
@(test)
an_export_plays_every_audio_clip_of_a_song :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 120 * time.Second)
	r := rig_make(t, "export_song_clips")
	defer rig_destroy(r)
	hz := [5]f64{300, 500, 700, 900, 1100}
	names := [5]string{"a.wav", "b.wav", "c.wav", "d.wav", "e.wav"}
	for f, k in hz {
		tone_clip(r, k, 0, names[k], f)
		pm.song_add(&r.m, k)
	}
	x := exported(t, r, {source = .Song, encoding = .Float32})
	if !testing.expect(t, len(x) >= int(10 * SR)) do return
	for f, k in hz {
		got := hz_of(x[int((f64(k) * 2 + 0.5) * SR):][:int(SR)])
		testing.expectf(t, abs(got - f) < 10, "clip %d: %v Hz, not %v", k + 1, got, f)
	}
}

// The whole song, from its top, whatever the app shows and wherever the
// playhead was left; stepped as the app does, its own syncs in between.
@(test)
a_song_export_starts_at_the_top_from_sequence_mode :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 60 * time.Second)
	r := rig_make(t, "export_song_top")
	defer rig_destroy(r)
	m := &r.m
	pm.load_onto_pad(m, 0, tone(r, "k.wav", 440, 0.2, decay = true))
	for b in 0 ..< 4 do pm.add_note(m, 0, {start = f64(b), length = 0.25, pad = 0, velocity = 1, probability = 1})
	pm.song_add(m, 0, repeats = 2) // 8 beats
	pm.tempo_point_add(m, {0, 120, false})
	pm.tempo_point_add(m, {4, 60, false}) // half as fast from bar 2
	render(r, 256)
	m.project.song_mode = true
	pm.song_jump(&m.engine, 4)
	m.project.song_mode = false
	path, _ := filepath.join({r.dir, "out.wav"}, context.temp_allocator)
	x: pm.Export
	defer pm.export_destroy(&x)
	if !testing.expect(t, pm.export_begin(m, &x, {source = .Song, encoding = .Float32}, path)) do return
	for !x.finished && !x.failed {
		pm.export_step(m, &x, 48_000)
		pm.sync(&m.engine) // (the app's frame)
	}
	pm.export_finish(m, &x)
	testing.expect(t, !m.project.song_mode, "back in sequence mode")
	testing.expect_value(t, m.engine.cue, 4)
	a, _ := audiofile.read_file(path, context.temp_allocator)
	got := onsets(a.channels[0])
	want := [8]int{0, 24_000, 48_000, 72_000, 96_000, 144_000, 192_000, 240_000}
	if testing.expectf(t, len(got) == 8, "eight hits: %v", got) do for w, k in want do testing.expectf(t, abs(got[k] - w) < 100, "hit %d: %v", k + 1, got)
}

// What can't be read doesn't hold an export up.
@(test)
an_export_goes_on_without_what_fails :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 60 * time.Second)
	r := rig_make(t, "export_failed")
	defer rig_destroy(r)
	m := &r.m
	pm.load_onto_pad(m, 0, tone(r, "good.wav", 440, 0.5))
	pm.add_note(m, 0, {start = 0, length = 1, pad = 0, velocity = 1, probability = 1})
	pm.load_onto_pad(m, 1, tone(r, "gone.wav", 440, 0.5))
	pm.add_note(m, 0, {start = 1, length = 1, pad = 1, velocity = 1, probability = 1})
	render(r, 256)
	// Its file goes: the warp can't be rendered, however often it is tried.
	os.remove(pm.pad_sample(m, 1).path)
	pm.set_warp(m, 1, {on = true, mode = .Beats, bpm = 100})
	x := exported(t, r, {source = .Sequence, encoding = .Float32})
	testing.expect(t, kit.peak(x) > 0.1, "the rest is there")
}

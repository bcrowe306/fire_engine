package test_pads_model

import "core:math"
import "core:os"
import "core:path/filepath"
import "core:testing"
import "core:time"

import app "app:core"
import pm "../../apps/pads/model"
import kit "fire:testkit"

// The Library lists sounds and MIDI files, starts with Documents and the
// project's tab, which follows the project's samples. (The browser itself:
// tests/app_core.)
@(test)
the_library_lists_sounds_and_follows_the_project :: proc(t: ^testing.T) {
	r := rig_make(t, "browser_library")
	defer rig_destroy(r)
	samples, _ := filepath.join({r.dir, "Mine.pads", "Samples"}, context.temp_allocator)
	os.make_directory_all(samples)
	for name in ([]string{"b.WAV", "a.mid", "notes.txt", "c.flac"}) {
		path, _ := filepath.join({samples, name}, context.temp_allocator)
		_ = os.write_entire_file(path, {1})
	}
	b: app.Browser
	pm.browser_init(&b, "")
	defer app.browser_destroy(&b)
	testing.expect_value(t, len(b.favorites), 2)
	testing.expect(t, b.favorites[0].name == "Documents" && b.favorites[0].path == b.root, "it starts in Documents")
	testing.expect(t, b.favorites[1].name == "Project" && b.favorites[1].project, "the project's tab")
	app.browser_set_tab(&b, 1)
	testing.expect_value(t, b.root, "") // no project yet
	app.browser_set_project(&b, filepath.dir(samples))
	testing.expect_value(t, b.root, samples)
	rows := app.browser_rows(&b)
	testing.expect(t, len(rows) == 3 && rows[0].name == "a.mid" && rows[1].name == "b.WAV" && rows[2].name == "c.flac", "sounds and MIDI files, not text")
	app.browser_search(&b, "t") // (notes.txt)
	start := time.tick_now()
	for !app.search_done(&b.search) && time.tick_since(start) < 5 * time.Second do time.sleep(time.Millisecond)
	testing.expect_value(t, len(app.search_results(&b.search)), 0)
}

@(test)
the_browser_preview_plays_stops_and_syncs :: proc(t: ^testing.T) {
	r := rig_make(t, "browser_preview")
	defer rig_destroy(r)
	e := &r.m.engine
	testing.expect(t, e.preview.auto_play && e.preview.volume == -6, "auto-play on, at -6 dB")
	path := tone(r, "loop.wav", 500, 2.2) // 2.2 s: 4 beats at 120 BPM, near enough
	wait :: proc(r: ^Rig) {
		for i := 0; i < 10_000 && r.m.engine.preview.loading != nil; i += 1 { // up to 10 s (a debug build stretching under load)
			pm.sync(&r.m.engine)
			time.sleep(time.Millisecond)
		}
	}
	pm.preview_play(e, path)
	testing.expect(t, pm.preview_playing(e), "playing (decoding)")
	wait(r)
	out := render(r, 9600)
	testing.expectf(t, abs(kit.peak(out[0][4800:]) - 0.25) < 0.02, "at -6 dB, straight out (%v)", kit.peak(out[0][4800:]))
	testing.expect(t, pm.preview_progress(e) > 0, "a playhead")
	testing.expectf(t, abs(e.preview.frames - int(2.2 * SR)) < 2, "raw: its own length (%v)", e.preview.frames)
	// Louder, then stopped (a short fade).
	e.preview.volume = 0
	render(r, 4800)
	out = render(r, 4800)
	testing.expectf(t, abs(kit.peak(out[0][:]) - 0.5) < 0.02, "at 0 dB (%v)", kit.peak(out[0][:]))
	pm.preview_stop(e)
	render(r, 1024)
	out = render(r, 4800)
	testing.expect(t, kit.peak(out[0][:]) == 0 && !pm.preview_playing(e), "stopped")
	// Synced while the sequencer plays at 100 BPM: stretched to its 4 beats.
	r.m.project.bpm = 100
	e.preview.sync = true
	pm.play(e)
	render(r, 256)
	pm.preview_play(e, path)
	wait(r)
	testing.expect_value(t, e.preview.beats, 4)
	testing.expectf(t, abs(e.preview.frames - int(2.4 * SR)) < 2, "4 beats at 100 BPM (%v)", e.preview.frames)
	pm.stop(e)
}

@(test)
a_files_length_comes_from_its_header :: proc(t: ^testing.T) {
	r := rig_make(t, "browser_length")
	defer rig_destroy(r)
	path := tone(r, "half.wav", 220, 0.5)
	testing.expect(t, math.abs(pm.audio_seconds(path) - 0.5) < 1e-3, "a 0.5 s file is 0.5 s long")
	notes, _ := filepath.join({r.dir, "notes.txt"}, context.temp_allocator)
	_ = os.write_entire_file(notes, transmute([]u8)string("not audio"))
	testing.expect_value(t, pm.audio_seconds(notes), -1)
	testing.expect_value(t, pm.audio_seconds("no such file.wav"), -1)
}

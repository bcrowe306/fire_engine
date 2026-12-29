package test_audiofile

import "core:math"
import "core:os"
import "core:strings"
import "core:testing"

import "fire:audiofile"
import kit "fire:testkit"

// Two channels of a sine (the second inverted), temporary.
sine_audio :: proc(frames: int, rate, hz: f64, amplitude := 0.5) -> audiofile.Audio {
	a := audiofile.Audio{make([][]f32, 2, context.temp_allocator), rate}
	for &c, k in a.channels {
		c = make([]f32, frames, context.temp_allocator)
		kit.sine(c, rate, hz, amplitude if k == 0 else -amplitude)
	}
	return a
}

@(test)
whole_files_round_trip :: proc(t: ^testing.T) {
	path := temp_path("whole.wav")
	os.remove(path)
	a := sine_audio(10_000, 44_100, 441)
	testing.expect_value(t, audiofile.write_file(path, a), audiofile.Error.None)
	testing.expect(t, !os.exists(strings.concatenate({path, ".part"}, context.temp_allocator)), "no part left")
	b, err := audiofile.read_file(path)
	defer audiofile.audio_destroy(&b)
	testing.expect_value(t, err, audiofile.Error.None)
	testing.expect_value(t, b.sample_rate, 44_100)
	same := len(b.channels) == 2 && len(b.channels[0]) == 10_000
	if same do for c, k in a.channels do for v, i in c do same &&= b.channels[k][i] == v
	testing.expect(t, same, "sample for sample (32-bit float)")
	// Another encoding, over it.
	testing.expect_value(t, audiofile.write_file(path, sine_audio(500, 48_000, 441), .Int24), audiofile.Error.None)
	r, _ := audiofile.open(path)
	defer audiofile.close(r)
	testing.expect(t, audiofile.info(r).encoding == .Int24 && audiofile.info(r).frames == 500, "replaced")
}

@(test)
whole_files_fail_cleanly :: proc(t: ^testing.T) {
	a, err := audiofile.read_file("no such file.wav")
	testing.expect(t, err == .Not_Found && a.channels == nil, "nothing to read")
	// Writing fails: what was there stays, and no part is left.
	path := temp_path("kept.wav")
	audiofile.write_file(path, sine_audio(100, 48_000, 441))
	testing.expect_value(t, audiofile.write_file(path, {}), audiofile.Error.Invalid_Argument)
	uneven := sine_audio(100, 48_000, 441)
	uneven.channels[1] = uneven.channels[1][:50]
	testing.expect_value(t, audiofile.write_file(path, uneven), audiofile.Error.Invalid_Argument)
	testing.expect(t, !os.exists(strings.concatenate({path, ".part"}, context.temp_allocator)), "no part left")
	b, _ := audiofile.read_file(path)
	defer audiofile.audio_destroy(&b)
	testing.expect(t, len(b.channels) == 2 && len(b.channels[0]) == 100, "the old file is whole")
	testing.expect(t, audiofile.write_file(temp_path("no/such/folder/x.wav"), uneven) != .None, "nowhere to write")
}

@(test)
levels_of_files :: proc(t: ^testing.T) {
	// Silence, then from frame 9000 (the third block read) a quiet part, and
	// from 9500 one at -6 dB, on the right only.
	a := sine_audio(12_000, 48_000, 441, 0)
	for &v in a.channels[1][9_000:] do v = 0.01
	for &v in a.channels[1][9_500:] do v = -0.5
	path := temp_path("levels.wav")
	audiofile.write_file(path, a)
	db, err := audiofile.peak_db(path)
	testing.expectf(t, err == .None && abs(db + 6.0206) < 1e-3, "-6 dB (%v)", db)
	for x in ([]struct{db: f32, at: i64}{{-60, 9_000}, {-30, 9_500}, {-3, -1}}) {
		at, aerr := audiofile.first_above(path, x.db)
		testing.expectf(t, at == x.at && aerr == .None, "%v dB first at %d (%d)", x.db, x.at, at)
	}
	audiofile.write_file(path, sine_audio(100, 48_000, 441, 0))
	db, _ = audiofile.peak_db(path)
	testing.expect_value(t, db, -200)
	_, err = audiofile.peak_db("no such file.wav")
	testing.expect_value(t, err, audiofile.Error.Not_Found)
	at, aerr := audiofile.first_above("no such file.wav", -60)
	testing.expect(t, at == -1 && aerr == .Not_Found, "no file")
}

// Audio at 48 kHz written at other rates: the file exactly as long, in time
// with its input from the first frame to the last, however it is given.
@(test)
writes_at_another_rate :: proc(t: ^testing.T) {
	FRAMES :: 24_001
	x := sine_audio(FRAMES, 48_000, 441)
	path := temp_path("rate.wav")
	for rate in ([]f64{44_100, 96_000, 8_000, 48_000}) {
		first: audiofile.Audio
		for block, pass in ([]int{FRAMES, 64, 500}) {
			s := audiofile.default_writer_settings(rate, 2)
			s.encoding = .Float32
			w, err := audiofile.rate_writer_create(path, s, 48_000)
			testing.expect_value(t, err, audiofile.Error.None)
			for at := 0; at < FRAMES; at += block {
				n := min(block, FRAMES - at)
				audiofile.rate_writer_write(w, {x.channels[0][at:], x.channels[1][at:]}, n)
			}
			testing.expect_value(t, audiofile.rate_writer_close(w), audiofile.Error.None)
			y, _ := audiofile.read_file(path, context.temp_allocator)
			want := int(math.round(FRAMES * rate / 48_000))
			if !testing.expectf(t, len(y.channels) == 2 && len(y.channels[0]) == want, "%v Hz: %d frames", rate, want) do continue
			if pass == 0 {
				first = y
				// Against the sine itself, away from the ends (where it starts and
				// stops, a band-limited sound rings).
				worst: f64
				for v, i in y.channels[0][200:want - 200] do worst = max(worst, abs(f64(v) - 0.5 * math.sin(math.TAU * 441 * f64(i + 200) / rate)))
				testing.expectf(t, worst < 1e-4, "%v Hz: in time, at its level (off by %v)", rate, worst)
				testing.expectf(t, kit.peak(y.channels[0][want - 20:]) > 0.01, "%v Hz: up to its end", rate)
				continue
			}
			same := true
			for c, k in y.channels do for v, i in c do same &&= v == first.channels[k][i]
			testing.expectf(t, same, "%v Hz: the same in blocks of %d", rate, block)
		}
	}
	// Nothing written: an empty file. Bad settings: refused.
	w, _ := audiofile.rate_writer_create(path, audiofile.default_writer_settings(44_100, 1), 48_000)
	testing.expect_value(t, audiofile.rate_writer_write(w, {}, 10), audiofile.Error.Invalid_Argument)
	testing.expect_value(t, audiofile.rate_writer_frames(w), 0)
	testing.expect_value(t, audiofile.rate_writer_close(w), audiofile.Error.None)
	_, err := audiofile.rate_writer_create(path, audiofile.default_writer_settings(44_100, 1), 0)
	testing.expect_value(t, err, audiofile.Error.Invalid_Argument)
	_, err = audiofile.rate_writer_create(path, audiofile.default_writer_settings(44_100, 100), 48_000)
	testing.expect_value(t, err, audiofile.Error.Invalid_Argument)
}

package audiofile

import "core:math"

import "fire:core"
import "fire:dsp"

// A file written at another sample rate than the audio given to it: an
// export at 44.1 kHz of an engine running at 48. Create with
// `rate_writer_create`, finish with `rate_writer_close`. The file is
// aligned with its input (no delay) and exactly as long. Not for the audio
// thread. Fields are internal.
Rate_Writer :: struct {
	file:      ^Writer,
	resampler: dsp.Resampler,
	speed:     f64,     // input frames per file frame (1: written as it comes)
	out:       [][]f32, // RATE_WRITER_FRAMES each
	taken:     i64,     // input frames given so far
}

@(private)
RATE_WRITER_FRAMES :: 4096

// Creates (or replaces) `path` as `settings` say (its `sample_rate` is the
// file's), to be given audio at `input_rate` Hz. At most
// `core.MAX_CHANNELS` channels when the rates differ. Free with
// `rate_writer_close`.
rate_writer_create :: proc(path: string, settings: Writer_Settings, input_rate: f64, quality := dsp.Resampler_Quality.High, allocator := context.allocator) -> (w: ^Rate_Writer, err: Error) {
	if !(input_rate > 0) do return nil, .Invalid_Argument
	file := writer_create(path, settings, allocator) or_return
	r := new(Rate_Writer, allocator)
	if r == nil {
		writer_close(file)
		return nil, .Out_Of_Memory
	}
	r.file, r.speed = file, input_rate / settings.sample_rate
	if r.speed == 1 do return r, .None
	#partial switch dsp.resampler_init(&r.resampler, settings.channels, quality, max(r.speed, 1) + 0.01, RATE_WRITER_FRAMES, allocator) {
	case .None:
	case .Out_Of_Memory: err = .Out_Of_Memory
	case:                err = .Invalid_Argument
	}
	if err == .None {
		r.out = make([][]f32, settings.channels, allocator)
		if r.out == nil do err = .Out_Of_Memory
		for &c in r.out {
			c = make([]f32, RATE_WRITER_FRAMES, allocator)
			if c == nil do err = .Out_Of_Memory
		}
	}
	if err != .None {
		rate_writer_close(r)
		return nil, err
	}
	return r, .None
}

// Appends `frames` frames from `input` (one slice per channel, each at
// least `frames` long, at the input's rate). Allocates nothing; blocks on
// I/O.
rate_writer_write :: proc(w: ^Rate_Writer, input: [][]f32, frames: int) -> Error {
	if w.speed == 1 {
		w.taken += i64(frames)
		return writer_write(w.file, input, frames)
	}
	if len(input) < len(w.out) do return .Invalid_Argument
	for c in input[:len(w.out)] do if len(c) < frames do return .Invalid_Argument
	w.taken += i64(frames)
	return rate_writer_feed(w, input, frames)
}

// Frames in the file so far (at the file's rate). The last few of the input
// given arrive when it is closed.
rate_writer_frames :: proc(w: ^Rate_Writer) -> i64 {
	return w.file.frames
}

// Writes the end of the sound, finishes the file and frees the writer (even
// when it returns an error). The file is then the input's length at its own
// rate, to the nearest frame.
rate_writer_close :: proc(w: ^Rate_Writer) -> (err: Error) {
	if w == nil do return .None
	allocator := w.file.allocator
	if w.speed != 1 && w.taken > 0 {
		// Silence behind the sound brings its last frames out of the
		// resampler (which waits to see ahead of each).
		zeros: [256]f32
		silence: [core.MAX_CHANNELS][]f32
		for &c in silence[:len(w.out)] do c = zeros[:]
		for err == .None && w.file.frames < rate_writer_length(w) do err = rate_writer_feed(w, silence[:len(w.out)], len(zeros))
	}
	if cerr := writer_close(w.file); err == .None do err = cerr
	dsp.resampler_destroy(&w.resampler, allocator)
	for c in w.out do delete(c, allocator)
	delete(w.out, allocator)
	free(w, allocator)
	return
}

// How long the file is for the input given so far.
@(private)
rate_writer_length :: proc(w: ^Rate_Writer) -> i64 {
	return i64(math.round(f64(w.taken) / w.speed))
}

// Resamples `frames` frames of `input` into the file, never past the
// length the input so far makes it.
@(private)
rate_writer_feed :: proc(w: ^Rate_Writer, input: [][]f32, frames: int) -> Error {
	views: [core.MAX_CHANNELS][]f32
	ch := len(w.out)
	done := 0
	for {
		for c in 0 ..< ch do views[c] = input[c][done:frames]
		used, made := dsp.resampler_process(&w.resampler, views[:ch], w.out, w.speed)
		if used == 0 && made == 0 do return .None
		done += used
		keep := clamp(rate_writer_length(w) - w.file.frames, 0, i64(made))
		writer_write(w.file, w.out, int(keep)) or_return
	}
}
